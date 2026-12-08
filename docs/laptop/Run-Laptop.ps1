<#
.SYNOPSIS
Launch the locally built, isolated MSI profile and keep per-run measurements.
.DESCRIPTION
No downloads, registry edits, driver changes, cache deletion or save migration.
Setup creates bin/ and data-*/ outside the source repository. Settings are
seeded only when absent, so F10 edits survive. Run in a separate PowerShell
process to keep launch-specific environment values out of your working shell.
#>
[CmdletBinding()]
param(
    [ValidateSet('Baseline', 'UltraLow', 'Experimental', 'MemoryLow', 'Recovery')]
    [string]$Preset = 'UltraLow',
    [ValidateSet('Optimized', 'OriginalSource', 'TextureTrial')]
    [string]$Build = 'Optimized',
    [string]$RuntimeRoot,
    [string]$ShaderReplacementDirectory,
    [string]$GameExe = $env:LARP_GAME_EXE,
    [ValidateRange(0, 86400)][int]$DurationSeconds = 0,
    # Zero retains the title's Series S pool size. A too-small hard pool
    # can assert while loading even with free VRAM; overrides are experiments.
    [ValidateRange(0, 3977)][int]$StreamBudgetMB = 0,
    [ValidateRange(256, 4096)][int]$CardBudgetMB = 3072,
    [switch]$AllowConcurrent,
    [switch]$MemoryStats,
    [switch]$StorageStats,
    [switch]$DeviceRemovalDiagnostics,
    [ValidateSet(32, 64)][int]$TextureHeapMiB = 64,
    [ValidateSet('dlss', 'fsr')][string]$RecoveryUpscaler = 'dlss',
    [ValidateSet('all', 'on-demand')][string]$PipelinePrewarm = 'all'
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell launched by PowerShell 7 can inherit incompatible module paths.
if ($PSVersionTable.PSEdition -eq 'Desktop') {
    Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility')
    Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Diagnostics')
    if ($Preset -eq 'Recovery' -and $RecoveryUpscaler -eq 'fsr') {
        Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Security')
    }
}
if ($StreamBudgetMB -gt 0 -and $StreamBudgetMB -lt 128) { throw 'StreamBudgetMB must be 0 (title default) or at least 128.' }
if (!$RuntimeRoot) { $RuntimeRoot = Join-Path $PSScriptRoot '..\..\..\larp-msi-ultralow-20261206' }
$RuntimeRoot = [IO.Path]::GetFullPath($RuntimeRoot)
$binName = switch ($Build) {
    'OriginalSource' { 'bin-original-source' }
    'TextureTrial' { 'bin-texture-trial' }
    default { 'bin' }
}
$bin = Join-Path $RuntimeRoot $binName
$shaderReplacement = Join-Path $bin 'shader-replace'
if ($ShaderReplacementDirectory) {
    $directory = Get-Item -LiteralPath $ShaderReplacementDirectory -ErrorAction SilentlyContinue
    if ($directory -isnot [IO.DirectoryInfo]) {
        throw 'ShaderReplacementDirectory must point to an existing directory.'
    }
    $shaderReplacement = $directory.FullName
}
if ($TextureHeapMiB -eq 32 -and $Build -eq 'OriginalSource') {
    throw 'The original source build supports only 64 MiB texture heaps.'
}
$exe = Join-Path $bin 'larp.exe'
if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Build/setup required: missing $exe" }
if (!$GameExe) {
    $gamePathFile = Join-Path $RuntimeRoot 'game-exe.txt'
    if (Test-Path -LiteralPath $gamePathFile -PathType Leaf) {
        $GameExe = (Get-Content -LiteralPath $gamePathFile -Raw).Trim()
    } else {
        $existingConfig = Join-Path $env:LOCALAPPDATA 'CNF-Larp\game-dir.txt'
        if (Test-Path -LiteralPath $existingConfig -PathType Leaf) {
            $GameExe = Join-Path ((Get-Content -LiteralPath $existingConfig -Raw).Trim()) 'game_scarlett_master.exe'
        }
    }
}
if (!$GameExe) { throw 'Supply -GameExe, set LARP_GAME_EXE, or configure it with Build-Laptop.ps1 -GameExe.' }
if (!(Test-Path -LiteralPath $GameExe -PathType Leaf)) { throw "Game executable missing: $GameExe" }
if ($GameExe.Contains('"') -or $RuntimeRoot.Contains('"')) { throw 'Paths cannot contain quote characters' }
$otherProcesses = @(Get-Process larp -ErrorAction SilentlyContinue | Select-Object Id,Path,MainWindowTitle,Handles)
# Some exited processes remain as zero-handle entries while an external
# observer retains their process object. Keep them in the evidence but do not
# treat them as active games; a titled/path-visible process always counts.
$inactiveEntries = @($otherProcesses | Where-Object { $_.Handles -eq 0 -and !$_.Path -and !$_.MainWindowTitle })
$otherProcesses = @($otherProcesses | Where-Object { $_.Handles -ne 0 -or $_.Path -or $_.MainWindowTitle })
if ($otherProcesses.Count -and !$AllowConcurrent -and $DurationSeconds -gt 0) { throw 'Other larp processes exist. Close them yourself, or use -AllowConcurrent for a smoke test with contention recorded.' }
$sameRuntime = @($otherProcesses | Where-Object { $_.Path -and $_.Path.StartsWith($RuntimeRoot + '\', [StringComparison]::OrdinalIgnoreCase) })
if ($sameRuntime.Count) { throw 'A build in this isolated runtime is already running; close it before sharing this cache/data.' }
if ($otherProcesses.Count) { Write-Warning 'Concurrent Larp instances: timings cannot establish an uncontended performance improvement.' }

# Reject native injection proxies in this clean bin; NO_MODS alone does not
# prevent Windows from loading a proxy via a normal DLL import.
foreach ($proxy in 'winmm.dll', 'version.dll', 'dxgi.dll', 'd3d12.dll', 'dinput8.dll', '_nvngx.dll', 'nvngx.dll') {
    if (Test-Path -LiteralPath (Join-Path $bin $proxy)) { throw "Unexpected DLL proxy: $proxy" }
}
$savedEnv = @{}
foreach ($item in Get-ChildItem Env:) {
    if ($item.Name -match '^(LARP_|DARNER_|RUST_LOG$)') {
        $savedEnv[$item.Name] = $item.Value
        [Environment]::SetEnvironmentVariable($item.Name, $null, 'Process')
    }
}
$p = $null
try {
    $data = Join-Path $RuntimeRoot "data-$Preset"
    $titleData = Join-Path $data '7952987A'
    $cache = Join-Path $RuntimeRoot 'cache'
    $logs = Join-Path $RuntimeRoot ('logs\' + $Preset + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
    foreach ($dir in $titleData, $cache, $logs) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $settings = Join-Path $titleData 'settings.ini'
    if (!(Test-Path -LiteralPath $settings)) {
        if ($Preset -eq 'Baseline') { throw 'Setup must seed Baseline settings from the existing installation.' }
        $text = Get-Content (Join-Path $PSScriptRoot 'ultra-low.ini') -Raw
        if ($Preset -in 'Experimental', 'MemoryLow') { $text += "`n" + (Get-Content (Join-Path $PSScriptRoot 'experimental-low.ini') -Raw) }
        if ($Preset -in 'MemoryLow', 'Recovery') {
            $text = $text.Replace('upscaler_mode = performance', 'upscaler_mode = ultra performance')
        }
        if ($Preset -eq 'Recovery') {
            $text += "`n" + (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'recovery-low.ini') -Raw)
        }
        [IO.File]::WriteAllText($settings, $text)
    }
    $env:LARP_CACHE_DIR = $cache
    $env:LARP_DATA_DIR = $data
    $env:LARP_DLSS_PATH = Join-Path $bin 'dlss'
    $env:LARP_SHADER_REPLACE = $shaderReplacement
    $env:LARP_NO_MODS = '1'
    $env:LARP_MFG_UNLOCKER = '0'
    $env:LARP_HDR = '0'
    $env:LARP_DISPLAY_MODE = 'windowed'
    $env:LARP_GPU_PREFERENCE = 'high-performance'
    $env:LARP_LOG = 'info'
    $env:LARP_PIPELINE_PREWARM = $PipelinePrewarm
    if ($Build -ne 'OriginalSource') { $env:LARP_TEXTURE_HEAP_MIB = [string]$TextureHeapMiB }
    if ($DeviceRemovalDiagnostics) { $env:LARP_D3D12_DRED = '1' }
    if ($MemoryStats -or $Preset -in 'MemoryLow', 'Recovery') { $env:LARP_MEMORY_STATS = '1' }
    if ($Preset -in 'MemoryLow', 'Recovery') {
        $env:LARP_MEMORY_PROFILE = 'low'
        $env:LARP_ALIAS_SHARE = '1'
        # Set before title startup, including when settings were edited in F10.
        $env:LARP_RESOLUTION = '1280x720'
    }
    if ($Preset -eq 'Recovery') {
        # Live upscaler resets grew the alias pool across both mode changes.
        $env:LARP_UPSCALER = $RecoveryUpscaler
        $env:LARP_UPSCALER_SCALE = '0.33333333'
        if ($RecoveryUpscaler -eq 'fsr') {
            $fsrPath = Join-Path $bin 'fsr'
            foreach ($dll in 'amd_fidelityfx_loader_dx12.dll', 'amd_fidelityfx_upscaler_dx12.dll') {
                $signature = Get-AuthenticodeSignature -LiteralPath (Join-Path $fsrPath $dll)
                if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Advanced Micro Devices') {
                    throw "Recovery FSR requires the existing AMD-signed runtime: $dll"
                }
            }
            $env:LARP_FSR_PATH = $fsrPath
        }
    }
    $launchArgs = @('run', ('"' + $GameExe + '"'), '--execute', '--console', 'series-s')
    if ($Preset -eq 'Baseline') {
        # Reproduce the existing launcher's override, not the saved 30 cap.
        $env:LARP_FRAME_RATE = '60'
    } else {
        $env:LARP_FRAME_RATE = '30'
        $env:LARP_FRAME_GENERATION = '0'
        $env:LARP_PRELOAD_THREADS = if ($Preset -in 'MemoryLow', 'Recovery') { '8' } else { '4' }
        $env:LARP_SUBRENDER_WORKERS = '5'
        $env:LARP_DSTORAGE_WORKERS = '4'
        $env:LARP_DSTORAGE_STAGING_MB = '32'
        $launchArgs += @('--card-budget', [string]$CardBudgetMB)
        if ($StreamBudgetMB -gt 0) { $launchArgs += @('--stream-budget', [string]$StreamBudgetMB) }
    }
    # Keep the default pipeline wait policy: budgeted waits may drop draws.
    # No --no-rt: this executable has no such option.
    $launchArgs += @('--', '-skipToIIS')
    $launchEnv = @{}
    Get-ChildItem Env:LARP_* | ForEach-Object { $launchEnv[$_.Name] = $_.Value }
    $meta = [ordered]@{
        Preset = $Preset; Build = $Build; StartUtc = [DateTime]::UtcNow.ToString('o')
        Executable = $exe; SHA256 = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
        Arguments = $launchArgs; Environment = $launchEnv
        GameSHA256 = (Get-FileHash -LiteralPath $GameExe -Algorithm SHA256).Hash
        SettingsSHA256 = (Get-FileHash -LiteralPath $settings -Algorithm SHA256).Hash
        DurationLimitSeconds = $DurationSeconds; Scenario = 'startup-unclassified'
        StorageStats = [bool]$StorageStats
        ConcurrentLarpProcesses = $otherProcesses; Uncontended = ($otherProcesses.Count -eq 0)
        ZeroHandleUntitledEntries = $inactiveEntries
    }
    $meta | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $logs 'run.json') -Encoding UTF8
    Copy-Item -LiteralPath $settings -Destination (Join-Path $logs 'settings.ini')
    Write-Host "Series S / $Preset; logs: $logs"
    $p = Start-Process -FilePath $exe -ArgumentList $launchArgs -WorkingDirectory $RuntimeRoot -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput (Join-Path $logs 'stdout.log') -RedirectStandardError (Join-Path $logs 'stderr.log')
    $null = $p.Handle
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $previousCpu = 0.0
    $previousTime = 0.0
    $stoppedAtLimit = $false
    $gpuTool = Get-Command nvidia-smi -ErrorAction SilentlyContinue
    $diskPaths = @()
    if ($StorageStats) {
        $drives = @([IO.Path]::GetPathRoot($GameExe), [IO.Path]::GetPathRoot($RuntimeRoot)) |
            Where-Object { $_ -match '^[A-Za-z]:\\$' } | Sort-Object -Unique
        foreach ($drive in $drives) {
            $instance = $drive.TrimEnd('\')
            foreach ($counterName in 'Disk Read Bytes/sec', 'Avg. Disk sec/Read', 'Avg. Disk Queue Length') {
                $diskPaths += "\LogicalDisk($instance)\$counterName"
            }
        }
    }
    while (!$p.HasExited) {
        $p.Refresh()
        if ($p.HasExited) { break }
        $elapsed = $timer.Elapsed.TotalSeconds
        if ($DurationSeconds -gt 0 -and $elapsed -ge $DurationSeconds) {
            $stoppedAtLimit = $true
            if (!$p.CloseMainWindow() -or !$p.WaitForExit(5000)) { $p.Kill(); $p.WaitForExit() }
            break
        }
        $cpu = $p.TotalProcessorTime.TotalSeconds
        $row = [ordered]@{
            Seconds = [math]::Round($elapsed, 3)
            Utc = [DateTime]::UtcNow.ToString('o')
            WorkingSetMiB = [math]::Round($p.WorkingSet64 / 1MB, 1)
            PrivateMiB = [math]::Round($p.PrivateMemorySize64 / 1MB, 1)
            CpuCoresUsed = if ($elapsed -gt $previousTime) { [math]::Round(($cpu - $previousCpu) / ($elapsed - $previousTime), 3) } else { 0 }
        }
        [pscustomobject]$row | Export-Csv (Join-Path $logs 'process.csv') -NoTypeInformation -Append
        if ($gpuTool) {
            $gpuCsv = Join-Path $logs 'gpu-system.csv'
            if (!(Test-Path -LiteralPath $gpuCsv)) {
                'timestamp,name,utilization_percent,memory_used_MiB,memory_total_MiB,temperature_C,power_W,core_clock_MHz,memory_clock_MHz' | Set-Content $gpuCsv
            }
            $gpu = & $gpuTool.Source '--query-gpu=timestamp,name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw,clocks.gr,clocks.mem' '--format=csv,noheader,nounits' 2>$null
            if ($LASTEXITCODE -eq 0) { $gpu | Add-Content $gpuCsv }
        }
        # Windows GPU memory counters are per process and adapter. They are
        # separate from process private bytes and must not be added to them.
        if (!$lastMemorySample -or $elapsed - $lastMemorySample -ge 10) {
            $lastMemorySample = $elapsed
            $counter = Get-Counter -Counter '\GPU Process Memory(*)\Dedicated Usage', '\GPU Process Memory(*)\Shared Usage', '\Memory\Page Reads/sec', '\Memory\Available MBytes' -MaxSamples 1 -ErrorAction SilentlyContinue
            if ($counter) {
                foreach ($sample in $counter.CounterSamples) {
                    if ($sample.InstanceName -match ('^pid_' + $p.Id + '_') -or $sample.Path -match '\\memory\\') {
                        [pscustomobject]@{Seconds=[math]::Round($elapsed,3);Counter=$sample.Path;Value=$sample.CookedValue} |
                            Export-Csv (Join-Path $logs 'memory-counters.csv') -NoTypeInformation -Append
                    }
                }
            }
            if ($diskPaths.Count) {
                $disk = Get-Counter -Counter $diskPaths -MaxSamples 1 -ErrorAction SilentlyContinue
                if ($disk) {
                    $disk.CounterSamples | ForEach-Object {
                        [pscustomobject]@{
                            Utc = $_.Timestamp.ToUniversalTime().ToString('o')
                            Drive = $_.InstanceName
                            Counter = $_.Path.Split('\')[-1]
                            Value = $_.CookedValue
                        }
                    } | Export-Csv (Join-Path $logs 'storage-counters.csv') -NoTypeInformation -Append
                }
            }
        }
        $previousCpu = $cpu
        $previousTime = $elapsed
        Start-Sleep -Seconds 2
    }
    $p.WaitForExit()
    $meta.EndUtc = [DateTime]::UtcNow.ToString('o')
    $meta.ElapsedSeconds = [math]::Round($timer.Elapsed.TotalSeconds, 3)
    $meta.ExitCode = $p.ExitCode
    $meta.StoppedAtDurationLimit = $stoppedAtLimit
    $meta | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $logs 'run.json') -Encoding UTF8
    & (Join-Path $PSScriptRoot 'Summarize-Run.ps1') -RunDirectory $logs
} finally {
    if ($p -and !$p.HasExited) { $null = $p.CloseMainWindow(); if (!$p.WaitForExit(5000)) { $p.Kill(); $p.WaitForExit() } }
    foreach ($item in Get-ChildItem Env:) {
        if ($item.Name -match '^(LARP_|DARNER_|RUST_LOG$)') { [Environment]::SetEnvironmentVariable($item.Name, $null, 'Process') }
    }
    foreach ($key in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($key, $savedEnv[$key], 'Process') }
}

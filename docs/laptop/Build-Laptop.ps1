[CmdletBinding()]
param(
    [string]$RuntimeRoot = (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) '..\larp-msi-ultralow'),
    [string]$ExistingSdkRoot = (Join-Path $env:LOCALAPPDATA 'CNF-Larp'),
    [string]$GameExe = $env:LARP_GAME_EXE,
    [switch]$SkipBuild
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$RuntimeRoot = [IO.Path]::GetFullPath($RuntimeRoot).TrimEnd('\')
$ExistingSdkRoot = [IO.Path]::GetFullPath($ExistingSdkRoot).TrimEnd('\')
if ($RuntimeRoot -eq $ExistingSdkRoot -or $RuntimeRoot.Length -lt 4 -or
    $RuntimeRoot -eq $repo -or $RuntimeRoot.StartsWith($repo + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Choose a separate runtime folder outside the source tree and original installation.'
}
if (!$SkipBuild) {
    $vs = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\Launch-VsDevShell.ps1'
    $dxc = 'C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x64\dxc.exe'
    if (!(Test-Path -LiteralPath $vs) -or !(Test-Path -LiteralPath $dxc)) { throw 'Installed VS Build Tools and Windows SDK DXC are required.' }
    & $vs -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
    $oldDxc = $env:DXC
    Push-Location $repo
    try {
        $env:DXC = $dxc
        cargo +1.98.1-x86_64-pc-windows-msvc build --locked --offline --release -p larp -j 4
        if ($LASTEXITCODE -ne 0) { throw 'Build failed. Offline dependencies must already be available; no binaries are downloaded by this script.' }
    } finally { $env:DXC = $oldDxc; Pop-Location }
}
$exe = Join-Path $repo 'target\release\larp.exe'
$shaders = Join-Path $repo 'target\shader-replace'
if (!(Test-Path -LiteralPath $exe) -or !(Test-Path -LiteralPath $shaders)) { throw 'Release build/replacement shaders missing.' }
if (Get-Process larp -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $RuntimeRoot 'bin\larp.exe') }) {
    throw 'Close this isolated build before replacing its build products.'
}
if ($GameExe) {
    if (!(Test-Path -LiteralPath $GameExe -PathType Leaf)) { throw 'GameExe must point to your own existing game executable.' }
    $GameExe = (Resolve-Path -LiteralPath $GameExe).Path
    New-Item -ItemType Directory -Path $RuntimeRoot -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $RuntimeRoot 'game-exe.txt'), $GameExe)
}
$bin = Join-Path $RuntimeRoot 'bin'
New-Item -ItemType Directory -Path $bin -Force | Out-Null
foreach ($relative in 'D3D12\D3D12Core.dll', 'D3D12\d3d12SDKLayers.dll', 'dlss\nvngx_dlss.dll') {
    $from = Join-Path $ExistingSdkRoot "bin\$relative"
    $sig = Get-AuthenticodeSignature -LiteralPath $from
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Microsoft Corporation|NVIDIA Corporation') {
        throw "Existing SDK file did not pass signature checks: $from"
    }
    $dest = Join-Path $bin $relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Copy-Item -LiteralPath $from -Destination $dest -Force
}
Copy-Item -LiteralPath $exe -Destination (Join-Path $bin 'larp.exe') -Force
$shaderDest = Join-Path $bin 'shader-replace'
New-Item -ItemType Directory -Path $shaderDest -Force | Out-Null
foreach ($item in Get-ChildItem -LiteralPath $shaders) {
    Copy-Item -LiteralPath $item.FullName -Destination $shaderDest -Recurse -Force
}
foreach ($preset in 'Baseline', 'UltraLow', 'Experimental', 'MemoryLow') {
    $data = Join-Path $RuntimeRoot "data-$preset\7952987A"
    $firstSetup = !(Test-Path -LiteralPath $data)
    New-Item -ItemType Directory -Path $data -Force | Out-Null
    if ($firstSetup) {
        foreach ($name in 'saves', 'storage') {
            $from = Join-Path $ExistingSdkRoot "data\7952987A\$name"
            if (Test-Path -LiteralPath $from) { Copy-Item -LiteralPath $from -Destination $data -Recurse }
        }
    }
    $settings = Join-Path $data 'settings.ini'
    if ($preset -eq 'Baseline' -and !(Test-Path -LiteralPath $settings)) {
        Copy-Item -LiteralPath (Join-Path $ExistingSdkRoot 'data\7952987A\settings.ini') -Destination $settings
    }
}
# A launcher for this exact source checkout; no policy bypass and no downloads.
$launcher = Join-Path $PSScriptRoot 'Run-Laptop.ps1'
foreach ($preset in 'UltraLow', 'MemoryLow') {
    $cmdText = "@echo off`r`npowershell.exe -NoProfile -File `"$launcher`" -Preset $preset -RuntimeRoot `"$RuntimeRoot`"`r`npause`r`n"
    [IO.File]::WriteAllText((Join-Path $RuntimeRoot "Play-$preset.cmd"), $cmdText)
}
Write-Host "Separate build ready: $RuntimeRoot"
Get-FileHash -LiteralPath (Join-Path $bin 'larp.exe') -Algorithm SHA256

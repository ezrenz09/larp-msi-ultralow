[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RunDirectory,
    [ValidateSet('startup-unclassified', 'menu', 'loading', 'gameplay')]
    [string]$Scenario = 'startup-unclassified',
    [ValidateRange(0, 86400)][int]$SkipSeconds = 0
)
$ErrorActionPreference = 'Stop'
$meta = Get-Content (Join-Path $RunDirectory 'run.json') -Raw | ConvertFrom-Json
$lines = @(Get-Content (Join-Path $RunDirectory 'stderr.log'))
$frames = @()
$intervals = @()
$origin = [datetime]::Parse($meta.StartUtc).ToUniversalTime()
foreach ($raw in $lines) {
    $line = $raw -replace '\x1b\[[0-9;]*m', ''
    if ($line -match '^(\d{4}-\d\d-\d\dT\S+)') {
        if (([datetime]::Parse($Matches[1]).ToUniversalTime() - $origin).TotalSeconds -lt ($SkipSeconds + 5)) { continue }
    } elseif ($SkipSeconds -gt 0) { continue }
    if ($line -match '(?<fps>[0-9.]+) fps, (?<ms>[0-9.]+) ms/frame \((?<cpu>[0-9.]+) ms preparing:.*; (?<gpu>[0-9.]+) ms on the GPU;.*\), (?<draws>[0-9.]+) draws/frame; dropped per frame: (?<drops>[0-9.]+) without a host pipeline \((?<making>\d+) being made\)') {
        $frames += [pscustomobject]@{FPS=[double]$Matches.fps;MS=[double]$Matches.ms;CPUms=[double]$Matches.cpu;GPUms=[double]$Matches.gpu;Draws=[double]$Matches.draws;Dropped=[double]$Matches.drops;Compiling=[int]$Matches.making}
    }
    if ($line -match 'times between presents over (?<n>\d+) frames: shortest [0-9.]+ ms, median (?<median>[0-9.]+), 95th percentile (?<p95>[0-9.]+), 99th (?<p99>[0-9.]+), longest (?<max>[0-9.]+)') {
        $intervals += [pscustomobject]@{Frames=[int]$Matches.n;Median=[double]$Matches.median;P95=[double]$Matches.p95;P99=[double]$Matches.p99;Max=[double]$Matches.max}
    }
}
$processPath = Join-Path $RunDirectory 'process.csv'
$process = @(if (Test-Path -LiteralPath $processPath) { Import-Csv -LiteralPath $processPath })
$result = [ordered]@{
    Preset=$meta.Preset; Build=$meta.Build; Scenario=$Scenario; ExitCode=$meta.ExitCode
    ElapsedSeconds=$meta.ElapsedSeconds; SkippedSeconds=$SkipSeconds
    StoppedAtDurationLimit=$meta.StoppedAtDurationLimit
    ReportWindows=$frames.Count; IntervalWindows=$intervals.Count
    Note='FPS values are report-window averages (normally five seconds). Percentile values below are the worst window, not aggregate percentiles or 1% lows. GPU CSV is whole-system NVIDIA usage. GPU ms in the frame line is CPU time waiting for the queue, not timestamp-measured GPU execution.'
    Uncontended=$meta.Uncontended
    Gameplay30FPSVerified=$false
}
if ($frames.Count) {
    $result.MeanReportedFPS = [math]::Round(($frames | Measure-Object FPS -Average).Average, 2)
    $result.MinimumReportedFPS = ($frames | Measure-Object FPS -Minimum).Minimum
    $result.MeanCPUPrepareMs = [math]::Round(($frames | Measure-Object CPUms -Average).Average, 2)
    $result.MeanGPUQueueWaitMs = [math]::Round(($frames | Measure-Object GPUms -Average).Average, 2)
    $result.MaximumCompilingPipelines = ($frames | Measure-Object Compiling -Maximum).Maximum
    $result.MaximumDroppedDrawsPerFrame = ($frames | Measure-Object Dropped -Maximum).Maximum
}
if ($intervals.Count) {
    $result.WorstWindowP95Ms = ($intervals | Measure-Object P95 -Maximum).Maximum
    $result.WorstWindowP99Ms = ($intervals | Measure-Object P99 -Maximum).Maximum
    $result.LongestFrameMs = ($intervals | Measure-Object Max -Maximum).Maximum
}
if ($process.Count) {
    $result.PeakWorkingSetMiB = ($process | ForEach-Object {[double]$_.WorkingSetMiB} | Measure-Object -Maximum).Maximum
    $result.PeakPrivateMiB = ($process | ForEach-Object {[double]$_.PrivateMiB} | Measure-Object -Maximum).Maximum
}
$json = $result | ConvertTo-Json -Depth 5
$json | Set-Content (Join-Path $RunDirectory 'summary.json') -Encoding UTF8
$json

# Read-only idle sample of a running memtree tray. Does not write groups.bin.
# Treemap, process list, inspector, and settings should all be closed.
# Usage, from any directory:
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows\scripts\measure-idle.ps1 -Seconds 600

param(
    [int]$Seconds = 600
)

$ErrorActionPreference = "Stop"

function Get-PrivateWorkingSet([int]$ProcessId) {
    $ids = (Get-Counter '\Process(memtree*)\ID Process' -ErrorAction SilentlyContinue).CounterSamples
    $sets = (Get-Counter '\Process(memtree*)\Working Set - Private' -ErrorAction SilentlyContinue).CounterSamples
    if (-not $ids -or -not $sets) {
        return $null
    }
    for ($index = 0; $index -lt $ids.Count; $index++) {
        if ([int64]$ids[$index].CookedValue -eq $ProcessId -and $index -lt $sets.Count) {
            return [int64]$sets[$index].CookedValue
        }
    }
    return $null
}

$processes = @(Get-Process -Name memtree -ErrorAction SilentlyContinue)
if ($processes.Count -eq 0) {
    Write-Output "GROUP_IDLE_MEASURE"
    Write-Output "app=absent"
    exit 0
}

$tray = $processes | Sort-Object StartTime | Select-Object -First 1
$privateBytes = Get-PrivateWorkingSet $tray.Id
$workingSet = [int64]$tray.WorkingSet64
$cpuBefore = $tray.TotalProcessorTime.TotalSeconds
$start = Get-Date
Start-Sleep -Seconds $Seconds
$tray.Refresh()
$cpuAfter = $tray.TotalProcessorTime.TotalSeconds
$elapsed = ((Get-Date) - $start).TotalSeconds
$privateAfter = Get-PrivateWorkingSet $tray.Id
if ($privateAfter -ne $null) {
    $privateBytes = $privateAfter
}
$percent = 0.0
if ($elapsed -gt 0) {
    $percent = ($cpuAfter - $cpuBefore) / $elapsed * 100.0
}

Write-Output "GROUP_IDLE_MEASURE"
Write-Output "app=present"
Write-Output ("pid={0}" -f $tray.Id)
Write-Output ("window_s={0:N3}" -f $elapsed)
Write-Output ("private_working_set_bytes={0}" -f $(if ($privateBytes -eq $null) { "unavailable" } else { $privateBytes }))
Write-Output ("working_set_bytes={0}" -f $workingSet)
Write-Output ("cpu_percent={0:N4}" -f $percent)

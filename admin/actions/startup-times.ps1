# version: 1
# tier: 1
# title: Start-up and shut-down timings for 30 days
# Read-only. Windows' own boot measurements (Diagnostics-Performance log, admin only):
# 100 = a start-up, 101-110 = what slowed it, 200 = a shut-down, 201-203 = what slowed it.
param([string]$OutDir)

function Get-Data($e) {
    $h = @{}
    foreach ($d in ([xml]$e.ToXml()).Event.EventData.Data) { $h[$d.Name] = $d.'#text' }
    $h
}

$log = 'Microsoft-Windows-Diagnostics-Performance/Operational'
$events = @(Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = (Get-Date).AddDays(-30) } -ErrorAction SilentlyContinue |
            Where-Object { $_.Id -in 100..110 + 200..203 } | Sort-Object TimeCreated)
"Events in 30 days: $($events.Count)"
foreach ($e in $events) {
    $h = Get-Data $e
    $when = '{0:yyyy-MM-dd HH:mm}' -f $e.TimeCreated
    switch ($e.Id) {
        100 { "$when START-UP {0:N1} s (main {1:N1} s, after sign-in {2:N1} s){3}" -f ([int]$h.BootTime / 1000), ([int]$h.MainPathBootTime / 1000), ([int]$h.BootPostBootTime / 1000), $(if ($h.BootIsRebootAfterInstall -eq 'true') { ', after an update' }) }
        200 { "$when SHUT-DOWN {0:N1} s" -f ([int]$h.ShutdownTime / 1000) }
        default {
            $what = if ($h.FriendlyName) { $h.FriendlyName } elseif ($h.Name) { $h.Name } else { ($e.Message -split "`n")[0] }
            "$when   slowed by ($($e.Id)): $what, total $($h.TotalTime) ms, $($h.DegradationTime) ms slower than usual"
        }
    }
}

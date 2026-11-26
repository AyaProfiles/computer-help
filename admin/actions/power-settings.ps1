# version: 1
# tier: 1
# title: Sleep, hibernate and fast start-up settings, wake sources, power events
# Read-only: powercfg queries and the System log. The sleep study (an HTML report of
# standby sessions and what kept the PC awake) goes to the out folder.
param([string]$OutDir)

'== Sleep states this PC supports =='
powercfg /a
''
'== Power plan =='
powercfg /getactivescheme
# Timeouts in the active plan; 0 = never.
$lid = @{ 0 = 'do nothing'; 1 = 'sleep'; 2 = 'hibernate'; 3 = 'shut down' }
foreach ($s in @(@('SUB_SLEEP', 'STANDBYIDLE', 'Sleep after', 'min'), @('SUB_SLEEP', 'HIBERNATEIDLE', 'Hibernate after', 'min'),
                 @('SUB_VIDEO', 'VIDEOIDLE', 'Screen off after', 'min'), @('SUB_BUTTONS', 'LIDACTION', 'Closing the lid', 'lid'),
                 @('SUB_BUTTONS', 'PBUTTONACTION', 'Power button', 'lid'))) {
    $o = powercfg /q SCHEME_CURRENT $s[0] $s[1] | Out-String
    $ac = [regex]::Match($o, 'Current AC Power Setting Index:\s*0x([0-9a-fA-F]+)').Groups[1].Value
    $dc = [regex]::Match($o, 'Current DC Power Setting Index:\s*0x([0-9a-fA-F]+)').Groups[1].Value
    $show = { param($hex) if (-not $hex) { '?' } elseif ($s[3] -eq 'lid') { $lid[[Convert]::ToInt32($hex, 16)] } else { $v = [Convert]::ToInt32($hex, 16); if ($v -eq 0) { 'never' } else { "$([math]::Round($v / 60)) min" } } }
    "$($s[2]): plugged in $(& $show $ac), on battery $(& $show $dc)"
}
''
'== Fast start-up and hibernate =='
$p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue
"Fast start-up (HiberbootEnabled): $(if ($p.HiberbootEnabled -eq 1) { 'ON' } elseif ($null -eq $p.HiberbootEnabled) { 'not set' } else { 'off' })"
"Hibernate (HibernateEnabled): $($p.HibernateEnabled)"
''
'== Last wake =='
powercfg /lastwake
''
'== Wake timers =='
powercfg /waketimers
''
'== Devices allowed to wake the PC =='
powercfg /devicequery wake_armed
''
'== What is keeping the PC awake now =='
powercfg /requests
''
'== Power events in 14 days (Kernel-Power) =='
$ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; StartTime = (Get-Date).AddDays(-14) } -ErrorAction SilentlyContinue)
"Standby entered (506): $(@($ev | Where-Object Id -eq 506).Count), left (507): $(@($ev | Where-Object Id -eq 507).Count)"
foreach ($e in $ev | Where-Object { $_.Id -in 41, 42, 107, 109, 125, 137 } | Sort-Object TimeCreated) {
    $extra = if ($e.Id -eq 41) {
        $h = @{}; foreach ($d in ([xml]$e.ToXml()).Event.EventData.Data) { $h[$d.Name] = $d.'#text' }
        " (BugcheckCode $($h.BugcheckCode), SleepInProgress $($h.SleepInProgress), PowerButtonTimestamp $($h.PowerButtonTimestamp))"
    }
    '{0:yyyy-MM-dd HH:mm} {1}: {2}{3}' -f $e.TimeCreated, $e.Id, (($e.Message -split "`n")[0].Trim()), $extra
}
''
'== Sleep study (7 days) =='
$html = Join-Path $OutDir 'sleepstudy.html'
powercfg /sleepstudy /duration 7 /output $html | Out-String
if (Test-Path $html) { "sleepstudy.html: $([math]::Round((Get-Item $html).Length / 1KB)) KB" } else { 'no sleep study (this PC may not use modern standby)' }

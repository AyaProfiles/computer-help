# Installs Computer Help Admin (run elevated, once, while Brad is there) and tests it on the spot:
#   1 install   2 off switch   3 uninstall, then install again   4 first real run
# Any failure removes it again, so nothing is left half-done. Results go to result.txt in the setup folder
# (the request that started this sends them to Brad) and on screen.
# The setup folder holds AdminHelper.ps1, Uninstall-Admin.ps1, Stop.ps1 and setup.json
# (pc, who, uploadUrl, key, publicKey, repoRaw). -Test installs as the current user into -Root (no admin, Brad's PC).
param([string]$Setup = $PSScriptRoot, [switch]$Test, [string]$Root = 'C:\ProgramData\ComputerHelpAdmin', [string]$TaskName = 'Computer Help Admin')

$Result = Join-Path $Setup 'result.txt'
$lines = New-Object Collections.Generic.List[string]
function Say($text, $color = 'Gray') { Write-Host $text -ForegroundColor $color; $lines.Add($text) }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $Test -and -not $isAdmin) { Say 'FAIL: not running as administrator. Nothing was installed.' Red; Set-Content $Result $lines; exit 1 }

$setupCfg = Get-Content (Join-Path $Setup 'setup.json') -Raw | ConvertFrom-Json
$cfg = [ordered]@{
    pc = $setupCfg.pc; who = $setupCfg.who; uploadUrl = $setupCfg.uploadUrl; key = $setupCfg.key
    publicKey = $setupCfg.publicKey; repoRaw = $setupCfg.repoRaw; taskName = $TaskName
    uninstallKey = if ($Test) { 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ComputerHelpAdminTest' } else { 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\ComputerHelpAdmin' }
    shortcut = if ($Test) { "$Root-desktop\Stop Computer Help Admin.lnk" } else { Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Stop Computer Help Admin.lnk' }
    test = [bool]$Test; noUpload = [bool]$setupCfg.noUpload
}

function Invoke-Icacls {
    icacls @args | Out-Null
    if ($LASTEXITCODE) { throw "icacls $($args -join ' ') failed ($LASTEXITCODE)" }
}

function Install-All {
    if (Test-Path $Root) { Remove-Item $Root -Recurse -Force }
    foreach ($d in '', 'off', 'run', 'pending') { New-Item -ItemType Directory (Join-Path $Root $d) -Force | Out-Null }
    foreach ($f in 'AdminHelper.ps1', 'Uninstall-Admin.ps1', 'Stop.ps1') { Copy-Item (Join-Path $Setup $f) $Root -ErrorAction Stop }
    $cfg | ConvertTo-Json | Set-Content (Join-Path $Root 'config.json')
    if (-not $Test) {
        # SYSTEM and Administrators may change everything, Users may only read (Stop.ps1 must run for them).
        # run\ and pending\ hold dump copies: no Users at all. off\ is where the Users' off switch writes.
        Invoke-Icacls $Root /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX'
        foreach ($d in 'run', 'pending') { Invoke-Icacls (Join-Path $Root $d) /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' }
        Invoke-Icacls (Join-Path $Root 'off') /grant '*S-1-5-32-545:(OI)(CI)M'
    }

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Root\AdminHelper.ps1`""
    $every = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(15) -RepetitionInterval (New-TimeSpan -Minutes 15)
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -Hidden `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew
    if ($Test) {
        $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
        $triggers = @($every)
    } else {
        $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
        $boot = New-ScheduledTaskTrigger -AtStartup
        $boot.Delay = 'PT3M'
        $triggers = @($every, $boot)
    }
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $triggers -Settings $settings -Principal $principal -Force -ErrorAction Stop | Out-Null

    $u = $cfg.uninstallKey
    New-Item $u -Force | Out-Null
    $icon = "$env:SystemRoot\System32\shell32.dll,27"
    foreach ($p in @(@('DisplayName', "Computer Help Admin (Brad)"), @('DisplayVersion', '1'), @('Publisher', 'Brad'), @('InstallLocation', $Root),
                     @('DisplayIcon', $icon), @('UninstallString', "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Root\Uninstall-Admin.ps1`""))) {
        New-ItemProperty $u -Name $p[0] -Value $p[1] -PropertyType String -Force | Out-Null
    }
    foreach ($p in 'NoModify', 'NoRepair') { New-ItemProperty $u -Name $p -Value 1 -PropertyType DWord -Force | Out-Null }

    # The off switch for the parents: no console (conhost --headless), no admin prompt.
    New-Item -ItemType Directory (Split-Path $cfg.shortcut) -Force | Out-Null
    $s = (New-Object -ComObject WScript.Shell).CreateShortcut($cfg.shortcut)
    $s.TargetPath = "$env:SystemRoot\System32\conhost.exe"
    $s.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Root\Stop.ps1`""
    $s.IconLocation = $icon
    $s.Description = "Switches off Computer Help Admin (Brad's checks)"
    $s.Save()
}

function Get-Missing {
    $miss = @()
    if (-not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)) { $miss += 'task' }
    foreach ($f in 'AdminHelper.ps1', 'Uninstall-Admin.ps1', 'Stop.ps1', 'config.json') { if (-not (Test-Path (Join-Path $Root $f))) { $miss += $f } }
    if (-not (Test-Path $cfg.uninstallKey)) { $miss += 'Apps entry' }
    if (-not (Test-Path $cfg.shortcut)) { $miss += 'desktop icon' }
    $miss
}

# Starts the task and waits until the helper logs 'end' (or the time runs out). Returns the log lines of this run.
function Invoke-TaskRun($seconds) {
    $since = (Get-Date).AddSeconds(-1).ToString('s')
    Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        Start-Sleep 3
        $run = @(Get-Content (Join-Path $Root 'log.txt') -ErrorAction SilentlyContinue | Where-Object { $_.Substring(0, [math]::Min(19, $_.Length)) -ge $since })
    } until (($run | Where-Object { $_ -match '^\S+ end$' }) -or (Get-Date) -gt $deadline)
    $run
}

function Step($name, [scriptblock]$body) {
    Say "-- $name"
    try { $problem = & $body } catch { $problem = $_.Exception.Message }
    if ($problem) { Say "FAIL: $name - $problem" Red; return $false }
    Say "PASS: $name" Green
    $true
}

Write-Host "`nSetting up Computer Help Admin. This takes 2 to 5 minutes; please don't close this window.`n" -ForegroundColor Cyan
Say "Computer Help Admin setup on $(Get-Date -Format 'yyyy-MM-dd HH:mm')$(if ($Test) { ' (TEST install)' })"
$ok = (Step '1 install' { Install-All; $m = Get-Missing; if ($m) { "missing: $($m -join ', ')" } }) -and
      (Step '2 off switch' {
          Set-Content (Join-Path $Root 'off\stop.txt') 'install self-test'
          $run = Invoke-TaskRun 90
          $state = (Get-ScheduledTask -TaskName $TaskName).State
          Remove-Item (Join-Path $Root 'off\stop.txt') -Force
          Enable-ScheduledTask -TaskName $TaskName | Out-Null
          if (-not ($run -match 'switched off')) { 'the helper did not react to stop.txt' }
          elseif ("$state" -ne 'Disabled') { "the task was not disabled (state $state)" }
      }) -and
      (Step '3 uninstall, then install again' {
          $p = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Root\Uninstall-Admin.ps1`" -Quiet -NoReport" -WindowStyle Hidden -Wait -PassThru
          $left = @()
          if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) { $left += 'task' }
          if (Test-Path $Root) { $left += 'folder' }
          if (Test-Path $cfg.uninstallKey) { $left += 'Apps entry' }
          if (Test-Path $cfg.shortcut) { $left += 'desktop icon' }
          if ($left -or $p.ExitCode) { "uninstall left: $($left -join ', ') (exit $($p.ExitCode))" }
          else { Install-All; $m = Get-Missing; if ($m) { "reinstall missing: $($m -join ', ')" } }
      }) -and
      (Step '4 first real run (read-only checks)' {
          $run = Invoke-TaskRun 240
          $run | Where-Object { $_ -match ' (ran|REFUSED|upload|manifest|action) ' } | ForEach-Object { Say "   $($_.Substring(20))" }
          if ($run -match 'REFUSED') { 'the helper refused something (see above)' }
          elseif (-not ($run -match ' ran ')) { 'no check ran (see above)' }
          elseif (-not ($run -match '^\S+ end$')) { Say '   (still sending; it finishes by itself)'; $null }
      })

if ($ok) {
    Say 'All checks passed. Computer Help Admin is installed.' Green
} else {
    Say 'Something failed, so Computer Help Admin is being removed again.' Yellow
    if (Test-Path (Join-Path $Root 'Uninstall-Admin.ps1')) {
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Root\Uninstall-Admin.ps1`" -Quiet -NoReport" -WindowStyle Hidden -Wait
    }
    try { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue } catch { }
    Say "Removed: $(if (Test-Path $Root) { 'NO, the folder is still there' } else { 'yes, nothing is left' })"
}
Set-Content $Result $lines
if (-not $Test) {
    Write-Host "`nThis window closes by itself in 30 seconds." -ForegroundColor Cyan
    Start-Sleep 30
}
if (-not $ok) { exit 1 }

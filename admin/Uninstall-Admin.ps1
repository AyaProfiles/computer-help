# Removes Computer Help Admin: the task, its folder, the Apps & features entry and the desktop icon.
# Started from Settings > Apps it asks for admin rights itself. Install-Admin.ps1 also runs it as a self-test.
param([string]$Root = $PSScriptRoot, [switch]$Quiet, [switch]$NoReport)

$cfg = Get-Content (Join-Path $Root 'config.json') -Raw | ConvertFrom-Json
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $cfg.test -and -not $isAdmin) {
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`"$(if ($Quiet) { ' -Quiet' })$(if ($NoReport) { ' -NoReport' })"
    try { Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList $arg } catch { }
    return
}

$errors = @()
if (-not $NoReport) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $data = @{ key = $cfg.key; who = "$($cfg.who) admin"; id = $cfg.pc; version = 'admin uninstall'; quiet = $true
                   note = 'Admin helper uninstalled'; report = "Computer Help Admin was uninstalled on $(Get-Date -Format 'yyyy-MM-dd HH:mm')." }
        if (-not $cfg.noUpload) { Invoke-RestMethod -Uri $cfg.uploadUrl -Method Post -TimeoutSec 30 -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes(($data | ConvertTo-Json))) | Out-Null }
    } catch { }
}
try { if (Get-ScheduledTask -TaskName $cfg.taskName -ErrorAction SilentlyContinue) { Unregister-ScheduledTask -TaskName $cfg.taskName -Confirm:$false -ErrorAction Stop } } catch { $errors += "task: $($_.Exception.Message)" }
try { if (Test-Path $cfg.uninstallKey) { Remove-Item $cfg.uninstallKey -Recurse -Force -ErrorAction Stop } } catch { $errors += "Apps entry: $($_.Exception.Message)" }
try { if (Test-Path $cfg.shortcut) { Remove-Item $cfg.shortcut -Force -ErrorAction Stop } } catch { $errors += "icon: $($_.Exception.Message)" }
try { Remove-Item $Root -Recurse -Force -ErrorAction Stop } catch { $errors += "folder: $($_.Exception.Message)" }

if (-not $Quiet) {
    Add-Type -AssemblyName System.Windows.Forms
    $msg = if ($errors) { "Computer Help Admin could not be removed completely:`r`n$($errors -join "`r`n")`r`nPlease call Brad." } else { 'Computer Help Admin is removed.' }
    [void][System.Windows.Forms.MessageBox]::Show($msg, 'Computer Help')
}
if ($errors) { $errors; exit 1 }

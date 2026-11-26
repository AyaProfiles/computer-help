# The parents' off switch: the desktop icon "Stop Computer Help Admin" runs this (no console, no admin prompt).
# It leaves off\stop.txt. Every helper run checks for it first and switches its own task off.
# Turning it back on needs Brad (admin): delete off\stop.txt and enable the task.
param([switch]$Quiet)

$stop = Join-Path $PSScriptRoot 'off\stop.txt'
try {
    Set-Content $stop "from the desktop icon on $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -ErrorAction Stop
    $msg = "Computer Help Admin is now switched off.`r`n`r`nBrad can no longer run checks on this computer.`r`nTo turn it back on, call Brad."
} catch {
    $msg = "Sorry, it could not be switched off.`r`nPlease call Brad."
}
if (-not $Quiet) {
    Add-Type -AssemblyName System.Windows.Forms
    [void][System.Windows.Forms.MessageBox]::Show($msg, 'Computer Help')
}

# Builds requests/<pc>.ps1: a "fix" request that installs Computer Help Admin while Brad is at the PC.
# The setup files from admin/ go inside it as base64, so the request's signature (tools\Sign.ps1) covers them.
# Sign it afterwards:  powershell -ExecutionPolicy Bypass -File tools\Sign.ps1 requests\<pc>.ps1
#   powershell -ExecutionPolicy Bypass -File tools\Build-AdminRequest.ps1 -Pc janas-parents -Id 2026-11-26-admin-install-1
param([Parameter(Mandatory = $true)][string]$Pc, [Parameter(Mandatory = $true)][string]$Id)

$repo = Split-Path $PSScriptRoot
$names = 'Install-Admin.ps1', 'AdminHelper.ps1', 'Uninstall-Admin.ps1', 'Stop.ps1'
$sha = [Security.Cryptography.SHA256]::Create()
$hashes = @(); $files = @()
foreach ($n in $names) {
    $bytes = [Text.Encoding]::UTF8.GetBytes(([IO.File]::ReadAllText((Join-Path $repo "admin\$n")) -replace "`r", ''))
    $hashes += "#   $n $(-join ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }))"
    $files += "    '$n' = '$([Convert]::ToBase64String($bytes))'"
}
$publicKey = ([IO.File]::ReadAllText((Join-Path $repo 'admin\admin-public.xml'))).Trim()

$text = @"
# request-id: $Id
# kind: fix
# title: Set up Brad's admin helper
# Brad is at this PC and approves the admin prompt himself.
# Writes the setup files below to a temp folder, starts Install-Admin.ps1 elevated (the one admin prompt),
# then checks as this user that the off switch works and the helper can't be changed.
# Built by tools\Build-AdminRequest.ps1 from admin\ (SHA-256 of each file, LF line ends):
$($hashes -join "`n")
`$files = [ordered]@{
$($files -join "`n")
}
`$pc = '$Pc'
`$publicKey = '$publicKey'
"@ + @'

$setup = Join-Path $env:TEMP ('ComputerHelpAdmin-setup-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory $setup -Force | Out-Null
foreach ($f in $files.Keys) { [IO.File]::WriteAllBytes((Join-Path $setup $f), [Convert]::FromBase64String($files[$f])) }
$user = Get-Content (Join-Path $env:LOCALAPPDATA 'ComputerHelp\config.json') -Raw | ConvertFrom-Json
[ordered]@{ pc = $pc; who = $user.who; uploadUrl = $user.uploadUrl; key = $user.key; publicKey = $publicKey
            repoRaw = 'https://raw.githubusercontent.com/AyaProfiles/computer-help/main' } | ConvertTo-Json | Set-Content (Join-Path $setup 'setup.json')
try {
    $p = Start-Process powershell.exe -Verb RunAs -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$setup\Install-Admin.ps1`""
    $p.WaitForExit()
    "Installer exit code: $($p.ExitCode)"
} catch { "The admin prompt was declined or failed: $($_.Exception.Message)" }
if (Test-Path "$setup\result.txt") { Get-Content "$setup\result.txt" } else { 'No result file from the installer.' }

$root = 'C:\ProgramData\ComputerHelpAdmin'
if (Test-Path $root) {
    try { $t = Join-Path $root 'off\write-test.tmp'; Set-Content $t 'x' -ErrorAction Stop; Remove-Item $t -ErrorAction Stop; 'PASS: this user can use the off switch (off folder writable)' }
    catch { "FAIL: this user cannot write the off folder: $($_.Exception.Message)" }
    try { $t = Join-Path $root 'write-test.tmp'; Set-Content $t 'x' -ErrorAction Stop; Remove-Item $t -ErrorAction SilentlyContinue; 'FAIL: this user can write into the helper folder' }
    catch { 'PASS: this user cannot change the helper folder' }
    $icon = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Stop Computer Help Admin.lnk'
    "Desktop icon: $(if (Test-Path $icon) { 'there' } else { 'MISSING' })"
}
Remove-Item $setup -Recurse -Force -ErrorAction SilentlyContinue
'@
[IO.File]::WriteAllText((Join-Path $repo "requests\$Pc.ps1"), ($text -replace "`r", ''))
"built requests\$Pc.ps1 ($([math]::Round($text.Length / 1KB)) KB)"

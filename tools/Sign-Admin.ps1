# Signs admin manifests (admin/<pc>/manifest.txt) with the admin key, the same way Sign.ps1 signs:
# adds or replaces the last "# signature:" line. The admin key is separate from the ComputerHelp.ps1 key
# and is stored encrypted for Brad's Windows account (DPAPI), never in git.
#   powershell -ExecutionPolicy Bypass -File tools\Sign-Admin.ps1 admin\janas-parents\manifest.txt
param([Parameter(Mandatory = $true)][string[]]$Path)

Add-Type -AssemblyName System.Security
$enc = [IO.File]::ReadAllBytes('C:\claude-pc\computer-help-keys\admin-signing.dpapi')
$rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
$rsa.FromXmlString([Text.Encoding]::UTF8.GetString([Security.Cryptography.ProtectedData]::Unprotect($enc, $null, 'CurrentUser')))

foreach ($p in $Path) {
    $full = (Resolve-Path $p).Path
    $text = [IO.File]::ReadAllText($full) -replace "`r", ''
    $text = $text -replace '\n# signature: [A-Za-z0-9+/=]+\s*$', "`n"
    if (-not $text.EndsWith("`n")) { $text += "`n" }
    $sig = [Convert]::ToBase64String($rsa.SignData([Text.Encoding]::UTF8.GetBytes($text), 'SHA256'))
    [IO.File]::WriteAllText($full, "$text# signature: $sig`n")
    "signed $p"
}

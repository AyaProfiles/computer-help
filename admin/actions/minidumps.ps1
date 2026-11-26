# version: 1
# tier: 1
# title: Newest crash dumps (minidumps) and their stop codes
# Read-only. Lists every minidump with the stop code from its header and copies the newest 3
# (6 MB at most each) to the out folder, which the helper sends to Brad's Drive.
param([string]$OutDir)

$dir = 'C:\Windows\Minidump'
$dumps = @(Get-ChildItem $dir -Filter *.dmp -ErrorAction Stop | Sort-Object LastWriteTime -Descending)
"Minidumps in ${dir}: $($dumps.Count)"
foreach ($d in $dumps) {
    $b = New-Object byte[] 0x60
    $fs = [IO.File]::Open($d.FullName, 'Open', 'Read', 'ReadWrite')
    try { [void]$fs.Read($b, 0, $b.Length) } finally { $fs.Close() }
    # Kernel minidumps start with "PAGEDU64"; the stop code is at 0x38, its 4 parameters from 0x40.
    $sig = [Text.Encoding]::ASCII.GetString($b, 0, 8)
    $stop = if ($sig -eq 'PAGEDU64') {
        'stop 0x{0:X8} (0x{1:X}, 0x{2:X}, 0x{3:X}, 0x{4:X})' -f [BitConverter]::ToUInt32($b, 0x38),
            [BitConverter]::ToUInt64($b, 0x40), [BitConverter]::ToUInt64($b, 0x48), [BitConverter]::ToUInt64($b, 0x50), [BitConverter]::ToUInt64($b, 0x58)
    } else { "unknown format ($($sig -replace '[^ -~]', '.'))" }
    '{0:yyyy-MM-dd HH:mm} {1} {2:N0} KB {3}' -f $d.LastWriteTime, $d.Name, ($d.Length / 1KB), $stop
}
foreach ($d in $dumps | Select-Object -First 3) {
    if ($d.Length -le 6MB) { Copy-Item $d.FullName $OutDir; "copied $($d.Name)" } else { "too big to send: $($d.Name)" }
}

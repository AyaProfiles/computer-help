# request-id: 2026-12-13-wifi-power-plan-1
# kind: check
# title: Set the Wi-Fi adapter to Maximum Performance in the power plan
# Changes one power plan setting for the signed-in user: no admin, no window, no restart.
# Undo: powercfg /setacvalueindex (and dc) with the "Before" values, then powercfg /setactive SCHEME_CURRENT.
$sub = '19cbb8fa-5279-450e-9fac-8a3d5fedd0c1'
$set = '12bbebe6-58d6-4636-95bb-3217ef867c1a'
function Read-Setting {
    $q = powercfg /qh SCHEME_CURRENT $sub $set 2>&1 | Out-String
    $hex = [regex]::Matches($q, '0x[0-9a-fA-F]{8}')
    if ($hex.Count -lt 2) { return "not readable: $($q.Trim())" }
    # The last two numbers are the current plugged-in and battery values.
    "plugged in $([int]$hex[$hex.Count - 2].Value), on battery $([int]$hex[$hex.Count - 1].Value) (0 = Maximum Performance)"
}

"Before: $(Read-Setting)"
foreach ($cmd in '/setacvalueindex', '/setdcvalueindex') {
    $o = powercfg $cmd SCHEME_CURRENT $sub $set 0 2>&1 | Out-String
    "powercfg $cmd exit $LASTEXITCODE $($o.Trim())"
}
$o = powercfg /setactive SCHEME_CURRENT 2>&1 | Out-String
"powercfg /setactive exit $LASTEXITCODE $($o.Trim())"
"After: $(Read-Setting)"
# signature: pi5XilNOASwpfcM4mC7lYDKtadUrIYYuDW9A0nhzYK7d0Qtd0oIpGSxJHLCoxJt+nles1+Awtn4pb0TDB0uIC3gAkgyj0F3f2YRV/J34mvCYHDn3ZWM59wJER37fRTZlcLss6HezAQrQ4SrzV4k/VHaAk0eF/R9KGUbanr/ZqOK3Xdf0Z1J87bYfporpHJmzI9DgYLJOiSLoCUrEDOoF/1O4T/mp19TLV2q5uoPprQlByLryptcDWVl/KNgeYKz7ksgT68plo2BReeIoyzrJG2enY0Kjh6FKMDASQk4SerPhCE5Dvi4cDpROpu/BiKJcFKVzanXAKm+cdo7L1L1H9/fBtrJeN72+HpckHWeyyCSXw5S03sCs956JEA0FR3cc4DachHIT3Oh55xvA+bAMxC9oVY02tAhC11uH7pXGPv3M5f3EZGodseqqdarGMlRCZJ1uFiLiJaRf5cKmtWPlKxNNmVRRNVUxBoj0U3eHvwf8OF5DUJ82s2/c8/heA/kM

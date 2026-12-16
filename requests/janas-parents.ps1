# request-id: 2026-12-14-admin-helper-off-1
# kind: check
# title: Switch off the dead admin helper (its own off switch)
# Writes the helper's own off switch. Users may write to off\, so no admin and no window.
# Undo: delete off\stop.txt and enable the task "Computer Help Admin" as admin.
$off = 'C:\ProgramData\ComputerHelpAdmin\off'
$stop = Join-Path $off 'stop.txt'
"off folder exists: $(Test-Path $off)"
try {
    Set-Content -Path $stop -Value "switched off by Brad's check on $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -ErrorAction Stop
    "stop.txt written: $(Test-Path $stop)"
} catch {
    "FAILED to write stop.txt: $($_.Exception.Message)"
}
# signature: T3taQ1OLr7I3MK3wIzhWMbq/zCWcKADeUc1YaYSo9xTdG3Fns2RJo1e9BlcU2JSbMs6n/f3Z6Nsj6x+VRHYihtDM1nq7AuDdGENg0yxdjsW+m68DZUpeY0+QWbOSTN3NqXujsoKZ6HYbQwA1V7/Fanut27gECBFMhbAq9UPtjt4+LJgXD0JoYf2WS/e13l9mlFaTTpcCIAvRpg3/9xlA1r+vmhY0semsq2vy12n5+Ezpnv0DQD+z210ETce5YQ84GAu4O0tPOffGFFuLP1dRXkP55o7jst7YSWZva32hMMgXbSN3eh3i/bDTjjKFL24x7mIPfQ630/MSO++Uozi1O4Ze94UylHGLBUjDlxhg/PrYpPd0rgUdJAADLAAuvGEP3MGaHQDW3zhe+qJl7RmDMym5oSGuhI44YOBx+sdS8TzvHUqkB7pDBNBBZtU9zD8sm/A4CaaEiuS0BYr2mnZtDULrkadwnFBIsFcOkvBtjMpT4yv2V2Upo2VF1yNgyrvl

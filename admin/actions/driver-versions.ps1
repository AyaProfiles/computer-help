# version: 1
# tier: 1
# title: BIOS and driver versions (Wi-Fi, graphics, chipset, audio, storage)
# Read-only. The usual suspects for a 0x9F "driver didn't answer a power change" crash.
param([string]$OutDir)

$b  = Get-CimInstance Win32_BIOS
$cs = Get-CimInstance Win32_ComputerSystemProduct
"Model: $($cs.Vendor) $($cs.Name) ($($cs.Version))"
"BIOS: $($b.SMBIOSBIOSVersion), dated $('{0:yyyy-MM-dd}' -f $b.ReleaseDate)"
''
'== Drivers (name: version, date, maker, inf) =='
Get-CimInstance Win32_PnPSignedDriver |
    Where-Object { $_.DeviceName -and ($_.DeviceName -match 'MediaTek|Wi-?Fi|Wireless|Bluetooth|Radeon|AMD|Ryzen|PSP|GPIO|SMBus|I2C|Chipset|Lenovo|Audio|Realtek|NVM|Micron|Storage|Power|Battery|ACPI' -or
                                      $_.Manufacturer -match 'AMD|Advanced Micro|MediaTek|Lenovo|Realtek|Micron') } |
    Sort-Object DeviceName -Unique |
    ForEach-Object { "$($_.DeviceName): $($_.DriverVersion), $('{0:yyyy-MM-dd}' -f $_.DriverDate), $($_.Manufacturer), $($_.InfName)" }
''
'== Devices with a problem =='
$bad = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 })
if ($bad) { $bad | ForEach-Object { "$($_.Name): error code $($_.ConfigManagerErrorCode)" } } else { 'None' }

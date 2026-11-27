# computer-help-main
# Computer Help: a small window with one big button for Brad's in-laws.
# It checks the PC (read-only, nothing is changed) and sends the report straight to Brad.
# Every 5 minutes a hidden task runs this file with -Record: it logs a history line
# and runs any check Brad has published. Fixes wait for a click in the window.
# Updates and Brad's requests only run when signed with Brad's key (tools\Sign.ps1),
# so bump $Version and re-sign with every change. Personal settings live in config.json.
# Test without the window:  powershell -ExecutionPolicy Bypass -File ComputerHelp.ps1 -ReportOnly
param([switch]$ReportOnly, [switch]$Record, [switch]$Setup, [switch]$DailyReport)

$Version   = '2026.11.26.2'
$Dir       = $PSScriptRoot
$RepoRaw   = 'https://raw.githubusercontent.com/AyaProfiles/computer-help/main'
$TaskName  = 'Computer Help recorder'
$History   = Join-Path $Dir 'history.csv'
$DoneFile  = Join-Path $Dir 'requests-done.txt'
# Brad's trial (2026-11-14): the recorder sends a technical report and the 14-day history about once a day
# until this date, to find slowdowns. To extend it, change the date, bump $Version and sign.
$DailyUntil = [datetime]'2026-12-31'
$Snapshot  = Join-Path $Dir 'snapshot.json'
$Changes   = Join-Path $Dir 'changes.csv'
$Inventory = Join-Path $Dir 'folders.json'
# Send saves the message here first, so it still reaches Brad if the window is closed or the upload fails.
$Outbox    = Join-Path $Dir 'outbox'
$PublicKey = '<RSAKeyValue><Modulus>u5MDLLOaAuRnhR2cR9Gn9GB+cOnKjL3+IHiOYV8GflxGN3miag4S/yBPsaGfAdWsMpPVbagUBoy4OXkxDTmT9ddsO0o7RYJvJrcKHZ0RvLKh0DdACsmcHEPoMVrwpy21E3UeMNWUsKFG67s12x+if6aErMuAMMI45hIhxpK5Jgs3DEzGgtvrvCXv0xPpVo2WjrtwuizIa+9HJcu60POLIRvNMTINqkoO9mNfsVEqlYcbjiwt3Pv28AQxoT0m0wk4wWmZj6IOj8KQUgxTKkRDpPbNLbw/AfkliSrqyrMwWpzCiePP4Gp9pstihwKyzJQaXkTcOvdwO3FaKuiae9SrIPNYWWtgkR+dX8nNbGT521WKPjKIEp6mhZWrKejMaxNCeJ2f+EPphPw+XPYM4MQdcaag5SfGLC5CJyPloMGXSxKiMCD307Q5mR9bP5e8Cwpp1ZEpeK1yv/+NCEijqJHLA30NHIUv7xHP6vyhZ0kb+T5GBQ6eDE9vK4Uihf677Xnd</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>'

$cfgPath = Join-Path $Dir 'config.json'
$cfg = if (Test-Path $cfgPath) { Get-Content $cfgPath -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
# Each PC has a short id (config "id"; older configs fall back to their name), which
# picks its own request file, requests/<id>.ps1, so a fix can only reach the PC it is for.
$PcId = if ($cfg.id) { $cfg.id } else { ("$($cfg.who)".ToLower() -replace "'", '' -replace '[^a-z0-9]+', '-').Trim('-') }
$RecordMinutes = if ($cfg.recordMinutes) { [int]$cfg.recordMinutes } else { 5 }

# The launcher the desktop icon runs. This file writes it (Install-Parts), so it
# changes only through a signed update of this file.
$LauncherTemplate = @'
# Computer Help launcher. Written by ComputerHelp.ps1: change it there, not here.
# Fetches the newest ComputerHelp.ps1 from GitHub and keeps it only if Brad's
# signature checks out, then runs it. Offline or unsigned: runs the copy it has.
param([switch]$UpdateOnly)
$main = Join-Path $PSScriptRoot 'ComputerHelp.ps1'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $c = (Invoke-WebRequest '__URL__' -UseBasicParsing -TimeoutSec 15).Content
    if ($c -is [byte[]]) { $c = [Text.Encoding]::UTF8.GetString($c) }
    $new = $c -replace "`r", ''
    $m = [regex]::Match($new, '(?s)^(.*\n)# signature: ([A-Za-z0-9+/=]+)\s*$')
    $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
    $rsa.FromXmlString('__KEY__')
    if ($m.Success -and $rsa.VerifyData([Text.Encoding]::UTF8.GetBytes($m.Groups[1].Value), 'SHA256', [Convert]::FromBase64String($m.Groups[2].Value))) {
        $old = if (Test-Path $main) { (Get-Content $main -Raw) -replace "`r", '' } else { '' }
        if ($old -ne $new) {
            [IO.File]::WriteAllText("$main.new", $new)
            Move-Item -Path "$main.new" -Destination $main -Force
        }
    }
} catch { }
if (-not $UpdateOnly) { & $main }
'@

# ---- Signatures ----
# Returns the text without its signature line if Brad signed it, otherwise $null.
function Get-SignedBody($text) {
    $text = "$text" -replace "`r", ''
    $m = [regex]::Match($text, '(?s)^(.*\n)# signature: ([A-Za-z0-9+/=]+)\s*$')
    if (-not $m.Success) { return $null }
    $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
    $rsa.FromXmlString($PublicKey)
    try {
        if ($rsa.VerifyData([Text.Encoding]::UTF8.GetBytes($m.Groups[1].Value), 'SHA256', [Convert]::FromBase64String($m.Groups[2].Value))) { return $m.Groups[1].Value }
    } catch { }
    $null
}

# ---- Setup: launcher, recorder task, desktop icon ----
function Install-Parts {
    $launcher = Join-Path $Dir 'Launcher.ps1'
    $text = $LauncherTemplate.Replace('__URL__', "$RepoRaw/ComputerHelp.ps1").Replace('__KEY__', $PublicKey) -replace "`r", ''
    $old = if (Test-Path $launcher) { (Get-Content $launcher -Raw) -replace "`r", '' } else { '' }
    if ($old -ne $text) { [IO.File]::WriteAllText($launcher, $text) }

    if (-not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)) {
        # conhost --headless keeps the console window from flashing every few minutes.
        # Windows older than 10 1809 lacks it and gets a brief flash instead.
        $run = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Dir\ComputerHelp.ps1`" -Record"
        $action = if ([int](Get-CimInstance Win32_OperatingSystem).BuildNumber -ge 17763) {
            New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless $run"
        } else {
            New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ($run -replace '^powershell\.exe ', '')
        }
        $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes $RecordMinutes)
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
            -ExecutionTimeLimit (New-TimeSpan -Minutes 15) -MultipleInstances IgnoreNew
        $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
        $logon = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($trigger, $logon) -Settings $settings -Principal $principal | Out-Null
    } else {
        # Tasks made by older versions only repeat every few minutes: add a log-on start so a PC
        # that was off picks up Brad's requests right after sign-in.
        try {
            $task = Get-ScheduledTask -TaskName $TaskName
            if (-not ($task.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' })) {
                $logon = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
                Set-ScheduledTask -TaskName $TaskName -Trigger (@($task.Triggers) + $logon) | Out-Null
            }
        } catch { }
    }
}

function Hide-Names($text) {
    foreach ($name in $env:USERNAME, $env:COMPUTERNAME) {
        if ($name.Length -ge 3) { $text = $text -replace [regex]::Escape($name), '<name>' }
    }
    $text
}

# -Quiet: save to Drive only, no email (automatic reports). The button and fixes they click still email.
function Send-ToBrad($note, $report, $history, [switch]$Quiet) {
    $data = @{ key = $cfg.key; who = $cfg.who; id = $PcId; version = $Version; note = $note; report = $report }
    if ($history) { $data.history = $history }
    if ($Quiet) { $data.quiet = $true }
    $answer = Invoke-RestMethod -Uri $cfg.uploadUrl -Method Post -TimeoutSec 60 `
        -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes(($data | ConvertTo-Json)))
    if ("$answer".Trim() -ne 'ok') { throw "server answered: $answer" }
}

# ---- History (one line every 5 minutes, 14 days kept) ----
function Save-Sample {
    $os    = Get-CimInstance Win32_OperatingSystem
    $cores = [int]$env:NUMBER_OF_PROCESSORS
    $cpu   = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime
    $top   = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process | Where-Object { $_.Name -notin '_Total', 'Idle' } |
                 Sort-Object PercentProcessorTime -Descending | Select-Object -First 1
    $mem   = Get-Process | Group-Object ProcessName | ForEach-Object {
                 [pscustomobject]@{ Name = $_.Name; MB = ($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB }
             } | Sort-Object MB -Descending | Select-Object -First 1
    $disk  = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    $online = Test-Connection 1.1.1.1 -Count 1 -Quiet
    $wifi  = (netsh wlan show interfaces | Select-String '^\s*Signal\s*:\s*(\d+)%' | Select-Object -First 1).Matches.Groups[1].Value
    # A failure in the extras must never cost the whole sample.
    $edge  = try { Get-EdgeInfo } catch { $null }
    # Page timing only when online; -1 means no answer within 10 seconds.
    $loginMs   = if ($online) { try { Get-LoadMs 'https://login.live.com/' } catch { '' } } else { '' }
    $outlookMs = if ($online) { try { Get-LoadMs 'https://outlook.live.com/mail/' } catch { '' } } else { '' }
    $upMin = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalMinutes)
    # Whole numbers only, so no locale can put a comma inside a CSV field.
    $line = @((Get-Date -Format 'yyyy-MM-dd HH:mm'), $cpu,
              [math]::Round(100 * (1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize)),
              [math]::Round($disk.FreeSpace / 1GB),
              ($top.Name -replace '#\d+$', ''), [math]::Round($top.PercentProcessorTime / $cores),
              $mem.Name, [math]::Round($mem.MB), [int]$online, $wifi,
              $edge.Procs, $edge.MB, $edge.Pages, $edge.Start, $edge.Version, $loginMs, $outlookMs, $upMin) -join ','
    # Older files lack the newer columns: give them the new header, old rows just leave them empty.
    $header = 'Time,CpuPct,MemUsedPct,DiskFreeGB,TopCpuProgram,TopCpuPct,TopMemProgram,TopMemMB,Online,WifiPct,EdgeProcs,EdgeMB,EdgePages,EdgeStart,EdgeVer,LoginMs,OutlookMs,UptimeMin'
    if (-not (Test-Path $History)) { Set-Content $History $header }
    elseif ((Get-Content $History -TotalCount 1) -ne $header) { $all = @(Get-Content $History); $all[0] = $header; Set-Content $History $all }
    Add-Content $History $line
    # 14 days = 4032 samples. The size check only saves reading small files; the row count decides.
    # The slack (4300) keeps it from rewriting the file on every sample once it is full.
    if ((Get-Item $History).Length -gt 300KB) {
        $all = @(Get-Content $History)
        if ($all.Count -gt 4300) { Set-Content $History (@($all[0]) + $all[-4032..-1]) }
    }
}

function Get-HistorySummary {
    if (-not (Test-Path $History)) { return 'Nothing recorded yet. Recording starts the first time this version runs.' }
    $rows = @(Import-Csv $History)
    if (-not $rows) { return 'Nothing recorded yet.' }
    "{0} samples since {1} (about {2:N0} hours with the PC on)" -f $rows.Count, $rows[0].Time, ($rows.Count / 12)
    "Processor average: {0:N0}%" -f ($rows | ForEach-Object { [int]$_.CpuPct } | Measure-Object -Average).Average
    $busy = @($rows | Where-Object { [int]$_.CpuPct -ge 80 })
    "Processor over 80%: $($busy.Count) times"
    $busy | Sort-Object { [int]$_.CpuPct } -Descending | Select-Object -First 5 |
        ForEach-Object { "  $($_.Time): $($_.CpuPct)%, busiest $($_.TopCpuProgram) ($($_.TopCpuPct)%)" }
    if ($busy) { "  Busiest program at those times: $(($busy | Group-Object TopCpuProgram | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Name) ($($_.Count)x)" }) -join ', ')" }
    $full = @($rows | Where-Object { [int]$_.MemUsedPct -ge 90 })
    "Memory over 90% full: $($full.Count) times"
    $full | Select-Object -Last 3 | ForEach-Object { "  $($_.Time): $($_.MemUsedPct)%, biggest $($_.TopMemProgram) ($($_.TopMemMB) MB)" }
    $down = @($rows | Where-Object { $_.Online -eq '0' })
    "Internet down: $($down.Count) of $($rows.Count) checks$(if ($down) { ", last at $($down[-1].Time)" })"
    "C: free space: $($rows[0].DiskFreeGB) GB at the start, $($rows[-1].DiskFreeGB) GB now"
    $edge = @($rows | Where-Object { "$($_.EdgeMB)" -match '^\d+$' })
    if ($edge) {
        $big = $edge | Sort-Object { [int]$_.EdgeMB } -Descending | Select-Object -First 1
        "Edge memory: average {0:N0} MB, biggest {1:N0} MB at {2} ({3} pages open then)" -f ($edge | ForEach-Object { [int]$_.EdgeMB } | Measure-Object -Average).Average, [int]$big.EdgeMB, $big.Time, $big.EdgePages
        $starts = @($edge | Where-Object { $_.EdgeStart } | Select-Object -ExpandProperty EdgeStart -Unique)
        "Edge was started $($starts.Count) times; latest: $((@($starts | Select-Object -Last 4)) -join ', ')"
        "Edge versions seen: $((@($edge | Where-Object { $_.EdgeVer } | Select-Object -ExpandProperty EdgeVer -Unique)) -join ', ')"
    }
    foreach ($site in @(@('LoginMs', 'Sign-in site (login.live.com)'), @('OutlookMs', 'Outlook site (outlook.live.com)'))) {
        $all = @($rows | Where-Object { "$($_.($site[0]))" -match '^-?\d+$' })
        $ms = @($all | ForEach-Object { [int]$_.($site[0]) } | Where-Object { $_ -ge 0 } | Sort-Object)
        if ($ms) {
            "{0} answer time: median {1} ms, slowest {2} ms, over 2 s: {3} of {4} checks, no answer: {5}" -f $site[1], $ms[[int][math]::Floor(($ms.Count - 1) / 2)], $ms[-1], @($ms | Where-Object { $_ -gt 2000 }).Count, $all.Count, ($all.Count - $ms.Count)
        }
    }
    $post = @($rows | Where-Object { "$($_.UptimeMin)" -match '^\d+$' -and [int]$_.UptimeMin -lt 10 })
    if ($post) {
        $rest = @($rows | Where-Object { "$($_.UptimeMin)" -match '^\d+$' -and [int]$_.UptimeMin -ge 10 })
        "Processor in the first 10 minutes after start-up: average {0:N0}% ({1} samples), later: {2:N0}%" -f ($post | ForEach-Object { [int]$_.CpuPct } | Measure-Object -Average).Average, $post.Count, $(if ($rest) { ($rest | ForEach-Object { [int]$_.CpuPct } | Measure-Object -Average).Average } else { 0 })
    }
    # A hole in the samples means the PC was off or asleep (or the recorder did not run).
    $times = @($rows | ForEach-Object { [datetime]::ParseExact($_.Time, 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture) })
    $gaps = for ($i = 1; $i -lt $times.Count; $i++) {
        $mins = ($times[$i] - $times[$i - 1]).TotalMinutes
        if ($mins -gt [math]::Max(15, 2.5 * $RecordMinutes)) { "{0:MM-dd HH:mm} to {1:MM-dd HH:mm} ({2:N1} h)" -f $times[$i - 1], $times[$i], ($mins / 60) }
    }
    $gaps = @($gaps)
    "Gaps with no samples (PC off or asleep): $($gaps.Count)$(if ($gaps) { '; latest: ' + ((@($gaps | Select-Object -Last 4)) -join ', ') })"
    $sig = @($rows | Where-Object { "$($_.WifiPct)" -match '^\d+$' })
    if ($sig) {
        $weak = @($sig | Where-Object { [int]$_.WifiPct -lt 40 })
        "Wi-Fi signal: average {0:N0}%, weak (under 40%) {1} times{2}" -f ($sig | ForEach-Object { [int]$_.WifiPct } | Measure-Object -Average).Average, $weak.Count, $(if ($weak) { ", last at $($weak[-1].Time)" })
    }
}

# ---- Their folders (Desktop, Documents...: where they really are, sizes once a day) ----
function Get-UserFolders {
    $p = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    $folders = [ordered]@{ Desktop = $p.Desktop; Documents = $p.Personal; Downloads = $p.'{374DE290-123F-4565-9164-39C4925E467B}'
                           Pictures = $p.'My Pictures'; Music = $p.'My Music'; Videos = $p.'My Video' }
    foreach ($k in @($folders.Keys)) { $folders[$k] = [Environment]::ExpandEnvironmentVariables("$($folders[$k])") }
    $folders
}

# Counting every file is slow on old disks, so the recorder does it once a day.
function Save-Inventory {
    $list = foreach ($f in (Get-UserFolders).GetEnumerator()) {
        $m = Get-ChildItem $f.Value -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum
        [pscustomobject]@{ Name = $f.Key; Files = $m.Count; GB = [math]::Round($m.Sum / 1GB, 2) }
    }
    # Written to a temp file and then renamed: two runs writing at once left two copies in one file (11-26).
    $tmp = "$Inventory.$PID.tmp"
    [pscustomobject]@{ Time = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Folders = @($list) } | ConvertTo-Json -Depth 4 | Set-Content $tmp
    Move-Item $tmp $Inventory -Force
}

# The 14-day history as plain text. Get-Content output carries extra properties that ConvertTo-Json
# turns into an object, which arrived on Drive as "[object Object]".
function Get-HistoryText { if (Test-Path $History) { [IO.File]::ReadAllText($History) } else { $null } }

function Get-InstalledPrograms {
    @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                       'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                       'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
      Where-Object { $_.DisplayName })
}

# ---- Edge, extensions, page timing, changes ----
function Get-EdgeInfo {
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" -ErrorAction SilentlyContinue)
    if (-not $procs) { return $null }
    $main  = $procs | Where-Object { $_.CommandLine -notmatch '--type=' } | Sort-Object CreationDate | Select-Object -First 1
    $pages = @($procs | Where-Object { $_.CommandLine -match '--type=renderer' -and $_.CommandLine -notmatch '--extension-process' }).Count
    [pscustomobject]@{
        Procs   = $procs.Count
        MB      = [math]::Round(($procs | Measure-Object WorkingSetSize -Sum).Sum / 1MB)
        Pages   = $pages
        Start   = if ($main) { $main.CreationDate.ToString('yyyy-MM-dd HH:mm') } else { '' }
        Version = if ($main -and $main.ExecutablePath) { (Get-Item $main.ExecutablePath).VersionInfo.ProductVersion } else { '' }
    }
}

# Edge keeps no "state" value: an extension is on when it has no disable_reasons flag.
function Get-EdgeExtensionList {
    $root = Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'
    foreach ($prof in Get-ChildItem $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' }) {
        $settings = $null
        try { $settings = (Get-Content (Join-Path $prof.FullName 'Secure Preferences') -Raw -ErrorAction Stop | ConvertFrom-Json).extensions.settings } catch { }
        foreach ($e in Get-ChildItem (Join-Path $prof.FullName 'Extensions') -Directory -ErrorAction SilentlyContinue) {
            $m = Get-ChildItem $e.FullName -Recurse -Filter manifest.json -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $m) { continue }
            $j = Get-Content $m.FullName -Raw | ConvertFrom-Json
            $name = "$($j.name)"
            if ($name -match '^__MSG_(.+)__$') {
                $key = $Matches[1]
                foreach ($loc in 'en', 'en_US', $j.default_locale) {
                    $f = Join-Path $m.DirectoryName "_locales\$loc\messages.json"
                    if ($loc -and (Test-Path $f)) {
                        $hit = (Get-Content $f -Raw | ConvertFrom-Json).PSObject.Properties | Where-Object { $_.Name -ieq $key } | Select-Object -First 1
                        if ($hit) { $name = $hit.Value.message; break }
                    }
                }
            }
            $entry = if ($settings) { $settings.PSObject.Properties[$e.Name] } else { $null }
            $reasons = if ($entry) { $entry.Value.disable_reasons } else { $null }
            [pscustomobject]@{ Name = $name; Version = "$($j.version)"; On = [bool]($entry -and (-not $reasons -or $reasons -eq 0)); Known = [bool]$entry }
        }
    }
}

# Milliseconds until the site answers (any answer counts, Outlook turns scripts away with 403); -1 = no answer.
function Get-LoadMs($url) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try { Invoke-WebRequest $url -UseBasicParsing -TimeoutSec 10 -MaximumRedirection 3 -UserAgent ([Microsoft.PowerShell.Commands.PSUserAgent]::Chrome) | Out-Null }
    catch { if (-not $_.Exception.Response) { return -1 } }
    [int]$sw.Elapsed.TotalMilliseconds
}

# Compares programs and Edge extensions with the last sample and logs what was added, removed or changed.
# The very first run only takes the baseline.
function Save-Changes {
    $now = @{}
    foreach ($a in Get-InstalledPrograms) { if ("$($a.DisplayName)".Trim()) { $now["program|$("$($a.DisplayName)".Trim())"] = "$($a.DisplayVersion)" } }
    foreach ($e in Get-EdgeExtensionList) { $now["extension|$($e.Name)"] = "$(if ($e.On) { 'on' } else { 'off' }) v$($e.Version)" }
    $old = if (Test-Path $Snapshot) { Get-Content $Snapshot -Raw | ConvertFrom-Json } else { $null }
    if ($old) {
        $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm'
        $lines = @()
        foreach ($k in $now.Keys) {
            $kind, $name = $k -split '\|', 2
            $was = $old.PSObject.Properties[$k]
            if (-not $was) { $lines += "$stamp,$kind added,$($name -replace ',', ' ')" }
            elseif ("$($was.Value)" -ne $now[$k]) { $lines += "$stamp,$kind changed,$(($name -replace ',', ' ') + ' (' + $was.Value + ' -> ' + $now[$k] + ')')" }
        }
        foreach ($p in $old.PSObject.Properties) {
            if (-not $now.ContainsKey($p.Name)) { $kind, $name = $p.Name -split '\|', 2; $lines += "$stamp,$kind removed,$($name -replace ',', ' ')" }
        }
        if ($lines) {
            if (-not (Test-Path $Changes)) { Set-Content $Changes 'Time,What,Detail' }
            Add-Content $Changes $lines
            if ((Get-Item $Changes).Length -gt 50KB) { $all = @(Get-Content $Changes); if ($all.Count -gt 1000) { Set-Content $Changes (@($all[0]) + $all[-800..-1]) } }
        }
    }
    $now | ConvertTo-Json | Set-Content $Snapshot
}

# ---- Brad's checks and fixes (requests/<id>.ps1 in the repo, signed) ----
# A request starts with "# request-id: <id>", "# kind: check|fix" and "# title: <plain words>".
# Checks run by themselves in the background; fixes wait for a click. Each runs once.
function Get-Request {
    try { $text = (Invoke-WebRequest "$RepoRaw/requests/$PcId.ps1" -UseBasicParsing -TimeoutSec 15).Content } catch { return $null }
    if ($text -is [byte[]]) { $text = [Text.Encoding]::UTF8.GetString($text) }
    $body = Get-SignedBody $text
    if (-not $body) { return $null }
    $id = [regex]::Match($body, '(?m)^# request-id: (\S+)').Groups[1].Value
    if (-not $id) { return $null }
    if ((Test-Path $DoneFile) -and (Get-Content $DoneFile) -contains $id) { return $null }
    [pscustomobject]@{
        Id    = $id
        Kind  = [regex]::Match($body, '(?m)^# kind: (check|fix)').Groups[1].Value
        Title = [regex]::Match($body, '(?m)^# title: (.+)$').Groups[1].Value.Trim()
        Code  = $body
    }
}

function Invoke-Request($req) {
    # Marked done first, so a request that crashes can never run over and over.
    Add-Content $DoneFile $req.Id
    $job = Start-Job -ScriptBlock ([scriptblock]::Create($req.Code))
    $finished = Wait-Job $job -Timeout 600
    $out = Receive-Job $job 2>&1 | Out-String
    if (-not $finished) { Stop-Job $job; $out += "`r`n(stopped after 10 minutes)" }
    Remove-Job $job -Force
    Send-ToBrad "Result of $($req.Kind) $($req.Id): $($req.Title)" (Hide-Names $out) -Quiet:($req.Kind -eq 'check')
}

# ---- The check (read-only) ----
function Section($title, [scriptblock]$body) {
    if ($script:SkipSections -contains $title) { return }
    $text = try { (& $body | Out-String).TrimEnd() } catch { "(could not check: $($_.Exception.Message))" }
    "== $title ==`r`n$text`r`n"
}

function Get-Report([switch]$Daily) {
    # The automatic daily report leaves out what they did (names of recently saved files) and the printers.
    $script:SkipSections = if ($Daily) { @('Files saved in the last 7 days (newest first)', 'Printers') } else { @() }
    $since = (Get-Date).AddDays(-7)
    $parts = @(
        Section 'Computer' {
            $os  = Get-CimInstance Win32_OperatingSystem
            $cs  = Get-CimInstance Win32_ComputerSystem
            $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
            $up  = (Get-Date) - $os.LastBootUpTime
            "Windows: $($os.Caption) (build $($os.BuildNumber))"
            if ([int]$os.BuildNumber -lt 22000) { 'NOTE: Windows 10 or older. Microsoft stopped security updates for Windows 10 in October 2025.' }
            "Model: $($cs.Manufacturer) $($cs.Model)"
            $load = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime
            "Processor: $($cpu.Name.Trim()), busy right now: $load%"
            "Memory: {0:N1} GB total, {1:N1} GB free" -f ($cs.TotalPhysicalMemory / 1GB), ($os.FreePhysicalMemory / 1MB)
            "Last restart: $([int][math]::Floor($up.TotalDays)) days $($up.Hours) hours ago"
        }
        Section 'Last 14 days (recorded every 5 minutes)' { Get-HistorySummary }
        Section 'Disk' {
            Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
                "{0} {1:N0} GB free of {2:N0} GB ({3:N0}% free)" -f $_.DeviceID, ($_.FreeSpace / 1GB), ($_.Size / 1GB), (100 * $_.FreeSpace / $_.Size)
            }
            Get-PhysicalDisk | ForEach-Object { "Drive '$($_.FriendlyName)': $($_.MediaType), health $($_.HealthStatus)" }
            $temp = (Get-ChildItem $env:TEMP -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            "Temp files: {0:N1} GB" -f ($temp / 1GB)
        }
        Section 'Busiest programs right now (processor)' {
            $cores = [int]$env:NUMBER_OF_PROCESSORS
            Get-CimInstance Win32_PerfFormattedData_PerfProc_Process |
                Where-Object { $_.Name -notin '_Total', 'Idle' } |
                Sort-Object PercentProcessorTime -Descending | Select-Object -First 5 |
                ForEach-Object { "{0}: {1}%" -f $_.Name, [math]::Round($_.PercentProcessorTime / $cores) }
        }
        Section 'Biggest programs (memory)' {
            Get-Process | Group-Object ProcessName | ForEach-Object {
                [pscustomobject]@{ Name = $_.Name; Count = $_.Count; MB = ($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB }
            } | Sort-Object MB -Descending | Select-Object -First 8 |
                ForEach-Object { "{0} ({1} running): {2:N0} MB" -f $_.Name, $_.Count, $_.MB }
        }
        Section 'Programs that start with Windows' {
            $s = Get-CimInstance Win32_StartupCommand | Select-Object -ExpandProperty Name -Unique
            "$(@($s).Count) programs: $($s -join ', ')"
        }
        Section 'Programs installed in the last 30 days' {
            $cut = (Get-Date).AddDays(-30).ToString('yyyyMMdd')
            $apps = Get-InstalledPrograms
            $new = @($apps | Where-Object { "$($_.InstallDate)" -match '^\d{8}$' -and $_.InstallDate -ge $cut } | Sort-Object InstallDate -Descending)
            if ($new) { $new | ForEach-Object { "$($_.InstallDate): $($_.DisplayName)" } } else { 'None' }
            "($($apps.Count) programs installed in total)"
        }
        Section 'Programs worth a look' {
            $apps = Get-InstalledPrograms | Select-Object -ExpandProperty DisplayName -Unique
            # Common adware, fake optimizers and browser hijackers.
            $junk = 'OneLaunch|Wave Browser|Shift Browser|Web ?Companion|Driver Booster|Driver Easy|DriverPack|Driver Support|Advanced SystemCare|' +
                    'Reimage|Restoro|Fortect|Segurazo|ByteFence|PC App Store|Search Protect|PC Optimizer|SlimCleaner|Mobogenie|' +
                    'WebAdvisor|Avast Secure Browser|AVG Secure Browser|CCleaner|PC Cleaner|PC Accelerate|Total ?AV|Bonjour Search'
            # Scammers ask people to install these to "fix" the PC.
            $remote = 'AnyDesk|TeamViewer|UltraViewer|ScreenConnect|ConnectWise|LogMeIn|GoTo ?Assist|Supremo|RustDesk|Splashtop|' +
                      'Zoho Assist|AeroAdmin|Ammyy|RemotePC|Chrome Remote Desktop|Quick ?Support'
            $found = @($apps | Where-Object { $_ -match $junk })
            "Possible junk: $(if ($found) { $found -join ', ' } else { 'none' })"
            $found = @($apps | Where-Object { $_ -match $remote })
            "Remote access programs (only Brad's AnyDesk is expected): $(if ($found) { $found -join ', ' } else { 'none' })"
        }
        Section 'Email, browsers and Office' {
            $assoc = 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations'
            # The registry stores codes like "AppXbx2ce..."; their Application key has the readable name.
            foreach ($kind in @(@('https', 'Default browser'), @('mailto', 'Default email app (mailto links)'))) {
                $progId = (Get-ItemProperty "$assoc\$($kind[0])\UserChoice" -ErrorAction SilentlyContinue).ProgId
                $app = (Get-ItemProperty "Registry::HKEY_CLASSES_ROOT\$progId\Application" -ErrorAction SilentlyContinue).ApplicationName
                "$($kind[1]): $(if ($app -and $app -notmatch '^@') { "$app ($progId)" } else { $progId })"
            }
            foreach ($exe in 'msedge.exe', 'chrome.exe', 'firefox.exe', 'brave.exe', 'opera.exe', 'outlook.exe', 'winword.exe', 'excel.exe') {
                $path = foreach ($hive in 'HKLM', 'HKCU') { (Get-ItemProperty "$($hive):\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$exe" -ErrorAction SilentlyContinue).'(default)' }
                $path = @($path | Where-Object { $_ })[0]
                if ($path -and (Test-Path $path.Trim('"'))) {
                    $v = (Get-Item $path.Trim('"')).VersionInfo
                    "$(if ($v.FileDescription) { $v.FileDescription } else { $exe }): version $($v.ProductVersion)$(if ($exe -eq 'outlook.exe') { ' (classic Outlook)' })"
                }
            }
            $newOutlook = Get-AppxPackage Microsoft.OutlookForWindows -ErrorAction SilentlyContinue
            "New Outlook app: $(if ($newOutlook) { "installed ($($newOutlook.Version))" } else { 'not installed' })"
            if (Get-AppxPackage microsoft.windowscommunicationsapps -ErrorAction SilentlyContinue) { 'Old Windows Mail app: installed (retired by Microsoft)' }
        }
        Section 'Edge extensions (on = no disable flag)' {
            $ext = @(Get-EdgeExtensionList)
            if (-not $ext) { 'None found' }
            $ext | ForEach-Object { "  $($_.Name): $(if (-not $_.Known) { 'unknown' } elseif ($_.On) { 'ON' } else { 'off' }), v$($_.Version)" }
            if (@($ext | Where-Object { $_.On -and $_.Name -match 'ad ?block|ublock|adguard' }).Count -ge 2) { 'NOTE: two ad blockers are on at the same time; they can slow pages down.' }
            $e = Get-EdgeInfo
            if ($e) { "Edge now: $($e.Procs) processes, $($e.MB) MB, about $($e.Pages) pages open, started $($e.Start), version $($e.Version)" } else { 'Edge is not running.' }
        }
        Section 'Where files are saved' {
            $od = @(Get-ChildItem 'HKCU:\Software\Microsoft\OneDrive\Accounts' -ErrorAction SilentlyContinue |
                    Where-Object { (Get-ItemProperty $_.PSPath).UserEmail } | ForEach-Object { $_.PSChildName -replace '\d+$', '' })
            "OneDrive: $(if ($od) { "signed in ($($od -join ', '))" } else { 'not signed in' }), $(if (Get-Process OneDrive -ErrorAction SilentlyContinue) { 'running' } else { 'not running' })"
            $user = Get-LocalUser -Name $env:USERNAME -ErrorAction SilentlyContinue
            if ($user) { "Windows sign-in: $(if ("$($user.PrincipalSource)" -eq 'MicrosoftAccount') { 'Microsoft account' } else { 'local account (no Microsoft account)' })" }
            $inv = try { Get-Content $Inventory -Raw -ErrorAction Stop | ConvertFrom-Json } catch { $null }
            if (-not $inv) { Save-Inventory; $inv = Get-Content $Inventory -Raw | ConvertFrom-Json }
            foreach ($f in (Get-UserFolders).GetEnumerator()) {
                $where = if ($f.Value -match '\\OneDrive') { 'OneDrive (copied to the cloud)' } elseif ($f.Value -match '^\\\\') { 'network drive' } else { 'this PC only' }
                $c = $inv.Folders | Where-Object Name -eq $f.Key
                "$($f.Key): $where, $($f.Value)$(if ($c) { ", $($c.Files) files, $($c.GB) GB" })"
            }
            "(file counts from $($inv.Time))"
            $bin = (New-Object -ComObject Shell.Application).NameSpace(10).Items()
            "Recycle Bin: $($bin.Count) items"
        }
        Section 'Files saved in the last 7 days (newest first)' {
            $cut = (Get-Date).AddDays(-7)
            $folders = Get-UserFolders
            $recent = foreach ($k in 'Desktop', 'Documents', 'Downloads', 'Pictures') {
                $root = $folders[$k]
                Get-ChildItem $root -Recurse -Depth 3 -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.LastWriteTime -gt $cut -and $_.Name -notlike '~$*' -and $_.Name -ne 'desktop.ini' } |
                    ForEach-Object { [pscustomobject]@{ When = $_.LastWriteTime; Name = "$k$($_.FullName.Substring($root.Length))" } }
            }
            $recent = @($recent | Sort-Object When -Descending)
            if ($recent) { $recent | Select-Object -First 25 | ForEach-Object { "  {0:MM-dd HH:mm} {1}" -f $_.When, $_.Name } } else { 'None' }
            if ($recent.Count -gt 25) { "  (and $($recent.Count - 25) more)" }
        }
        Section 'Screen' {
            Get-CimInstance Win32_VideoController | Where-Object CurrentHorizontalResolution |
                ForEach-Object { "Display: $($_.CurrentHorizontalResolution) x $($_.CurrentVerticalResolution) ($($_.Name))" }
            $dpi = (Get-ItemProperty 'HKCU:\Control Panel\Desktop\WindowMetrics' -ErrorAction SilentlyContinue).AppliedDPI
            if ($dpi) { "Scaling: $([math]::Round($dpi / 96 * 100))%" }
            $text = (Get-ItemProperty 'HKCU:\Software\Microsoft\Accessibility' -ErrorAction SilentlyContinue).TextScaleFactor
            "Text size: $(if ($text) { "$text%" } else { '100% (normal)' })"
        }
        Section 'Security' {
            $av = Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue
            "Antivirus installed: $(($av.displayName | Select-Object -Unique) -join ', ')"
            $d = Get-MpComputerStatus -ErrorAction SilentlyContinue
            if ($d) {
                "Defender real-time protection: $($d.RealTimeProtectionEnabled)"
                "Defender virus definitions age: $($d.AntivirusSignatureAge) days, last quick scan: $($d.QuickScanAge) days ago"
                $threats = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddDays(-30) })
                "Threats found in last 30 days: $($threats.Count)"
                if ($threats) {
                    $names = @{}; Get-MpThreat -ErrorAction SilentlyContinue | ForEach-Object { $names[$_.ThreatID] = $_.ThreatName }
                    $threats | ForEach-Object { "  {0:yyyy-MM-dd}: {1}" -f $_.InitialDetectionTime, $names[$_.ThreatID] }
                }
            }
        }
        Section 'Windows Update' {
            $last = Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 1
            "Last update installed: $($last.InstalledOn.ToString('yyyy-MM-dd'))"
            $pending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
                       (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
            "Waiting for a restart to finish updates: $pending"
        }
        Section 'Problems in the last 7 days' {
            $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System', 'Application'; Level = 1, 2; StartTime = $since } -MaxEvents 3000 -ErrorAction SilentlyContinue)
            "Error entries: $($ev.Count). Most common (count, source, event id):"
            $ev | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 8 |
                ForEach-Object { "  $($_.Count)x $($_.Name)" }
            $power = @($ev | Where-Object { $_.Id -eq 41 -and $_.ProviderName -eq 'Microsoft-Windows-Kernel-Power' })
            "Sudden shutdowns or freezes: $($power.Count)"
            $crashes = $ev | Where-Object { $_.Id -eq 1000 -and $_.ProviderName -eq 'Application Error' } |
                ForEach-Object { $_.Properties[0].Value } | Group-Object | Sort-Object Count -Descending | Select-Object -First 5
            "Programs that crashed: $(($crashes | ForEach-Object { "$($_.Name) ($($_.Count)x)" }) -join ', ')"
        }
        Section 'Power on, off and sleep (last 7 days)' {
            $map = @{
                'Microsoft-Windows-Kernel-General|12' = 'PC started'
                'Microsoft-Windows-Kernel-General|13' = 'PC shut down'
                'Microsoft-Windows-Kernel-Power|42' = 'went to sleep'
                'Microsoft-Windows-Power-Troubleshooter|1' = 'woke up'
                'Microsoft-Windows-Kernel-Power|41' = 'UNEXPECTED shutdown (power loss, crash or held power button)'
                'Microsoft-Windows-Kernel-Power|506' = 'standby'
                'Microsoft-Windows-Kernel-Power|507' = 'standby ended'
            }
            $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $since; ProviderName = 'Microsoft-Windows-Kernel-General', 'Microsoft-Windows-Kernel-Power', 'Microsoft-Windows-Power-Troubleshooter' } -ErrorAction SilentlyContinue |
                    Where-Object { $map.ContainsKey("$($_.ProviderName)|$($_.Id)") } | Sort-Object TimeCreated)
            $standby = @($ev | Where-Object { $_.Id -in 506, 507 })
            "Short standby periods (screen off, PC still on): $($standby.Count)"
            $main = @($ev | Where-Object { $_.Id -notin 506, 507 })
            if (-not $main) { 'No start, shut down or sleep entries found.' }
            $main | Select-Object -Last 30 | ForEach-Object { "  {0:MM-dd HH:mm} {1}" -f $_.TimeCreated, $map["$($_.ProviderName)|$($_.Id)"] }
        }
        Section 'Start-up speed' {
            $log = 'Microsoft-Windows-Diagnostics-Performance/Operational'
            # Windows only lets administrators read this log; the recorder is not one. The processor figure
            # for the first 10 minutes after start-up (in the history above) is the fallback.
            if (-not (Get-WinEvent -ListLog $log -ErrorAction SilentlyContinue)) { return 'Windows start-up timings need administrator rights, so they cannot be read from here. See the processor figure for the first 10 minutes after start-up above.' }
            $boots = @(Get-WinEvent -FilterHashtable @{ LogName = $log; Id = 100 } -MaxEvents 6 -ErrorAction SilentlyContinue)
            if (-not $boots) { 'No start-up timings recorded by Windows.' }
            foreach ($b in $boots) {
                $x = [xml]$b.ToXml()
                $ms = [int](($x.Event.EventData.Data | Where-Object Name -eq 'BootTime').'#text')
                "  {0:MM-dd HH:mm}: start-up took {1:N0} seconds" -f $b.TimeCreated, ($ms / 1000)
            }
            $apps = @(Get-WinEvent -FilterHashtable @{ LogName = $log; Id = 101; StartTime = (Get-Date).AddDays(-14) } -MaxEvents 200 -ErrorAction SilentlyContinue | ForEach-Object {
                $d = ([xml]$_.ToXml()).Event.EventData.Data
                $n = ($d | Where-Object Name -eq 'FriendlyName').'#text'
                if (-not $n) { $n = ($d | Where-Object Name -eq 'Name').'#text' }
                [pscustomobject]@{ Name = $n; Seconds = [int](($d | Where-Object Name -eq 'TotalTime').'#text') / 1000 }
            })
            if ($apps) {
                'Programs Windows flagged as slow to start (last 14 days):'
                $apps | Group-Object Name | Sort-Object Count -Descending | Select-Object -First 5 |
                    ForEach-Object { "  {0}: {1}x, average {2:N0} s" -f $_.Name, $_.Count, ($_.Group | Measure-Object Seconds -Average).Average }
            } else { 'Windows flagged no slow-starting programs in the last 14 days.' }
        }
        Section 'Changes noticed (programs and Edge extensions, last 14 days)' {
            if (-not (Test-Path $Changes)) { return 'Nothing yet. Changes are noticed from the first recording on.' }
            $cut = (Get-Date).AddDays(-14).ToString('yyyy-MM-dd HH:mm')
            $rows = @(Import-Csv $Changes | Where-Object { $_.Time -ge $cut })
            if (-not $rows) { 'No changes.' }
            $rows | Select-Object -Last 40 | ForEach-Object { "  $($_.Time) $($_.What): $($_.Detail)" }
            if ($rows.Count -gt 40) { "  (and $($rows.Count - 40) older ones)" }
        }
        Section 'Reliability history (Windows, last 30 days)' {
            $r = @(Get-CimInstance Win32_ReliabilityRecords | Where-Object { $_.TimeGenerated -gt (Get-Date).AddDays(-30) } |
                   Sort-Object TimeGenerated -Descending)
            "$($r.Count) entries. By source: $(($r | Group-Object SourceName | Sort-Object Count -Descending | Select-Object -First 6 | ForEach-Object { "$($_.Name) ($($_.Count))" }) -join ', ')"
            # Successful updates and installs are routine (installs are listed above); show the rest.
            $r | Where-Object { $_.Message -notmatch '^Installation Successful' -and $_.SourceName -ne 'MsiInstaller' } |
                Select-Object -First 15 | ForEach-Object {
                $msg = ($_.Message -replace '\s+', ' ').Trim()
                "  {0:yyyy-MM-dd HH:mm} {1}: {2}" -f $_.TimeGenerated, $_.SourceName, $msg.Substring(0, [math]::Min(140, $msg.Length))
            }
        }
        Section 'Printers' {
            "Print service: $((Get-Service Spooler).Status)"
            $default = (Get-CimInstance Win32_Printer -Filter 'Default=TRUE').Name
            Get-Printer | ForEach-Object {
                $jobs = @(Get-PrintJob -PrinterName $_.Name -ErrorAction SilentlyContinue)
                "$($_.Name)$(if ($_.Name -eq $default) { ' (default)' }): $($_.PrinterStatus), port $($_.PortName), $($jobs.Count) jobs waiting$(if ($jobs) { " ($(($jobs.JobStatus | Select-Object -Unique) -join ', '))" })"
            }
            $pe = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-PrintService/Admin'; StartTime = $since } -MaxEvents 50 -ErrorAction SilentlyContinue)
            "Printing errors in last 7 days: $($pe.Count)"
            $pe | Select-Object -First 3 | ForEach-Object {
                $msg = ($_.Message -replace '\s+', ' ').Trim()
                "  {0:yyyy-MM-dd HH:mm}: {1}" -f $_.TimeCreated, $msg.Substring(0, [math]::Min(140, $msg.Length))
            }
        }
        Section 'Internet' {
            "Internet reachable: $(Test-Connection 1.1.1.1 -Count 2 -Quiet)"
            "Websites resolve: $([bool](Resolve-DnsName google.com -QuickTimeout -ErrorAction SilentlyContinue))"
            Get-NetAdapter | Where-Object Status -eq 'Up' | ForEach-Object { "Connected by: $($_.InterfaceDescription), $($_.LinkSpeed)" }
            # Router reachable but internet not: the provider. Router not reachable: Wi-Fi or the router itself.
            $ip = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
            if ($ip) {
                "Router $($ip.IPv4DefaultGateway.NextHop) reachable: $(Test-Connection $ip.IPv4DefaultGateway.NextHop -Count 2 -Quiet)"
                "DNS servers: $(($ip.DNSServer | Where-Object AddressFamily -eq 2).ServerAddresses -join ', ')"
            }
            $wifi = netsh wlan show interfaces | Select-String '^\s*(State|Signal|Radio type|Band|Channel|Receive rate \(Mbps\))\s*:'
            if ($wifi) { "Wi-Fi: $(($wifi | ForEach-Object { ($_.Line.Trim() -replace '\s*:\s*', ' ') }) -join ', ')" }
        }
        Section 'Battery' {
            $b = Get-CimInstance Win32_Battery
            if ($b) { "Charge: $($b.EstimatedChargeRemaining)%" } else { 'No battery (desktop)' }
        }
    )
    Hide-Names ($parts -join "`r`n")
}

# About once a day until $DailyUntil: the technical report plus the 14-day history, sent without a click.
# Marker files hold the times (their LastWriteTime): a failed upload is retried after 30 minutes.
function Send-DailyLog {
    if ((Get-Date) -ge $DailyUntil) { return }
    $sent  = Join-Path $Dir 'daily-sent.txt'
    $tried = Join-Path $Dir 'daily-tried.txt'
    if ((Test-Path $sent)  -and (Get-Item $sent).LastWriteTime  -gt (Get-Date).AddHours(-22))  { return }
    if ((Test-Path $tried) -and (Get-Item $tried).LastWriteTime -gt (Get-Date).AddMinutes(-30)) { return }
    Set-Content $tried (Get-Date -Format s)
    Send-ToBrad "Daily log (automatic, until $($DailyUntil.ToString('yyyy-MM-dd')))" (Get-Report -Daily) (Get-HistoryText) -Quiet
    Set-Content $sent (Get-Date -Format s)
}

# ---- Outbox: messages saved by Send or by closing the window with typed text ----
function Save-ToOutbox($note) {
    New-Item -ItemType Directory $Outbox -Force | Out-Null
    $file = Join-Path $Outbox ('{0:yyyyMMdd-HHmmss}-{1}.json' -f (Get-Date), $PID)
    [pscustomobject]@{ Time = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = "$note" } | ConvertTo-Json | Set-Content $file -Encoding UTF8
    $file
}

# The recorder sends what the window could not. Files younger than 10 minutes may still be sending
# from the window; after 7 days a message is dropped.
function Send-Outbox {
    foreach ($f in @(Get-ChildItem $Outbox -Filter *.json -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($f.LastWriteTime -gt (Get-Date).AddMinutes(-10)) { continue }
        if ($f.LastWriteTime -lt (Get-Date).AddDays(-7)) { Remove-Item $f.FullName; continue }
        $item = Get-Content $f.FullName -Raw | ConvertFrom-Json
        $note = if ("$($item.Note)".Trim()) { $item.Note } else { '(nothing typed)' }
        Send-ToBrad "$note (written $($item.Time), sent later by the recorder)" (Get-Report) (Get-HistoryText)
        Remove-Item $f.FullName
    }
}

if ($ReportOnly) { Get-Report -Daily:$DailyReport; return }

if ($Setup) {
    Install-Parts
    $s = (New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Desktop') + '\Computer Help.lnk')
    $s.TargetPath = 'powershell.exe'
    $s.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Dir\Launcher.ps1`""
    $s.IconLocation = 'shell32.dll,23'
    $s.Save()
    return
}

if ($Record) {
    try { Install-Parts } catch { }
    try { Save-Sample } catch { }
    try { Save-Changes } catch { }
    try { if (-not (Test-Path $Inventory) -or (Get-Item $Inventory).LastWriteTime -lt (Get-Date).AddHours(-20)) { Save-Inventory } } catch { }
    try { $req = Get-Request; if ($req -and $req.Kind -eq 'check') { Invoke-Request $req } } catch { }
    # Once an hour, take a signed update without waiting for a click.
    if ((Get-Date).Minute -lt 5) { try { & (Join-Path $Dir 'Launcher.ps1') -UpdateOnly } catch { } }
    try { Send-DailyLog } catch { }
    try { Send-Outbox } catch { }
    return
}

# Older installs come here first: this sets up the signing launcher and the recorder.
try { Install-Parts } catch { }

# ---- The window ----
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Computer Help'
$form.ClientSize = New-Object System.Drawing.Size(560, 470)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.BackColor = [System.Drawing.Color]::White
$form.Font = New-Object System.Drawing.Font('Segoe UI', 15)

$label = New-Object System.Windows.Forms.Label
$label.SetBounds(20, 10, 520, 110)
$label.TextAlign = 'MiddleCenter'
$label.Text = "What's wrong? You can type it here,`r`nor just press the green button."
$form.Controls.Add($label)

$note = New-Object System.Windows.Forms.TextBox
$note.Multiline = $true
$note.SetBounds(40, 125, 480, 110)
$form.Controls.Add($note)

function New-BigButton($text, $top, $color) {
    $b = New-Object System.Windows.Forms.Button
    $b.SetBounds(60, $top, 440, 80)
    $b.Text = $text
    $b.FlatStyle = 'Flat'
    $b.BackColor = $color
    $b.ForeColor = [System.Drawing.Color]::White
    $b.Font = New-Object System.Drawing.Font('Segoe UI', 17, [System.Drawing.FontStyle]::Bold)
    $form.Controls.Add($b)
    $b
}
$bradButton  = New-BigButton 'Send to Brad'              255 ([System.Drawing.Color]::FromArgb(30, 140, 80))
$fixButton   = New-BigButton "Run Brad's fix"            350 ([System.Drawing.Color]::FromArgb(200, 120, 20))
$fixButton.Visible = $false
$closeButton = New-BigButton 'Close'                      0   ([System.Drawing.Color]::Gray)
$closeButton.SetBounds(180, 360, 200, 55)
$versionLabel = New-Object System.Windows.Forms.Label
$versionLabel.SetBounds(400, 445, 155, 20)
$versionLabel.Font = New-Object System.Drawing.Font('Segoe UI', 8)
$versionLabel.ForeColor = [System.Drawing.Color]::Gray
$versionLabel.Text = "version $Version"
$form.Controls.Add($versionLabel)

$script:report = $null
function Get-CachedReport {
    if (-not $script:report) {
        $label.Text = "Checking your computer...`r`nThis can take up to a minute."
        $form.Cursor = 'WaitCursor'
        $form.Refresh()
        $script:report = Get-Report
        $form.Cursor = 'Default'
    }
    $script:report
}

# A waiting fix from Brad gets its own orange button.
$script:fix = $null
$form.Add_Shown({
    $form.Refresh()
    try { $req = Get-Request } catch { $req = $null }
    if ($req -and $req.Kind -eq 'fix') {
        $script:fix = $req
        $form.ClientSize = New-Object System.Drawing.Size(560, 565)
        $closeButton.Top = 455
        $versionLabel.Top = 540
        $fixButton.Visible = $true
        $label.Text = "Brad has a fix ready:`r`n$($req.Title)`r`nPress the orange button to run it."
    }
})

$fixButton.Add_Click({
    $label.Text = "Running Brad's fix...`r`nPlease wait, this can take a few minutes."
    $form.Cursor = 'WaitCursor'
    $form.Refresh()
    try {
        Invoke-Request $script:fix
        $label.Text = "Done! Brad will see how it went."
    } catch {
        $label.Text = "The fix ran, but the result couldn't be sent.`r`nPlease tell Brad."
    }
    $form.Cursor = 'Default'
    $fixButton.Enabled = $false
})

$script:queued = $null
$bradButton.Add_Click({
    # Saved before the slow check, so closing the window now can't lose the message.
    $script:queued = try { Save-ToOutbox $note.Text } catch { $null }
    $script:queuedText = $note.Text
    $report = Get-CachedReport
    $label.Text = 'Sending to Brad...'
    $form.Refresh()
    try {
        Send-ToBrad $note.Text $report (Get-HistoryText)
        if ($script:queued) { Remove-Item $script:queued -ErrorAction SilentlyContinue }
        $label.Text = "Sent! Brad has your report.`r`nHe will get back to you."
    } catch {
        # Upload failed (no internet, setup problem): fall back to an email they send themselves.
        $text = "What's going wrong: $($note.Text)`r`n`r`n$report`r`n`r`n(Upload failed: $($_.Exception.Message))"
        Set-Content -Path (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Computer report for Brad.txt') -Value $text -Encoding UTF8
        Set-Clipboard -Value $text
        $subject = [uri]::EscapeDataString('Computer help report')
        $body = [uri]::EscapeDataString("Hi Brad,`r`n`r`n(Click here and press Ctrl + V to paste the report.)`r`n`r`n")
        Start-Process "mailto:$($cfg.bradEmail)?subject=$subject&body=$body"
        $label.Text = "Couldn't send it by itself.`r`nAn email is opening: click in it, press Ctrl + V, then Send.`r`n(The report is also on your desktop.)"
    }
})

$closeButton.Add_Click({ $form.Close() })

# Typed something but closed without pressing Send: the recorder sends it.
$form.Add_FormClosing({
    if ("$($note.Text)".Trim() -and $note.Text -ne $script:queuedText) { try { Save-ToOutbox $note.Text | Out-Null } catch { } }
})

[void]$form.ShowDialog()
# end-of-computer-help
# signature: FRxANYUzU6u1iN1mQ8VKBuPTHtWxwwDRvSBFi4MDl9e1EqvLNwavrMnBKr09Kj3+QGI7IEuhIAhW1innG2BhoEeScJmaWAcoPQo4z/3En8q9JmfVM1OxWRn8EmUTf2pGqqbtKqSLl1ElsRjFfeFQRqo6gh/on/stHMLvoCz02F9TqoUO7WNR0fJ1nRLrTJg/WggXxv5AKMyZBEKRivW7vcpMTl+hAkgRL28WNwPMoU0/6D6Ox37B6+40SaJI6gnF95XRBgO6GMHSjrTnzG9ocOGnNE2guINqxe3fZlx9hfQu/xtOHLr9qNut2+qGm0lHS+PzCrwDfiO0gv70DEGn0B7C2bL0XRCy9v0xgdXX2CfT2InNoTualJsVluZvF1+4AJOz0Hm/tzJUoQHVX6wzbCCgkQKFjxYLfvSwDbVbBLIu5Ah1/F1kl+QskHUI9hwCKecXbvPcotdVUR+vaQmz5KWrqsAvm1bCKyan+WtjUQhyJO5+KhJzfiJvL2uiJXg6

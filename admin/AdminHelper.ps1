# Computer Help Admin: the elevated helper. The task "Computer Help Admin" runs it as SYSTEM
# every 15 minutes and at start-up, so no window can ever show.
# It runs only actions listed in the signed manifest admin/<pc>/manifest.txt. The manifest is signed with
# the admin key, not the ComputerHelp.ps1 key. Each action is checked for its SHA-256, a rising version,
# the expiry date, the PC id and its tier.
# There is no remote shell and no self-update: a new helper needs a visit (Install-Admin.ps1).
# Files live in C:\ProgramData\ComputerHelpAdmin. Only SYSTEM and Administrators can change them.
# The off switch: off\stop.txt (the desktop icon writes it), or "disabled": true in the signed manifest.
param([string]$Root = $PSScriptRoot)

$HelperVersion = '1'
$cfg       = Get-Content (Join-Path $Root 'config.json') -Raw | ConvertFrom-Json
$StateFile = Join-Path $Root 'state.json'
$LogFile   = Join-Path $Root 'log.txt'
$Pending   = Join-Path $Root 'pending'
$RunDir    = Join-Path $Root 'run'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Web.Extensions

function Log($text) {
    Add-Content $LogFile "$(Get-Date -Format s) $text"
    if ((Get-Item $LogFile).Length -gt 200KB) { $all = @(Get-Content $LogFile); Set-Content $LogFile $all[-1500..-1] }
}

function Hide-Names($text) {
    if ($env:COMPUTERNAME.Length -ge 3) { $text = $text -replace [regex]::Escape($env:COMPUTERNAME), '<name>' }
    $text
}

# ---- Uploads go through pending\ so a failed upload is retried on the next run ----
# ConvertTo-Json in Windows PowerShell 5.1 stops at 2 MB, so the serializer is called directly.
# Files ride in the "history" field: the Drive script saves it as "<report> history.csv" and never emails it
# (the deployed script emails every report and fails on bodies over about 200 KB, 11-26).
function Add-Upload($note, $report, $files) {
    $data = @{ key = $cfg.key; who = "$($cfg.who) admin"; id = $cfg.pc; version = "admin $HelperVersion"
               note = "$note"; report = [string]$report; quiet = $true }
    if ($files) { $data.history = [string]$files }
    $js = New-Object Web.Script.Serialization.JavaScriptSerializer
    $js.MaxJsonLength = [int]::MaxValue
    $name = '{0:yyyyMMdd-HHmmss-fff}-{1}.json' -f (Get-Date), (Get-Random -Maximum 100000)
    [IO.File]::WriteAllText((Join-Path $Pending $name), $js.Serialize($data))
}

function Send-Pending {
    foreach ($f in @(Get-ChildItem $Pending -Filter *.json -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($f.LastWriteTime -lt (Get-Date).AddDays(-7)) { Log "upload dropped after 7 days: $($f.Name)"; Remove-Item $f.FullName; continue }
        # Test installs only: keep the upload in sent-test\ instead of sending it.
        if ($cfg.noUpload) { New-Item -ItemType Directory (Join-Path $Root 'sent-test') -Force | Out-Null; Move-Item $f.FullName (Join-Path $Root 'sent-test') -Force; continue }
        try {
            $answer = Invoke-RestMethod -Uri $cfg.uploadUrl -Method Post -TimeoutSec 300 -ContentType 'application/json; charset=utf-8' `
                -Body ([IO.File]::ReadAllBytes($f.FullName))
            if ("$answer".Trim() -ne 'ok') { throw "server answered: $answer" }
            Remove-Item $f.FullName
            Log "uploaded $($f.Name) ($([math]::Round($f.Length / 1KB)) KB)"
        } catch { Log "upload failed, retry next run: $($f.Name): $($_.Exception.Message)"; break }
    }
}

# ---- State: last manifest seq, last version run per action, refusals already reported today ----
function Get-State {
    $s = if (Test-Path $StateFile) { try { Get-Content $StateFile -Raw | ConvertFrom-Json } catch { $null } }
    if (-not $s) { $s = [pscustomobject]@{ seq = 0; done = [pscustomobject]@{}; refused = [pscustomobject]@{} } }
    $s
}
function Save-State($s) { $s | ConvertTo-Json -Depth 4 | Set-Content "$StateFile.tmp"; Move-Item "$StateFile.tmp" $StateFile -Force }
function Set-Prop($obj, $name, $value) { $obj | Add-Member -NotePropertyName $name -NotePropertyValue $value -Force }

# A refusal is logged every time but sent to Brad at most once a day per reason.
function Refuse($state, $reason) {
    Log "REFUSED: $reason"
    $today = Get-Date -Format 'yyyy-MM-dd'
    if ("$($state.refused.$reason)" -ne $today) {
        Set-Prop $state.refused $reason $today
        Add-Upload "Admin helper refused: $reason" "The admin helper refused to run: $reason`r`nNothing was run. Log: $LogFile"
    }
}

function Stop-Helper($why) {
    Log "switched off: $why"
    try { Disable-ScheduledTask -TaskName $cfg.taskName -ErrorAction Stop | Out-Null; $done = 'The task is now disabled.' }
    catch { $done = "Could not disable the task: $($_.Exception.Message)" }
    Add-Upload "Admin helper switched off ($why)" "The admin helper was switched off: $why.`r`n$done`r`nTo turn it back on: delete off\stop.txt (if there) and enable the task '$($cfg.taskName)' as admin."
    Send-Pending
}

# ---- Remote files (raw GitHub; a local folder in test installs) ----
function Get-Remote($rel) {
    if ($cfg.repoRaw -match '^https://') {
        $c = (Invoke-WebRequest "$($cfg.repoRaw)/$rel" -UseBasicParsing -TimeoutSec 30).Content
        if ($c -is [byte[]]) { $c = [Text.Encoding]::UTF8.GetString($c) }
    } else { $c = [IO.File]::ReadAllText((Join-Path $cfg.repoRaw $rel)) }
    "$c" -replace "`r", ''
}

# Returns the text without its signature line if the admin key signed it, otherwise $null.
function Get-SignedBody($text) {
    $m = [regex]::Match($text, '(?s)^(.*\n)# signature: ([A-Za-z0-9+/=]+)\s*$')
    if (-not $m.Success) { return $null }
    $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
    $rsa.FromXmlString($cfg.publicKey)
    try {
        if ($rsa.VerifyData([Text.Encoding]::UTF8.GetBytes($m.Groups[1].Value), 'SHA256', [Convert]::FromBase64String($m.Groups[2].Value))) { return $m.Groups[1].Value }
    } catch { }
    $null
}

function Get-Sha256($text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text)) | ForEach-Object { $_.ToString('x2') })
}

# Runs one checked action in its own hidden PowerShell (10 minutes at most) and returns its text.
# The action may leave files in its out folder; they are moved to run\files for Send-Files.
function Invoke-Action($a, $code) {
    $file = Join-Path $RunDir "$($a.name).ps1"
    $out  = Join-Path $RunDir "out-$($a.name)"
    if (Test-Path $out) { Remove-Item $out -Recurse -Force }
    New-Item -ItemType Directory $out -Force | Out-Null
    [IO.File]::WriteAllText($file, $code)
    $job = Start-Job -FilePath $file -ArgumentList $out
    $finished = Wait-Job $job -Timeout 600
    $text = Receive-Job $job 2>&1 | Out-String -Width 250
    if (-not $finished) { Stop-Job $job; $text += "`r`n(stopped after 10 minutes)" }
    $state = $job.State
    Remove-Job $job -Force
    $files = Join-Path $RunDir 'files'
    New-Item -ItemType Directory $files -Force | Out-Null
    foreach ($f in @(Get-ChildItem $out -File)) { Move-Item $f.FullName (Join-Path $files "$($a.name)-$($f.Name)") -Force }
    Remove-Item $out -Recurse -Force
    Log "ran $($a.name) v$($a.version): $state, $($text.Length) chars"
    Hide-Names "== $($a.name) v$($a.version) ($state) ==`r`n$text"
}

# Packs run\files into uploads of at most about 8 MB (base64), one note listing what is inside.
function Send-Files {
    $dir = Join-Path $RunDir 'files'
    $batch = @(); $size = 0
    $all = @(Get-ChildItem $dir -File -ErrorAction SilentlyContinue | Sort-Object Name)
    for ($i = 0; $i -le $all.Count; $i++) {
        $f = if ($i -lt $all.Count) { $all[$i] } else { $null }
        if ($batch -and (-not $f -or $size + $f.Length -gt 6MB)) {
            $parts = foreach ($b in $batch) { "=== file $($b.Name) $($b.Length) bytes base64 ===`n$([Convert]::ToBase64String([IO.File]::ReadAllBytes($b.FullName)))`n" }
            $list = ($batch | ForEach-Object { "$($_.Name) ($([math]::Round($_.Length / 1KB)) KB)" }) -join ', '
            Add-Upload "Admin files: $list" "Files from the admin helper, base64 in the history.csv saved next to this report: $list" (-join $parts)
            $batch = @(); $size = 0
        }
        if (-not $f) { break }
        if ($f.Length -gt 6MB) { Add-Upload "Admin file skipped: $($f.Name)" "$($f.Name) is $([math]::Round($f.Length / 1MB, 1)) MB, over the 6 MB limit." }
        else { $batch += $f; $size += $f.Length }
    }
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
}

# ---- One run ----
foreach ($d in $Pending, $RunDir) { if (-not (Test-Path $d)) { New-Item -ItemType Directory $d -Force | Out-Null } }
Log "start (helper $HelperVersion)"
$stop = Join-Path $Root 'off\stop.txt'
# Only the file's presence counts: users can write to off\, so its content is never read.
if (Test-Path $stop) {
    Stop-Helper "the off switch on the desktop (stop.txt dated $('{0:yyyy-MM-dd HH:mm}' -f (Get-Item $stop).LastWriteTime))"
    Log 'end'
    return
}
$state = Get-State
try {
    $text = Get-Remote "admin/$($cfg.pc)/manifest.txt"
} catch {
    # Offline or GitHub down is not a refusal: try again next run.
    Log "manifest not reachable: $($_.Exception.Message)"
    Send-Pending; Log 'end'; return
}
$body = Get-SignedBody $text
$man = if ($body) { try { $body | ConvertFrom-Json } catch { $null } }
if (-not $man) { Refuse $state 'manifest signature not valid' }
elseif ($man.pc -ne $cfg.pc) { Refuse $state "manifest is for another PC ($($man.pc))" }
elseif ([datetime]::ParseExact("$($man.expires)", 'yyyy-MM-dd', $null) -lt (Get-Date).Date) { Refuse $state "manifest expired on $($man.expires)" }
elseif ([int]$man.seq -lt [int]$state.seq) { Refuse $state "older manifest (seq $($man.seq) after $($state.seq))" }
elseif ($man.disabled) {
    $state.seq = [int]$man.seq; Save-State $state
    Stop-Helper 'Brad (signed off switch in the manifest)'
    Log 'end'; return
} else {
    $state.seq = [int]$man.seq
    $texts = @()
    foreach ($a in @($man.actions)) {
        $name = "$($a.name)"
        if ($name -notmatch '^[a-z0-9-]+$') { Refuse $state "bad action name '$name'"; continue }
        if ([int]$a.version -le [int]$state.done.$name) { continue }
        if ([int]$a.tier -notin 1, 2, 3) { Refuse $state "action $name has unknown tier $($a.tier)"; continue }
        if ([int]$a.tier -eq 3 -and "$($a.approved)" -notmatch '^\d{4}-\d{2}-\d{2}$') { Refuse $state "tier 3 action $name has no approval date"; continue }
        try { $code = Get-Remote "admin/actions/$name.ps1" } catch { Log "action $name not reachable: $($_.Exception.Message)"; continue }
        if ((Get-Sha256 $code) -ne "$($a.sha256)".ToLower()) { Refuse $state "action $name does not match its hash"; continue }
        # Marked done first, so an action that crashes the helper can never run over and over.
        Set-Prop $state.done $name ([int]$a.version)
        Save-State $state
        try { $texts += Invoke-Action $a $code } catch { Log "action $name failed: $($_.Exception.Message)"; $texts += "== $name v$($a.version) FAILED ==`r`n$($_.Exception.Message)" }
    }
    # One report per run (each report is also emailed), then the files.
    if ($texts) {
        $note = "Admin checks: $(($texts | ForEach-Object { [regex]::Match($_, '^== (.+?) ==').Groups[1].Value }) -join ', ')"
        $all = $texts -join "`r`n"
        # Over the email limit: a shortened report, the whole text in history.csv.
        if ($all.Length -gt 150000) { Add-Upload $note ($all.Substring(0, 100000) + "`r`n(cut here; the whole text is in the history.csv next to this report)") $all }
        else { Add-Upload $note $all }
    }
    Send-Files
}
Save-State $state
Send-Pending
Log 'end'

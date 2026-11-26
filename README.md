# Computer Help

A one-button support tool for family and friends' Windows PCs. They press **Send to Brad** and a read-only report of their PC goes to Brad's Google Drive and email.

## How it works

- **Desktop icon** runs `Launcher.ps1`. The launcher fetches the newest `ComputerHelp.ps1` from this repo, keeps it only if it carries Brad's signature, then runs it.
- **Recorder:** a hidden task runs `ComputerHelp.ps1 -Record` every 5 minutes. It logs CPU, memory, disk, the busiest programs and the internet state to `history.csv`, keeping 14 days.
- **Daily log (trial until 2026-11-28):** about once a day (22 hours or more apart, retried after 30 minutes if the upload fails) the recorder sends a technical report plus the 14-day history, with no click. It leaves out the list of recently saved files and the printers. To extend or stop it, change `$DailyUntil`, bump `$Version` and sign.
- **Brad's checks and fixes:** `requests/<id>.ps1` is a signed script for one PC.
  - A `check` runs by itself on the next recorder run.
  - A `fix` shows an orange button and waits for a click.
  - Each one runs once per request id, and its output is sent to Brad.
  - Brad prefers fixes to run silently too (a popup looks like a virus to them), so most fixes go out as `check`. Anything they would notice (closing a program, a restart) waits until Brad has called them.
- **Reports** go to a Google Apps Script web app (`apps-script/Code.gs`) in Brad's account, which saves them in the Drive folder "Computer Help reports" and emails Brad.

## Files on each PC

All files live in `%LOCALAPPDATA%\ComputerHelp`:

- `ComputerHelp.ps1`
- `Launcher.ps1` (written by `ComputerHelp.ps1`)
- `config.json` (local only, never in this repo)
- `history.csv` (every 5 minutes: processor, memory, disk, busiest programs, internet and Wi-Fi, Edge processes/memory/pages/start time/version, answer time of login.live.com and outlook.live.com, minutes since start-up)
- `snapshot.json` and `changes.csv` (programs and Edge extensions added, removed or changed since the last sample)
- `requests-done.txt`

## Changing anything

1. Edit `ComputerHelp.ps1` and bump `$Version`.
2. Run `powershell -ExecutionPolicy Bypass -File tools\Sign.ps1 ComputerHelp.ps1`.
3. Commit and push.

Unsigned or tampered files are ignored by every PC, so a forgotten signature fails safe.

The private key is in `C:\claude-pc\computer-help-keys` on Brad's PC, never in git. Without it no PC accepts updates; the only fix would be a reinstall.

## A request

```powershell
# request-id: 2026-11-10-printer-1
# kind: check
# title: Look at why the printer won't print
Get-Printer | Format-List *
```

Save it as `requests/<id>.ps1`, sign it with `tools\Sign.ps1`, then commit and push. A new id means it runs again.

## Admin helper (janas-parents, installed 2026-11-26)

For checks that need admin rights. One scheduled task "Computer Help Admin" runs `admin/AdminHelper.ps1` as SYSTEM every 15 minutes and at start-up, from `C:\ProgramData\ComputerHelpAdmin` (only SYSTEM and Administrators can change it).

- It runs only the actions listed in `admin/<pc>/manifest.txt`. That file is signed with a separate admin key (`computer-help-keys\admin-signing.dpapi`, readable only by Brad's Windows account).
- Each action `admin/actions/<name>.ps1` is checked for its SHA-256, a rising version, the manifest expiry and seq, the PC id, and its tier. Tier 3 also needs an approved date.
- The helper never updates itself: changing it needs a visit.
- Changing actions:
  1. Edit an action and bump its `# version:`.
  2. List it in `admin/<pc>/plan.json`.
  3. Run `C:\Python314\python.exe C:\Claude\bin\ch-admin-publish.py` (no arguments). It hashes, signs, commits `admin/` and pushes.
- The manifest expires after 45 days, so re-run the tool at least monthly. An expired manifest stops all runs.
- Reports arrive as "<who> admin" in the Drive folder. Files (minidumps, sleep study) are base64 in the matching "history.csv".
- **Off switch:** the desktop icon "Stop Computer Help Admin" (no admin prompt) or `"disabled": true` in plan.json. Either one disables the task on its next run.
- **Uninstall:** Settings > Apps > "Computer Help Admin (Brad)".
- **Install:** `tools\Build-AdminRequest.ps1 -Pc <id> -Id <new id>` builds a fix request with the setup files inside. Sign it with `Sign.ps1`, then press the orange button on their PC (one admin prompt). It tests the off switch and the uninstall before it reports success.

## Adding a PC

```powershell
powershell -ExecutionPolicy Bypass -File tools\New-Install.ps1 -Id <id> -Who "<Name>" [-RecordMinutes 10]
```

This builds `installers\<id>.zip`, using the shared upload URL, key and email from `C:\claude-pc\computer-help-keys\shared.json`.

- The person's config is saved as `config-<id>.json`. Configs and zips are never in git.
- Later rebuilds need only `-Id`.
- Rebuild right before installing, so the zip has the newest version.

On their PC: Extract All, double-click `Install.cmd` (not as admin), then press Send to Brad once. Delete the zip afterwards, because it contains the upload key.

People so far:

- `janas-parents` (installed 2026-11-07)
- `sheila`: config ready, not installed. 10-minute recorder because her PC is old.

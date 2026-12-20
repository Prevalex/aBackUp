# aBackUp

aBackUp mirrors Windows folders to a local or removable drive. It writes a
summary and a standalone PowerShell restore script for each profile. You can
restore to another PC even when the drive letters change.

Requires **Windows PowerShell 5.1 or PowerShell 7** and the Robocopy utility
included with Windows. You can start with the default Windows folders or
choose your own in a UTF-8 `.MyF` file.

> **A mirror keeps one current copy.** When a file disappears from a source
> folder, the next backup deletes it from that folder's mirror. Dated logs
> record previous runs, but they cannot recover deleted files. Always preview
> with `-WhatIf` and check the destination drive before you write.

## Install or update

Open PowerShell as a regular user. The following command downloads and
immediately runs [get.ps1](https://github.com/Prevalex/aBackUp/blob/main/get.ps1)
from the moving `main` branch. Run it only if you trust the repository.

```powershell
irm https://github.com/prevalex/abackup/raw/main/get.ps1 | iex
```

Run the same command to update the default installation. Check the version
and preview a backup, replacing `E:` with your backup drive or an existing folder.

```powershell
aBackUp -V
aBackUp E: -WhatIf
```

The installer places `aBackUp.ps1`, `aBackUp.cmd` and `aBackUp.LICENSE.txt`
in the selected folder. It never searches `PATH` for a copy to update.

| Options | Installation folder | Add to user `PATH` |
| --- | --- | --- |
| No folder specified | `%LOCALAPPDATA%\Programs\aBackUp` | Yes |
| `-InstallDir 'D:\Tools\aBackUp'` | `D:\Tools\aBackUp` | No |
| `-InstallDir 'D:\Tools\aBackUp' -AddToPath` | `D:\Tools\aBackUp` | Yes |

The new `PATH` entry works in the current PowerShell session. Sign out of
Windows and back in for other applications. If several copies exist, use
`Get-Command aBackUp -All` to see which one runs. You can always call a
specific copy with `& 'D:\Tools\aBackUp\aBackUp.cmd' -Version`.

### Choose a folder or preview an update

Use the same `-InstallDir` each time you update a custom installation.
This example uses a [pinned loader](https://github.com/Prevalex/aBackUp/blob/ff2e9a31438d4a5942ef8bf9a1fb6926e54c1bd5/install.ps1)
and still selects the latest stable release.

```powershell
$url = 'https://raw.githubusercontent.com/Prevalex/aBackUp/ff2e9a31438d4a5942ef8bf9a1fb6926e54c1bd5/install.ps1'
$install = [scriptblock]::Create((Invoke-RestMethod -UseBasicParsing -Uri $url))
& $install -InstallDir 'D:\Tools\aBackUp' -Update -WhatIf
```

Remove `-WhatIf` to install or update. Add `-AddToPath` to register a custom
folder. To skip registration for the default folder, use
`& $install -Update -AddToPath:$false`. Existing `PATH` entries stay in place.

The online loader checks the release ZIP against the SHA-256 digest from
GitHub. Before upgrading, it also downloads the installed release to check
for local edits. An automatic update stops if the installed version is newer
or the program files have changed. To deliberately replace those files,
specify the exact folder and use `-Force` in place of `-Update`. Your `.MyF`
profiles and scheduled tasks stay untouched. Git and the GitHub CLI are optional.

### Install from a ZIP or run a portable copy

Download the Windows ZIP and its `.sha256` file from
[GitHub Releases](https://github.com/Prevalex/aBackUp/releases/latest).
Open PowerShell in the download folder. For version 0.1.1, verify the archive
before unblocking or extracting it.

```powershell
$zip = '.\aBackUp-0.1.1-windows.zip'
$expected = (Get-Content -LiteralPath "$zip.sha256" -Raw).Split(' ')[0]
if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $expected) {
    throw 'ZIP checksum mismatch. Stop the installation.'
}
Unblock-File -LiteralPath $zip
Expand-Archive -LiteralPath $zip -DestinationPath .\aBackUp-0.1.1
Set-Location .\aBackUp-0.1.1
```

Run `.\aBackUp.cmd -V` directly from this folder for a portable copy.
To install, run `.\Install-aBackUp.ps1`. The folder and `PATH` options above
apply to both installers. For a manual upgrade, extract the new ZIP to a
fresh folder, then run its installer with `-Force` and your original folder options.

Both methods require permission to run local PowerShell scripts. If Windows
blocks a script, check `Get-ExecutionPolicy -List`. On a personal PC with
`Restricted` in effect, you can allow local scripts for your account with
`Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned`.
The installer leaves execution policies unchanged.

## Back up folders

For a first backup of just one folder, save a file named `Work.MyF` in the
current directory. Use an existing source folder and a short name for its mirror.

```ini
Projects=D:\Projects
```

Preview the commands first. Check the drive letter, volume label and both
paths. The second command **writes the mirror** using `Robocopy /MIR`.

```powershell
aBackUp E: -Profile .\Work.MyF -WhatIf
aBackUp E: -Profile .\Work.MyF
```

The mirror in this example is `E:\aBackUp\Files\<computer>\<user>\Projects`.
Use a destination outside the source tree. `-WhatIf` builds the plan without
elevation, disk health checks, copying or writing logs. A successful preview
does not guarantee every file will be readable during a real run.

### Profiles and Windows folders

Without `-Profile`, the `Default` job reads these optional files in order.

1. `Any.Any.MyF`
2. `<computer>.Any.MyF`
3. `<computer>.<user>.MyF`

Set the profile directory with `-ConfigRoot`. Otherwise aBackUp uses the
`.USR` environment variable, then the folder containing `aBackUp.ps1`.
Each UTF-8 line defines one item. Later definitions of the same name win.
Use `_` to exclude a folder, including a Windows folder.

```ini
# Paths may contain spaces and environment variables.
Projects=D:\Projects
Stamps="%APPDATA%\Adobe\Acrobat\DC\Stamps"
My Music=_
```

The default job fills in missing folder names from Windows **User Shell Folders**.
It also copies `Bookmarks` and `History` from the Default profiles of Chrome
and Edge. Missing browser files count as copy errors. Use a custom profile
to back up only your chosen folders.

```powershell
aBackUp E: -WhatIf
aBackUp E: -Profile KEEPER -WhatIf
aBackUp E: -IncludeDefault -Profile KEEPER -WhatIf
```

The second command reads only `KEEPER.MyF`. The third runs Default first,
then KEEPER. Supply a full path or a file name with or without `.MyF`.
A bare name is resolved in the current directory before the profile directory.
Use unique mirror names across profiles. `Default` is a reserved profile name
and `Browsers` is a reserved item name.

### Options and results

Run `aBackUp -Help` for details. The CMD launcher prefers PowerShell 7 and
falls back to Windows PowerShell 5.1. With no arguments or `/?` it shows help.

| PowerShell option | Legacy switch | Effect |
| --- | --- | --- |
| `-WhatIf` | `/D` | Preview only |
| `-Profile KEEPER` | `/F KEEPER` | Select a custom profile |
| `-NoElevation` | `/NA` | Skip the elevation prompt |
| `-SkipDiskCheck` | `/NC` | Skip volume checks and chkdsk |
| `-ExcludeSystem` | `/S-` | Exclude system files from folder mirrors |
| `-ExcludeHidden` | `/H-` | Exclude hidden files from folder mirrors |

Without administrator rights aBackUp skips disk checks and omits Robocopy
backup mode (`/B`). By default a real run asks for elevation when needed.

| Exit code | Meaning |
| --- | --- |
| `0` | All jobs succeeded. Robocopy codes 0 through 7 count as success. |
| `1` | At least one copy or report failed. Check the profile summaries. |
| `2` | Setup failed, for example because the destination was unavailable or mirror names conflicted. |

Each profile writes `aBackUp.<profile>.RC.log` and `aRestore.<profile>.ps1`
next to the mirrors. The default paths for a backup to `E:` are below.

| Contents | Location |
| --- | --- |
| Mirrors, latest summaries and restore scripts | `E:\aBackUp\Files\<computer>\<user>` |
| Per-run summaries, restore scripts and Robocopy reports | `E:\aBackUp\Logs\<computer>\<run>` |
| Local copy of each run's reports and restore script | `<log root>\aBackUp\<volume label>\<run>` |

The log root comes from `-LogRoot`, then the `.LOGS` environment variable,
then `%LOCALAPPDATA%\aLOGS`. An unlabeled drive uses its letter.
aBackUp writes its own messages and summaries in English. Windows, PowerShell
and Robocopy can report diagnostics in the system language.

## Restore on another computer

The generated restore script runs without aBackUp or the original profiles.
Suppose the backup drive now appears as `B:`. Point `-From` at the original
user's backup folder on that drive. Running the script alone lists the items
and their `Success` status. The last command below previews one folder.

```powershell
$from = 'B:\aBackUp\Files\OLDPC\alex'
$restore = Join-Path $from 'aRestore.Default.ps1'
& $restore
& $restore -From $from -Name Personal -To 'E:\Documents'
```

Choose an item listed with `Success=True`. For a folder, `-To` names the exact
destination folder. For a single file, include the destination file name.
Review the preview and add `-Apply` when ready to write.

```powershell
& $restore -From $from -Name Personal -To 'E:\Documents' -Apply
```

**Restore can overwrite matching files.** By default, extra files survive.
Only `-Apply -Mirror` deletes extra files in restored folders. For a first
restore, use an empty destination.

For several items, map every original drive to a new root. If the backup
lists `Projects` from `D:\Projects` and `Personal` from `C:\Users\alex\Documents`,
this preview targets `E:\Projects` and `F:\OldC\Users\alex\Documents`.

```powershell
$map = @{ 'D:' = 'E:'; 'C:' = 'F:\OldC' }
& $restore -From $from -Name Projects,Personal -DriveMap $map
```

Use `-All` instead of `-Name` for the whole profile. If any selected item failed
during backup, the restore stops before writing. Select successful items
individually. On the original PC under the original account, you can choose
`-OriginalPaths` instead of `-To` or `-DriveMap`. Always supply `-From`.

### Why restore paths are explicit

Since December 17, 2026, each generated script records paths relative to the
mirror, original paths and copy results. Drive letters can change and volume
labels can be ambiguous. The user supplies the current roots so the script
can preserve the original folder layout without guessing where to write.
Revisit this design if the mirror layout changes or versioned backups are added.

## Source checkout and tests

The current `aBackUp.cmd` runs the adjacent `aBackUp.ps1`. Run
`.\aBackUp.cmd E: -WhatIf` from the checkout to test that copy.
**Do not run the archived `ARC\aBackUp.cmd` for a preview.** It ignores
`-WhatIf` and can start a real mirror operation.

Run these scripts from the repository root in either supported PowerShell.
They use temporary folders. The installer tests simulate GitHub releases.
The backup tests lock a file deliberately, so a Robocopy error is expected.
Check the test process exit code for the final result.

```powershell
.\tests\install.Tests.ps1
.\tests\aBackUp.Tests.ps1
```

<details>
<summary>Example scheduled deployment on MISLAND</summary>

The repository includes a machine-specific `aBackUp.Task.ps1` that is excluded
from the release ZIP. The installed launcher in `C:\USR\CMD` uses the scripts
in `C:\USR\CMD\PS1`. A checkout does not update those files automatically.
The `\MISLAND\` tasks run as `preva` with highest privileges using PowerShell 7.

| Task | Schedule | Drive | Profiles |
| --- | --- | --- | --- |
| aBackUper | Daily at 22:00 | A: | Default, KEEPER |
| pBackUper | Last Sunday of the month at 12:00, up to one minute later | I: | Default, KEEPER, SNAPGIT |

Task Scheduler calls `C:\Program Files\PowerShell\7\pwsh.exe` with
`-NoProfile -File "C:\USR\CMD\PS1\aBackUp.Task.ps1" -TaskName <task>`.
When `I:` is missing, pBackUper checks the WD Unlocker volume label and the
utility signature on `H:` before starting it. It waits up to ten seconds for
the drive. Summaries open in Notepad. The combined result appears in Task
Scheduler and `D:\aLOGS\<task>.log`.

The local wrappers `C:\USR\CMD\SCH\aBackUper.cmd` and
`C:\USR\CMD\SCH\pBackUper.cmd` accept `-WhatIf` to preview without writing
logs, opening reports or starting WD Unlocker. Avoid overlapping runs.

</details>

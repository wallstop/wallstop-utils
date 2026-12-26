# Backup host-state recovery runbook

Use this runbook when `Scripts/Backup.ps1` reports a PowerShell profile
portability failure or a missing Komorebi source file. The backup checks are
intentionally fail-closed: do not bypass them with `--no-verify`, by editing the
error text, or by copying a different machine's snapshot.

Run these commands from the repository root in an elevated or normal Windows
PowerShell session as appropriate for the destination paths. `pwsh` is
preferred; use `powershell.exe` when PowerShell 7 is unavailable.

## Review a local backup

`Scripts/Backup.ps1` fast-forwards a checkout on `main` and verifies that its
commit matches `origin/main`. It runs the usual package updates and configuration
exports in a temporary detached worktree. Local edits to `Config/` stay in the
source checkout. If the upstream branch has advanced, the job saves managed
edits in a named stash and reapplies the exact saved commit, including the
index. It retains the stash for recovery. Review it with `git stash list`
before dropping a specific entry. Changes outside `Config/` fail preflight.

Each changed snapshot has its own local Git reference under
`refs/wallstop/backups/`. Snapshots stay local. A separate PR can share selected
preferences. These refs share this clone's object database. Losing the
clone also loses the snapshots. Keep a private copy on separate storage if
you need disaster recovery. Avoid mirror pushes and public bundles containing
these refs.

List snapshots and inspect the most recent one from the original checkout.

```powershell
git for-each-ref --sort=-refname --format="%(refname) %(subject)" refs/wallstop/backups/
$snapshot = git for-each-ref --sort=-refname --count=1 --format="%(refname)" refs/wallstop/backups/
if (-not $snapshot) { throw "No local snapshot found" }
git show --stat $snapshot
```

To export this snapshot, run `git bundle create <private-path> $snapshot` and
`git bundle verify <private-path>` with a new file outside the repository.
For manual publication, create a clean branch from `origin/main`. Review selected hunks
against the latest configuration, stage just the intended paths and open a PR.
Leave out local endpoints, permissions, identifiers, timestamps and diagnostics.
Never use the entire backup commit as the PR base.

If the old backup job left commits on `main`, inspect `git log origin/main..main`.
Preserve that history in a verified private bundle before reconciling the
checkout with the reviewed upstream branch. Do not push the backlog. A
`W_BACKUP_WORKTREE_RETAINED` warning gives the path to an incomplete worktree.
Inspect it with `git -C <path> status` and recover any needed edits before
removing the clean worktree with `git worktree remove <path>`.

## Automatic portable settings PRs

Enable this only on the source PC. In an opted-in Windows checkout, the usual
unattended backup pulls repository changes, saves the private snapshot, then
compares successful exports with the latest reviewed files. Sync never applies a
repository setting to the desktop or shell. The existing package updates and
Komorebi restart are still part of the backup job.

Use a clean checkout of `main`, PowerShell 7.5 or newer, Git with the repository
hooks, and a non-interactive GitHub CLI login with permission to push a branch,
create PRs and request auto-merge. Check `gh auth status` under the scheduled
account. Fetch and push must use the same GitHub origin. The repository needs
squash auto-merge, the GitHub Actions `Validation summary` required on `main`
and a policy allowing merge without human approval. The script never bypasses
branch rules or changes them.

The following one-time setting allows this checkout to publish the selected
preferences **publicly** to `wallstop/wallstop-utils`. Other clones stay private.

```powershell
git config --local wallstop.portableSync wallstop/wallstop-utils
```

| Source | Automatic changes |
| --- | --- |
| Scoop | Package versions, held status and small removals from recognized public buckets. New names must exist in the bucket's anonymous GitHub index. Missing indexes defer additions. |
| whkd | Shortcut keys for existing simple `komorebic` commands. Commands and comments come from Git. |
| Windows Terminal | Selected display, copy, close and history preferences. Split actions and profiles stay under review. |
| PowerToys | Existing module switches, selected general options and boolean or bounded numeric values in the modules listed by `Write-PortableSettings`. |

Machine-specific Komorebi profiles, application paths, arbitrary text, scripts,
timestamps from the PC, credentials, telemetry and error reports stay out of
these PRs. Review executable changes such as AutoHotkey scripts separately.
Unrelated failed updates still report a failed job even if settings synced.
Failed exports supply no new public values. When a live PowerShell profile fails
its portability check, the opted-in job skips that export and leaves the profile
alone.

To preview a prepared export directory containing `Config/`, supply only the
steps that succeeded. Omitting `-Publish` lists paths without staging or pushing.

```powershell
$steps = @("ConfigBackup", "PowerToysBackup", "ScoopBackup", "WindowsTerminalBackup")
.\Scripts\Sync-PortableSettings.ps1 -SnapshotRoot $exportDirectory -SuccessfulSteps $steps
```

The job scans the selected files, checks staged bytes and commit ancestry, then
opens or reuses a PR for the exact result. It requests squash auto-merge for
that head and retries a failed or cancelled Script Quality run once per attempt.
After 30 minutes of polling, an outstanding request stays on GitHub. The next
run reconciles its local receipt (`git config --local --get wallstop.pendingPortableSync`).
It can close an obsolete PR only when its author, branch and head still match.
After verifying the merged files it fast-forwards a clean checkout. Local edits
are preserved. Identical exports need no PR.

To stop future publication, run `git config --local --unset wallstop.portableSync`.
An already queued GitHub auto-merge remains active until it merges or is cancelled.

## Reading failure reasons after an unattended run

A partial backup exits with a failure status. Its local commit names the
failed steps, and `Config/backup-step-failures.json` records their errors and
bounded output previews. Use the reference printed by the failing run.

```powershell
git show "${snapshot}:Config/backup-step-failures.json"
```

If a guard rejects the generated files, the run saves just the diagnostic
artifact when it passes the secret checks. `E_BACKUP_SNAPSHOT_REFRESH_FAILED`
means a managed AutoHotkey script could not be refreshed from its source.
`E_BACKUP_MANAGED_FILE_OVERSIZE` means a file exceeded the 95 MiB limit.
Remove the offending host file or add a targeted `.gitignore` rule for
machine-generated state. The artifact redacts known secret fields and
replaces suspicious previews with a placeholder. If patterns survive
redaction, the artifact is deleted.

## 1. Repair the PowerShell profile

Outside one-way sync, backups repair this failure automatically. When `PowershellBackup` finds
a drifted profile, it replaces it with the validated repository profile, keeps a
timestamped copy of the previous content beside it
(`*.pre-portability-repair-<timestamp>.bak`), and emits
`W_POWERSHELL_BACKUP_PROFILE_AUTOREPAIRED(<profile>)`. Review that backup if the
live profile contained custom commands that need to be merged manually.

The manual tool remains available when you want explicit control, for example to
repair a profile outside a backup run.

Preview the repair first. The default destination is the current user's
current-host profile, and preview mode does not write anything:

```powershell
pwsh -NoLogo -NoProfile -File .\Scripts\Powershell\Repair-PowerShellProfilePortability.ps1
```

Apply the repair only after confirming the destination. The script creates a
timestamped copy of the existing profile beside it, then replaces it with the
validated repository profile and validates the result:

```powershell
pwsh -NoLogo -NoProfile -File .\Scripts\Powershell\Repair-PowerShellProfilePortability.ps1 -Apply
```

To target a specific profile path:

```powershell
pwsh -NoLogo -NoProfile -File .\Scripts\Powershell\Repair-PowerShellProfilePortability.ps1 `
    -ProfilePath "$HOME\OneDrive\Documents\PowerShell\Microsoft.PowerShell_profile.ps1" `
    -Apply
```

This replaces the selected profile with the repository's guarded PSReadLine
profile. Review the timestamped backup if the live profile contained custom
commands that need to be merged manually. The same repair semantic is
single-sourced in `Scripts/Utils/Common/PSReadLineProfilePortabilityHelpers.ps1`
(`Restore-PowerShellProfileFromValidatedSource`) so the manual tool and the
backup self-heal can never drift apart.

## 2. Restore a Komorebi source profile

List the repository profiles and choose the intended machine profile. Do not
use `default` unless it is actually the desired host configuration:

```powershell
Get-ChildItem .\Config\Komorebi\profiles -Directory | Select-Object -ExpandProperty Name
```

Preview the selected profile restore:

```powershell
pwsh -NoLogo -NoProfile -File .\Scripts\Komorebi\Repair-KomorebiBackupSource.ps1 `
    -ProfileName workstation-42
```

Apply it only with the explicit `-Apply` switch. The existing transactional
restore helper validates all three JSON files and rolls back if replacement
fails:

```powershell
pwsh -NoLogo -NoProfile -File .\Scripts\Komorebi\Repair-KomorebiBackupSource.ps1 `
    -ProfileName workstation-42 `
    -Apply
```

Use `-UserProfileRoot` when Komorebi is configured under a deliberately
different user-profile directory. The selected repository profile must be
complete and valid; the remediation never falls back to another profile.

## 3. Verify and rerun the backup

After both repairs, run the backup in the same host context used by Task
Scheduler:

```powershell
pwsh -NoLogo -NoProfile -File .\Scripts\Backup.ps1 -Unattended
```

The expected result is zero failed backup steps. Confirm that generated Scoop
and PowerToys artifacts contain current embedded timestamps, then run the
repository validation/pre-commit workflow before publishing changes.

If either source check still fails, stop and investigate the reported path.
The repository must not silently substitute a stale profile or a different
machine's Komorebi configuration.

## Non-Windows hosts

`Config/.config` is a Windows host-state snapshot. `ConfigBackup.ps1` exits
successfully with a warning on Linux and macOS without modifying that snapshot;
run the backup on Windows when it needs to be refreshed. This prevents a
partial container or developer-environment `.config` directory from replacing
the Windows snapshot.

## AutoHotkey v2 on Windows

`Scripts/AutoHotKey` is the source for `window-control.ahk` and `komorebi-focus.ahk`.
Edit the sources and include their matching `Config/.config` copies in the same PR.
A Windows backup refreshes those two copies even if the machine lacks a script.
`W_AHK_PROFILE_DRIFT` means that a host copy differs. The host file remains in place.
Review those edits before restoring. Other AutoHotkey scripts stay opt-in.

Install AutoHotkey v2 through Scoop or the standard Windows installer, then run

```powershell
pwsh -NoProfile -File .\Scripts\AutoHotKey\AutoHotkeyRestore.ps1
```

The command checks source and snapshot bytes first. It saves changed local copies under
`%LOCALAPPDATA%\wallstop-utils\backups\AutoHotKey\<run-id>` before writing either file.
Use `-FilesOnly` for a file repair without changing startup. The normal Windows
`Scripts/Restore.ps1` also sets up sign-in. Existing sessions continue running.

Check `shell:startup` for **Komorebi Focus** and **Window Control**. An existing
**Start Window Control** scheduled task takes precedence if it runs the same script
with AutoHotkey v2 at your interactive logon. For `E_AHK_TASK_CONFLICT`, check the
account, trigger, executable and script in Task Scheduler before trying again.
If a shortcut conflicts, inspect its target and arguments. Move it aside only if it
is obsolete and run the command again. No binary shortcuts or account-specific launch
paths are stored in Git.

At the next sign-in the focus helper checks for a new `komorebi-hidden` window every
500 ms. It restores `HKCU\Control Panel\Desktop\ForegroundLockTimeout` only when
the live value is zero. An absent preference defaults to 200000 ms. An explicit
saved zero stays zero. Hover over the helper's tray icon to check its startup reading.
For rollback, exit the helper in the tray, remove its Startup shortcut, and copy
the saved file back if needed. The helper never writes the registry.

# wallstop-utils

Personal utility scripts and configuration backup system for Windows, macOS, and Linux.

## Overview

This repository contains scripts to backup and restore various application configurations across different operating systems.

## Supported Applications

| Application      | Windows | macOS | Linux |
| ---------------- | ------- | ----- | ----- |
| PowerShell       | ✅      | -     | -     |
| PowerToys        | ✅      | -     | -     |
| Windows Terminal | ✅      | -     | -     |
| AutoHotkey v2    | ✅      | -     | -     |
| Komorebi         | ✅      | -     | -     |
| Scoop            | ✅      | -     | -     |
| WezTerm          | -\*     | ✅    | ✅    |
| Homebrew         | -       | ✅    | -     |

\*WezTerm supports Windows, but backup/restore scripts are currently Linux/macOS only.

## AutoHotkey on Windows

All four scripts use the same AutoHotkey v2 installation. Install it once with
`scoop install extras/autohotkey` or update it with `scoop update autohotkey`.
The optional `AutoCenterFocus.ahk` and `DiscordToggleMute.ahk` scripts stay
disabled until you run them. If the launcher asks for v1, check for a stale
script copy and follow the recovery guide below.

The Windows restore installs two reviewed scripts in `$HOME/.config`. `window-control.ahk`
handles Win+Down and Win+Up. `komorebi-focus.ahk` restores the saved Windows foreground
timeout when Komorebi starts with a zero timeout. whkd still handles Alt+Arrow and
Alt+Shift+Arrow. The focus helper never activates a window or hooks the keyboard.

To restore just these scripts and their sign-in shortcuts, run
`pwsh -NoProfile -File Scripts/AutoHotKey/AutoHotkeyRestore.ps1`. Use `-FilesOnly` to
skip startup registration. The command keeps existing local edits in a separate
backup, respects the existing Window Control task, and starts no processes.
See [AutoHotkey recovery](docs/operator-runbooks/backup-host-state.md#autohotkey-v2-on-windows)
for verification and rollback.

## WezTerm Configuration

### Overview

[WezTerm](https://wezfurlong.org/wezterm/) is a GPU-accelerated cross-platform terminal emulator. This repository includes backup and restore scripts for WezTerm configuration.

### Configuration Location

WezTerm supports multiple configuration file locations:

| Location                        | Platform    | Priority      |
| ------------------------------- | ----------- | ------------- |
| `~/.config/wezterm/wezterm.lua` | Linux/macOS | Primary (XDG) |
| `~/.wezterm.lua`                | macOS       | Alternative   |

### Scripts

#### Backup (`Scripts/Wezterm/WeztermBackup.sh`)

Backs up your WezTerm configuration to the repository.

```bash
# Run from anywhere
./Scripts/Wezterm/WeztermBackup.sh

# Show help
./Scripts/Wezterm/WeztermBackup.sh --help
```

The script automatically detects your configuration location and copies it to `Config/Wezterm/wezterm.lua`.

#### Restore (`Scripts/Wezterm/WeztermRestore.sh`)

Restores your WezTerm configuration from the repository.

```bash
# Auto-detect destination (platform default)
./Scripts/Wezterm/WeztermRestore.sh

# Force XDG location (~/.config/wezterm/)
./Scripts/Wezterm/WeztermRestore.sh --xdg

# Force home directory location (~/.wezterm.lua)
./Scripts/Wezterm/WeztermRestore.sh --home

# Show help
./Scripts/Wezterm/WeztermRestore.sh --help
```

The restore script:

- Automatically detects your OS and existing configuration
- Creates a timestamped backup of your current config before overwriting
- Supports explicit destination selection via flags

### Configuration Features

The included `wezterm.lua` configuration provides:

- **Cross-platform shell detection**: Automatically finds zsh/bash across macOS and Linux
- **Pane splitting**: `Ctrl+Shift++` (horizontal), `Ctrl+Shift+-` (vertical)
- **Pane navigation**: `Ctrl+Arrow keys` to move between panes
- **Close pane**: `Ctrl+Shift+W`
- **Copy/Paste**: `Ctrl+C` (context-aware), `Ctrl+V`
- **Scrollback**: 10,000 lines with scroll bar enabled

### Installation

1. Install WezTerm from [wezfurlong.org/wezterm](https://wezfurlong.org/wezterm/installation.html)
2. Clone this repository
3. Run the restore script:
   ```bash
   ./Scripts/Wezterm/WeztermRestore.sh
   ```

## Directory Structure

```
Config/           # Backed up configuration files
  Wezterm/        # WezTerm configuration
  Mac/            # macOS-specific configs
  PowerToys/      # PowerToys settings
  ...

Scripts/          # Backup and restore scripts
  Wezterm/        # WezTerm scripts (Linux/macOS)
  Mac/            # macOS-specific scripts
  Powershell/     # PowerShell profile scripts
  AgentNotify/    # Push notifications when AI agent sessions finish/block/wait (see Scripts/AgentNotify/README.md)
  ...
```

## Agent Session Notifications

Working across several machines and several terminal AI agents
(Claude Code, Codex, Copilot CLI, opencode, nanocoder)? `Scripts/AgentNotify`
sends structured ntfy pushes to your phone the moment any session finishes,
errors, or waits for your input — installed in one command:

```bash
Scripts/AgentNotify/install.sh --install --all   # mints a private topic; prints it once
Scripts/AgentNotify/install.sh --audit           # offline secrets-hygiene proof
```

See [Scripts/AgentNotify/README.md](Scripts/AgentNotify/README.md) for the full
setup, adapter mapping, and tuning guide.

## Usage

### Quick Backup (All)

**Windows:**

```powershell
.\Scripts\Backup.ps1
```

### Scheduled Backup (Windows Task Scheduler)

The PowerShell backup runs the Scoop and WinGet update steps and saves configuration
changes in local Git snapshots. It leaves `main` free of backup commits. By
default, you choose which changes to share in a separate PR. A Windows checkout
can opt into [automatic portable settings PRs](docs/operator-runbooks/backup-host-state.md#automatic-portable-settings-prs)
that merge after CI and fast-forward a clean checkout. The PC supplies the
settings. Sync never runs a restore. See
[Review a local backup](docs/operator-runbooks/backup-host-state.md#review-a-local-backup)
for inspection, private export and recovery.

Use explicit unattended mode for non-interactive scheduled runs:

```powershell
pwsh -NoLogo -NoProfile -File .\Scripts\Backup.ps1 -Unattended
```

If `pwsh` is unavailable on Windows, use the Windows PowerShell fallback explicitly:

```powershell
powershell.exe -NoLogo -NoProfile -File .\Scripts\Backup.ps1 -Unattended
```

Environment fallback is also supported when the switch is omitted:

```powershell
$env:WALLSTOP_BACKUP_UNATTENDED = "1"
pwsh -NoLogo -NoProfile -File .\Scripts\Backup.ps1
```

Safety notes:

- Unattended mode bypasses hook verification only for backup commit (`git commit --no-verify`).
- Backup requires a fast-forwardable `main` matching the upstream commit. Snapshots use detached worktrees and local refs under `refs/wallstop/backups/`.
- Pre-existing edits under `Config/` stay in the source checkout and are excluded from snapshots. Changes outside `Config/` fail preflight.
- Before staging/commit, backup redacts known secret fields in changed `Config/` text outputs and fails with `E_BACKUP_SECRET_SCAN_FAILED` if unknown high-confidence secret patterns remain.

**macOS:**

```bash
./Scripts/Mac/Backup.sh
```

### Quick Restore (All)

**Windows:**

```powershell
.\Scripts\Restore.ps1
```

**macOS:**

```bash
# Run individual restore scripts as needed
./Scripts/Wezterm/WeztermRestore.sh
./Scripts/Mac/restore_brew.sh
```

## VS Code Dev Container

This repository includes a ready-to-use VS Code development container at `.devcontainer/devcontainer.json`.

The devcontainer follows an image-first reliability contract:

- The `image` value is pinned to an official `mcr.microsoft.com/devcontainers/*` digest.
- `build` is intentionally omitted to avoid build-time Dockerfile drift; the single sanctioned `features` entry is `ghcr.io/devcontainers/features/node:2` pinned to `version=latest`, so containers ship current Node.js and npm without a custom image.
- The container runs with `init: true` for improved process reaping and shutdown behavior.
- Project-specific setup remains in `.devcontainer/post-create.sh` with bounded timeouts and non-blocking fallback diagnostics.
- Persistent cache mounts are configured for `pip`, `pre-commit`, and `npm` to reduce repeat bootstrap cost on rebuilds.
- `.devcontainer/post-start.sh` runs on every container start and repairs root-owned files under `/home/vscode/.npm` and `/home/vscode/.cache` (Docker provisions volume mount points root-owned when they are absent from the base image, which otherwise breaks npm/pip/opencode with `EACCES`).
- Codex bootstrap is enabled by default so `codex` is available immediately in devcontainers; set `WALLSTOP_DEVCONTAINER_ENABLE_CODEX=0` only when you need to opt out.
- OpenCode bootstrap is enabled by default so `opencode` (npm package `opencode-ai`) is available immediately in devcontainers; set `WALLSTOP_DEVCONTAINER_ENABLE_OPENCODE=0` only when you need to opt out.

What it provides:

- A pinned Debian Bookworm-based devcontainer image (`mcr.microsoft.com/devcontainers/dotnet`)
- Latest Node.js and npm via the pinned devcontainer Node.js feature
- PowerShell and Python preinstalled in the base image
- Pre-commit bootstrap and hook installation on first create
- PowerShell quality module bootstrap (`Pester`, `PSScriptAnalyzer`)
- Codex CLI bootstrap as a non-blocking best-effort step in `.devcontainer/post-create.sh`
- OpenCode CLI bootstrap as a non-blocking best-effort step in `.devcontainer/post-create.sh`
- Cache-mount ownership self-heal on every start via `.devcontainer/post-start.sh`
- Curated extension pack for script-heavy workflows plus polished themes/icons

Open it in VS Code:

```text
Dev Containers: Reopen in Container
```

After the container is created, quality commands are ready to run:

```bash
pre-commit run
pre-commit run --all-files
pwsh -File ./Scripts/Utils/Run-PreCommitValidation.ps1
```

Disable Codex or OpenCode bootstrap only for explicit opt-out runs:

```bash
WALLSTOP_DEVCONTAINER_ENABLE_CODEX=0 bash .devcontainer/post-create.sh
WALLSTOP_DEVCONTAINER_ENABLE_OPENCODE=0 bash .devcontainer/post-create.sh
```

Never install npm packages inside the container with `sudo npm install -g`; it pollutes the persistent cache volumes with root-owned files and installs into root's prefix. Use plain `npm install -g` (the Node.js feature leaves the global prefix user-writable) and let the bootstrap scripts manage CLIs.

## GitHub Utilities

The repository also includes standalone GitHub-focused helper scripts under [Scripts/Utils/GitHub](Scripts/Utils/GitHub).
These utilities do not modify backup/restore behavior.

Current utility:

- `Get-UnresolvedPRComments.ps1`: read unresolved PR review threads from GitHub and render plain-text or JSON output.
  - Cleans noisy bot comment markup by default and uses embedded Cursor/Bugbot locations when available.
  - Supports clipboard export with `-Copy` and strict failure mode via `-CopyStrict`.
  - Supports writing output to UTF-8 files with `-OutputPath` while still emitting stdout.

## Script Quality Platform

This repository uses targeted agent validation first, with pre-commit and CI as last-resort parity gates for shell, PowerShell, Lua, JSON/YAML, GitHub workflows, and OS-specific script validation.

### Local quality gate

Local hooks are wrapper scripts in `.githooks/` that execute `pre-commit` when available.
Default local behavior is:

- `pre-commit` hook: staged-file checks and auto-fixes where applicable (including deterministic PowerShell formatting, `shellcheck`/`shfmt` for changed shell targets, and pinned native StyLua/actionlint checks)
- `pre-push` hook: parses pushed refs, resolves changed files, and runs file-scoped pre-push validation through `Scripts/Utils/Quality/Invoke-PreCommitWithRecovery.ps1`, with legacy file-scoped PowerShell fallback when `pre-commit` is unavailable

Shell `shfmt` and `shellcheck` hooks use repo-managed PowerShell wrappers instead of Python-packaged hook environments. `Scripts/Utils/Quality/Invoke-ShellQualityChecks.ps1` downloads pinned upstream release assets into ignored `.tools/shell-quality`, verifies SHA256 and tool versions, and reuses the same executables on Linux, macOS, and Windows hosts.

Compiled native tools that publish release binaries follow the same contract. `Scripts/Utils/Quality/Invoke-NativeQualityChecks.ps1` manages pinned StyLua and actionlint assets in ignored `.tools/native-quality`, verifies SHA256 before extraction/use, validates tool versions, and handles Windows ARM64 only with explicit manifest-backed fallback when upstream does not publish a native asset. The pre-commit wrapper also auto-cleans and pre-warms hook environments once when pre-commit cache or nodeenv-style setup failures are detected.

Hook troubleshooting is intentionally automated first:

- When `pwsh` is available, `.githooks/pre-commit` runs `Scripts/Utils/Quality/Invoke-PreCommitAutoRepair.ps1` before pre-commit to safely repair and restage fixable staged AHK/batch drift (`-Fix -StaticOnly`) while skipping files that have unstaged drift.
- Hook-time git index lock failures (`.git/index.lock`) are auto-detected and recovered in `Invoke-PreCommitAutoRepair.ps1`, `Run-PreCommitValidation.ps1`, and `Invoke-PreCommitWithRecovery.ps1`; recovery emits stable `W_PRECOMMIT_GIT_INDEX_LOCK_*` / `E_PRECOMMIT_GIT_INDEX_LOCK_*` diagnostics and retries once before failing.
- `WALLSTOP_PRECOMMIT_TIMEOUT_SECONDS` and `WALLSTOP_PREPUSH_TIMEOUT_SECONDS` bound hook runtime. Values must be integers of at least 60 seconds (30s inner recovery timeout plus a 15s shutdown buffer plus 15s setup slack).
- Hook wrappers emit `W_HOOK_RUNTIME_BUDGET` when a phase exceeds the fast-path target (`<= 1s`) so slow paths are visible and can be remediated.
- Index-lock recovery tuning is available via `WALLSTOP_GIT_INDEX_LOCK_RECOVERY_MODE` (`safe` or `off`), `WALLSTOP_GIT_INDEX_LOCK_STALE_SECONDS`, `WALLSTOP_GIT_INDEX_LOCK_ALLOW_ACTIVE_GIT`, and `WALLSTOP_GIT_INDEX_LOCK_SLOW_PATH_MS`.
- `WALLSTOP_NATIVE_TOOL_DOWNLOAD_TIMEOUT_SECONDS` overrides the native binary download timeout when a slow network needs more than the default 300 seconds.
- `.tools/shell-quality` and `.tools/native-quality` are ignored caches. Delete them only when deliberately forcing a fresh verified download; normal version/hash drift repairs itself.
- If pre-commit reports environment installation corruption, run `pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-PreCommitWithRecovery.ps1 -InstallHooksOnly` to trigger the same clean + `install-hooks` repair path used by preflight.

Enable hooks:

```bash
PRE_COMMIT_VERSION="$(awk -F'==' '/^[[:space:]]*pre-commit==/ { gsub(/[[:space:]].*$/, "", $2); print $2; exit }' requirements.txt)"
pipx install pre-commit=="${PRE_COMMIT_VERSION}"
# or use a dedicated pre-commit venv when pipx is unavailable:
python3 -m venv ~/.local/venvs/pre-commit
~/.local/venvs/pre-commit/bin/pip install --requirement requirements.txt
mkdir -p ~/.local/bin
ln -sf ~/.local/venvs/pre-commit/bin/pre-commit ~/.local/bin/pre-commit
export PATH="$HOME/.local/bin:$PATH"
# persist PATH for future shells:
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
git config core.hooksPath .githooks
chmod +x .githooks/pre-commit .githooks/pre-push
pre-commit install --hook-type pre-commit --hook-type pre-push
```

If you add or replace hook files, ensure executable mode is tracked in git:

```bash
git update-index --chmod=+x .githooks/pre-commit .githooks/pre-push
```

Run manually:

```bash
pre-commit run
pre-commit run --all-files
```

### Major change session-close workflow

For major changes, use the single full-validation entrypoint and follow the canonical workflow:

```bash
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1
```

Then watch CI checks for the active PR:

```bash
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1 -WatchCi
```

If any gate fails, fix within the same session and rerun until all checks pass.
See [.llm/validation-workflow.md](.llm/validation-workflow.md) for the full remediation and codification loop.

### PowerShell utility gate (retained)

The existing utility validation gate remains and is integrated into explicit full validation and CI:

- `Tests/Utils` Pester suite (isolated `pwsh -NoProfile -NonInteractive` process)
- `Tests/GitHub/Get-UnresolvedPRComments.Tests.ps1` Pester suite (when relevant files are staged)
- `Invoke-ScriptAnalyzer -Path Scripts/Utils -Settings .psscriptanalyzer.psd1 -Recurse`

Bootstrap required modules (recommended on a new host shell):

```powershell
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Install-PowerShellQualityModules.ps1
```

Manual fallback commands:

```powershell
Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
Install-Module Pester -Repository PSGallery -Scope CurrentUser -MinimumVersion 5.5.0 -Force
Install-Module PSScriptAnalyzer -Repository PSGallery -Scope CurrentUser -MinimumVersion 1.21.0 -Force
```

Host-shell preflight (recommended before first commit/push from a new shell context):

```powershell
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1 -PreflightOnly
```

The preflight also repairs missing shell formatter/linter binaries, native StyLua/actionlint binaries, and pre-commit hook environments automatically. If you need to pre-warm only those repo-managed binaries, run:

```powershell
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-ShellQualityChecks.ps1 -Tool All -EnsureOnly
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-NativeQualityChecks.ps1 -Tool All -EnsureOnly
```

Windows host note:

- Run these commands from `pwsh` (PowerShell 7+), not from legacy Windows PowerShell.
- Windows PowerShell ships with Pester 3.4.0, which is incompatible with this repository's Pester 5 test syntax.

One-off usage:

```powershell
pwsh -File ./Scripts/Utils/Run-PreCommitValidation.ps1
pwsh -File ./Scripts/Utils/Run-PreCommitValidation.ps1 -All
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1 -PreflightOnly
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1
```

### CI quality gate (full repository)

GitHub Actions workflow `.github/workflows/script-quality.yml` runs full-repo checks on PRs and pushes:

- Linux: deterministic full-repo pre-commit checks with shell debt hooks skipped, plus strict changed-file `shellcheck`/`shfmt`, and dirty-tree drift detection
- Windows: AutoHotkey runtime switch probing (`/validate` with `/iLib` fallback) with process-level stdout/stderr capture for headless CI reliability + batch static smoke checks + dirty-tree drift detection
- macOS: AppleScript compile checks using text-source-first validation with `.scpt` fallback + dirty-tree drift detection

### Shell debt management path

To avoid a permanently-red baseline while keeping strict enforcement on new changes:

- PRs/pushes enforce `shellcheck` and `shfmt` on changed shell targets only.
- Local `pre-push` stays changed-file scoped; full-repo PowerShell, policy, and Pester checks run in CI and explicit full validation.
- Full-repo deterministic CI checks exclude shell debt-heavy hooks.
- A manual non-blocking debt audit job is available in `.github/workflows/script-quality.yml` via `workflow_dispatch` input `run_shell_debt_audit=true`.

Shell suppression governance:

- Keep shell linting strict (`severity=style`) so style/info findings block regressions.
- Prefer code fixes over suppressions.
- If a suppression is unavoidable, it must be inline and include an adjacent reason comment.
- Broad suppressions (for example `disable=all`) are not allowed.

LLM remediation contract:

- See `.llm/skill-details/shell-governance/llm-remediation-contract.md` for the required fix workflow, suppression template, and verification checklist for AI-generated shell changes.

LLM harness architecture:

- `.llm/context.md` is the authoritative repository AI context file.
- `.llm/skills-index.md` is a dedicated generated index artifact.
- `.llm/skills/<name>/SKILL.md` are lightweight skill cards with trigger metadata.
- `.llm/skill-details/**/*.md` contain expanded guidance linked from lightweight skill cards.

LLM harness commands:

```bash
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Update-LlmSkillsIndex.ps1
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Update-LlmSkillsIndex.ps1 -Check
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Test-LlmHarness.ps1
```

Local debt cleanup commands:

```bash
pre-commit run --all-files --hook-stage pre-commit shellcheck
pre-commit run --all-files --hook-stage pre-commit shfmt
```

Equivalent direct PowerShell entrypoint:

```powershell
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-ShellQualityChecks.ps1 -Tool All -Fix <paths>
```

### AppleScript migration path

AppleScript validation is source-first but non-breaking while migration is in progress:

- If `.applescript`/`.osascript` sources exist under `Scripts/Mac` or `Config/Mac`, CI compiles those text sources.
- If no text sources exist yet, CI validates current `.scpt` artifacts by decompiling and recompiling.

### Batch validation limitations

Batch validation is intentionally best effort:

- checks unresolved merge markers, whitespace/editorconfig-aligned issues, and simple parenthesis-balance smoke checks
- handles both single-line and multi-line batch files for those checks
- does not provide a complete `cmd.exe` parser-level static analysis

## License

See [LICENSE](LICENSE) for details.

## Modern Git and lazygit setup

An opt-in, reversible user-wide profile adds rebase conveniences, clearer conflicts,
and optional delta rendering while preserving existing preferences. Start with
`./Scripts/Git/Set-GitExperience.ps1 -Action Audit -WithDelta`.
See [Git experience setup and research](docs/git-experience.md) for installation,
removal, evidence, and lazygit-specific behavior.

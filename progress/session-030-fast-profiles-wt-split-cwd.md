# Session 030 — Fast PowerShell profiles and Windows Terminal split-directory inheritance

Date: 2026-12-12

## Objective

Land the user's local fast-profile work and the "split opens in the
split-from directory" Windows Terminal tech into the repository so both
survive backup/restore to any machine: profiles that stop paying for
interactive setup in non-interactive hosts (and never pay twice), and
duplicate/split panes that open in the current working directory of the
pane they were split from, in every host (PowerShell 7 and the default
Windows PowerShell 5.1 profile alike).

## Findings (evidence before changes)

- `Tests/Utils/CompatibilityConventions.Tests.ps1` was already red on
  `main` (34 passed / 3 failed): the pwsh profile pair had unguarded
  PSReadLine setup with no prediction probes, and the
  `CurrentUserAllHosts` profile had no PSReadLine setup at all.
- Measured fresh-process startup (pwsh 7.4, this container, median of 7
  interleaved rounds): old pwsh profile +191 ms over `-NoProfile`
  baseline, old guarded profile +204 ms, both sourced twice +189/+230 ms
  (the restore-created double-load). PSReadLine import dominates; the
  throwing `gcm pshazz -ea stop` probe adds an exception on hosts
  without pshazz.
- The OSC 9;9 `wt-cwd-split` prompt wrapper existed only in the pwsh
  profile pair. The Windows PowerShell 5.1 fallback and `profile.ps1`
  lacked it, and the WT `defaultProfile` is Windows PowerShell — so the
  default terminal never reported its working directory and splits
  could not inherit it there.
- In `Config/WindowsTerminal/settings.json` only the `alt+shift+d`
  (auto) split used `"splitMode": "duplicate"`; the directional splits
  behind `ctrl+shift+plus`/`ctrl+shift+minus` opened at the profile
  `startingDirectory`.
- `PowershellRestore.ps1` discovered only `*Microsoft.PowerShell_profile.ps1`
  backups, so `CurrentUserAllHosts_profile.ps1` was invisible and the
  AllHosts target silently received the full CurrentHost profile —
  guaranteeing the double-load on any restored machine.
- pshazz config (`Config/.config/pshazz/config.json`) sets theme
  `myty-lean`; the 5.1/`profile.ps1` variants forced
  `pshazz init 'default'`, overriding the configured theme in those
  hosts. Bare `pshazz init` (as the pwsh profile already used) applies
  the configured theme everywhere.

## Changes

- All full profile variants (`Microsoft.PowerShell_profile.ps1` +
  `CurrentUserCurrentHost_…` pair, `WindowsPowerShellFallback_…` +
  `profile.ps1` pair) now share one fast, guarded structure:
  interactive-only setup gated on `[Environment]::UserInteractive` and
  stdin/stdout not redirected, at most once per session
  (`$global:__WallstopInteractiveProfileLoaded`), PSReadLine imported
  only when `Get-Module` shows the host has not loaded it, the existing
  capability-guarded prediction/EditMode/Tab-handler block verbatim,
  non-throwing pshazz probe with bare `pshazz init`, then the OSC 9;9
  `wt-cwd-split` wrapper (unchanged implementation).
- `CurrentUserAllHosts_profile.ps1` stays intentionally minimal (the
  `go` launcher only) with a comment recording why interactive setup
  must not be repeated there.
- Compatibility guard-pattern assertions now apply to profiles that
  actually invoke PSReadLine commands; violation checks still apply to
  every profile file.
- Every `splitPane` action in `settings.json` is now
  `"splitMode": "duplicate"` (canonical-format fixed point preserved).
- `PowershellRestore.ps1` discovers `profile.ps1`-leaf AllHosts
  backups, maps `CurrentUserAllHosts` from its own backup, and gives
  the AllHosts target the AllHosts canonical snapshot; legacy
  last-resort fallback is preserved when no AllHosts backup exists.

## Verification

- CompatibilityConventions: 37/37 pass (was 34/3 failing).
- New `Tests/Powershell/ProfileStartup.Tests.ps1` (21 tests) and
  `Tests/WindowsTerminal/Settings.Tests.ps1` (3 tests): structure,
  byte-identical profile pairs, redirected-host subprocess behavior
  (no PSReadLine import, quiet, exactly one OSC 9;9 per prompt with
  `WT_SESSION` set even when sourced twice, none without), WT split
  policy, and a sandboxed-HOME restore scenario (AllHosts slot gets
  the minimal profile, CurrentHost slot the full one). All pass.
- `ScriptSafetyConventions.Tests.ps1` passes with new restore policy
  assertions.
- PTY check (real interactive console): setup flag set, PSReadLine
  loaded, `EditMode=Windows`, `PredictionSource=HistoryAndPlugin`;
  second dot-source is a no-op. Redirected hosts skip setup entirely.
- Interleaved fresh-process medians after the change: pwsh profile
  +70 ms over baseline (was +191 ms), guarded +38 ms (was +204 ms);
  warm in-session dot-source is parse-only (~7 ms, same as a trivial
  file; was ~17 ms). On Windows the non-interactive win is larger
  (no 5.1 PSReadLine import, no pshazz init, no double-load); measure
  on the host with a `pwsh -NoLogo` loop before/after restore.
- Adversarial review (sub-agent) reproduced three restore defects in
  degraded backup layouts and a StrictMode hazard in the profiles, all
  fixed with scenario tests added: empty canonical/fallback arrays
  binding as `$null` and throwing under `Set-StrictMode` mid-restore;
  named fallbacks being consulted before the AllHosts canonical
  snapshot (now: AllHosts target has no named fallbacks, CurrentHost
  targets never fall back to the minimal AllHosts backup); and bare
  unset-global reads in profiles (now `Test-Path variable:global:…`
  probes, loaded-flag latched only after setup completes). The
  unprefixed `profile.ps1` snapshot is a legacy full-profile copy, only
  consulted when no prefixed AllHosts backup exists.
- Owner follow-up: prediction options were trimmed from every profile.
  Verified against a bare `-NoProfile` PTY host that PSReadLine 2.3.6
  (pwsh 7) already defaults to `HistoryAndPlugin` + `InlineView`, and
  the owner's live pwsh profile (EditMode-only) yields the same values;
  explicit prediction setup only mattered for 2.2-era defaults and
  no-ops on stock 5.1. All profiles now share the EditMode-only block,
  matching the owner's live profile; the compatibility guard-pattern
  assertions apply in full only to a profile that opts into prediction.
- Not verifiable in this Linux container: actual Windows Terminal
  split behavior and 5.1 runtime. The WT settings change is the
  documented `splitMode: duplicate` contract, the profile wrapper is
  byte-identical to the snippet already proven in the pwsh profile,
  and the CI Windows lanes cover 5.1 syntax/compatibility statically
  and via the focused runtime subset.

# Config Snapshot Safety (Expanded)

This expanded guide supports the lightweight skill stub in `.llm/skills/config-snapshot-safety/SKILL.md`.

## Scope Exclusions For Encrypted Snapshots

Avoid corrupting app-owned state snapshots during generic formatting and validation.

Keep encrypted and app-managed snapshot paths out of generic JSON structural validators.

## Formatter Boundary Control

Preserve targeted formatter scope for curated source files and avoid broad normalization for opaque snapshots.

## Validation Safety Checks

Treat snapshot-like JSON as data artifacts unless ownership and schema are repository-controlled.

Run focused checks before widening any validator include patterns.

Backup orchestration should stage only managed snapshot outputs under `Config/`; any out-of-scope mutations must fail fast rather than being auto-committed.

## Generator Nondeterminism And Whole-File Churn

When a managed snapshot shows whole-file diffs while the underlying data is unchanged,
suspect upstream generator nondeterminism (member/key order), not data drift: some
generators build output from unordered structures so member order varies per invocation
(example: `scoop export` builds each app object from a PowerShell hashtable). Normalize
at the writer rather than hand-sorting committed artifacts: route through
`ConvertTo-CanonicalJsonText -SortObjectKeys` (`Scripts/Utils/Common/CanonicalJsonHelpers.ps1`),
which rebuilds object members in Ordinal key order recursively while staying a
byte-identical fixed point of the `pretty-format-json --no-sort-keys` hook. Formatter
hooks stay order-preserving (`--no-sort-keys`); sorting happens only at the source.

## One-Way Portable Settings Sync

Keep `refs/wallstop/backups/` private. In `Scripts/Sync-PortableSettings.ps1`,
start a separate worktree at verified upstream main. Apply only approved typed
preferences from successful exports to existing reviewed files. Never copy
unrestricted host text, commands or diagnostics. Scan for secrets and verify
the staged paths and bytes, committed tree and single parent before pushing.
Reject redirected Git worktrees or indexes. Confirm new Scoop names against
the anonymous public bucket index. Use the authenticated GitHub login and
no-reply address for generated commits. Recheck effective origin URLs and push
options in the publishing worktree after switching branches.

Require the GitHub Actions `Validation summary`. Request squash auto-merge for
the verified PR head, recheck any pending receipt and compare the merged files
at a commit reachable from `origin/main`. Preserve checkout edits and live
settings. Test with `Tests/Utils/PortableSettingsSync.Tests.ps1` and
`Tests/Utils/BackupSnapshot.Tests.ps1` on Windows PowerShell 5.1 and PowerShell
7. Use synthetic remotes and inert update steps for integration tests.

## References

- `.pre-commit-config.yaml`
- `Config/.config/**`
- `README.md`

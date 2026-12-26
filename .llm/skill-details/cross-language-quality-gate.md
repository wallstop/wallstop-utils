# Cross-Language Quality Gate (Expanded)

This expanded guide supports the lightweight skill stub in `.llm/skills/cross-language-quality-gate/SKILL.md`.

## Session-Close Full Validation Loop

Keep local and CI quality behavior aligned, deterministic, and clean-tree safe across scripting languages.

1. Run the single full-validation entrypoint after major changes.
2. Push branch updates so CI checks run on current code.
3. Watch PR checks to completion and remediate failures immediately.

## CI Parity And Drift Detection

Use the same command family locally and in CI to reduce environment drift and false confidence.

Preserve deterministic drift checks so automation cannot silently mutate files.

## Codify Repeatable Failure Categories

When a failure pattern repeats, encode it in skills, context, and tests instead of one-off exceptions.

Current invariants to preserve:

1. Keep `.gitattributes` and pre-commit line-ending policy aligned. If batch/cmd files require CRLF, the LF-forcing hook must exclude those file types.
2. Keep generated artifact ordering deterministic across operating systems by using culture-invariant sorting in generator scripts.
3. Keep stale-artifact checks actionable by emitting first-mismatch diagnostics and content hashes when comparisons fail.
4. Keep cross-platform generated-index checks deterministic by using explicit UTF-8 file reads and normalizing path separators to `/` before generating or validating markdown links.
5. For multi-OS matrix quality workflows, prefer `fail-fast: false` when preserving complete diagnostics is more valuable than early cancellation.
6. GitHub Actions workflow Pester steps must route through `Scripts/Utils/Quality/Invoke-PesterQualityGate.ps1`; do not call `Invoke-Pester` directly from workflow YAML.
7. Workflow XML test results must be produced through the gate's `-TestResultOutputPath` parameter and uploaded with `actions/upload-artifact` in an `if: always()` step.
8. Keep raw Pester configuration construction inside the shared quality gate; workflows must not build ad-hoc Pester configuration objects or pass `Invoke-Pester -Configuration` directly.
9. Cover extreme test scenarios systematically: empty/null input, maximum-size input, special characters (spaces, brackets, unicode, globs), concurrent access, and platform boundary conditions. See [adversarial-handoff-protocol](adversarial-handoff-protocol.md) for the full checklist.
10. `Scripts/Backup.ps1` must reject changes outside `Config/`, exclude existing managed edits from detached snapshots, stage only managed outputs, and limit commit retries to bounded hook autofixes in attended runs.
11. PowerShell 7 owns full Pester runtime coverage; Windows PowerShell 5.1 CI should run a focused compatibility-critical subset. When editing 5.1-sensitive helpers, update that subset or the runtime smoke test.
12. When flipping a cross-suite contract shape (for example a dependency-pin format), repo-wide grep for the old shape before pushing and update/run every suite that parses it — including PowerShell policy/behavioral tests and `Scripts/Utils/*` parsers — because green PowerShell validation does not prove other suites agree (`Invoke-FullValidation.ps1` does not run the extension suite; PR #95: `Extensions/WallstopPrComments/test/manifest.test.ts` still mandated `setup-node@vX.Y.Z` and was caught only by CI). When a changed file is parsed by the TypeScript extension tests (for example `.github/workflows/extension-tests.yml`), run `npm test` under `Extensions/WallstopPrComments` locally before pushing. New policy extractors must assert every mandated element of the new shape (tolerating whitespace drift per `.llm/context.md`), not a prefix of it.

## Commands

```bash
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1 -PreflightOnly
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1 -WatchCi
```

## References

- `.pre-commit-config.yaml`
- `.github/workflows/script-quality.yml`
- `Scripts/Utils/Quality/Assert-CleanGitTree.ps1`

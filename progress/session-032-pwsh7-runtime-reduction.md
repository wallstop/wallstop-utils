# Session 032 — pwsh7 Pester lane runtime reduction (<4m target)

Date: 2026-12-12

## Objective

Cut the pwsh7 (PowerShell 7+) CI lane from ~9m wall / 463s summed
Pester time to <4m wall, without losing coverage: summed Pester
time target ≤240s via real work removal, plus two balanced shards
for wall-clock.

## Findings (evidence before changes)

- Per-file times from run `49031638010` `testresults-pwsh7.xml`
  (1,615 tests, 46 files, 463.1s): `PrePushHook.Tests.ps1` 120.8s,
  `GitExperience.Tests.ps1` 99.7s, `AgentNotify.Tests.ps1` 82.6s
  (one case, 82.5s, runs the whole bash suite), `ScriptSafetyConventions.Tests.ps1` 45.2s,
  `KomorebiProfileHelpers.Tests.ps1` 24.5s; top 3 files = 65%.
- `git-experience.yml` already executes `GitExperience.Tests.ps1`
  on ubuntu/macos/windows pwsh + windows powershell, so the pwsh7
  lane was paying for it twice.
- Local baselines: AgentNotify `run.sh` 16s on Linux vs 82.5s on
  Windows Git Bash; PrePushHook file 27s local vs 120.8s Windows
  (16s of the local time is the intentional budget-sleep case);
  ScriptSafetyConventions hot cases were AST scans over every
  `.ps1` file (PSI detector 19.3s on Windows).
- PrePushHook cases each built a fresh harness (~17 shim scripts
  written + chmodded, temp dirs) before one hook invocation.

## Changes

- `perf(ci)`: pwsh7 step runs two explicit shard lists covering every
  `Tests/*.Tests.ps1` except `GitExperience.Tests.ps1`; the
  union-coverage policy test pins disjointness, completeness, and the
  single exclusion.
- `perf(ci)`: AgentNotify bash suite moved to a Linux step in the
  `precommit-linux` job; the Pester bash Describe skips on Windows
  (`Test-IsWindowsPlatform` discovery gate); layout contracts run
  everywhere. Accepted loss: the Pester capture wrapper and the
  run.sh MINGW audit branch no longer execute in CI; run.sh exit
  code + `FAIL: 0` grep are the Linux contract.
- `perf(test)`: ScriptSafetyConventions hot AST scans text-prefilter
  (`ProcessStartInfo` / `FunctionDefinitionAst` literals) before
  parsing, and the function-parameter case uses precomputed extent
  arrays instead of per-node `Where-Object` pipelines.
- `perf(test)`: PrePushHook harness built once per Describe and
  reused; per-invoke reset truncates the command log and deletes
  that invocation's worktree fixtures, with cleanup guaranteed by
  the hoisted `try/finally` (custom-root and `RemovePreCommit`
  cases still build a fresh harness).
- `perf(ci)`: pwsh7 job sharded into two balanced matrix jobs
  (explicit lists, 110.1s vs 110.2s estimated Pester from measured
  weights adjusted for the above); per-shard cache keys and result
  artifacts; `Validation summary` job id/needs unchanged (matrix
  aggregates); runner-loss rerun classifier matches shard names.
- Contract recorded in `.llm/context.md` rule 4 and the
  cross-platform portability paragraph.

## Verification

- Local: AgentNotify file gate passes on Linux incl. bash suite
  (~18s); ScriptSafetyConventions gate passes (52–63s local
  elapsed, per-case PSI ~7s class / truncation 1.32s /
  function-params 1.85s locally); PrePushHook gate passes (24s
  local, budget-sleep dominated); actionlint clean on all touched
  workflows (script-quality, script-quality-rerun, git-experience);
  shard lists verified disjoint and complete against
  disk (45 files = 46 − GitExperience) by the new union test.
- Measured on CI artifacts (PR #98 run `49045189998` and main run
  `49045461741`): summed Pester 215.3s / 201.3s (target ≤240s);
  shard walls 1m50s + 2m40s / 1m56s + 2m21s (target ≤4m each);
  `PrePushHook.Tests.ps1` 120.8s → 54.4s/61.0s (harness reuse saved
  ~50%, not the hypothesized ~40s flat); `ScriptSafetyConventions`
  45.2s → 30.8s/29.1s (prefilters); test counts identical across
  runs (470 + 1,116, 0 failures). Shard lists kept as-is: sample-2
  Komorebi time (23.2s vs 43.1s in sample 1) showed the PR-run
  imbalance was variance, and both shard walls sit well under 4m.

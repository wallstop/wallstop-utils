# Dependency Update Automation (Expanded)

This expanded guide supports the lightweight skill stub in `.llm/skills/dependency-update-automation/SKILL.md`.

## Weekly Schedule And Grouping Policy

Repository policy uses a weekly Dependabot cadence to reduce noise while keeping drift controlled.

1. Interval: weekly.
2. Day/time: Monday 03:00 UTC.
3. Grouping target: one PR per ecosystem area for version updates.
4. Grouping target: one PR per ecosystem area for security updates.

This yields predictable review batches and avoids many tiny dependency PRs.

## Current Ecosystem Coverage

Current required ecosystems in `.github/dependabot.yml`:

Schema contract: `version: 2`.

1. `github-actions`
2. `pre-commit`
3. `pip`
4. `npm`
5. `devcontainers`

Policy tests in `Tests/Utils/ScriptSafetyConventions.Tests.ps1` enforce this exact baseline and fail if it drifts.

## Security Update Grouping Model

Security updates are grouped by area, not merged across ecosystems.

1. GitHub Actions security updates remain in a GitHub Actions group.
2. Pre-commit security updates remain in a pre-commit group.
3. Pip security updates remain in a pip group.
4. Npm security updates remain in an npm group.
5. Devcontainer security updates remain in a devcontainers group.

This keeps review ownership clear while still reducing PR volume.

## Group Naming Convention

Use a stable naming pattern so policy tests and PR triage remain predictable.

1. Version-updates group: `{ecosystem}-all`
2. Security-updates group: `{ecosystem}-security`

Examples:

1. `github-actions-all` and `github-actions-security`
2. `pre-commit-all` and `pre-commit-security`
3. `pip-all` and `pip-security`
4. `npm-all` and `npm-security`
5. `devcontainers-all` and `devcontainers-security`

If a new ecosystem is added, use the same suffixes to keep conventions and tests consistent.

## Open Pull Requests Limit

Dependabot uses `open-pull-requests-limit: 10` per configured ecosystem.

This keeps update queues bounded while still allowing concurrent version and security groups during busy weeks. If team review capacity changes, adjust the limit in `.github/dependabot.yml` and update matching policy tests in the same change.

## Adding New Ecosystems Safely

When a new dependency manifest appears (for example `package.json`, `pyproject.toml`, `go.mod`, `Cargo.toml`), apply this sequence in one change:

1. Add the corresponding `package-ecosystem` block in `.github/dependabot.yml` with the same weekly cadence.
2. Add grouped rules for version and security updates in that new ecosystem block.
3. Update policy tests in `Tests/Utils/ScriptSafetyConventions.Tests.ps1` to encode the new invariant.
4. Update relevant `.llm` documentation/skills if behavior or scope changed.
5. Run index and harness checks.

## Zero-Touch Auto-Merge Maintenance

1. Do not assume Dependabot PR branches rebase themselves onto a moved base (see rule 10 in `.llm/context.md` for the non-strict rationale): if a PR conflicts or goes red on a stale base, rebase manually and force-push with lease (`git push --force-with-lease`), or comment `@dependabot rebase` and wait for Dependabot's push; then re-check the PR's checks and merge state.
2. GitHub blocked `pull_request_target` at startup in this public repository. Keep `dependabot-auto-merge.yml` on the default branch with `workflow_run`. Successful Dependabot runs can have an empty `workflow_run.pull_requests` list. Query open PRs by base and owner-qualified head, verify the bot author and repository, and pass the validated SHA to `--match-head-commit`. Never check out PR code or consume run artifacts. A human push skips the bot gate. If authorized, verify the new head and required checks before using `gh pr merge --auto --squash --match-head-commit <verified-sha> <pr-url>`.
3. When resolving a conflict against the SHA-pinned base, keep the base's pinned shape per ecosystem (rule 10 in `.llm/context.md`: actions/pre-commit `rev:` full SHA plus `# vX.Y.Z` comment; pip `--hash=sha256:` closure; npm lockfile `sha512` integrity; devcontainer lock digest with the feature tag unchanged) and transplant only the bumped version/SHA/hashes from the Dependabot diff. Verify the resulting diff is limited to the bumped lines; for pip, compare the resolved `name==version` set before and after and investigate any addition/removal instead of assuming the closure is unchanged.
4. The default-branch ruleset (currently 15797957) is GitHub-side state, not in this repository: before changing it, read it back with `gh api repos/wallstop/wallstop-utils/rulesets/15797957`, then `PUT` the full read-back payload with only the intended change — preserving the existing rules (`deletion`, `non_fast_forward`, `copilot_code_review`). The required check is `Validation summary` with the `integration_id` from the read-back (currently 15368, GitHub Actions) and `strict_required_status_checks_policy: false`; read the integration id from the response, do not rely on memory.

## Validation Workflow

1. `pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Update-LlmSkillsIndex.ps1`
2. `pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Test-LlmHarness.ps1`
3. Run `Tests/Utils/ScriptSafetyConventions.Tests.ps1` through `Scripts/Utils/Quality/Invoke-PesterQualityGate.ps1` in a bounded process.
4. `pre-commit run --all-files`
5. `pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1`

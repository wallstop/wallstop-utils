# Devcontainer Bootstrap (Expanded)

This expanded guide supports the lightweight skill stub in `.llm/skills/devcontainer-bootstrap/SKILL.md`.

## Devcontainer Baseline Toolchain

Use the repository devcontainer bootstrap to keep local quality tooling consistent with CI expectations.

Run quality work in the provided container baseline to reduce host-specific drift.

Prefer an image-first devcontainer contract for reliability and rebuild speed:

- Pin `.devcontainer/devcontainer.json` `image` to an official `mcr.microsoft.com/devcontainers/*@sha256:...` digest.
- Avoid `build` and arbitrary `features` in this repository's end-user devcontainer; feature mutation during build is a common transient network failure source. The single sanctioned exception is `ghcr.io/devcontainers/features/node:2` with `version: latest`, which keeps Node.js/npm current without a custom image (Dependabot's weekly `devcontainers` lane governs it).
- Keep `init: true` in `.devcontainer/devcontainer.json` for stronger startup/shutdown process hygiene.
- Keep persistent cache mounts for `/home/vscode/.cache/pip`, `/home/vscode/.cache/pre-commit`, and `/home/vscode/.npm` to reduce repeat cold-start bootstrap cost. Docker provisions volume mount points root-owned when the target path is absent from the base image, and the persistent volumes keep that content across rebuilds; `.devcontainer/post-start.sh` self-heals ownership of `/home/vscode/.npm` and `/home/vscode/.cache` on every start, and post-create runs the same repair before any npm usage. Never run `sudo npm install -g` inside the container: it writes root-owned files into these caches and installs into root's prefix.
- Keep project-specific tool bootstrap in `.devcontainer/post-create.sh`, bounded by timeout guards and explicit non-blocking diagnostics.
- The container's system `python3.11` stdlib may be incomplete (`ModuleNotFoundError: json`, reproduced 2026-12-12); do not debug system Python — use uv-managed interpreters (`uv python …`, `uv pip compile --python-version 3.12`) for Python tooling in this container.
- Keep Codex bootstrap enabled by default so `codex` is available in devcontainers; use `WALLSTOP_DEVCONTAINER_ENABLE_CODEX=0` only for explicit opt-out scenarios.
- Keep OpenCode bootstrap enabled by default so `opencode` is available in devcontainers (npm package `opencode-ai@latest`; the binary is `opencode`, not `open-code`); use `WALLSTOP_DEVCONTAINER_ENABLE_OPENCODE=0` only for explicit opt-out scenarios. Mirror the Codex bootstrap contract: npm-managed resolution first, stale `~/.local/bin/opencode` fallback exclusion, verified symlink postconditions.
- Host-side Docker cleanup must keep process streams separated end to end:
  parse machine data such as `docker ps -q` IDs and `docker inspect` JSON from
  stdout only, while using combined output only for diagnostics. Test fakes and
  `.ps1` Docker shims must preserve stderr as stderr so warnings cannot become
  container IDs or corrupt JSON.

## Post-Create Bootstrap Expectations

Confirm that pre-commit hooks and PowerShell quality modules are installed during container bootstrap.
Bootstrap should also run `Invoke-FullValidation.ps1 -PreflightOnly` once in non-blocking mode so module/tooling drift is surfaced before commit-time hooks.

## Parity Commands Before PR

Run the same documented local quality commands before opening or updating a pull request.

## Commands

```bash
pwsh -NoLogo -NoProfile -File Scripts/Utils/Quality/Invoke-FullValidation.ps1 -PreflightOnly
pre-commit run
pre-commit run --all-files
pwsh -NoLogo -NoProfile -File Scripts/Utils/Run-PreCommitValidation.ps1
```

## References

- `.devcontainer/devcontainer.json`
- `.devcontainer/post-create.sh`
- `.devcontainer/post-start.sh`
- `README.md`
- `Scripts/Utils/Run-PreCommitValidation.ps1`

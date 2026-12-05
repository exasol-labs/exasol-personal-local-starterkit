# Version bump proposal: dash-server 0.3.1, exapump 0.14.2, mcp 2.5.0, uv 0.13.13

Written by the `versions-bump` workflow on 2026-12-05 03:32 UTC from `main` at bd5c644280a4. This branch is a proposal: nothing reaches users until a pull request from it is reviewed and merged.

| Component | Was | Now | Upstream release | Digests | Min kit |
|---|---|---|---|---|---|
| `dash-server` | 0.2.1 | **0.3.1** | [v0.3.1](https://github.com/exasol-labs/dash-server/releases/tag/v0.3.1) | none pinned (installs the tag's source archive) | - |
| `exapump` | 0.14.1 | **0.14.2** | [v0.14.2](https://github.com/exasol-labs/exapump/releases/tag/v0.14.2) | 5 of 5 recomputed | - |
| `mcp` | 2.4.0 | **2.5.0** | [PyPI 2.5.0](https://pypi.org/project/exasol-mcp-server/2.5.0/) | image digest resolved | - |
| `uv` | 0.13.9 | **0.13.13** | [0.13.13](https://github.com/astral-sh/uv/releases/tag/0.13.13) | 5 of 5 recomputed | - |

## dash-server 0.2.1 -> 0.3.1

- checked: newest stable release of exasol-labs/dash-server on GitHub

## exapump 0.14.1 -> 0.14.2

- linux-aarch64 needs glibc 2.28 (an older system runs it through the kit's container shim)
- linux-x86_64 needs glibc 2.28 (an older system runs it through the kit's container shim)
- checked: downloaded linux-aarch64, linux-x86_64, macos-aarch64, macos-x86_64, windows-x86_64 and hashed each

## mcp 2.4.0 -> 2.5.0

- Requires-Python: <3.15,>=3.11.5 (the kit builds its venvs on Python 3.12)
- files published: bdist_wheel, sdist
- sidecar image built for linux/amd64, linux/arm64
- the Claude Desktop bridge stays mcp-proxy@0.13.0
- checked: newest stable, not yanked release of exasol-mcp-server on PyPI
- checked: resolved docker.io/exasol/mcp-server:2.5.0 on Docker Hub: sha256:49f0eb37da7fe384ba84225131c6e32785d4d8aa4c30606bc67226ec7955e8d2

## uv 0.13.9 -> 0.13.13

- min_version stays 0.13.4 (a security floor, never moved by this bot)
- ACTION: the offline tables exakit_uv_pinned_sha256 (common.sh) and Get-ExakitUvPinnedSha256 (exakit-common.ps1) still name 0.13.9; update them on this branch or uv-digest-verify fails
- checked: downloaded astral's 5 archives and hashed each

## Files changed beside versions.json

- `marketplace/catalog.json`
- `mcp/runtime/exakit.py`
- `setup/lib/common.sh`
- `setup/lib/exakit-common.ps1`
- `setup/lib/mcp.ps1`
- `setup/lib/mcp.sh`

## What this workflow checked before pushing

- looked up the newest stable release of every advertised component at its own upstream (GitHub releases, PyPI); release candidates, betas, yanked and draft releases are skipped
- downloaded every asset whose digest is pinned and hashed it here; no digest is copied from a release page
- a component whose assets could not all be fetched (or measured) was left alone, never advertised with stale pins
- measured each Linux scheduler engine's glibc floor from its ELF version references
- resolved a bumped MCP version's launcher image on Docker Hub (both Linux architectures)
- moved the fallback constants that must equal the manifest (the COUPLED table)
- wrote versions.json only after proving it canonical (python -m json.tool)

## What CI checks on this branch

The bump workflow starts `versions` and `windows-ps51` on this branch itself (a push made with the workflow token starts no workflow). Their runs: https://github.com/exasol-labs/exasol-personal-local-starterkit/actions?query=branch%3Achore%2Fversions-bump

- validate: canonical versions.json, schema, the MCP constant
- personal-s3-digest-verify, digest-verify, uv-digest-verify: every pinned asset downloaded and hashed
- upstream-exists: each advertised version is published (PyPI not yanked, GitHub tags, vsix digest)
- component-smoke on linux x86_64 and arm64, macOS arm64 and x86_64, Windows: each changed component downloaded, verified and run there (`--version`, `--help`, a clean-venv install and import)
- the shell, PowerShell 5.1 and Python suites, including the fallback constants (tests/versions-manifest.sh)

## Open the pull request

GitHub Actions may not open pull requests in this repository, so open it by hand:

    git fetch origin chore/versions-bump
    gh pr create -R exasol-labs/exasol-personal-local-starterkit --base main --head chore/versions-bump --title 'Bump advertised versions: dash-server 0.3.1, exapump 0.14.2, mcp 2.5.0, uv 0.13.13' --body-file <(git show origin/chore/versions-bump:.github/versions-bump-report.md)

or in the browser: https://github.com/exasol-labs/exasol-personal-local-starterkit/compare/main...chore/versions-bump?expand=1

This file (`.github/versions-bump-report.md`) only describes this proposal and is replaced by the next one; it is a commit of its own, so it can be dropped from the pull request: `git rm .github/versions-bump-report.md`.

## Before merging

- [ ] The offline uv tables (`exakit_uv_pinned_sha256`, `Get-ExakitUvPinnedSha256`) name uv 0.13.13 for every platform.
- [ ] Severity is `normal` on everything above. Raise it to `recommended` or `critical` only if people need to know now.
- [ ] These versions were tested **together**, not just individually. The Tagged column is a tested set.
- [ ] `kit.version` is untouched, which is correct unless kit scripts changed too.
- [ ] `versions` and `windows-ps51` are green on this branch (component-smoke ran every changed component on each OS).

# promy-github-workflows — fleet CI governance for the promy-* repos

<!-- TOC -->
* [Overview](#overview)
* [Architecture](#architecture)
* [Boundaries](#boundaries)
* [Decision Log](#decision-log)
* [Resources](#resources)
<!-- TOC -->

## Overview

Fleet governance for the `promy-*` repos: reusable GitHub Actions workflows, shared pre-commit hooks, the `workflow-sync` policy checker and pin management. Every caller repo runs its CI and local hooks from here, so a change here is a fleet-wide change. `main` changes for CI-infra reasons only.

### Implemented

Reusable workflows, called at job level ([caller wiring](HOWTO.md#workflows)):

| Workflow | Purpose | Profile |
|---|---|---|
| [`go-lint.yml`](HOWTO.md#go-lintyml) | golangci-lint, fmt, config verify, `go mod tidy -diff`, `workflow-sync` | Go |
| [`go-test.yml`](HOWTO.md#go-testyml) | `go test -race` with coverage profile upload | Go |
| [`go-coverage.yml`](HOWTO.md#go-coverageyml) | Gate a coverage profile, sticky PR comment | Go |
| [`go-vuln.yml`](HOWTO.md#go-vulnyml) | govulncheck, called vulns only | Go |
| [`go-docker.yml`](HOWTO.md#go-dockeryml) | Dockerfile `golang:` minor vs `go` directive, then `docker build` | Go |
| [`python-ci.yml`](HOWTO.md#python-ciyml) | lint, typecheck, test and vuln of each uv project in one job | Python |
| [`python-*.yml`](HOWTO.md#python-workflows) | lint, typecheck, vuln, test (superseded by `python-ci`), docker for uv projects | Python |
| [`docs-lint.yml`](HOWTO.md#docs-lintyml) | `workflow-sync` for a repo with no code | Docs |
| [`flutter-lint.yml`](HOWTO.md#flutter-lintyml) | `dart format`, `dart analyze --fatal-infos`, `workflow-sync` | Flutter |
| [`flutter-vuln.yml`](HOWTO.md#flutter-vulnyml) | osv-scanner over the root `pubspec.lock` | Flutter |
| [`flutter-test.yml`](HOWTO.md#flutter-testyml) | `flutter test --coverage` with `lcov.info` upload | Flutter |
| [`gitleaks.yml`](HOWTO.md#gitleaksyml) | Secret scan of the PR's commits | All |
| [`pr-title.yml`](HOWTO.md#pr-titleyml) | Conventional Commits PR title | All |
| [`release-please.yml`](HOWTO.md#release-pleaseyml) | Release PR, tag, GitHub release | All |
| [`dependabot-automerge.yml`](HOWTO.md#dependabot-automergeyml) | Squash-merge green bot PRs | All |
| [`go-vuln-fix.yml`, `python-vuln-fix.yml`](HOWTO.md#vuln-fix) | Weekly `fix(deps)` PR for advisories | Go, Python |
| [`pin-drift.yml`](HOWTO.md#pin-driftyml) | Monthly issue for pins behind upstream | This repo only |
| [`coverage-pin-sync.yml`](HOWTO.md#coverage-pin-syncyml) | Sync `GoTestCoverageVersion` on Dependabot go-test-coverage bumps | This repo only |

Also:

- Docs-only and release PRs skip the expensive steps of the Go and `python-docker` jobs while still reporting their checks: [Docs-only and release PRs](HOWTO.md#docs-only-and-release-prs).
- Opt-in zizmor audit in every lint workflow: [zizmor audit](HOWTO.md#zizmor-audit).
- Pre-commit hooks `no-direct-commit-to-main`, `go-vuln`, `py-vuln`, `flutter-vuln`, `flutter-l10n-guard`, `workflow-sync`, plus the hygiene hooks re-run in CI: [Pre-commit hooks](HOWTO.md#pre-commit-hooks).
- `workflow-sync` checks each caller's CI wiring against the fleet policy, locally and in CI: [docs/workflow-sync.md](docs/workflow-sync.md).
- Dependabot grouping, automerge and vuln-fix PRs: [docs/dependency-automation.md](docs/dependency-automation.md).
- Pin management: `pin-manifest.json` plus `pin-drift.yml` detect tools behind upstream; `coverage-pin-sync.yml` syncs the go-test-coverage pin: [docs/pin-bumps.md](docs/pin-bumps.md).

### Planned

- Flutter coverage gate: `flutter-test.yml` uploads `coverage-lcov`, but nothing gates it yet; the `workflow-sync` Flutter profile waits on it ([Profiles](docs/workflow-sync.md#profiles)).

## Architecture

### Layers

Callers consume this repo through two kinds of ref:

```
caller ci.yml
  └─ uses: <workflow>.yml@<workflow>/vN ──► .github/workflows/<workflow>.yml
                                              └─ lint job runs the workflow-sync hook at the caller's rev
caller .pre-commit-config.yaml
  └─ rev: hooks/vX.Y.Z ──► .pre-commit-hooks.yaml ──► hooks/*.sh
                                                  ├─► cmd/workflow-sync ──► internal/syncheck (policy.go, rules)
                                                  └─► bin/ + lib/ (flutter-l10n-guard)
```

| Consumer | Ref | Why |
|---|---|---|
| `uses:` in a workflow | moving major `<workflow>/v<N>` (`go-lint/v1`) | Re-resolved every run, so additive changes reach every caller with no PR |
| `rev:` in `.pre-commit-config.yaml` | immutable `hooks/vX.Y.Z` | pre-commit resolves a rev once and caches it; a moving tag is never re-fetched |

- Each workflow has its own tag namespace: moving `<workflow>/vN` plus immutable `<workflow>/vX.Y.Z`. A git tag is repo-wide, so a shared bare `v1` would freeze every workflow at once.
- Current majors: `WorkflowMajors` in [`internal/syncheck/policy.go`](internal/syncheck/policy.go). `workflow-sync` rule `governance-ref` rejects any other ref: bare `v1`/`v2`, `main`, SHAs, immutable `x/v1.2.3`, frozen majors.
- Policy and checker ship together: the local hook and the CI step run the same code at the caller's pinned `rev:` ([What runs where](docs/workflow-sync.md#what-runs-where)).
- Versioning and tagging rules: [HOWTO Code Conventions](HOWTO.md#code-conventions).

### Project Structure

```
.github/workflows/   reusable workflows (on.workflow_call), plus this repo's ci.yml, pin-drift.yml, coverage-pin-sync.yml
.pre-commit-hooks.yaml  hook declarations
hooks/               hook scripts (no-direct-commit-to-main, go-vuln, py-vuln, flutter-vuln)
cmd/workflow-sync/   workflow-sync entry point
internal/syncheck/   policy (policy.go), rules, governance tests, testdata/ fixtures (pass-*)
bin/, lib/, test/    flutter-l10n-guard Dart package (root pubspec.yaml)
scripts/             logic inlined into workflows, repo-settings scripts, pin_drift.py; tests/ (unittest)
templates/           files callers copy: Go at the root, python/, flutter/, docs/ per profile
docs/                workflow-sync, dependency automation, pin bumps references
pin-manifest.json    every manually pinned tool and where its version lives
.*-version, .*-sha256  this repo's tool pins (actionlint, zizmor, govulncheck, osv-scanner)
```

### Conventions

- A reusable workflow cannot check out its own files at its pinned ref, so each script it needs is inlined from `scripts/` and kept byte-identical by Go tests ([`go-vuln-fix`](docs/dependency-automation.md#go-vuln-fix)).
- Values duplicated between `policy.go`, workflow defaults, `.pre-commit-hooks.yaml`, pin files and `templates/` are held equal by `governance_test.go` and siblings ([Change the policy](docs/workflow-sync.md#change-the-policy)).
- Every third-party `uses:` is pinned to a full commit SHA with a `# vX.Y.Z` comment.
- This repo sits outside the `workflow-sync` profile system ([why](docs/workflow-sync.md#this-repo-is-outside-the-profile-system)).

See [HOWTO.md](HOWTO.md) for maintainer conventions, the getting-started guide and the per-workflow operational reference.

## Boundaries

### Upstream (what this repo pins)

| Upstream | Role | Entry point |
|---|---|---|
| Third-party GitHub Actions (`actions/*`, `astral-sh/setup-uv`, `subosito/flutter-action`, `gitleaks/gitleaks-action`, `googleapis/release-please-action`, `dependabot/fetch-metadata`, `vladopajic/go-test-coverage`, …) | Steps of the reusable workflows | `uses:` in [`.github/workflows/`](.github/workflows/), SHA-pinned |
| Tools (golangci-lint, govulncheck, osv-scanner, uv, ruff, Flutter SDK, go-test-coverage, actionlint, zizmor) and template hook revs | Versions the workflows, hooks and templates install | [`pin-manifest.json`](pin-manifest.json) |
| Fleet GitHub App `promy-fleet-bot` | Opens or comments on bot PRs so CI runs on them; auth: `APP_CLIENT_ID`, `APP_PRIVATE_KEY` | [docs/dependency-automation.md](docs/dependency-automation.md) |

### Downstream (repos that call this repo)

The repo is public: callers reference workflows by tag, and pre-commit clones it over anonymous HTTPS.

| Profile | Repos | Workflows called |
|---|---|---|
| Go | promy-product, promy-user, promy-crm, promy-subscription, promy-identifier, promy-template-go; libraries promy-event-bus, promy-go-kit | `go-lint`, `go-test`, `go-coverage`, `go-vuln`, `go-docker` (services only), `go-vuln-fix`, `gitleaks`, `pr-title`, `release-please`, `dependabot-automerge` |
| Python | promy-market-catalog | `python-ci`, `python-docker`, `python-vuln-fix`, `gitleaks`, `pr-title`, `release-please`, `dependabot-automerge` |
| Flutter | promy-frontend | `flutter-lint`, `flutter-test`, `flutter-vuln`, `gitleaks`, `pr-title`, `release-please` |
| Docs | promy-steering | `docs-lint`, `gitleaks`, `pr-title` |

Every caller also pins the governance hooks in `.pre-commit-config.yaml`.

### API Surface

- Reusable workflows: inputs, defaults, secrets and outputs are the `on.workflow_call` block of each YAML under [`.github/workflows/`](.github/workflows/).
- Pre-commit hooks: [`.pre-commit-hooks.yaml`](.pre-commit-hooks.yaml).
- `workflow-sync` rules, exemptions and output format: [docs/workflow-sync.md](docs/workflow-sync.md).
- Caller templates: [`templates/`](templates/).

## Decision Log

| Decision | Rationale |
|---|---|
| Never path-filter a job that is a required check; skip steps instead | A required check that does not run blocks the PR |
| zizmor audit is opt-in (`zizmor: true`); rule `ci-lint-sync` does not require it | A moving major must never turn a caller red |
| `go-vuln` accepted advisories are a literal env in `go-vuln.yml`, not an input; no per-repo list | Callers cannot widen the list |

## Resources

- [HOWTO.md](HOWTO.md): conventions, local checks, tagging, per-workflow and per-hook reference
- [docs/workflow-sync.md](docs/workflow-sync.md): rules `workflow-sync` enforces, exemptions, policy changes
- [docs/dependency-automation.md](docs/dependency-automation.md): Dependabot, automerge and vuln-fix automation, onboarding a repo
- [docs/pin-bumps.md](docs/pin-bumps.md): pinned tool versions and bump procedures

<!-- readme-updated-at: e3fb428 -->

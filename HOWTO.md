# HOWTO — promy-github-workflows

<!-- TOC -->
* [Code Conventions](#code-conventions)
* [Getting Started](#getting-started)
* [Workflows](#workflows)
* [Pre-commit hooks](#pre-commit-hooks)
* [Contributing](#contributing)
<!-- TOC -->

## Code Conventions

- Test a change to a reusable workflow by pushing a commit. Never `gh run rerun`: it replays the SHA pinned at dispatch and re-tests the old code, which looks exactly like a failed fix.
- Additive workflow change (new optional input, new default version): move the major. Semantic change: cut a new major and freeze the old one. Ref model: [README Layers](README.md#layers).
- Cut a new `hooks/vX.Y.Z` for every hook or policy change; never move an existing one.
- Never put `hooks/v1` in a `rev:`: pre-commit warns `appears to be a mutable reference` and the cache never updates. Consumers update with `pre-commit autoupdate --repo https://github.com/tclavelloux/promy-github-workflows`.
- Release first, then bump consumers.
- Tag history lives in the annotated tags: `git tag -n -l '<workflow>/*'`.
- Policy edits (`internal/syncheck/policy.go`, rules, fixtures): [Change the policy](docs/workflow-sync.md#change-the-policy).

## Getting Started

### Prerequisites

- Go at the `go` directive of `go.mod`.
- Python >= 3.11 (the scripts need `tomllib`), or uv.
- Dart SDK from the Flutter SDK at the fleet pin (`internal/syncheck/testdata/pass-flutter/.flutter-version`), for the root Dart package.
- Lint tools, optional locally: golangci-lint at the `golangci-lint-version` default of `go-lint.yml`, actionlint at `.actionlint-version`, zizmor at `.zizmor-version`.
- `gh` authenticated with the keyring token, for `scripts/check-repo-settings.sh`, `scripts/apply-repo-settings.sh` and `scripts/pin_drift.py`.

### Install

```bash
dart pub get --enforce-lockfile
```

### Test

```bash
go test -count=1 ./...
python3 -m unittest discover -s scripts/tests -v     # or: uv run --python 3.12 python -m unittest discover -s scripts/tests
dart test
```

- `internal/syncheck/`: table tests over the fixtures in `testdata/`. `governance_test.go` fails when `policy.go` drifts from the workflow defaults, `.pre-commit-hooks.yaml`, `.osv-scanner-version` or `templates/`; `python_workflows_test.go` fails when an inlined script differs from `scripts/` or a workflow breaks a hard rule (SHA pins, `persist-credentials: false`, read-only token, inputs through `env:`, timeout). Full guard list: [Change the policy](docs/workflow-sync.md#change-the-policy).
- `scripts/tests/`: unittest suites proving the scripts catch each drift class.
- `test/`: the `flutter-l10n-guard` Dart tests.

### Lint

```bash
gofmt -l .
go vet ./...
golangci-lint run ./...
dart format --set-exit-if-changed bin lib test
dart analyze --fatal-infos
actionlint -color
zizmor --persona=regular .github/workflows/
```

`go run ./cmd/workflow-sync --root .` reports violations here by design: [This repo is outside the profile system](docs/workflow-sync.md#this-repo-is-outside-the-profile-system).

### This repo's CI

[`.github/workflows/ci.yml`](.github/workflows/ci.yml), every job blocking on every non-draft PR:

| Job | Runs |
|---|---|
| `actionlint` | actionlint (`.actionlint-version`, digest in `.actionlint-sha256`; the download is rejected on a digest mismatch): parses every workflow, shellchecks each `run:`. Also checks that `.govulncheck-version` equals the `go-vuln.yml` and `go-vuln-fix.yml` defaults and that the inlined `go-vuln-fix` body equals `scripts/go-vuln-fix.sh` |
| `zizmor` | zizmor (`.zizmor-version`, digest in `.zizmor-sha256`; rejected on a digest mismatch): security audit of the workflows, then of the `pass-*` fixtures and caller templates under `templates/zizmor.yml` (the config callers copy). The install step runs the same inlined block as the lint workflows' `Install zizmor` step |
| `workflow-sync` | `gofmt -l`, `go vet ./...`, `go test -count=1 ./...` |
| `python-scripts` | `python3 -m unittest discover -s scripts/tests -v` |
| `dart-hooks` | `dart pub get --enforce-lockfile`, `dart format --set-exit-if-changed bin lib test`, `dart analyze --fatal-infos`, `dart test` on the root Dart package, with the fleet Flutter SDK |
| `vuln` | govulncheck at `.govulncheck-version` over this repo's Go code; no exemption list |
| `lint` | golangci-lint at the `go-lint.yml` default, default config |
| `gitleaks` | `gitleaks.yml` through a local ref |

Dependabot ([`.github/dependabot.yml`](.github/dependabot.yml)) runs weekly: `github-actions` bumps the action SHAs, `gomod` the Go modules, `pub` the root Dart package's dependencies.

### Build / Deploy

Nothing deploys: a release is a set of tags, cut by hand on the merge commit after merge. Dependabot never moves the `<workflow>/vN` tags.

- Workflow change: tag `<workflow>/vX.Y.Z`, then move `<workflow>/vN` (additive) or cut a new major (semantic).
- Hook or policy change: tag a new `hooks/vX.Y.Z`.
- Commands, signing, consumer PR order: [Roll out a policy change](docs/workflow-sync.md#roll-out-a-policy-change).

## Workflows

All are called at job level and grant `contents: read` unless stated. Never path-filter a job that is a required check ([why](README.md#decision-log)). Wire a new caller: [Onboard a caller](docs/workflow-sync.md#onboard-a-caller), [Onboard a repo](docs/dependency-automation.md#onboard-a-repo).

### Docs-only and release PRs

Skip steps, never jobs. `go-lint`, `go-test`, `go-docker`, `go-coverage` and `python-docker` run the `pr-scope` block (`scripts/pr-scope.sh`, inlined byte-identical) after a `fetch-depth: 2` checkout. When every file the PR changes is a root `*.md`, a `docs/**/*.md` or `.release-please-manifest.json`, the expensive steps are skipped; the job still runs, so required check names still report.

| Workflow | Skipped | Still runs |
|---|---|---|
| `go-lint` | golangci-lint install, run, fmt, config verify, `go mod tidy -diff` | `workflow-sync` |
| `go-docker` | `docker build` | Dockerfile vs `go` directive gate |
| `go-coverage` | artifact download, threshold gate, PR comment | `.testcoverage.yml` and `go.mod` checks |
| `python-docker` | buildx, build, smoke test | Dockerfile exists |
| `go-test` | `setup-go`, `go test`, artifact upload | checkout |

- Skip needs a `pull_request` merge commit with both parents. Anything else (push, depth-1 checkout, git error, empty diff) sets `skip=false` and runs everything.
- Any file under a `testdata` path, a root-level non-`.md` file, a nested `.md` outside `docs/` or a manifest below the root runs everything.
- `go-vuln`, `gitleaks`, `pr-title` and every `python-ci` / Python lint, typecheck, test, vuln step never skip: they are about a minute each or security gates.
- `go-test` and `go-coverage` skip on the same PRs, so `coverage` never waits on a missing artifact. A caller still on an inline `test` job that does not skip is safe on any `go-coverage` version; one that skips needs this block in `go-coverage`.

### zizmor audit

Callers get the zizmor audit from the lint workflows (`go-lint`, `python-lint`, `python-ci`, `flutter-lint`, `docs-lint`):

- Set `with: {zizmor: true}` on the lint job. Opt-in: rule `ci-lint-sync` does not require it ([why](README.md#decision-log)).
- Copy `templates/zizmor.yml` to `.github/zizmor.yml`: zizmor flags `<workflow>/vN` refs under its default `hash-pin` policy. Rule `zizmor-config` keeps the file to that one policy.
- Runs `zizmor --persona=regular` over `.github/workflows/`; findings fail the job.
- Inputs `zizmor-version` and `zizmor-sha256` default to this repo's `.zizmor-version` and `.zizmor-sha256`; a different version needs its own digest.

### `go-lint.yml`

```yaml
jobs:
  lint:
    if: github.event.pull_request.draft == false
    uses: tclavelloux/promy-github-workflows/.github/workflows/go-lint.yml@go-lint/v1
    with:
      workflow-sync: true
      zizmor: true
```

Fails on:

- `golangci-lint run` findings, with the caller's `.golangci.yml`.
- `golangci-lint fmt --diff`: unformatted code.
- `golangci-lint config verify`: `.golangci.yml` invalid for the pinned version.
- `go mod tidy -diff`: `go.mod`/`go.sum` not tidy (Go 1.23+).
- `workflow-sync` findings, when `workflow-sync: true` (required by rule `ci-lint-sync`). Runs as the last step, even after an earlier failure. Needs `- id: workflow-sync` in the caller's `.pre-commit-config.yaml`.
- [hygiene hooks](#hygiene-hooks-in-ci): always on, docs-only PRs included.
- `zizmor` findings, when `zizmor: true` ([zizmor audit](#zizmor-audit)). Runs after `workflow-sync`.

A `.golangci-version` that differs from the `golangci-lint-version` default emits a `::warning`, never a failure.

Local twin: the `repo: local` hooks that rule `precommit-go-hooks` requires, as in `promy-template-go/.pre-commit-config.yaml`.

### `go-test.yml`

```yaml
test:
  if: github.event.pull_request.draft == false
  uses: tclavelloux/promy-github-workflows/.github/workflows/go-test.yml@go-test/v1
  with:
    timeout-minutes: 20
```

Tests that need Redis:

```yaml
  with:
    timeout-minutes: 20
    redis: true
```

- Check name: `test / test` (caller job `test`, reusable job `test`). Update the branch ruleset's required context from `test`.
- Runs `go test -tags="$BUILD_TAGS" -race -failfast -coverpkg=./... -covermode=atomic -coverprofile=coverage.raw.out -count=1 ./...` on `ubuntu-latest`, then uploads artifact `coverage-profile` (`coverage.raw.out`, 1 day, `if-no-files-found: error`) for `coverage`. Keep the command in step with `make check-coverage`.
- Inputs: `timeout-minutes` (required, number), `go-version-file` (default `go.mod`), `redis` (boolean, default `false`), `build-tags` (string, default empty; comma-separated, passed to `go test -tags`).
- `timeout-minutes` has no fleet default; `workflow-sync` checks its presence only ([Not governed](docs/workflow-sync.md#not-governed)). Size it per repo at about twice the slowest recent green `test / test`, and raise it in the PR that grows the suite.
- A job that hits `timeout-minutes` ends `cancelled`, not `failure`, with the annotation `The job has exceeded the maximum execution time`. Read a cancelled `test` with every package passed as a timeout, and blocked auto-merge as its symptom.
- `redis: true` starts `redis:7` on `localhost:6379`, waits for `redis-cli ping` to report healthy, and exports `REDIS_TEST_DSN=redis://localhost:6379/15` to the test step. No other services.
- `workflow-sync` requires this job from `hooks/v1.11.0`; earlier tags require the inline job it replaces. Bump `rev:` in the same PR that adopts it.
- Docs-only and release PRs skip `setup-go`, `go test` and the upload; the job still reports green.

### `go-coverage.yml`

Gates the profile `go-test.yml` uploads; it runs no tests. Thresholds and exclusions come only from the caller's `.testcoverage.yml` (also read by the pre-push hook); `module-prefix` comes from `go.mod`.

```yaml
coverage:
  needs: test
  permissions:
    contents: read
    pull-requests: write
  uses: tclavelloux/promy-github-workflows/.github/workflows/go-coverage.yml@go-coverage/v2
```

- A missing `.testcoverage.yml` fails the job (no zero-threshold fallback). Canonical shape: `promy-crm`'s.
- One sticky PR comment: statement-weighted per-package breakdown; on failure, every file below threshold with its uncovered line ranges. The comment posts before the check goes red.
- Exact `coverage` job shape: rule `ci-job-permissions`. Set no `secrets:` key; `GITHUB_TOKEN` reaches the called workflow without it. Inputs `coverage-artifact` (default `coverage-profile`) and `profile-filename` (default `coverage.raw.out`) match what `go-test.yml` uploads.

### `go-vuln.yml`

Fails on any **called** vulnerability (reachable from the caller's code, not merely in `go.sum`).

```yaml
  vuln:
    if: github.event.pull_request.draft == false
    uses: tclavelloux/promy-github-workflows/.github/workflows/go-vuln.yml@go-vuln/v1
```

- Gate: `scripts/go-vuln-gate.sh`, inlined in the workflow. Parses `govulncheck -format json`; `args` may not contain `-format` or `-json`.
- Fails on any called advisory except an unexpired entry of the accepted list. A scanner or list error also fails (fail closed).
- Accepted list: literal `GO_VULN_ACCEPT` env on the scan step in `go-vuln.yml` ([why](README.md#decision-log)).
- Entry: `<GO-ID> <expires YYYY-MM-DD> <issue URL> <reason>`, one per line. Expiry at most 90 days ahead (`internal/syncheck/go_vuln_gate_test.go`). Valid through the expiry date (UTC).
- Accepted IDs print as `::notice` and in the step summary table "Accepted advisories". Within 14 days of expiry (expiry day included) they print `::warning` with status `expiring`; the job stays green. An expired entry turns `vuln` red again.
- Add, renew or remove an entry only by PR to `go-vuln.yml`, then tag a new `go-vuln/v1.x.y` and move `go-vuln/v1`. Runbook: [Accepting an advisory](docs/dependency-automation.md#accepting-an-advisory).
- Precondition for an entry: evidence that the affected feature is unused in repo code and in Yokai's setup, and a tracking issue.
- Never list a stdlib advisory that has a fix: `go-vuln-fix` bumps the `go` directive.
- `hooks/go-vuln.sh` applies the same list, read from `go-vuln.yml` next to the hook.

### `go-docker.yml`

```yaml
  docker:
    if: github.event.pull_request.draft == false
    uses: tclavelloux/promy-github-workflows/.github/workflows/go-docker.yml@go-docker/v1
```

1. Static gate: each `golang:` base image in each listed Dockerfile must match the `go` directive's minor (`golang:1.26` vs `go 1.26.8` passes).
   - Fails: minor mismatch; a listed file missing (set `dockerfiles` to the files the repo ships); `golang:latest` or any tag without X.Y.
   - Passes with a `::notice`: a file with no `golang:` line. Every `golang:` stage of a multistage file is checked.
2. `docker build`, no push. `build: false` skips it.

Required iff the repo has a root `Dockerfile` (rule `ci-jobs`).

### `python-ci.yml`

One job per uv project (matrix over `projects`) running lint, typecheck, test and vuln as steps named `lint: ...`, `typecheck: ...`, `test: ...`, `vuln: ...`. One checkout, one `setup-uv`, one `uv sync --frozen` per project instead of four. Every step runs even when an earlier one failed; the job fails when any step failed.

```yaml
jobs:
  check:
    if: github.event.pull_request.draft == false
    uses: tclavelloux/promy-github-workflows/.github/workflows/python-ci.yml@python-ci/v1
    with:
      projects: '["src/leaflet","src/store"]'
      workflow-sync: true
      zizmor: true
```

- Check name per project: `check / check (src/store)`.
- Inputs: `projects`, `ruff-version`, `deptry-args`, `baseline-file`, `require-baseline`, `basedpyright-args`, `markers`, `pytest-args`, `osv-scanner-version`, `osv-scanner-sha256`, `osv-args`, `workflow-sync`, `zizmor`, `zizmor-version`, `zizmor-sha256`. Defaults and semantics equal those of the four workflows below; `args` became `basedpyright-args`, `pytest-args` and `osv-args`.
- Steps and failure conditions: the tables of `python-lint` ([hygiene hooks](#hygiene-hooks-in-ci) included), `python-typecheck`, `python-test` and `python-vuln` below. Once per run (matrix index 0): ruff, pin drift, `.python-version`, `projects`, `workflow-sync`, `zizmor` (when `zizmor: true`).
- Logic: `scripts/python_pins.py` and `scripts/python_coverage_floor.py`, both inlined and compared byte-for-byte by the governance tests.
- Migrating: bump the caller's `workflow-sync` hook `rev:` to the `hooks/vX.Y.Z` cut with this change (older revs reject `check` as an unknown job), replace the four caller jobs with `check`, remove them from `automerge.needs` and add `check`, swap the required checks (see below). Rule `ci-jobs` accepts either shape and rejects a mix.
- `python-lint`, `python-typecheck`, `python-vuln` and `python-test` stay for callers that have not migrated.

### Python workflows

`python-{lint,typecheck,vuln,test,docker}.yml`, one caller job each (`lint`, `typecheck`, `vuln` and `test` are superseded by `python-ci.yml` above):

```yaml
jobs:
  lint:
    if: github.event.pull_request.draft == false
    uses: tclavelloux/promy-github-workflows/.github/workflows/python-lint.yml@python-lint/v1
    with:
      projects: '["src/leaflet","src/store"]'
      workflow-sync: true
  typecheck:
    if: github.event.pull_request.draft == false
    uses: tclavelloux/promy-github-workflows/.github/workflows/python-typecheck.yml@python-typecheck/v1
    with:
      projects: '["src/leaflet","src/store"]'
  # vuln, test, docker: same shape with python-vuln, python-test, python-docker
```

Start from `templates/python/` (`ci.yml`, `dependabot.yml`, `pre-commit-config.yaml` with the hygiene hooks that rule `precommit-hygiene-hooks` requires, `Makefile`, `vuln-fix.yml`).

Shared contract:

- `projects`: JSON array string of uv project directories (a directory with a tracked `uv.lock`). `workflow-sync` rule `ci-projects` requires exactly the repo's uv projects (`docker`: those with a `Dockerfile`).
- Check names are fixed per project: `lint / lint (src/store)`. Use those names in the ruleset's required checks.
- A listed project without its `uv.lock` (or `Dockerfile` for `python-docker`) fails the job.
- uv version: the caller's `.uv-version`. Missing or malformed fails; no `latest` fallback.
- `uv sync --frozen` everywhere. pytest, pytest-cov, deptry and basedpyright come from the project's own `dev` group.
- No `permissions:` and no secrets on these caller jobs (rule `ci-job-permissions`).

#### `python-lint.yml`

| Check | Fails when |
|---|---|
| `ruff check`, `ruff format --check` | Findings, with the caller's `ruff.toml`, at the `ruff-version` input |
| projects | A listed project lacks `pyproject.toml` or `uv.lock`, or a tracked `uv.lock` is not listed |
| uv pin drift | `.uv-version`, the `astral-sh/uv-pre-commit` `rev:`, a `COPY --from=ghcr.io/astral-sh/uv:X` or a `[tool.uv] required-version` floor disagree |
| ruff pin drift | `.ruff-version`, the `astral-sh/ruff-pre-commit` `rev: vX` or a `required-version` floor in `ruff.toml` / `[tool.ruff]` disagree |
| `.python-version` | Missing in a project, disagrees with `FROM python:X.Y`, or violates `requires-python` |
| `uv lock --check` | `uv.lock` stale against `pyproject.toml` |
| deptry | Findings in the frozen env |
| `workflow-sync` | Findings, when `workflow-sync: true`. Needs `- id: workflow-sync` at `hooks/v1.4.0` or later (the Python profile) |
| [hygiene hooks](#hygiene-hooks-in-ci) | Any id fails (matrix index 0 only) |
| zizmor | Findings, when `zizmor: true` (matrix index 0 only). Inputs `zizmor-version` and `zizmor-sha256`: [zizmor audit](#zizmor-audit) |

- Drift checks read tracked files only and discover every uv project, template directories included. One annotation per mismatching file.
- A missing pin in a uv project is an error: no `.uv-version`, no `required-version`, a Dockerfile with no uv `COPY`.
- `required-version` is a floor; `.uv-version` must satisfy it. An exact `==X` passes with a warning (it breaks Dependabot's uv updater).
- `.ruff-version` differing from the `ruff-version` input warns only.
- Logic: `scripts/python_pins.py`, inlined into the workflow; tests in `scripts/tests/`.

#### `python-typecheck.yml`

`basedpyright --baselinefile .basedpyright/baseline.json` per project. New errors and warnings fail; baselined ones pass.

- A missing baseline fails with the command to create it. Set `require-baseline: false` only for a project with zero findings: basedpyright writes no file then.
- Regenerate a baseline only to shrink it.

#### `python-vuln.yml`

`osv-scanner scan source --lockfile <project>/uv.lock`. No reachability analysis: any advisory in the lock fails, minus ignores.

- Config: `<project>/osv-scanner.toml`, else root `osv-scanner.toml`. Each ignore needs `id`, `reason`, `ignoreUntil` within 90 days (rule `osv-ignore-expiry`).
- The binary is rejected unless its sha256 equals the `osv-scanner-sha256` input.

#### `python-test.yml`

`pytest -m "<markers>" --cov --cov-fail-under=<fail_under>` per project.

- Floor: `[tool.coverage.report] fail_under` in the project's `pyproject.toml`, also used by `make check-coverage`. Missing, zero, negative, non-numeric or above 100 fails.
- Warns when `[tool.coverage.run]` has no `source`.
- Logic: `scripts/python_coverage_floor.py`, inlined.

#### `python-docker.yml`

Builds each project's Dockerfile (`linux/amd64`, no push), then `docker run --rm <image> <smoke-command>`, which must exit 0. Timeout 45 minutes.

- Build context: each project directory unless the optional `context` input is set (see the `on.workflow_call` block in [`python-docker.yml`](.github/workflows/python-docker.yml)).

### `docs-lint.yml`

Runs `workflow-sync` (docs profile) in a repo with no `go.mod` or `uv.lock`. Single job, check name `lint / lint`. Inputs `zizmor`, `zizmor-version`, `zizmor-sha256` ([zizmor audit](#zizmor-audit)); no secrets.

```yaml
jobs:
  lint:
    if: github.event.pull_request.draft == false
    uses: tclavelloux/promy-github-workflows/.github/workflows/docs-lint.yml@docs-lint/v1
    with:
      zizmor: true
```

- Root `.workflow-sync-profile` holding `docs`. A root `go.mod` or a tracked `uv.lock`/`pyproject.toml` beside it fails with `profile`.
- `.pre-commit-config.yaml`: `- id: workflow-sync` at `hooks/v1.8.0` or later; earlier tags report `profile`.
- [hygiene hooks](#hygiene-hooks-in-ci): always on.
- Start from `templates/docs/`; its `pre-commit-config.yaml` carries the hygiene hooks that rule `precommit-hygiene-hooks` requires.

### `flutter-lint.yml`

Installs the Flutter SDK from the caller's `.flutter-version`, then lints. Check name `lint / lint`. No secrets.

```yaml
jobs:
  lint:
    if: github.event.pull_request.draft == false
    uses: tclavelloux/promy-github-workflows/.github/workflows/flutter-lint.yml@flutter-lint/v1
    with:
      workflow-sync: true
      l10n-guard: true
      zizmor: true
```

- Input `workflow-sync` (boolean, default `false`; rule `ci-lint-sync` requires `true`). Runs the `workflow-sync` hook as the last step, even after an earlier failure; needs `- id: workflow-sync` in `.pre-commit-config.yaml`.
- Input `l10n-guard` (boolean, default `false`; rule `flutter-l10n-guard` requires `true`). Runs the `flutter-l10n-guard` hook over the repo after `workflow-sync`, even after an earlier failure, unless the Flutter SDK setup failed; needs `- id: flutter-l10n-guard` in `.pre-commit-config.yaml`. Rule: [docs/workflow-sync.md](docs/workflow-sync.md).
- [hygiene hooks](#hygiene-hooks-in-ci): always on, after `workflow-sync`.
- Inputs `zizmor`, `zizmor-version`, `zizmor-sha256`: [zizmor audit](#zizmor-audit). The audit runs after `workflow-sync`, the hygiene hooks and `l10n-guard`.
- `.flutter-version`: one plain `X.Y.Z` (a leading `v` is dropped). Missing, empty or malformed fails the run; there is no `latest` fallback. The file must equal the fleet pin (rule `flutter-version`). `subosito/flutter-action` cannot read this file itself, so a resolve step passes the value as `flutter-version`.
- Steps: `flutter pub get --enforce-lockfile` (a stale `pubspec.lock` fails), `dart format --set-exit-if-changed .`, `dart analyze --fatal-infos`. Format and analyze both report.
- Start from `templates/flutter/`: `ci.yml`, `pre-commit-config.yaml` (the `flutter-l10n-guard` governance hook, the local `dart-format`, `dart-analyze` and `flutter-test` hooks that rule `precommit-dart-hooks` requires, and the hygiene hooks with the build_runner excludes that rule `precommit-hygiene-hooks` requires), `Makefile`, `dependabot.yml`.

### `flutter-test.yml`

```yaml
test:
  if: github.event.pull_request.draft == false
  uses: tclavelloux/promy-github-workflows/.github/workflows/flutter-test.yml@flutter-test/v1
  with:
    timeout-minutes: 20
```

- Check name: `test / test`.
- Same SDK resolution and `pub get --enforce-lockfile` as `flutter-lint`.
- Runs `flutter test --coverage`, then uploads artifact `coverage-lcov` (`coverage/lcov.info`, 1 day, `if-no-files-found: error`). Nothing gates the artifact yet.
- Inputs: `timeout-minutes` (required, number).

### `flutter-vuln.yml`

`osv-scanner scan source --lockfile pubspec.lock`. No reachability analysis: any advisory in the lock fails, minus ignores. Check name `vuln / vuln`. No secrets, no Flutter SDK.

```yaml
vuln:
  if: github.event.pull_request.draft == false
  uses: tclavelloux/promy-github-workflows/.github/workflows/flutter-vuln.yml@flutter-vuln/v1
```

- Scans the root `pubspec.lock` only; a missing lock fails the job instead of passing with nothing scanned.
- Config: root `osv-scanner.toml`, else none. Each ignore needs `id`, `reason`, `ignoreUntil` within 90 days (rule `osv-ignore-expiry`).
- Inputs `osv-scanner-version`, `osv-scanner-sha256` and `args`. The binary is rejected unless its sha256 equals `osv-scanner-sha256`; the defaults equal `python-vuln.yml`'s.
- Local twin: the `flutter-vuln` hook and `make vuln`.

### `gitleaks.yml`

Scans the PR's commit range with `gitleaks/gitleaks-action`. Check name `gitleaks / gitleaks`. No inputs, no secrets.

```yaml
gitleaks:
  if: github.event.pull_request.draft == false
  permissions:
    contents: read
    pull-requests: read
  uses: tclavelloux/promy-github-workflows/.github/workflows/gitleaks.yml@gitleaks/v1
```

- Job-level `permissions:` is mandatory: the action reads the PR's commits, and the repo default token has `pull-requests: none`.
- Checks out full history (`fetch-depth: 0`); pinned in the workflow, never in callers.
- Rules: [docs/workflow-sync.md](docs/workflow-sync.md) (`ci-job-ref`, `ci-job-permissions`).
- Moving an inline `gitleaks` job here renames the required check: [Roll out a policy change](docs/workflow-sync.md#roll-out-a-policy-change).
- Local twin: the `gitleaks` pre-commit hook.

### `pr-title.yml`

Fails when the PR title is not a Conventional Commits string. The squash commit on `main` is the PR title, and release-please parses it.

```yaml
name: PR Title

on:
  pull_request:
    types: [opened, edited, reopened, synchronize]

permissions:
  contents: read

jobs:
  pr-title:
    permissions:
      contents: read
      pull-requests: read
    uses: tclavelloux/promy-github-workflows/.github/workflows/pr-title.yml@pr-title/v1
```

Copy it verbatim (rule `pr-title`):

- Job-level `permissions:` is mandatory. The repo default token has `pull-requests: none`; without the grant the run reports `startup_failure` with no jobs and no log.
- `edited` is mandatory: without it, fixing a title never re-runs the check.
- `pull_request`, never `pull_request_target` (rule `dangerous-trigger`).

Defaults match the fleet type list (rule `precommit-commit-msg`), so callers pass no `with:`.

### `release-please.yml`

Opens and updates the release PR from Conventional Commits on `main`; cuts the tag and GitHub release on merge.

Copy `templates/release-please.yml` verbatim to `.github/workflows/release-please.yml` (rule `release-please`): `on: push: [main]`, job `release-please` with exactly `contents: write` + `pull-requests: write`, `uses: ...release-please.yml@release-please/v1`. Every profile does the same; a Flutter repo adds the App secrets first.

- Map the two App secrets explicitly; `secrets: inherit` fails `workflow-sync`.
- With the App secrets, the release PR is opened by the App, so CI runs on it, and its tags trigger the caller's `push: tags` / `release` workflows. A failed token mint fails the run.
- Without them, `GITHUB_TOKEN` opens the PR, CI does not run, and the run emits a `::warning`. Close and reopen the PR before merging.
- Release PRs are never auto-merged ([automerge gate](docs/dependency-automation.md#excluded-dependencies)).
- Release PR branch: `release-please--branches--main--components--<package-name>` when `package-name` is set.

### `dependabot-automerge.yml`

Squash-merges a Dependabot or `promy-fleet-bot` vuln-fix PR once every check on its head commit is green. Gate rules and refusal reasons: [docs/dependency-automation.md](docs/dependency-automation.md#automerge-gate).

Last job of the caller's `ci.yml` (rule `ci-automerge`; template `templates/ci-automerge-job.yml`):

```yaml
  automerge:
    needs: [lint, vuln, test, coverage, gitleaks]   # every other job
    if: github.event.pull_request.user.login == 'dependabot[bot]' || github.event.pull_request.user.login == 'promy-fleet-bot[bot]'
    permissions:
      contents: write
      pull-requests: write
      checks: read
      actions: read
      statuses: read
    uses: tclavelloux/promy-github-workflows/.github/workflows/dependabot-automerge.yml@dependabot-automerge/v1
    secrets:                                         # optional: rebase request on stale branches
      APP_CLIENT_ID: ${{ secrets.APP_CLIENT_ID }}
      APP_PRIVATE_KEY: ${{ secrets.APP_PRIVATE_KEY }}
```

Defaults are the Go behaviour. A uv repo adds:

```yaml
    with:
      ecosystems: uv
      exclude-dependencies: |
        torch*
        numpy
```

A Flutter repo passes no `ecosystems`, so pub bumps stay human-reviewed ([why](docs/workflow-sync.md#profiles)).

A refusal exits 0 with a `::notice` and a step summary. A branch behind its base under a strict ruleset, or a refused merge, also ends green; with the App secrets, a Dependabot PR gets an App-authored `@dependabot rebase`. Details and the excluded-dependency rationale: [docs/dependency-automation.md](docs/dependency-automation.md#stale-branches).

Stop Dependabot proposing a Go module fleet-wide: add it to `GoDependabotIgnores` ([`internal/syncheck/policy.go`](internal/syncheck/policy.go)); runbook: [Ignoring a dependency](docs/dependency-automation.md#ignoring-a-dependency).

### Vuln fix

`go-vuln-fix.yml` (govulncheck, called advisories) and `python-vuln-fix.yml` (osv-scanner over each `uv.lock`) run weekly and open one `fix(deps)` PR, or update a rolling issue for what needs a human. Behaviour, refusals, dedupe, the `vuln-record` notice and App-token fallback: [docs/dependency-automation.md](docs/dependency-automation.md#vuln-fix).

Copy the caller to `.github/workflows/vuln-fix.yml` from `templates/go-vuln-fix-caller.yml` or `templates/python/vuln-fix.yml` (rule `vuln-fix`): `schedule` + `workflow_dispatch`, non-cancelling concurrency group, job `fix` with exactly `contents: write`, `pull-requests: write`, `issues: write`. Python also sets `projects` to every uv project.

- Map the App secrets explicitly; never `secrets: inherit`.

### `pin-drift.yml`

Not reusable. Runs monthly and on `workflow_dispatch`. Manifest, issue and bump procedures: [docs/pin-bumps.md](docs/pin-bumps.md).

### `coverage-pin-sync.yml`

Not reusable. Runs on Dependabot PRs that bump `vladopajic/go-test-coverage`. `promy-fleet-bot` commits the matching go-test-coverage pin sync (via `scripts/coverage-pin-sync.sh`; files: [docs/pin-bumps.md](docs/pin-bumps.md)) and comments that a human must merge.

- Needs `APP_CLIENT_ID` and `APP_PRIVATE_KEY` as Dependabot secrets: Dependabot-triggered runs do not see Actions secrets. Without them the job fails with an error naming the fix.
- Never automerged. The bump forces a fleet Makefile rollout: [docs/pin-bumps.md](docs/pin-bumps.md).

## Pre-commit hooks

`.pre-commit-hooks.yaml` declares the hooks; scripts live in `hooks/`, except `flutter-l10n-guard` (the root Dart package) and `workflow-sync` (`cmd/workflow-sync`). The repo is public: pre-commit clones it over anonymous HTTPS.

```yaml
repos:
  - repo: https://github.com/tclavelloux/promy-github-workflows
    rev: hooks/vX.Y.Z   # latest immutable tag; never hooks/v1
    hooks:
      - id: no-direct-commit-to-main
      - id: go-vuln        # Go repos; Python repos use py-vuln, Flutter repos flutter-vuln
      - id: workflow-sync
      - id: flutter-l10n-guard   # Flutter repos
```

- Rule `precommit-governance-repo` requires this entry with an immutable rev and both `no-direct-commit-to-main` and `workflow-sync`.
- Rule `vuln-target` requires `go-vuln`/`py-vuln`/`flutter-vuln` iff the Makefile has a `vuln:` target.
- Rule `flutter-l10n-guard` requires `flutter-l10n-guard` in Flutter repos.
- Rule `precommit-hygiene-hooks` requires the generic `pre-commit-hooks` set in every profile; Go repos copy `templates/pre-commit-hygiene.yaml`, the other profiles take it from their `pre-commit-config.yaml` template. The rule also requires `args` with `--enforce-all` and a `--maxkb=<n>` flag on `check-added-large-files`, and `--assume-in-merge` on `check-merge-conflict`: without them both hooks check nothing in CI. The templates carry them.

### Hygiene hooks in CI

`go-lint`, `python-lint`, `python-ci`, `docs-lint` and `flutter-lint` each run a `Check hygiene hooks` step, so bot commits and clones without `make setup` cannot bypass the hooks.

- Runs `pre-commit run <id> --all-files` for each `precommit-hygiene-hooks` id, after `workflow-sync`.
- Always on, no input; Python workflows run it once (matrix index 0). Skipped only when the checkout failed or the run was cancelled; runs even after an earlier lint failure and on docs-only PRs.
- Fails once at the end and lists every failing id.
- An id pre-commit cannot run at the pre-commit stage (`No hook with id`: not configured, or another stage) emits a `::warning` and is skipped, never a failure. Any other non-zero exit fails.
- The id list is one `HYGIENE_HOOKS` env var per workflow; a test keeps it equal to the policy list and the `pre-commit` pin equal to the `workflow-sync` step's.
- `check-added-large-files` and `check-merge-conflict` need the `args` the rule requires, else they pass vacuously.
- `--assume-in-merge` flags any line that is exactly `=======`, including a Markdown or RST setext underline under a 7-character title. Use ATX `#` headings or a different underline length.

### `no-direct-commit-to-main`

Fails a commit on a protected branch (`main` by default) or on a detached `HEAD`. Other branches: `args: [main, release]`. Early feedback only; the server-side `protect-main` ruleset is the control.

### `go-vuln`

Fleet-pinned `govulncheck`, same Go toolchain as CI. Stages `pre-push`, `manual`.

- Version: `.govulncheck-version` at the pinned `rev:`.
- `GOTOOLCHAIN` set from `go.mod` (`toolchain`, else `go`) when it is a full `x.y.z`.
- With that `x.y.z` toolchain, `govulncheck` is built with it and runs with its `bin` first on `PATH` and no inherited `GOROOT`: a scanner built with an older Go cannot analyse newer code.
- Binary cached under `${XDG_CACHE_HOME:-~/.cache}/promy-go-vuln/v<version>-go<x.y.z>/`, or `.../v<version>/` without such a toolchain.

| Context | Mode |
|---|---|
| `pre-push`, range touches `go.mod`/`go.sum` | block |
| `pre-push`, otherwise | warn (exit 0) |
| `manual`, `make vuln`, `--all-files` | block |

- `GO_VULN_MODE=block|warn` overrides. Block mode fails closed on scanner errors.
- `make vuln` target: `templates/Makefile.vuln.mk` (`pre-commit run go-vuln --hook-stage manual`).
- Bypass once: `SKIP=go-vuln git push`.

### `py-vuln`

osv-scanner over every tracked `uv.lock`, with `python-vuln.yml`'s config lookup. Stages `pre-push`, `manual`.

- Version: `.osv-scanner-version` at the pinned `rev:` (`OSV_SCANNER_VERSION` overrides). Installed with `go install`, so Go must be on `PATH`.
- Blocks a push that changes a `uv.lock`, `pyproject.toml` or `osv-scanner.toml`; warns otherwise; `manual`, `make vuln`, `--all-files` block. `PY_VULN_MODE=block|warn` overrides.
- `make vuln` target: `templates/python/Makefile`. Bypass once: `SKIP=py-vuln git push`.

### `flutter-vuln`

osv-scanner over the tracked root `pubspec.lock`, with `flutter-vuln.yml`'s config. Stages `pre-push`, `manual`.

- Version: `.osv-scanner-version` at the pinned `rev:` (`OSV_SCANNER_VERSION` overrides). Installed with `go install`, so Go must be on `PATH`.
- Blocks a push that changes `pubspec.lock`, `pubspec.yaml` or `osv-scanner.toml`; warns otherwise; `manual`, `make vuln`, `--all-files` block. `FLUTTER_VULN_MODE=block|warn` overrides.
- No tracked `pubspec.lock`: exits 0.
- `make vuln` target: `templates/flutter/Makefile`. Bypass once: `SKIP=flutter-vuln git push`.

### `flutter-l10n-guard`

Flags hard-coded UI strings in Flutter code. `language: dart`, stages `pre-commit`, `manual`; runs on `lib/**.dart` minus `*.g.dart`, `*.freezed.dart`, `lib/l10n/generated/` and any `domain/` or `data/` directory (no UI there).

- Source: the Dart package at this repo's root (`pubspec.yaml`, `bin/`, `lib/`, `test/`). pre-commit's dart language reads only the root `pubspec.yaml` and compiles `bin/<executable>.dart`.
- Flags a string literal with a letter used as the first positional argument of `Text`/`SelectableText`, or as the value of a text-bearing named argument of a constructor call, or the default value of a text-bearing parameter. Text-bearing: an explicit name (`label`, `hintText`, `title`, ...) or a name ending in `Text`, `Label` or `Title`. Plain functions and `*Exception`/`*Error`/`*Failure` types are skipped (also when a widget carries such a name). Static calls on a capitalised identifier (`AppLogger.info(message: 'x')`) count as constructors: use `// l10n-ignore` or a lowercase instance. Names such as `debugLabel`, `heroTag` and `fontFamily` are never flagged, nor are paths, URLs and asset names (no whitespace, a `/` or a file extension). Parameter defaults count in constructors only. Parentheses, `+` concatenations, both `?:` branches, the right side of `??` and `switch` arms are looked through. Parameter lists: `lib/src/guard.dart`.
- Output `path:line:col: hard-coded UI string '<text>'`; exit 1 on findings, 2 when a file is unreadable (the others are still scanned).
- Exempt a deliberate literal with `// l10n-ignore` on its own line, alone on the line above, or on the closing line of its argument or of the next enclosing boundary (outer argument, collection element, enum constant, parameter, statement; two levels at most). A marker on a widget's closing line exempts all its direct literal arguments.
- Needs the Dart SDK on `PATH` (the Flutter SDK provides it).
- Local run: `pre-commit run flutter-l10n-guard --all-files`. Bypass once: `SKIP=flutter-l10n-guard git commit`.

### `workflow-sync`

Checks the repo's CI wiring (`ci.yml`, `pr-title.yml`, `release-please.yml`, `vuln-fix.yml`, `dependabot.yml`, action pins, `.pre-commit-config.yaml`, `Makefile`, pinned tool files) against the policy at the caller's pinned `rev:`. Profile Go, Python, Flutter or docs. `language: golang`: needs `go` on `PATH`. Stages `pre-commit`, `manual`.

- CI runs it through `go-lint`/`python-lint`/`flutter-lint` with `workflow-sync: true`, or `docs-lint`.
- Repo settings CI cannot read: `GH_TOKEN= scripts/check-repo-settings.sh`.
- New repo: `GH_TOKEN= scripts/apply-repo-settings.sh <owner/repo>` applies those settings, the `protect-main` ruleset and the App secrets ([docs/workflow-sync.md](docs/workflow-sync.md)). Private repos skip secret scanning (GitHub answers 422 without Secret Protection); gitleaks covers them.
- Rules, exemptions, limits: [docs/workflow-sync.md](docs/workflow-sync.md).
- No `.githooks/` and no `core.hooksPath`: `pre-commit install` refuses while it is set (rules `no-githooks`, `make-hookspath`).

## Contributing

- Branch and PR; never commit to `main`. The `protect-main` ruleset requires the `workflow-sync` check here ([Limits](docs/workflow-sync.md#limits)).
- Squash merge only: the PR title, in Conventional Commits form, is the commit on `main`.
- No `.pre-commit-config.yaml` or `Makefile` here: run [Test](#test) and [Lint](#lint) before pushing.
- After merge, cut the tags: [Build / Deploy](#build--deploy).

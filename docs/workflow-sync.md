# workflow-sync

## What runs where

| Where | What | Trigger |
|---|---|---|
| Local hook | `workflow-sync` from `.pre-commit-hooks.yaml`, built with the system `go` (`language: golang`) | `pre-commit` stage on every commit; `pre-commit run workflow-sync --all-files` by hand |
| CI | `Check fleet governance (workflow-sync)`, last step of the `lint` job of `go-lint.yml`, `python-lint.yml`, `python-ci.yml` (matrix index 0 only) or `flutter-lint.yml`; the only step of `docs-lint.yml` | Go/Python/Flutter caller sets `with: workflow-sync: true` on its `lint` job (Python `check` job when it uses `python-ci.yml`); docs caller's `lint` job calls `docs-lint.yml` (no input) |
| CI | `Audit workflows (zizmor)`, last step of the `lint` job of `go-lint.yml`, `python-lint.yml`, `python-ci.yml` (matrix index 0 only), `flutter-lint.yml` and `docs-lint.yml`, after `Install zizmor` | Caller sets `with: zizmor: true` on that job; opt-in, no rule requires it. `.github/zizmor.yml` is auto-discovered |
| By hand | `scripts/check-repo-settings.sh` | `GH_TOKEN= scripts/check-repo-settings.sh [owner/repo ...]` |
| By hand | `scripts/apply-repo-settings.sh`: applies what `check-repo-settings.sh` checks, auto-merge allowed, the `protect-main` ruleset copied from a reference repo with its bypass actors emptied, and the `promy-fleet-bot` secrets; then runs the check | `GH_TOKEN= APP_CLIENT_ID=… APP_PRIVATE_KEY_FILE=<pem> scripts/apply-repo-settings.sh <owner/repo> [reference owner/repo]`, once per new repo |
| By hand | `scripts/emergency-merge.sh`: refuses while another PR has auto-merge queued, comments the reason on the PR, grants a temporary pull-request-only Admin bypass, squash-merges pinned to the head commit, revokes the bypass and verifies the ruleset | `GH_TOKEN= scripts/emergency-merge.sh <owner/repo> <pr-number> <reason>` |
| Governance repo CI | `workflow-sync` job in `ci.yml`: gofmt, `go vet`, `go test`; `vuln` (`go-vuln.yml` via local ref) and `gitleaks` (`gitleaks.yml` via local ref) jobs | Every PR here |

- Local hook and CI step run the same code at the same immutable `rev:` of the caller's `.pre-commit-config.yaml`. Policy and checker ship together.
- The hook needs Go on `PATH` locally. In CI, `setup-go` has already run in `go-lint`; `python-lint`, `python-ci`, `flutter-lint` and `docs-lint` add it for that one step.
- The hook has `always_run: true`, `pass_filenames: false`, `verbose: true`. Verbose prints every exemption on success.
- `--root DIR` checks another directory; default `.`.
- Output: `<file>:<line>: [<rule>] <message>`. With `GITHUB_ACTIONS=true` it also emits `::error file=..,line=..,title=workflow-sync [<rule>]::<message>` annotations.
- Summary line: `workflow-sync: FAIL|OK — N violation(s), M exemption(s)`. Exit 1 on violations, 2 on usage or IO error.
- A sync failure shows as `lint` red. The annotation title names `workflow-sync`.
- The CI step uses `if: inputs.workflow-sync && !cancelled()`, so it reports even when golangci-lint failed.

## Profiles

The checker picks one policy per repo before any rule runs (`internal/syncheck/profile.go`):

| Order | Signal | Profile |
|---|---|---|
| 1 | A regular file `.workflow-sync-profile` at the root holding `docs` (whitespace trimmed, case-sensitive) | Docs |
| 2 | A regular file `go.mod` at the root | Go |
| 3 | Any tracked `uv.lock` or `pyproject.toml` | Python |
| 4 | A regular file `pubspec.yaml` at the root | Flutter |
| 5 | None | `profile` violation; nothing else is checked |

- "Tracked" means `git ls-files` (deleted files excluded) when `--root` is the git toplevel, else a directory walk that skips `.git`, `.venv`, `venv`, `node_modules`, `__pycache__`, `.ruff_cache` (same set as `scripts/python_pins.py`).
- The docs marker is explicit, never inferred from missing files: a repo with no code looks the same as a misconfigured one.
- Marker plus a root `go.mod`, or plus any tracked `uv.lock`/`pyproject.toml`, is a `profile` violation naming the file. Letting the marker win would silently drop the Go/Python gates of a repo that later gains code; letting the code win would silently ignore the marker. A marker holding anything but `docs` is also a `profile` violation. Nested `go.mod` files do not count.
- `go.mod` and a root `pubspec.yaml` each win over Python files (nested ones included): a Go service or a Flutter app may carry Python tooling.
- A root `pubspec.yaml` plus the docs marker or a root `go.mod` is a `profile` violation naming the file: both are app or service signals, so no side wins. A nested `pubspec.yaml` does not count.
- `profile` fails closed, so a repo the policy cannot classify never passes. Its finding names no file (`.`), so it cannot be exempted.
- **uv project**: a directory with a tracked `uv.lock` (`.` for the root). The Python rules derive every project list from this, never from a hardcoded path.

Shared by all profiles: every workflow-file rule, `ci-trigger`, `ci-concurrency`, `ci-permissions`, `ci-draft-skip`, `ci-timeout`, `ci-lint-sync`, `ci-automerge`, `pr-title`, `release-please`, `zizmor-config`, every `precommit-*` rule not scoped to a profile in the tables below, `vuln-target`, `make-setup`, `make-hookspath`, `no-githooks`. Values that differ per profile are in the tables below.

The docs profile (`.workflow-sync-profile`, for a repo with no code such as promy-steering) applies every workflow-file rule, `ci-trigger`, `ci-concurrency`, `ci-permissions`, `ci-draft-skip`, `ci-timeout`, `ci-job-ref`, `ci-job-permissions`, `ci-automerge`, `pr-title`, `zizmor-config`, `dependabot` (`github-actions` only), `precommit-install-types`, `precommit-default-stages`, `precommit-governance-repo`, `precommit-rev`, `precommit-hygiene-hooks`, `precommit-commit-msg`, `make-setup`, `make-hookspath`, `no-githooks`. It skips `ci-projects`, `ci-test-artifact`, `ci-lint-sync` (`docs-lint` always runs the check), `precommit-coverage-hook`, `precommit-no-test-hook`, `precommit-go-hooks`, `vuln-target`, `make-coverage-pin`, `golangci-version`, `testcoverage`, `prod-telemetry-config`, `vuln-fix` and every Python-only rule. `release-please.yml` is optional: absent passes, present is checked like any other profile. Start from `templates/docs/`.

The Flutter profile (a root `pubspec.yaml`) applies every workflow-file rule, every `ci-*` rule, `pr-title`, `release-please`, `zizmor-config`, `dependabot` (`pub` and `github-actions` at `/`), `precommit-install-types`, `precommit-default-stages`, `precommit-governance-repo`, `precommit-rev`, `precommit-hygiene-hooks`, `precommit-commit-msg`, `vuln-target`, `osv-ignore-expiry`, `make-setup`, `make-hookspath`, `unpinned-tool`, `no-githooks`, `flutter-version` and `precommit-dart-hooks`. It skips `ci-projects`, `precommit-coverage-hook`, `precommit-no-test-hook`, `precommit-go-hooks`, `make-coverage-pin`, `golangci-version`, `testcoverage`, `prod-telemetry-config` and every Python-only rule: those wait for the Flutter coverage workflow, and the pre-push `flutter-test` hook is required until it lands. `docker` and `coverage` are unknown `ci.yml` jobs. A `vuln-fix.yml` fails `vuln-fix`: no Flutter vuln-fix workflow exists, so the file is hand-rolled. `templates/flutter/ci.yml` passes no `ecosystems: pub` to automerge, so pub bumps stay human-reviewed (a `0.x` minor bump is breaking under caret, and Dependabot labels it semver-minor). Start from `templates/flutter/`; its `pre-commit-config.yaml` and `Makefile` pass every pre-commit and Makefile rule this profile runs.

## Rules

Transitional job shapes (rule `ci-jobs`): Python accepts `check` or the four legacy jobs. Callers on a `hooks/` rev older than the one cut with this change reject the new shapes, so migrate the rev and the caller in one PR.

Go callers drop `secrets: inherit` from the `coverage` job in the same PR that bumps the hooks rev.

Source of truth: `internal/syncheck/policy.go`, `internal/syncheck/profile.go` and the `register(...)` calls in `internal/syncheck/*.go`.

### All `.github/workflows/*.y{a,}ml`

| Rule | File | Invariant | Why |
|---|---|---|---|
| `sha-pin` | every workflow | Non-local step and job `uses:` is `@<40 lowercase hex>` with trailing `# vX[.Y[.Z]]`. `./` and `docker://` skipped; governance refs go to `governance-ref` | Mutable tags can be repointed without review; the comment lets Dependabot and reviewers see the version |
| `governance-ref` | every workflow | `tclavelloux/promy-github-workflows/.github/workflows/<name>.yml@<name>/v<major>`; majors: go-coverage 2, all others 1 | Callers track the moving per-workflow major. Bare `v1`, `main`, SHAs, immutable `x/v1.2.3` and frozen majors fail. zizmor `unpinned-uses` flags these tag refs by default; `templates/zizmor.yml` (see `zizmor-config`) accepts them |
| `persist-credentials` | every workflow | Every `actions/checkout` step has `with.persist-credentials: false` | Keeps the token out of `.git/config` for later steps |
| `workflow-permissions` | every workflow | Top-level `permissions:` present | Default token is least privilege; jobs widen explicitly |
| `dangerous-trigger` | every workflow | No `pull_request_target`, no `workflow_run` | Base-repo token and secrets against untrusted input |
| `unpinned-tool` | every workflow, `Makefile` | `run:` / recipe contains neither `releases/latest` nor `@latest` | Floating tool versions change CI without a diff |

### `ci.yml`

| Rule | Invariant | Why |
|---|---|---|
| `ci-trigger` | `on` is exactly `pull_request` with `branches: [main]` and `types` = {opened, synchronize, ready_for_review, reopened}. No `push` | One run per PR head; `ready_for_review` re-runs jobs skipped while draft |
| `ci-concurrency` | group `${{ github.workflow }}-${{ github.ref }}`, `cancel-in-progress: true` | Superseded pushes stop burning minutes |
| `ci-permissions` | Top-level exactly `{contents: read}` | Called workflows can only narrow the caller's token |
| `ci-jobs` | Go: required lint, vuln, test, coverage, gitleaks; `docker` required iff a root `Dockerfile` exists, forbidden otherwise. Python: required gitleaks and either the single `check` job (`python-ci.yml`) or all of lint, typecheck, vuln, test (a mix is a finding); `docker` required iff a uv project has a `Dockerfile`, forbidden otherwise. Optional in both: automerge. Flutter: required lint, vuln, test, gitleaks; optional automerge; anything else (docker, coverage, typecheck) is unknown. Docs: required lint, gitleaks; optional automerge; test, coverage, vuln, docker and typecheck are forbidden (named in the finding); anything else is unknown. No release-please requirement. Anything else is an unknown job | Same gate set in every repo of a profile |
| `ci-job-ref` | Go: lint, vuln, docker, test, coverage `uses:` go-lint, go-vuln, go-docker, go-test, go-coverage. Python: check, lint, typecheck, vuln, test, docker `uses:` python-ci, python-lint, python-typecheck, python-vuln, python-test, python-docker. Docs: lint `uses:` docs-lint. Flutter: lint, vuln, test `uses:` flutter-lint, flutter-vuln, flutter-test. All: gitleaks `uses:` gitleaks; automerge `uses:` dependabot-automerge. Exact governance ref | Policy majors move in one place |
| `ci-draft-skip` | Every job except automerge has `if: github.event.pull_request.draft == false` | Drafts do not spend minutes |
| `ci-timeout` | Inline (`runs-on`) jobs set `timeout-minutes` (value free); the Go `test` job passes it as `with.timeout-minutes`, a required input of `go-test.yml` | A hung job cannot burn the budget |
| `ci-job-permissions` | Go: lint, vuln, docker, test carry no `permissions:`; Python: check, lint, typecheck, vuln, test, docker carry none. Docs: lint carries none. Flutter: lint, vuln, test carry none. Go coverage: exactly `{contents: read, pull-requests: write}`, `needs: test`, no `secrets:` key (not even `inherit`). gitleaks (every profile): exactly `{contents: read, pull-requests: read}`, no `secrets:` key | Read default is the repo setting; only coverage (PR comment) and gitleaks (reads the PR's commits) need more; `go-coverage.yml` and `gitleaks.yml` read only `GITHUB_TOKEN`, which a called workflow gets without `secrets:`, and zizmor `secrets-inherit` flags `inherit` |
| `ci-projects` | Python only. `with.projects` of check (or lint, typecheck, vuln and test) is a JSON-array string listing exactly the uv projects; docker lists exactly the uv projects with a `Dockerfile`. Entries are path-cleaned (`./src/app/` = `src/app`) | A project left out has no gate; a listed directory that is not a project fails the reusable workflow |
| `ci-lint-sync` | Go, Python and Flutter: `lint` job (Python `check` job when present) has `with.workflow-sync: true`. Not checked for docs (`docs-lint.yml` has no such input and always runs the check) | Without it CI skips this check and only the local hook guards the repo |
| `ci-automerge` | If present: last job; `needs` = every other job; `if` = `github.event.pull_request.user.login == 'dependabot[bot]' || github.event.pull_request.user.login == 'promy-fleet-bot[bot]'`; permissions exactly `{contents: write, pull-requests: write, checks: read, actions: read, statuses: read}`; `secrets:` optional, when present exactly `{APP_CLIENT_ID: ${{ secrets.APP_CLIENT_ID }}, APP_PRIVATE_KEY: ${{ secrets.APP_PRIVATE_KEY }}}` | A job missing from `needs:` could merge past a red check; only the two App credentials (stale-branch rebase request) cross into the reusable workflow |

### Other workflow files

| Rule | File | Invariant | Why |
|---|---|---|---|
| `pr-title` | `pr-title.yml` | Exists. `on.pull_request.types` = {opened, edited, reopened, synchronize}. Top-level `{contents: read}`. One job `pr-title`, permissions `{contents: read, pull-requests: read}`, uses `pr-title/v1` | PR title is the squash commit release-please parses; without `edited` a fixed title never re-checks |
| `release-please` | `release-please.yml` | Exists (optional for the docs profile, checked when present). `on` is exactly `push: {branches: [main]}`. Top-level `{contents: read}`. One job `release-please`, permissions exactly `{contents: write, pull-requests: write}`, uses `release-please/v1` (a local copy running `googleapis/release-please-action` fails). `secrets:` on the job is optional; when present it is exactly `{APP_CLIENT_ID: ${{ secrets.APP_CLIENT_ID }}, APP_PRIVATE_KEY: ${{ secrets.APP_PRIVATE_KEY }}}` (no `secrets: inherit`, no other key or value) | Releases cut from `main` only; one release workflow for the fleet; only the two App credentials cross into the reusable workflow, so the release PR gets CI |
| `vuln-fix` | `vuln-fix.yml` (optional; not checked for the docs profile; any such file fails in the Flutter profile, which has no governance vuln-fix workflow) | `on` = `schedule` plus optional `workflow_dispatch`. Top-level `{contents: read}`. Concurrency `{group: <workflow>, cancel-in-progress: false}`. One job `fix`, permissions exactly `{contents: write, pull-requests: write, issues: write}`, uses `<workflow>/v1`. `<workflow>` is `go-vuln-fix` for Go and `python-vuln-fix` for Python. Python also: `with.projects` is a JSON-array string listing exactly the uv projects (same parsing as `ci-projects`). `secrets:` on `fix` is optional; when present it is exactly `{APP_CLIENT_ID: ${{ secrets.APP_CLIENT_ID }}, APP_PRIVATE_KEY: ${{ secrets.APP_PRIVATE_KEY }}}` (no `secrets: inherit`, no other key or value) | A running fix is never cancelled mid-PR; no broader token; only the two App credentials cross into the reusable workflow; a Python project left out of `projects` is never patched |
| `zizmor-config` | `.github/zizmor.yml` (optional in every profile, checked when present) | Top-level has only `rules`; `rules` has only `unpinned-uses`; that rule has only `config`, which has only `policies`; `policies` is exactly `{tclavelloux/promy-github-workflows/*: ref-pin}`. No `disable`, `ignore` or other key. Same policy as `templates/zizmor.yml`; no `zizmor.yml`, `zizmor.yaml` or `.github/zizmor.yaml` (zizmor discovers them too) | zizmor's default `unpinned-uses` policy is hash-pin, which flags every `<name>/v<major>` governance ref; this policy accepts tags for the governance repo only and keeps every other `uses:` hash-pinned. Any broader policy or silenced rule would weaken audits fleet-wide |
| `dependabot` | `.github/dependabot.yml` | Flutter: exists with `pub` and `github-actions` entries at directory `/`. Docs: exists with a `github-actions` entry at directory `/`. Go: exists with `gomod` and `github-actions` entries at directory `/`. Python: `github-actions` at `/`; `uv` entries whose `directory`/`directories` (globs allowed) cover every uv project; `docker` entries covering every uv project with a `Dockerfile`, each `docker` entry ignoring `ghcr.io/astral-sh/uv` unconditionally | The bump surface. Python: a Dependabot bump of the Dockerfile uv tag alone turns python-lint's uv-pin drift check red |

### `.pre-commit-config.yaml`

| Rule | Invariant | Why |
|---|---|---|
| `precommit-install-types` | `default_install_hook_types` = {pre-commit, commit-msg, pre-push} | One `pre-commit install` wires every stage |
| `precommit-default-stages` | `default_stages` = {pre-commit}; each `trailing-whitespace`, `end-of-file-fixer` and `check-added-large-files` entry under `pre-commit/pre-commit-hooks` has `stages: [pre-commit]` (the legacy name `commit` is accepted for both) | A hook with no `stages:` runs at every installed stage; without this, gitleaks and the other file hooks run again at commit-msg and pre-push. The pre-commit-hooks manifest declares `stages: [pre-commit, pre-push, manual]` on those three hooks and a manifest `stages` is not overridden by `default_stages`, so they need the explicit value |
| `precommit-governance-repo` | Exactly one entry for `https://github.com/tclavelloux/promy-github-workflows`; `rev` matches `^hooks/v\d+\.\d+\.\d+$`; hooks include `no-direct-commit-to-main` and `workflow-sync` | Immutable rev; the branch guard is early local feedback; the server-side ruleset is the enforcement |
| `precommit-rev` | No repo `rev` is `main`, `master` or `HEAD` | pre-commit never re-resolves a moving rev |
| `precommit-hygiene-hooks` | All profiles. `check-added-large-files`, `check-json`, `check-merge-conflict`, `check-yaml`, `end-of-file-fixer` and `trailing-whitespace` are entries under `https://github.com/pre-commit/pre-commit-hooks` (a `repo: local` hook of the same id does not count). Every entry: no `files`, `types`, `types_or`, `exclude_types`, `pass_filenames`, `entry` or `language`; `args` stay free except `check-added-large-files` must carry `--enforce-all` and a `--maxkb=<n>` flag and `check-merge-conflict` must carry `--assume-in-merge` (without them the hooks check nothing in CI); `check-merge-conflict`, `check-yaml` and `check-json` carry no `stages` other than `[pre-commit]` (the other three: `precommit-default-stages`). Probe paths: `.pre-commit-config.yaml`, `.github/workflows/ci.yml`, `README.md`, `.vscode/settings.json` plus one hand-written source file per profile (`main.go`, `src/app/main.py`, `lib/main.dart`; docs none). No hook `exclude` matches a probe; a top-level `exclude` must not match one and a top-level `files` must match all. Flutter: the `exclude` of `end-of-file-fixer` and `trailing-whitespace` matches `lib/x.g.dart` and `lib/x.freezed.dart`. Python: the same two match `src/app/.basedpyright/baseline.json`. Excludes are tested against these paths, not compared as strings; generated-file excludes are declared per hook. A pattern RE2 cannot compile (lookaround, backreference) is reported as unverifiable; exempt it with a reason. `check-toml` stays optional | Every repo hand-rolled the set and promy-frontend lost it on template adoption. Fixers must not rewrite generated files. A blanket `exclude`, a top-level `exclude`/`files` or a no-op `entry` disables the gate silently. A missing-hooks finding with no pre-commit-hooks repo lands on line 0, so only a file-scope exemption covers it. Templates: `templates/pre-commit-hygiene.yaml` (Go) and the profile templates |
| `precommit-coverage-hook` | Go and Python. Local hook `check-coverage`: entry `make check-coverage`, `language: system`, `pass_filenames: false`, `always_run: true`, `stages: [pre-push]` | Local coverage gate matches CI |
| `precommit-no-test-hook` | Go and Python. No hook id `test`; no pre-push hook other than `check-coverage` whose entry contains `go test` or `make test` (Python: `pytest` or `make test`) | CI owns the test run; `check-coverage` already runs the suite once |
| `precommit-go-hooks` | Go only. Local hooks `golangci-lint`, `golangci-lint-fmt`, `golangci-lint-config-verify` and `go-mod-tidy`, each with the exact `entry` of `promy-template-go/.pre-commit-config.yaml` (compared after trimming whitespace), `language: system`, `pass_filenames: false`, and no `args` or `exclude`. Stages, `types`, `files` and `require_serial` stay free. A hook from another repo does not count | Same commands as `go-lint.yml`; the pin lives in `.golangci-version` (`golangci-version`). The archived dnephin hook broke `go-vet` without a root package ([promy-template-go#8](https://github.com/tclavelloux/promy-template-go/issues/8)). A missing-hook finding lands on line 0, so only a file-scope exemption covers it |
| `precommit-commit-msg` | `conventional-pre-commit` with `stages: [commit-msg]` and `args` = the 11 policy types (feat fix docs style refactor perf test build ci chore revert) | Matches the `pr-title.yml` type list |
| `vuln-target` | Go, Python and Flutter, not docs. Go: `go-vuln` hook present iff the Makefile has a `vuln:` target; recipe exactly `pre-commit run go-vuln --hook-stage manual`. Python: same with `py-vuln` and `pre-commit run py-vuln --hook-stage manual`. Flutter: same with `flutter-vuln` and `pre-commit run flutter-vuln --hook-stage manual` | `make vuln` and the hook cannot diverge |

### `Makefile`

| Rule | Invariant | Why |
|---|---|---|
| `make-setup` | `setup:` recipe is exactly `pre-commit install --install-hooks` | One bootstrap command |
| `make-hookspath` | No `core.hooksPath` anywhere in the Makefile | pre-commit refuses to install while it is set |
| `make-coverage-pin` | Go and Python. Python: a `check-coverage:` target exists. Go: `install-go-test-coverage:` installs `github.com/vladopajic/go-test-coverage/v2@v<GoTestCoverageVersion>` (`policy.go`); `check-coverage:` target exists | Local tool equals the CI action version |
| `make-uv-pin` | Python only. A line `UV := uvx uv@$(shell cat .uv-version)` exists; no recipe line calls bare `uv` (use `$(UV) ...`; `uvx` and words containing `uv` are fine) | make uses the fleet uv whatever is on PATH; a different local uv rewrites `uv.lock` with another `revision` |

### Repo files

| Rule | File | Invariant | Why |
|---|---|---|---|
| `no-githooks` | `.githooks/` | No tracked files (`git ls-files`; filesystem check when `--root` is not a git toplevel) | `core.hooksPath` and pre-commit are mutually exclusive |
| `golangci-version` | `.golangci-version` | Equals `2.15.0` (the `go-lint.yml` default), leading `v` ignored | Local lint equals CI lint |
| `testcoverage` | `.testcoverage.yml` | Go only. Exists; leading comment block mentions `check-coverage` and `go-coverage.yml` | One file feeds the pre-push hook and CI; the comment says so |
| `prod-telemetry-config` | `configs/config.prod.yaml` over `configs/config.yaml` | Go only; skipped without `configs/config.prod.yaml` (libraries). On the merged config Yokai runs with `APP_ENV=prod`: `modules.trace.processor.type` is `otlp-http` (`ProdTraceProcessor`, `policy.go`); `modules.http.server.log.level_from_response` is `true`; when `modules.sql` exists, `modules.sql.log.arguments` is `false`. A key absent from the overlay is read from the base file, and the finding names the file the value comes from | Prod spans reach the sink ([promy-steering#16](https://github.com/tclavelloux/promy-steering/issues/16)), 5xx log at error level, SQL arguments (personal data) stay out of logs |

`golangci-version` and `prod-telemetry-config` are Go only as well.

### Python and Flutter profiles

| Rule | File | Invariant | Why |
|---|---|---|---|
| `osv-ignore-expiry` | every tracked `osv-scanner.toml` | Each `[[IgnoredVulns]]` has `id`, a non-blank `reason` and an `ignoreUntil` date at most 90 days after today. Each `[[PackageOverrides]]` that ignores vulnerabilities (`ignore = true` or `vulnerability.ignore = true`) needs `reason` and `effectiveUntil` under the same bound. Inline `IgnoredVulns = [...]` arrays are rejected | Python and Dart have no reachability analysis, so every ignore must expire and be re-triaged. An expired ignore is not flagged: osv-scanner reports the advisory again and `vuln` goes red on its own. The bound only loosens with time, so a clean commit never turns red later |

### Flutter profile only

| Rule | File | Invariant | Why |
|---|---|---|---|
| `flutter-version` | `.flutter-version` | Equals `FlutterVersion`, leading `v` ignored | The fleet's Flutter SDK decision; `flutter-lint` and `flutter-test` install the SDK from this file |
| `precommit-dart-hooks` | `.pre-commit-config.yaml` | Local hooks (`repo: local`), each `language: system` and `pass_filenames: false`: `dart-format` runs `dart format --set-exit-if-changed .` at `pre-commit` only; `dart-analyze` runs `dart analyze --fatal-infos` at `pre-push` only; `flutter-test` runs `env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE flutter test` at `pre-push` only. `dart-analyze` and `flutter-test` need `always_run: true`; no hook sets `files` or `exclude`; `types` is allowed only as `[dart]` on `dart-format`. Every local hook with these ids is checked | Same commands as CI's `lint` and `test`; without the env prefix a worktree push reports SDK `0.0.0-unknown` (promy-frontend#46). Replaced by `check-coverage` when the Flutter coverage gate lands |
| `flutter-l10n-guard` | `.github/workflows/ci.yml`, `.pre-commit-config.yaml` | The `lint` job has `with.l10n-guard: true` (boolean). The `promy-github-workflows` entry lists the `flutter-l10n-guard` hook. Needs a `hooks/` rev that ships the hook, and a `flutter-lint` major that has the input | User-facing strings live in ARB files; a literal in `Text` or a label argument ships untranslated. Rule and `// l10n-ignore` marker: [README](../README.md#flutter-l10n-guard) |

### Python profile only

| Rule | File | Invariant | Why |
|---|---|---|---|
| `uv-version` | `.uv-version` | Equals `UVVersion` (`0.13.7`), leading `v` ignored | The fleet's uv decision; python-lint ties the uv-pre-commit rev, `[tool.uv] required-version` floors and Dockerfile uv tags to this file |
| `ruff-version` | `.ruff-version`, `.pre-commit-config.yaml` | `.ruff-version` equals `RuffVersion` (`0.17.6`, the python-lint default); an `astral-sh/ruff-pre-commit` entry exists with `rev: v0.17.6` | Local ruff equals CI ruff. python-lint only warns on this drift; the pinned hook rev makes the bump deliberate |
| `python-version` | `<project>/.python-version` | Exists in every uv project and starts with `X.Y` | uv, `requires-python` and `FROM python:X.Y` read it; python-lint compares them |
| `poetry-lock` | any `poetry.lock` | None tracked | uv is the toolchain; a stale lock misleads Dependabot and scanners |
| `coverage-floor` | `<project>/pyproject.toml` | For every project in the `test` job's `projects` (every uv project if unreadable): `[tool.coverage.report] fail_under` is an integer or float in (0, 100] (table, dotted-key or inline-table form) | Same semantics as `scripts/python_coverage_floor.py`, caught at commit time instead of in CI. A missing floor is an error, never zero |
| `toml-parse` | a TOML file a rule reads | Parses | A broken file would otherwise drop its gate silently |

TOML is read by a small built-in parser (`toml.go`), no new dependency. Checked against Python's `tomllib` on 409 real files (pyproject.toml, uv.lock, osv-scanner.toml, ruff.toml): identical values, identical rejections.

### Engine rules

| Rule | Meaning |
|---|---|
| `yaml-parse` | A checked YAML file does not parse, has duplicate keys, or exists but is empty, comment-only or not a mapping (which would otherwise drop its gate silently) |
| `bad-exemption` | Marker with no rule, unknown rule, no reason, or naming `bad-exemption` / `stale-exemption`. Not exemptable |
| `stale-exemption` | Marker that suppressed nothing. Not exemptable |

## Not governed

Measured locals, never flagged:

- `timeout-minutes` values (presence only)
- `services:`
- `env:`
- test command
- coverage floors in `.testcoverage.yml`
- dependency lists
- exact third-party action SHAs (Dependabot owns them; only pinned-ness is checked)
- release-please `with:`
- extra pre-commit hooks, hygiene hook revs and args

## This repo is outside the profile system

`go run ./cmd/workflow-sync --root .` reports violations here by design; do not make it pass wholesale.

- `pr-title.yml` and `release-please.yml` are `workflow_call` definitions; the caller rules do not apply.
- `ci.yml` runs a custom job set (`actionlint`, `zizmor`, `workflow-sync`, `python-scripts`, `vuln`, `gitleaks`), not the Go profile's `lint/vuln/test/coverage/gitleaks`.
- No `.pre-commit-config.yaml` or `Makefile setup`: low value for this repo.
- A new violation count is a regression signal; compare before and after a change rather than targeting zero.

## Exemptions

```yaml
uses: actions/checkout@v4 # sync-exempt: sha-pin vendored fork, tracked in #123
# sync-exempt-file: persist-credentials release job pushes tags with the checkout token
```

- `# sync-exempt: <rule> <reason>`: scope is the line the finding reports, as a trailing comment, or any line of the contiguous comment block directly above it. For an absent key (e.g. a job with no `if:`) the finding reports the parent key's line (`gitleaks:`), so put the marker above that line.
- `# sync-exempt-file: <rule> <reason>`: whole file.
- Reason is mandatory. No reason, unknown rule, or `bad-exemption` / `stale-exemption` as the rule fails with `bad-exemption`.
- A marker that suppresses nothing fails with `stale-exemption`. Delete it when the cause is fixed.
- A finding on line 0 (for example `precommit-hygiene-hooks` when the config has no pre-commit-hooks repo) is covered only by a `sync-exempt-file` marker.
- Every applied exemption prints: `workflow-sync: EXEMPT <file>:<line> [<rule>] <reason>`.
- Markers work in YAML, Makefile and TOML (`#` comments).

## Limits

- Blocks a human merge only through the `protect-main` ruleset, which requires `lint / lint` (it carries `workflow-sync`) on every Go service and library repo and `workflow-sync` on this repo. It has no bypass actors: a red or missing required check blocks every merge, and a `[skip ci]` PR reports no checks, so it cannot merge. Emergencies: [`scripts/emergency-merge.sh`](../scripts/emergency-merge.sh).
- Cannot stop `SKIP=workflow-sync` or `--no-verify` locally. CI still runs the step when the caller wired `workflow-sync: true`.
- Cannot stop a caller pinning an old `rev:`. The old policy passes; visible in review only. The `ci-lint-sync` and `precommit-governance-repo` rules need the caller to be on a rev that has them.
- Cannot stop a caller dropping `with: workflow-sync: true`: `ci-lint-sync` catches it only when the local hook runs.
- Cannot read repo settings; `GITHUB_TOKEN` has no access. `scripts/check-repo-settings.sh` does, run by hand with the keyring token.
- `scripts/check-repo-settings.sh` checks per repo. With no args it discovers the repos (`gh repo list tclavelloux --no-archived`, names matching `promy-*`, this repo included); explicit `owner/repo` args override the list. An empty or failed listing exits 2:
  - Actions default permissions `read`; Actions may NOT create or approve PRs (`can_approve_pull_request_reviews` is `false`). The App opens every fleet bot PR and `dependabot-automerge` only merges, which the setting does not gate.
  - Squash merge on, merge commit off, rebase off. The PR title is the commit release-please parses.
  - Delete head branches on merge on (`delete_branch_on_merge`), so merged PR branches do not pile up on `origin`.
  - Auto-merge allowed (`allow_auto_merge`), so `gh pr merge --auto` queues until required checks pass.
  - A `protect-main` ruleset exists, `active`, with zero bypass actors; a missing or disabled ruleset fails.
  - Vulnerability alerts enabled; automated security fixes enabled.
- Output: `ok|FAIL <repo> <check> (got <value>)`. Exit 1 on any FAIL, 2 when `gh` errors or the discovered list is empty. `GH=<path>` swaps the binary for tests.

## Change the policy

1. Edit `internal/syncheck/policy.go` (constants, majors, job sets, permission sets) and the rule code if the shape changes.
2. Add or update a fixture under `internal/syncheck/testdata/` and a table test.
3. Run `go test -count=1 ./...`. `governance_test.go` guards the duplicated values:
   - go-test-coverage version equals the `go-coverage.yml` pin comment.
   - golangci-lint version equals the `go-lint.yml` default.
   - Commit types equal the `pr-title.yml` `types` default.
   - Every `workflow_call` workflow has a policy major, and the reverse.
   - `gitleaks_workflow_test.go`: `gitleaks.yml` keeps the full-history checkout, `persist-credentials: false`, the `gitleaks/gitleaks-action` step, job permissions `{contents: read, pull-requests: read}` and no `workflow_call` inputs or secrets (callers no longer carry the steps).
   - `templates/` (automerge job, vuln-fix callers for both profiles, `release-please.yml` over both the Go and Python fixtures, `Makefile.vuln.mk`, `pre-commit-go-vuln.yaml`, `dependabot.yml`) pass the rules.
   - `templates/python/` (ci.yml, dependabot.yml, pre-commit-config.yaml, Makefile) pass the Python profile over `testdata/pass-python`; its uv-pre-commit rev equals `UVVersion`, its ruff rev equals `RuffVersion`.
   - `templates/flutter/` (ci.yml, dependabot.yml, pre-commit-config.yaml, Makefile) pass the Flutter profile over `testdata/pass-flutter`; `flutter_workflows_test.go` holds the hard rules of `flutter-lint`, `flutter-test` and `flutter-vuln` (SHA pins, SDK version from `.flutter-version`, `lcov.info` upload, root-lock scan).
   - `templates/pre-commit-hygiene.yaml` and the three profile `pre-commit-config.yaml` templates carry exactly `HygieneHooks`; `testdata/pass-flutter` and `testdata/pass-docs` pre-commit configs are byte-identical to their templates.
   - `templates/zizmor.yml` passes `zizmor-config` and is byte-identical to the `.github/zizmor.yml` of the `pass-service`, `pass-python`, `pass-flutter` and `pass-docs` fixtures.
   - `.pre-commit-hooks.yaml` `flutter-l10n-guard`: `language: dart`, stages, `files`/`exclude` patterns, and a root `pubspec.yaml` executable with its `bin/` file.
   - `.osv-scanner-version` (read by the `py-vuln` and `flutter-vuln` hooks) equals `OSVScannerVersion` (the `python-vuln.yml` default); the `flutter-vuln.yml` version and sha256 defaults equal `python-vuln.yml`'s.
   - `zizmor_lint_test.go`: the `zizmor-version` and `zizmor-sha256` defaults of the five lint workflows equal `.zizmor-version` and `.zizmor-sha256`; the `zizmor install` block is byte-identical across them and governance `ci.yml`.
   - CI `zizmor` job audits every `pass-*` fixture and the caller templates with `templates/zizmor.yml`: a template or fixture change that zizmor flags fails there.
4. Merge, then tag and roll out: [Roll out a policy change](#roll-out-a-policy-change).
5. Callers bump `rev:` (`pre-commit autoupdate` or by hand). Until they do, they run the old policy.

## Roll out a policy change

Governance repo, after merge (signed tags on the merge commit):

```bash
git tag -s hooks/vX.Y.Z -m hooks/vX.Y.Z <sha>          # new; never move an existing hooks/v*
git tag -s <workflow>/vX.Y.Z -m <workflow>/vX.Y.Z <sha> # only if a workflow changed
git tag -sf <workflow>/v1 -m <workflow>/v1 <sha>
git push origin hooks/vX.Y.Z <workflow>/vX.Y.Z
git push --force origin <workflow>/v1
```

- A new reusable workflow needs its tags before any caller merges.
- When the new policy rejects the old caller files and the old policy rejects the new ones, ship the `rev:` bump and the file changes in one PR per repo.
- Consumer PR order: promy-event-bus first (library), then the services.
- A caller moving its `gitleaks` job to `gitleaks.yml` reports `gitleaks / gitleaks` instead of `gitleaks`. Swap that required check in the repo's `protect-main` ruleset just before merging the migration PR:
  - An earlier swap blocks every open PR on the missing new check.
  - A later swap leaves the migration PR blocked on the old `gitleaks`.
  - `scripts/apply-repo-settings.sh` copies the reference repo's required checks, so the reference repo must carry the new name.

## Onboard a caller

- Before wiring, list the drift: `go run github.com/tclavelloux/promy-github-workflows/cmd/workflow-sync@<sha> --root .`.
- `.pre-commit-config.yaml`: governance entry at the latest `hooks/vX.Y.Z` with `no-direct-commit-to-main`, `workflow-sync` and `go-vuln` / `py-vuln` / `flutter-vuln` (then the `vuln:` target; `vuln-target` requires both or neither).
- Every profile: add the hygiene hooks (`precommit-hygiene-hooks`) from the profile template; Go copies `templates/pre-commit-hygiene.yaml`.
- `ci.yml`: `with: {workflow-sync: true}` on the `lint` job (Go, Python), `flutter-lint.yml` with the same input (Flutter), or a `lint` job calling `docs-lint.yml` (docs).
- Every profile: copy `templates/zizmor.yml` to `.github/zizmor.yml` and set `zizmor: true` on the lint job (Python: the `check` job when it uses `python-ci.yml`). Pre-check locally with `uvx zizmor@<version in .zizmor-version> --persona=regular .github/workflows/`; expect no findings.
- Flutter profile: root `pubspec.yaml`, `.flutter-version` equal to `FlutterVersion`, `templates/flutter/{ci.yml, dependabot.yml, pre-commit-config.yaml, Makefile}` (the `flutter-vuln` hook and the local Dart hooks), a `pr-title.yml` calling `pr-title/v1`; add `lint / lint`, `vuln / vuln`, `test / test`, `gitleaks / gitleaks` and `pr-title / pr-title` to the `protect-main` required checks.
- Docs profile: `.workflow-sync-profile` holding `docs`, `templates/docs/{ci.yml, pre-commit-config.yaml, dependabot.yml, Makefile}`, a `pr-title.yml` calling `pr-title/v1`; add `lint / lint`, `gitleaks / gitleaks` and `pr-title / pr-title` to the `protect-main` required checks.
- Repo with an existing `protect-main` ruleset (promy-frontend requires `quality` and `lint-pr-title`): swap the old required checks for the profile's in the ruleset before merging the adoption PR.
  - The adoption PR no longer reports the old checks, so they block it.
  - A new check left out of the ruleset leaves the PR ungated.

Deliberate-failure checks (a green check proves nothing):

- Local: drift the working copy (drop `persist-credentials: false`, remove `- id: workflow-sync`, or for docs add a `test` job / a `go.mod`) and run `pre-commit run workflow-sync --all-files`. Expect exit 1 and the rule id. Revert.
- CI: push a commit with a known violation. Expect `lint` red with the rule's annotation, then push the fix and expect green.
- Settings: run the script against a stub `gh` returning `write` for `default_workflow_permissions`; expect a `FAIL` line and exit 1:
  ```bash
  GH=./stub-gh scripts/check-repo-settings.sh tclavelloux/promy-crm; echo $?
  ```
- Then `GH_TOKEN= scripts/check-repo-settings.sh`. Expect all `ok`.

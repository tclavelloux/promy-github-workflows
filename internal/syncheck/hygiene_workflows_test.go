package syncheck

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"go.yaml.in/yaml/v3"
)

// hygieneLintWorkflows each run the HygieneHooks ids in CI.
var hygieneLintWorkflows = []string{
	"flutter-lint", "go-lint", "python-lint", "python-ci", "docs-lint",
}

// Each lint workflow carries one `Check hygiene hooks` step whose HYGIENE_HOOKS
// list equals HygieneHooks, so policy.go and CI cannot drift.
func TestLintWorkflowsRunHygieneHooks(t *testing.T) {
	scripts := map[string]string{}
	for _, name := range hygieneLintWorkflows {
		rel := ".github/workflows/" + name + ".yml"
		doc := govYAML(t, rel)
		var found []string
		for _, jid := range keys(val(doc, "jobs")) {
			for _, step := range val(val(val(doc, "jobs"), jid), "steps").Content {
				step = deref(step)
				if scalar(val(step, "name")) != "Check hygiene hooks" {
					continue
				}
				found = append(found, jid)
				ids := strings.Fields(scalar(path(step, "env", "HYGIENE_HOOKS")))
				if !equalStrings(ids, append([]string(nil), HygieneHooks...)) {
					t.Errorf("%s HYGIENE_HOOKS = %v, want %v (policy.go HygieneHooks)", rel, ids, HygieneHooks)
				}
				run := scalar(val(step, "run"))
				if ctxInShell.MatchString(run) {
					t.Errorf("%s hygiene step interpolates a context into run:; pass it through env:", rel)
				}
				if !strings.Contains(run, `pre-commit run "$id" --all-files --color=never`) {
					t.Errorf("%s hygiene step must run `pre-commit run \"$id\" --all-files --color=never`", rel)
				}
				cond := scalar(val(step, "if"))
				if !strings.Contains(cond, "!cancelled()") {
					t.Errorf("%s hygiene step if = %q, want it to run after earlier failures (!cancelled())", rel, cond)
				}
				// Matrix workflows run it once, not per matrix leg.
				if strings.HasPrefix(name, "python-") != strings.Contains(cond, "strategy.job-index == 0") {
					t.Errorf("%s hygiene step if = %q: python workflows gate on strategy.job-index == 0, others must not", rel, cond)
				}
				// Never skipped by the Go docs-only scope or a feature input.
				if strings.Contains(cond, "scope.outputs.skip") || strings.Contains(cond, "inputs.") {
					t.Errorf("%s hygiene step if = %q: it must not depend on the docs-only skip or an input", rel, cond)
				}
				if !strings.Contains(cond, "steps.checkout.outcome == 'success'") {
					t.Errorf("%s hygiene step if = %q, want it gated on steps.checkout.outcome == 'success'", rel, cond)
				}
				got := scalar(path(step, "env", "PRE_COMMIT_VERSION"))
				if got == "" {
					t.Errorf("%s hygiene step has no PRE_COMMIT_VERSION", rel)
				}
				if want := syncStepPin(doc, jid); got != want {
					t.Errorf("%s hygiene pins pre-commit %q but the workflow-sync step pins %q; change them together", rel, got, want)
				}
				if !checkoutHasID(doc, jid) {
					t.Errorf("%s checkout step lacks `id: checkout`", rel)
				}
				scripts[name] = run
			}
		}
		if len(found) != 1 {
			t.Errorf("%s has %d `Check hygiene hooks` steps (jobs %v), want 1", rel, len(found), found)
		}
	}
	// All five workflows carry the same script: one behaviour test covers them.
	first := ""
	for _, name := range hygieneLintWorkflows {
		if first == "" {
			first = scripts[name]
		} else if scripts[name] != first {
			t.Errorf("%s hygiene script differs from %s; keep them identical", name, hygieneLintWorkflows[0])
		}
	}
}

func syncStepPin(doc *yaml.Node, job string) string {
	for _, step := range val(val(val(doc, "jobs"), job), "steps").Content {
		step = deref(step)
		if strings.Contains(scalar(val(step, "run")), "pre-commit run workflow-sync") {
			return scalar(path(step, "env", "PRE_COMMIT_VERSION"))
		}
	}
	return "<no workflow-sync step>"
}

func checkoutHasID(doc *yaml.Node, job string) bool {
	for _, step := range val(val(val(doc, "jobs"), job), "steps").Content {
		step = deref(step)
		if strings.HasPrefix(scalar(val(step, "uses")), "actions/checkout@") {
			return scalar(val(step, "id")) == "checkout"
		}
	}
	return false
}

// Runs the step's script with a fake pipx: absent ids warn and skip, real
// failures are all reported and fail the step.
func TestHygieneStepScriptBehaviour(t *testing.T) {
	doc := govYAML(t, ".github/workflows/go-lint.yml")
	var script string
	for _, step := range val(val(val(doc, "jobs"), "lint"), "steps").Content {
		step = deref(step)
		if scalar(val(step, "name")) == "Check hygiene hooks" {
			script = scalar(val(step, "run"))
		}
	}
	if script == "" {
		t.Fatal("go-lint has no hygiene step")
	}
	cases := []struct {
		name, failIDs, missingIDs string
		wantFail                  bool
		wantOut, notOut           []string
	}{
		{
			name:   "all green",
			notOut: []string{"::warning", "::error"},
		},
		{
			name:       "ids pre-commit cannot find are skipped with a warning",
			missingIDs: "check-json check-added-large-files",
			wantOut: []string{
				"ran check-json",
				"::warning::hygiene hook check-json not configured for the pre-commit stage; skipped",
				"::warning::hygiene hook check-added-large-files not configured for the pre-commit stage; skipped",
			},
			notOut: []string{"::error"},
		},
		{
			name:       "every real failure is listed, skips do not fail",
			failIDs:    "check-yaml trailing-whitespace",
			missingIDs: "check-merge-conflict",
			wantFail:   true,
			wantOut:    []string{"hook output check-yaml", "::error::hygiene hooks failed: check-yaml trailing-whitespace", "::warning::hygiene hook check-merge-conflict"},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			bin := filepath.Join(dir, "bin")
			if err := os.Mkdir(bin, 0o755); err != nil {
				t.Fatal(err)
			}
			// $6 is the hook id: pipx run --spec <spec> pre-commit run <id> ...
			fake := `#!/bin/bash
echo "ran $6"
for f in $MISSING_IDS; do
  if [ "$f" = "$6" ]; then BT=$(printf '\140'); echo "No hook with id ${BT}$6${BT} in stage ${BT}pre-commit${BT}" >&2; exit 1; fi
done
for f in $FAIL_IDS; do
  if [ "$f" = "$6" ]; then echo "hook output $6"; exit 1; fi
done
exit 0
`
			if err := os.WriteFile(filepath.Join(bin, "pipx"), []byte(fake), 0o755); err != nil {
				t.Fatal(err)
			}
			cmd := exec.Command("bash", "-eo", "pipefail", "-c", script)
			cmd.Dir = dir
			cmd.Env = append(os.Environ(), "PATH="+bin+":"+os.Getenv("PATH"), "FAIL_IDS="+tc.failIDs, "MISSING_IDS="+tc.missingIDs,
				"PRE_COMMIT_VERSION=0", "HYGIENE_HOOKS="+strings.Join(HygieneHooks, " "))
			out, err := cmd.CombinedOutput()
			if failed := err != nil; failed != tc.wantFail {
				t.Fatalf("failed = %v, want %v (%v)\n%s", failed, tc.wantFail, err, out)
			}
			for _, w := range tc.wantOut {
				if !strings.Contains(string(out), w) {
					t.Errorf("output lacks %q:\n%s", w, out)
				}
			}
			for _, w := range tc.notOut {
				if strings.Contains(string(out), w) {
					t.Errorf("output has %q:\n%s", w, out)
				}
			}
		})
	}
}

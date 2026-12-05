package syncheck

import (
	"strings"
	"testing"
)

func TestGoHooks(t *testing.T) {
	const rule = "precommit-go-hooks"
	missing := func(id string) []edit {
		return []edit{ed(pcRel, "- id: "+id+"\n", "- id: x-"+id+"\n")}
	}
	cases := []struct {
		name  string
		base  string
		edits []edit
		do    func(t *testing.T, root string)
		rules []string
		msg   string
	}{
		{name: "golangci-lint missing", edits: missing("golangci-lint"), rules: []string{rule}, msg: `"golangci-lint"`},
		{name: "golangci-lint-fmt missing", edits: missing("golangci-lint-fmt"), rules: []string{rule}, msg: `"golangci-lint-fmt"`},
		{name: "golangci-lint-config-verify missing", edits: missing("golangci-lint-config-verify"), rules: []string{rule}, msg: `"golangci-lint-config-verify"`},
		{name: "go-mod-tidy missing", edits: missing("go-mod-tidy"), rules: []string{rule}, msg: `"go-mod-tidy"`},
		{name: "golangci-lint bare entry", edits: []edit{ed(pcRel, "entry: scripts/golangci-lint.sh run --timeout=5m", "entry: golangci-lint run")}, rules: []string{rule}, msg: "scripts/golangci-lint.sh run --timeout=5m"},
		{name: "go-mod-tidy language script", edits: []edit{ed(pcRel, "entry: scripts/go-mod-tidy.sh\n        language: system", "entry: scripts/go-mod-tidy.sh\n        language: script")}, rules: []string{rule}, msg: `language = "script"`},
		{name: "golangci-lint-fmt pass_filenames true", edits: []edit{ed(pcRel, "fmt --diff\n        language: system\n        types: [go]\n        pass_filenames: false", "fmt --diff\n        language: system\n        types: [go]\n        pass_filenames: true")}, rules: []string{rule}, msg: "pass_filenames must be false"},
		{name: "golangci-lint args", edits: []edit{ed(pcRel, "entry: scripts/golangci-lint.sh run --timeout=5m\n", "entry: scripts/golangci-lint.sh run --timeout=5m\n        args: [--issues-exit-code=0]\n")}, rules: []string{rule}, msg: "args changes what the hook runs or sees"},
		{name: "golangci-lint-fmt exclude", edits: []edit{ed(pcRel, "entry: scripts/golangci-lint.sh fmt --diff\n", "entry: scripts/golangci-lint.sh fmt --diff\n        exclude: '.*'\n")}, rules: []string{rule}, msg: "exclude changes what the hook runs or sees"},
		{name: "local hook replaced by non-local repo", do: func(t *testing.T, r string) {
			replace(t, r, pcRel, "- id: golangci-lint\n", "- id: x-golangci-lint\n")
			appendFile(t, r, pcRel, "  - repo: https://github.com/dnephin/pre-commit-golang\n    rev: v0.5.1\n    hooks:\n      - id: golangci-lint\n")
		}, rules: []string{rule}, msg: "no `repo: local` hook"},
		{name: "python profile has no go hooks rule", base: "pass-python"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			base := tc.base
			if base == "" {
				base = "pass-service"
			}
			root := fixture(t, base)
			for _, e := range tc.edits {
				replace(t, root, e.file, e.old, e.new)
			}
			if tc.do != nil {
				tc.do(t, root)
			}
			rep := run(t, root)
			if got := ruleIDs(rep.Violations); !equalStrings(got, tc.rules) {
				t.Fatalf("rules = %v, want %v\n%s", got, tc.rules, joinMessages(rep.Violations))
			}
			if tc.msg != "" && !strings.Contains(joinMessages(rep.Violations), tc.msg) {
				t.Errorf("no message contains %q:\n%s", tc.msg, joinMessages(rep.Violations))
			}
		})
	}
}

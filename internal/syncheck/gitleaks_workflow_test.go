package syncheck

import (
	"strings"
	"testing"
)

const govGitleaksYML = ".github/workflows/gitleaks.yml"

// Callers no longer carry the gitleaks steps, so the invariants workflow-sync
// once enforced on every caller (full-history checkout, least-privilege token)
// must hold in the one reusable workflow they call.
func TestGitleaksWorkflowInvariants(t *testing.T) {
	root := govYAML(t, govGitleaksYML)

	t.Run("workflow_call without inputs or secrets", func(t *testing.T) {
		k, wc := get(val(root, "on"), "workflow_call")
		if k == nil {
			t.Fatalf("%s: on has no workflow_call", govGitleaksYML)
		}
		if isMap(wc) {
			for _, key := range keys(wc) {
				t.Errorf("%s: on.workflow_call.%s is set; callers pass nothing, so the caller shape stays fixed", govGitleaksYML, key)
			}
		}
	})

	t.Run("top-level permissions", func(t *testing.T) {
		n := val(root, "permissions")
		if p, ok := readPerms(n); !ok || !p.equal(PermsRead) {
			t.Errorf("%s: top-level permissions = %s; want exactly %s", govGitleaksYML, describePerms(n), PermsRead)
		}
	})

	job := path(root, "jobs", "gitleaks")
	if job == nil {
		t.Fatalf("%s: no job %q (the caller check name is `gitleaks / gitleaks`)", govGitleaksYML, "gitleaks")
	}

	t.Run("job permissions", func(t *testing.T) {
		n := val(job, "permissions")
		if p, ok := readPerms(n); !ok || !p.equal(PermsGitleaks) {
			t.Errorf("%s: job permissions = %s; want exactly %s (gitleaks-action reads the PR's commits)", govGitleaksYML, describePerms(n), PermsGitleaks)
		}
	})

	t.Run("steps", func(t *testing.T) {
		var hasAction, hasCheckout bool
		for _, s := range val(job, "steps").Content {
			s = deref(s)
			u := strings.ToLower(scalar(val(s, "uses")))
			switch {
			case strings.HasPrefix(u, "gitleaks/gitleaks-action@"):
				hasAction = true
			case strings.HasPrefix(u, "actions/checkout@"):
				hasCheckout = true
				if f := scalar(path(s, "with", "fetch-depth")); f != "0" {
					t.Errorf("%s: checkout fetch-depth = %q; want 0 (the scan needs full history)", govGitleaksYML, f)
				}
				if p := scalar(path(s, "with", "persist-credentials")); p != "false" {
					t.Errorf("%s: checkout persist-credentials = %q; want false", govGitleaksYML, p)
				}
			}
		}
		if !hasAction {
			t.Errorf("%s: no step uses gitleaks/gitleaks-action", govGitleaksYML)
		}
		if !hasCheckout {
			t.Errorf("%s: no actions/checkout step", govGitleaksYML)
		}
	})
}

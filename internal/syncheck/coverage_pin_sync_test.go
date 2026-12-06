package syncheck

import (
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"

	yaml "go.yaml.in/yaml/v3"
)

const (
	covSyncYML    = ".github/workflows/coverage-pin-sync.yml"
	covSyncScript = "scripts/coverage-pin-sync.sh"
	appTokenRe    = `actions/create-github-app-token@[0-9a-f]{40}`
)

const covWorkflowFmt = "      - uses: vladopajic/go-test-coverage@6890500b00a7e5862e54662c04ea9fa7c799ce1e # v%s\n"

const covPolicyFmt = `package syncheck

const (
	// comment
	GoTestCoverageVersion = "%s"
	GolangciLintVersion   = "2.15.0"
)
`

// runSyncScript runs the real script on temp copies. Returns the policy path,
// the extra Makefile paths (in the order given), the GITHUB_OUTPUT contents and
// the run error.
func runSyncScript(t *testing.T, workflow, policy string, makefiles ...string) (policyPath string, mkPaths []string, outputs string, err error) {
	t.Helper()
	dir := t.TempDir()
	wf, pol, out := filepath.Join(dir, "go-coverage.yml"), filepath.Join(dir, "policy.go"), filepath.Join(dir, "out")
	files := map[string]string{wf: workflow, pol: policy, out: ""}
	for i, c := range makefiles {
		p := filepath.Join(dir, "mk"+strconv.Itoa(i), "Makefile")
		if merr := os.MkdirAll(filepath.Dir(p), 0o755); merr != nil {
			t.Fatal(merr)
		}
		files[p] = c
		mkPaths = append(mkPaths, p)
	}
	for p, c := range files {
		if werr := os.WriteFile(p, []byte(c), 0o644); werr != nil {
			t.Fatal(werr)
		}
	}
	script, _ := filepath.Abs(filepath.Join("..", "..", filepath.FromSlash(covSyncScript)))
	args := append([]string{"--noprofile", "--norc", script, wf, pol}, mkPaths...)
	cmd := exec.Command("bash", args...)
	cmd.Env = append(os.Environ(), "GITHUB_OUTPUT="+out)
	b, err := cmd.CombinedOutput()
	o, _ := os.ReadFile(out)
	if err != nil {
		err = &scriptErr{err: err, out: string(b)}
	}
	return pol, mkPaths, string(o), err
}

type scriptErr struct {
	err error
	out string
}

func (e *scriptErr) Error() string { return e.err.Error() + ": " + e.out }

func TestCoverageSyncScriptBump(t *testing.T) {
	old := strings.Replace(covPolicyFmt, "%s", "2.21.0", 1)
	pol, _, out, err := runSyncScript(t, strings.Replace(covWorkflowFmt, "%s", "2.23.0", 1), old)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out, "changed=true") || !strings.Contains(out, "version=2.23.0") {
		t.Errorf("outputs = %q, want changed=true and version=2.23.0", out)
	}
	b, _ := os.ReadFile(pol)
	if want := strings.Replace(covPolicyFmt, "%s", "2.23.0", 1); string(b) != want {
		t.Errorf("policy after bump:\n%s\nwant:\n%s", b, want)
	}
}

func TestCoverageSyncScriptNoop(t *testing.T) {
	same := strings.Replace(covPolicyFmt, "%s", "2.23.0", 1)
	pol, _, out, err := runSyncScript(t, strings.Replace(covWorkflowFmt, "%s", "2.23.0", 1), same)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out, "changed=false") || !strings.Contains(out, "version=2.23.0") {
		t.Errorf("outputs = %q, want changed=false and version=2.23.0", out)
	}
	if b, _ := os.ReadFile(pol); string(b) != same {
		t.Errorf("policy changed on a no-op:\n%s", b)
	}
}

func TestCoverageSyncScriptFailures(t *testing.T) {
	good := strings.Replace(covPolicyFmt, "%s", "2.23.0", 1)
	wf := strings.Replace(covWorkflowFmt, "%s", "2.23.0", 1)
	for _, tc := range []struct {
		name, workflow, policy string
	}{
		{"missing pin comment", "      - uses: vladopajic/go-test-coverage@6890500b00a7e5862e54662c04ea9fa7c799ce1e\n", good},
		{"two pins", wf + wf, good},
		{"version not X.Y.Z", strings.Replace(covWorkflowFmt, "%s", "next", 1), good},
		{"missing const", wf, "package syncheck\n\nconst GolangciLintVersion = \"2.15.0\"\n"},
		{"two consts", wf, good + "\tGoTestCoverageVersion = \"1.0.0\"\n"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			pol, _, out, err := runSyncScript(t, tc.workflow, tc.policy)
			if err == nil {
				t.Fatalf("script succeeded, outputs %q", out)
			}
			if strings.Contains(out, "changed=") {
				t.Errorf("failure wrote outputs %q", out)
			}
			if b, _ := os.ReadFile(pol); string(b) != tc.policy {
				t.Errorf("policy modified on failure:\n%s", b)
			}
		})
	}
}

const covMakefileFmt = "install-go-test-coverage:\n\tgo install github.com/vladopajic/go-test-coverage/v2@v%s\n\ncheck-coverage: install-go-test-coverage\n"

func covMk(v string) string { return strings.Replace(covMakefileFmt, "%s", v, 1) }

func TestCoverageSyncScriptMultiFile(t *testing.T) {
	wf := strings.Replace(covWorkflowFmt, "%s", "2.23.1", 1)
	pol, mks, out, err := runSyncScript(t, wf, strings.Replace(covPolicyFmt, "%s", "2.23.0", 1), covMk("2.23.0"), covMk("2.23.0"))
	if err != nil {
		t.Fatal(err)
	}
	want := "version=2.23.1\nchanged=true\nfiles=" + pol + " " + mks[0] + " " + mks[1] + "\n"
	if out != want {
		t.Errorf("outputs = %q, want %q", out, want)
	}
	if b, _ := os.ReadFile(pol); string(b) != strings.Replace(covPolicyFmt, "%s", "2.23.1", 1) {
		t.Errorf("policy after bump:\n%s", b)
	}
	for _, mk := range mks {
		if b, _ := os.ReadFile(mk); string(b) != covMk("2.23.1") {
			t.Errorf("Makefile after bump:\n%s", b)
		}
	}
}

// A new major moves the module path too (Go puts a v2+ major in it), so the synced
// line stays installable.
func TestCoverageSyncScriptMajorBump(t *testing.T) {
	wf := strings.Replace(covWorkflowFmt, "%s", "3.0.0", 1)
	pol, mks, out, err := runSyncScript(t, wf, strings.Replace(covPolicyFmt, "%s", "2.23.0", 1), covMk("2.23.0"))
	if err != nil {
		t.Fatal(err)
	}
	if want := "version=3.0.0\nchanged=true\nfiles=" + pol + " " + mks[0] + "\n"; out != want {
		t.Errorf("outputs = %q, want %q", out, want)
	}
	if b, _ := os.ReadFile(pol); string(b) != strings.Replace(covPolicyFmt, "%s", "3.0.0", 1) {
		t.Errorf("policy after major bump:\n%s", b)
	}
	want := strings.Replace(covMk("3.0.0"), "go-test-coverage/v2@", "go-test-coverage/v3@", 1)
	if b, _ := os.ReadFile(mks[0]); string(b) != want {
		t.Errorf("Makefile after major bump:\n%s\nwant:\n%s", b, want)
	}
}

func TestCoverageSyncScriptPolicyCurrentFixtureStale(t *testing.T) {
	wf := strings.Replace(covWorkflowFmt, "%s", "2.23.1", 1)
	cur := strings.Replace(covPolicyFmt, "%s", "2.23.1", 1)
	pol, mks, out, err := runSyncScript(t, wf, cur, covMk("2.23.1"), covMk("2.23.0"))
	if err != nil {
		t.Fatal(err)
	}
	if want := "version=2.23.1\nchanged=true\nfiles=" + mks[1] + "\n"; out != want {
		t.Errorf("outputs = %q, want %q", out, want)
	}
	if b, _ := os.ReadFile(pol); string(b) != cur {
		t.Errorf("current policy modified:\n%s", b)
	}
	if b, _ := os.ReadFile(mks[0]); string(b) != covMk("2.23.1") {
		t.Errorf("current Makefile modified:\n%s", b)
	}
}

func TestCoverageSyncScriptNoopWithMakefiles(t *testing.T) {
	wf := strings.Replace(covWorkflowFmt, "%s", "2.23.0", 1)
	_, _, out, err := runSyncScript(t, wf, strings.Replace(covPolicyFmt, "%s", "2.23.0", 1), covMk("2.23.0"))
	if err != nil {
		t.Fatal(err)
	}
	if want := "version=2.23.0\nchanged=false\nfiles=\n"; out != want {
		t.Errorf("outputs = %q, want %q", out, want)
	}
}

func TestCoverageSyncScriptSkipsMakefileWithoutLine(t *testing.T) {
	wf := strings.Replace(covWorkflowFmt, "%s", "2.23.1", 1)
	other := "all:\n\tgo build ./...\n"
	pol, mks, out, err := runSyncScript(t, wf, strings.Replace(covPolicyFmt, "%s", "2.23.0", 1), other, covMk("2.23.0"))
	if err != nil {
		t.Fatal(err)
	}
	if want := "version=2.23.1\nchanged=true\nfiles=" + pol + " " + mks[1] + "\n"; out != want {
		t.Errorf("outputs = %q, want %q", out, want)
	}
	if b, _ := os.ReadFile(mks[0]); string(b) != other {
		t.Errorf("skipped Makefile modified:\n%s", b)
	}
}

func TestCoverageSyncScriptTwoInstallLinesFailsWithoutWriting(t *testing.T) {
	wf := strings.Replace(covWorkflowFmt, "%s", "2.23.1", 1)
	oldPol := strings.Replace(covPolicyFmt, "%s", "2.23.0", 1)
	two := covMk("2.23.0") + "\tgo install github.com/vladopajic/go-test-coverage/v2@v2.22.0\n"
	pol, mks, out, err := runSyncScript(t, wf, oldPol, covMk("2.23.0"), two)
	if err == nil {
		t.Fatalf("script succeeded, outputs %q", out)
	}
	if out != "" {
		t.Errorf("failure wrote outputs %q", out)
	}
	if b, _ := os.ReadFile(pol); string(b) != oldPol {
		t.Errorf("policy modified on failure:\n%s", b)
	}
	if b, _ := os.ReadFile(mks[0]); string(b) != covMk("2.23.0") {
		t.Errorf("valid Makefile modified on failure:\n%s", b)
	}
	if b, _ := os.ReadFile(mks[1]); string(b) != two {
		t.Errorf("two-line Makefile modified on failure:\n%s", b)
	}
}

func TestCoverageSyncMakefileWithUnrecognisedInstallFails(t *testing.T) {
	wf := strings.Replace(covWorkflowFmt, "%s", "2.23.1", 1)
	oldPol := strings.Replace(covPolicyFmt, "%s", "2.23.0", 1)
	odd := "install-go-test-coverage:\n\tgo install -v github.com/vladopajic/go-test-coverage/v2@v2.22.0\n"
	pol, mks, out, err := runSyncScript(t, wf, oldPol, covMk("2.23.0"), odd)
	if err == nil {
		t.Fatalf("script succeeded, outputs %q", out)
	}
	if out != "" {
		t.Errorf("failure wrote outputs %q", out)
	}
	if b, _ := os.ReadFile(pol); string(b) != oldPol {
		t.Errorf("policy modified on failure:\n%s", b)
	}
	if b, _ := os.ReadFile(mks[0]); string(b) != covMk("2.23.0") {
		t.Errorf("valid Makefile modified on failure:\n%s", b)
	}
}

// The sync script runs from the PR branch, so the commit step must refuse any path
// it prints other than policy.go and a direct testdata/<fixture>/Makefile. Runs the
// guard (the run script up to building additions) under bash.
func TestCoverageSyncWorkflowCommitStepGuardsPaths(t *testing.T) {
	run := scalar(val(covSyncStep(t, "commit"), "run"))
	cut := strings.Index(run, "additions='[]'")
	if cut < 0 {
		t.Fatalf("commit step has no additions='[]' line to cut the guard at")
	}
	guard := run[:cut]
	for _, tc := range []struct {
		files string
		ok    bool
	}{
		{"internal/syncheck/policy.go internal/syncheck/testdata/pass-service/Makefile", true},
		{"internal/syncheck/testdata/event-bus-registry/Makefile", true},
		{"scripts/automerge-gate.sh", false},
		{"internal/syncheck/testdata/../../../Makefile", false},
		{"internal/syncheck/testdata/a/b/Makefile", false},
		{"internal/syncheck/policy.go Makefile", false},
		{"internal/syncheck/policyXgo", false},
	} {
		cmd := exec.Command("bash", "--noprofile", "--norc", "-c", guard)
		cmd.Env = append(os.Environ(), "FILES="+tc.files)
		out, err := cmd.CombinedOutput()
		if (err == nil) != tc.ok {
			t.Errorf("FILES=%q: guard ok=%v, want %v (output %q)", tc.files, err == nil, tc.ok, out)
		}
	}
}

func TestCoverageSyncCoversManifest(t *testing.T) {
	installRe := regexp.MustCompile(`go install github\.com/vladopajic/go-test-coverage(?:/v\d+)?@v\S+`)
	onDisk := map[string]bool{}
	mks, err := filepath.Glob(filepath.Join("testdata", "*", "Makefile"))
	if err != nil {
		t.Fatal(err)
	}
	for _, mk := range mks {
		rel := "internal/syncheck/" + filepath.ToSlash(mk)
		if installRe.Match(govRead(t, rel)) {
			onDisk[rel] = true
		}
	}
	if len(onDisk) == 0 {
		t.Fatal("no testdata Makefile carries a go-test-coverage install line; the glob is broken")
	}
	inManifest := map[string]bool{}
	for _, p := range loadPinManifest(t) {
		if p.Name != "go-test-coverage" {
			continue
		}
		for _, l := range p.Locations {
			if l.Pattern != "" && strings.Contains(l.Pattern, "go-test-coverage") {
				inManifest[l.File] = true
			}
		}
	}
	for f := range onDisk {
		if !inManifest[f] {
			t.Errorf("%s has a go-test-coverage install line but is not a go-test-coverage pattern location in %s", f, pinManifestFile)
		}
	}
	for f := range inManifest {
		if m, _ := filepath.Match("internal/syncheck/testdata/*/Makefile", f); !m {
			t.Errorf("%s lists %s as a go-test-coverage install-line location, but %s does not pass that file to %s", pinManifestFile, f, covSyncYML, covSyncScript)
			continue
		}
		if !onDisk[f] {
			t.Errorf("%s lists %s as a go-test-coverage install-line location, but the file has none", pinManifestFile, f)
		}
	}
}

func covSyncStep(t *testing.T, id string) *yaml.Node {
	t.Helper()
	steps := path(govYAML(t, covSyncYML), "jobs", "sync", "steps")
	if !isSeq(steps) {
		t.Fatalf("%s: jobs.sync.steps is not a list", covSyncYML)
	}
	for _, s := range steps.Content {
		if scalar(val(s, "id")) == id {
			return s
		}
	}
	t.Fatalf("%s: no step with id %q", covSyncYML, id)
	return nil
}

func TestCoverageSyncWorkflowGuard(t *testing.T) {
	cond := strings.Join(strings.Fields(scalar(path(govYAML(t, covSyncYML), "jobs", "sync", "if"))), " ")
	for _, want := range []string{
		"github.event.pull_request.user.login == 'dependabot[bot]'",
		"github.event.pull_request.head.repo.full_name == github.repository",
		"startsWith(github.event.pull_request.head.ref, 'dependabot/github_actions/vladopajic/go-test-coverage-')",
	} {
		if !strings.Contains(cond, want) {
			t.Errorf("%s jobs.sync.if lacks %q: %s", covSyncYML, want, cond)
		}
	}
	if strings.Contains(cond, "||") {
		t.Errorf("%s jobs.sync.if must be a pure conjunction: %s", covSyncYML, cond)
	}
}

func TestCoverageSyncWorkflowToken(t *testing.T) {
	step := covSyncStep(t, "app-token")
	with := val(step, "with")
	var perms []string
	for i := 0; i+1 < len(with.Content); i += 2 {
		k := with.Content[i].Value
		if strings.HasPrefix(k, "permission-") {
			perms = append(perms, k+"="+scalar(with.Content[i+1]))
		}
	}
	if want := []string{"permission-contents=write", "permission-pull-requests=write"}; !equalStrings(perms, want) {
		t.Errorf("token permissions = %v, want %v", perms, want)
	}
	re := regexp.MustCompile(appTokenRe)
	got := re.FindString(scalar(val(step, "uses")))
	if got == "" {
		t.Fatalf("token step uses %q, want a SHA-pinned create-github-app-token", scalar(val(step, "uses")))
	}
	if fleet := re.FindString(string(govRead(t, automergeGateYML))); fleet != got {
		t.Errorf("token action = %q, but %s pins %q", got, automergeGateYML, fleet)
	}
}

func TestCoverageSyncWorkflowSyncStepHasNoSecrets(t *testing.T) {
	step := covSyncStep(t, "sync")
	if env := val(step, "env"); env != nil {
		t.Errorf("sync step must have no env, has %d entries", len(env.Content)/2)
	}
	if run := scalar(val(step, "run")); strings.Contains(run, "secrets.") || strings.Contains(run, "app-token") {
		t.Errorf("sync step references secrets: %s", run)
	}
	perms := path(govYAML(t, covSyncYML), "permissions")
	if scalar(val(perms, "contents")) != "read" || len(perms.Content) != 2 {
		t.Errorf("top-level permissions must be exactly contents: read")
	}
}

// An unmatched workflow glob reaches the script as a literal path: fail naming it.
func TestCoverageSyncMissingMakefileFails(t *testing.T) {
	dir := t.TempDir()
	wf, pol, out := filepath.Join(dir, "go-coverage.yml"), filepath.Join(dir, "policy.go"), filepath.Join(dir, "out")
	policy := strings.Replace(covPolicyFmt, "%s", "2.21.0", 1)
	for p, c := range map[string]string{wf: strings.Replace(covWorkflowFmt, "%s", "2.23.0", 1), pol: policy, out: ""} {
		if err := os.WriteFile(p, []byte(c), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	script, _ := filepath.Abs(filepath.Join("..", "..", filepath.FromSlash(covSyncScript)))
	missing := filepath.Join(dir, "testdata", "*", "Makefile")
	cmd := exec.Command("bash", "--noprofile", "--norc", script, wf, pol, missing)
	cmd.Env = append(os.Environ(), "GITHUB_OUTPUT="+out)
	b, err := cmd.CombinedOutput()
	if err == nil {
		t.Fatalf("script succeeded on a missing Makefile: %s", b)
	}
	if !strings.Contains(string(b), "not a file") {
		t.Errorf("error output %q does not say the Makefile is not a file", b)
	}
	if o, _ := os.ReadFile(out); len(o) != 0 {
		t.Errorf("failure wrote outputs %q", o)
	}
	if got, _ := os.ReadFile(pol); string(got) != policy {
		t.Errorf("policy modified on failure:\n%s", got)
	}
}

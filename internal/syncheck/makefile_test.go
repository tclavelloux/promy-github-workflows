package syncheck

import "testing"

func TestGoTestCoverageInstall(t *testing.T) {
	for _, tc := range []struct{ version, want string }{
		{"1.4.0", "github.com/vladopajic/go-test-coverage@v1.4.0"},
		{"2.23.0", "github.com/vladopajic/go-test-coverage/v2@v2.23.0"},
		{"3.0.0", "github.com/vladopajic/go-test-coverage/v3@v3.0.0"},
		{"12.1.0", "github.com/vladopajic/go-test-coverage/v12@v12.1.0"},
	} {
		if got := goTestCoverageInstall(tc.version); got != tc.want {
			t.Errorf("goTestCoverageInstall(%q) = %q, want %q", tc.version, got, tc.want)
		}
	}
}

package syncheck

import "strings"

const rulePCGoHooks = "precommit-go-hooks"

var _ = register(rulePCGoHooks)

type goHookSpec struct{ id, entry string }

// checkGoHooks requires the local golangci-lint and go mod tidy hooks with
// their exact entry, `language: system` and `pass_filenames: false`.
func (c *checker) checkGoHooks(repos []*pcRepo) {
	specs := []goHookSpec{
		{HookGolangciLint, GolangciLintEntry},
		{HookGolangciLintFmt, GolangciLintFmtEntry},
		{HookGolangciLintConfigVerify, GolangciLintConfigVerifyEntry},
		{HookGoModTidy, GoModTidyEntry},
	}
	for _, s := range specs {
		var hooks []*pcHook
		for _, r := range repos {
			if r.url != "local" {
				continue
			}
			for _, h := range r.hooks {
				if h.id == s.id {
					hooks = append(hooks, h)
				}
			}
		}
		if len(hooks) == 0 {
			c.add(PreCommitConfig, 0, rulePCGoHooks, "no `repo: local` hook %q; add it (see %s)", s.id, GoPreCommitReference)
			continue
		}
		for _, hook := range hooks {
			c.checkGoHook(hook, s)
		}
	}
}

func (c *checker) checkGoHook(hook *pcHook, s goHookSpec) {
	n := hook.node
	bad := func(ln int, format string, args ...any) {
		c.add(PreCommitConfig, ln, rulePCGoHooks, format, args...)
	}
	if e := val(n, "entry"); strings.TrimSpace(scalar(e)) != s.entry {
		bad(line(e, hook.line), "%s: entry = %q; want `%s`", s.id, scalar(e), s.entry)
	}
	if l := val(n, "language"); scalar(l) != "system" {
		bad(line(l, hook.line), "%s: language = %q; want system", s.id, scalar(l))
	}
	if pf := val(n, "pass_filenames"); !isBool(pf, false) {
		bad(line(pf, hook.line), "%s: pass_filenames must be false; the command takes the whole module", s.id)
	}
	for _, k := range []string{"args", "exclude"} {
		if kn := val(n, k); kn != nil {
			bad(line(kn, hook.line), "%s: %s changes what the hook runs or sees; remove it", s.id, k)
		}
	}
}

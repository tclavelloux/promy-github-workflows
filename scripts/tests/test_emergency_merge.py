"""Tests for scripts/emergency-merge.sh, driven through a fake gh binary."""

import os
import stat
import subprocess
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(__file__), "..", "emergency-merge.sh")

# Logs every call (plus any stdin body) to $FAKE_CALLS.
# FAKE_RULESET = id ("" = none), FAKE_QUEUED = other PRs with auto-merge,
# FAKE_HEAD = head sha, FAKE_MERGE_STATUS = exit of `pr merge`,
# FAKE_STATE_AFTER = "<enforcement> <bypass count>" read back after the revoke.
FAKE_GH = r"""#!/usr/bin/env bash
echo "$*" >> "$FAKE_CALLS"
case "$*" in
  "api repos/o/r/rulesets --jq"*) echo "${FAKE_RULESET-7}" ;;
  "api -X PUT"*)
    body=$(cat); echo "body: $body" >> "$FAKE_CALLS"
    case "$body" in
      *'"bypass_actors":[]'*) n=$(grep -c '^body: {"bypass_actors":\[\]}' "$FAKE_CALLS"); [ "$n" -gt "${FAKE_REVOKE_FAILS:-0}" ] || exit 1 ;;
    esac ;;
  "api repos/o/r/rulesets/7 --jq .bypass_actors | length") echo "${FAKE_ACTORS:-0}" ;;
  "api repos/o/r/rulesets/7 --jq"*) echo "${FAKE_STATE_AFTER:-active 0}" ;;
  "pr list"*)
    n=$(grep -c '^pr list' "$FAKE_CALLS")
    if [ "$n" -ge 2 ]; then echo "${FAKE_QUEUED_LATE:-}"; else echo "${FAKE_QUEUED:-}"; fi ;;
  "pr view"*) echo "${FAKE_HEAD-abc1234def}" ;;
  "pr comment"*) ;;
  "pr merge"*) exit "${FAKE_MERGE_STATUS:-0}" ;;
esac
"""

GRANT = 'body: {"bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"pull_request"}]}'
REVOKE = 'body: {"bypass_actors":[]}'


def run(args=("o/r", "12", "prod down"), extra_env=None):
    with tempfile.TemporaryDirectory() as d:
        gh = os.path.join(d, "gh")
        with open(gh, "w", encoding="utf-8") as fh:
            fh.write(FAKE_GH)
        os.chmod(gh, os.stat(gh).st_mode | stat.S_IXUSR)
        calls = os.path.join(d, "calls")
        env = dict(os.environ, GH=gh, FAKE_CALLS=calls, **(extra_env or {}))
        p = subprocess.run(
            ["bash", SCRIPT, *args], env=env, capture_output=True, text=True, check=False
        )
        seen = open(calls, encoding="utf-8").read().splitlines() if os.path.exists(calls) else []
        return p.returncode, p.stdout, p.stderr, seen


def order(seen, *needles):
    idx = []
    for n in needles:
        hits = [i for i, c in enumerate(seen) if n in c]
        if not hits:
            return None
        idx.append(hits[0])
    return idx


class EmergencyMerge(unittest.TestCase):
    def test_missing_reason_is_usage_error(self):
        for args in (("o/r", "12"), ("o/r", "12", ""), ("o/r", "12", "  ")):
            code, _, err, seen = run(args=args)
            self.assertEqual(code, 2)
            self.assertIn("usage:", err)
            self.assertEqual(seen, [])

    def test_happy_path_order(self):
        code, out, _, seen = run()
        self.assertEqual(code, 0)
        idx = order(seen, "pr list", "pr view", "pr comment", GRANT, "pr merge", REVOKE)
        self.assertIsNotNone(idx)
        self.assertEqual(idx, sorted(idx))
        self.assertIn("Emergency merge of abc1234: prod down", "\n".join(seen))
        self.assertIn("pr merge 12 -R o/r --squash --admin --match-head-commit abc1234def", seen)
        self.assertIn("merged o/r#12 at abc1234", out)
        self.assertFalse(any("enforcement=" in c for c in seen))

    def test_merge_failure_still_revokes(self):
        code, _, _, seen = run(extra_env={"FAKE_MERGE_STATUS": "1"})
        self.assertEqual(code, 1)
        self.assertIn(REVOKE, seen)

    def test_restore_not_verified_is_loud_error(self):
        for state in ("disabled 0", "active 1"):
            code, _, err, _ = run(extra_env={"FAKE_STATE_AFTER": state})
            self.assertNotEqual(code, 0)
            self.assertIn("NOT restored", err)

    def test_missing_ruleset_exits_2_without_change(self):
        code, _, err, seen = run(extra_env={"FAKE_RULESET": ""})
        self.assertEqual(code, 2)
        self.assertIn("no protect-main ruleset", err)
        self.assertFalse(any(c.startswith("api -X PUT") for c in seen))

    def test_queued_auto_merge_refuses_without_change(self):
        code, _, err, seen = run(extra_env={"FAKE_QUEUED": "20"})
        self.assertEqual(code, 2)
        self.assertIn("auto-merge is queued", err)
        self.assertFalse(any(c.startswith("api -X PUT") or c.startswith("pr comment") for c in seen))

    def test_existing_bypass_refuses_without_change(self):
        code, _, err, seen = run(extra_env={"FAKE_ACTORS": "1"})
        self.assertEqual(code, 2)
        self.assertIn("already has 1 bypass actor", err)
        self.assertFalse(any(c.startswith("api -X PUT") or c.startswith("pr comment") for c in seen))

    def test_auto_merge_queued_during_bypass_aborts_and_revokes(self):
        code, _, err, seen = run(extra_env={"FAKE_QUEUED_LATE": "34"})
        self.assertEqual(code, 1)
        self.assertIn("during the bypass", err)
        self.assertFalse(any(c.startswith("pr merge") for c in seen))
        self.assertIn(REVOKE, seen)

    def test_revoke_is_retried(self):
        code, out, _, seen = run(extra_env={"FAKE_REVOKE_FAILS": "2"})
        self.assertEqual(code, 0)
        self.assertEqual(seen.count(REVOKE), 3)
        self.assertIn("restored", out)

    def test_missing_head_exits_2_without_change(self):
        code, _, err, seen = run(extra_env={"FAKE_HEAD": ""})
        self.assertEqual(code, 2)
        self.assertIn("no head commit", err)
        self.assertFalse(any(c.startswith("api -X PUT") for c in seen))


if __name__ == "__main__":
    unittest.main()

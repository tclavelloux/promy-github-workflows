#!/usr/bin/env bash
# Merges one PR past the `protect-main` ruleset, which has no bypass actors.
#
# Run by hand from a developer machine, with the keyring token:
#   GH_TOKEN= scripts/emergency-merge.sh <owner/repo> <pr-number> <reason>
#
# - Refuses while protect-main already has a bypass actor (another run in flight, or
#   an interrupted one), or while another open PR has auto-merge queued; re-checks the
#   queue after the grant, since a queued PR would merge under the temporary bypass.
# - Pins the merge to the PR head read before the bypass (--match-head-commit), so a
#   later push cannot land unreviewed.
# - Comments the reason on the PR first (audit trail).
# - Grants the Admin role a pull-request-only bypass (the ruleset stays enforced, direct
#   pushes stay blocked), squash-merges, then empties the bypass on exit whatever
#   happens (3 attempts) and verifies the ruleset reads `active` with zero bypass actors.
#
# Exit 0: merged and ruleset restored. Exit 1: merge refused or failed, or the
# ruleset could not be verified restored (loud error: fix it by hand).
# Exit 2: usage, precondition or gh error; nothing changed.
# GH=<path> overrides the gh binary (tests stub it).
set -euo pipefail

GH=${GH:-gh}

if [ "$#" -ne 3 ] || [ -z "${3//[[:space:]]/}" ]; then
  echo "usage: GH_TOKEN= $0 <owner/repo> <pr-number> <reason>" >&2
  exit 2
fi
REPO=$1
PR=$2
REASON=$3
RULESET=protect-main
# RepositoryRole 5 is Admin; pull_request mode bypasses on PR merges only.
GRANT='{"bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"pull_request"}]}'
REVOKE='{"bypass_actors":[]}'

die() {
  echo "emergency-merge: $*" >&2
  exit 2
}

id=$("$GH" api "repos/$REPO/rulesets" --jq ".[] | select(.name == \"$RULESET\") | .id") ||
  die "gh api repos/$REPO/rulesets failed"
[ -n "$id" ] || die "$REPO has no $RULESET ruleset"

# A bypass already there means another run is in flight, or one was interrupted.
actors=$("$GH" api "repos/$REPO/rulesets/$id" --jq '.bypass_actors | length') ||
  die "gh api repos/$REPO/rulesets/$id failed"
[ "$actors" = 0 ] || die "$RULESET on $REPO already has $actors bypass actor(s): another emergency merge in flight, or an interrupted one. Check Settings > Rules > Rulesets"

# Other PRs with auto-merge queued, space-separated; empty when none.
queued_auto_merges() {
  "$GH" pr list -R "$REPO" --state open --limit 200 --json number,autoMergeRequest \
    --jq "[.[] | select(.autoMergeRequest != null and .number != $PR) | .number | tostring] | join(\" \")"
}

queued=$(queued_auto_merges) || die "gh pr list failed on $REPO"
[ -z "$queued" ] || die "auto-merge is queued on $REPO PR(s) $queued: disable it first (gh pr merge <n> -R $REPO --disable-auto)"

head=$("$GH" pr view "$PR" -R "$REPO" --json headRefOid --jq .headRefOid) ||
  die "gh pr view $PR failed on $REPO"
[ -n "$head" ] || die "no head commit for $REPO#$PR"

"$GH" pr comment "$PR" -R "$REPO" \
  --body "Emergency merge of ${head:0:7}: $REASON (temporary $RULESET bypass by scripts/emergency-merge.sh)" ||
  die "could not comment on $REPO#$PR; ruleset untouched"

granted=0
status=0
# Revoke whatever happens; the bypass must never stay.
# shellcheck disable=SC2329 # invoked by the EXIT trap
restore() {
  local rc=$? state
  trap - EXIT
  if [ "$granted" = 1 ]; then
    for delay in 0 2 5; do
      sleep "$delay"
      printf '%s' "$REVOKE" | "$GH" api -X PUT "repos/$REPO/rulesets/$id" --silent --input - && break
    done
    state=$("$GH" api "repos/$REPO/rulesets/$id" \
      --jq '"\(.enforcement) \(.bypass_actors | length)"' 2>/dev/null || true)
    if [ "$state" != "active 0" ]; then
      echo "!!! emergency-merge: $RULESET on $REPO is NOT restored (got '${state:-unknown}', want 'active 0'). FIX IT NOW: repo Settings > Rules > Rulesets" >&2
      exit 1
    fi
    echo "$RULESET on $REPO restored (active, no bypass)"
  fi
  exit "$rc"
}
trap restore EXIT

granted=1
printf '%s' "$GRANT" | "$GH" api -X PUT "repos/$REPO/rulesets/$id" --silent --input - ||
  die "could not grant the $RULESET bypass on $REPO"
echo "$RULESET on $REPO: temporary Admin bypass (pull requests only)"

# Re-check: an auto-merge queued since the first check would ride the bypass.
if ! queued=$(queued_auto_merges); then
  echo "emergency-merge: gh pr list failed on $REPO; not merging" >&2
  exit 1
fi
if [ -n "$queued" ]; then
  echo "emergency-merge: auto-merge queued on $REPO PR(s) $queued during the bypass; not merging" >&2
  exit 1
fi

# --admin uses the bypass just granted; --match-head-commit refuses a newer head.
if "$GH" pr merge "$PR" -R "$REPO" --squash --admin --match-head-commit "$head"; then
  echo "merged $REPO#$PR at ${head:0:7}"
else
  status=1
  echo "emergency-merge: merge of $REPO#$PR failed" >&2
fi
exit "$status"

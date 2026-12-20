#!/bin/sh
set -eu
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cat > "$work/discovered" <<'JSON'
{"repository":"deathlabs/a","workflow":"CI","run_url":"https://github.com/deathlabs/a/actions/runs/1"}
{"repository":"deathlabs/a","workflow":"Test","run_url":"https://github.com/deathlabs/a/actions/runs/2"}
JSON
jq -s '{cases:map({run_url,status:"no_change",evidence:[]})}
  | .cases[0].previous_pr_url="https://github.com/deathlabs/a/pull/3"' "$work/discovered" > "$work/valid"
collect() {
  scripts/collect-fix-results.sh "$work/discovered" "$work/agent" "$work/results"
}
cp "$work/valid" "$work/agent"
collect
jq -e '.cases[0].previous_pr_url=="https://github.com/deathlabs/a/pull/3"
  and (.cases[1] | has("previous_pr_url") and .previous_pr_url == null)' "$work/results" >/dev/null
for change in '.cases[0].status="failed"' '.cases[0].previous_pr_url="https://github.com/deathlabs/b/pull/3"' \
  '.cases[1].status="pr_proposed" | .cases[1].pr_url=.cases[0].previous_pr_url'; do
  jq "$change" "$work/valid" > "$work/agent"
  if collect 2>/dev/null; then echo "Accepted $change" >&2; exit 1; fi
done

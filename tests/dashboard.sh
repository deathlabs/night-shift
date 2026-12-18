#!/bin/sh
set -eu

work=$(mktemp -d)
trap 'rm -rf -- "$work"' 0
trap 'exit 1' HUP INT TERM

# Two attempts at the same scan and repair must only earn credit once.
jq -n '
  {repository:"example/project", run_url:"run", workflow_id:1, status:"pr_proposed",
   pr_url:"pr", proposed_head_sha:"head", diagnosis_accuracy:{status:"pass"},
   repair_correctness:{judgment:{status:"pass"}},
   proposal_checks:{style:"pass",quality:"pass",security:"not_applicable"},
   pull_request_outcome:{merged_at:"2026-01-31",first_passed_at:"2026-02-01",post_merge_status:"pass"},
   fixes:[{id:"a",category:"lint"},{id:"b",category:"sca"},{id:"c",category:"sast"}]} as $case
  | {schema_version:1, records:[range(1;3) as $attempt |
     {run:{id:1, $attempt, fix_attempt:1, started_at:"2026-01-30"},
      discovery:{attempt:1,repositories:[{repository:"example/project",scanned:true}],
        audited_failures:[{repository:"example/project",expected:2,found:1}]},
      cases:[$case]}]}
' > "$work/report.json"

./scripts/build-dashboard.sh "$work/report.json" "$work/test site"
jq -e '
  .rates == {scan:[1,1],coverage:[1,2],precision:[1,1],diagnosis:[1,1],
    style:[1,1],quality:[1,1],security:[0,0],repair:[1,1],post_merge:[1,1],end_to_end:[1,2]}
  and (.months["2026-01"] | add == 0)
  and (.months["2026-02"] | .lint * 60 == 700 and .sca * 60 == 2200 and .sast * 60 == 2200)
' "$work/test site/content/data/dashboard.json" >/dev/null
cmp docs/src/content/index.md "$work/test site/content/index.md"
grep -q 'Unavailable (0 of 0) | None' "$work/test site/content/dashboard.md"
test "$(grep -c 'data-metric=' "$work/test site/content/dashboard.md")" -eq 15

# Aggregate audit counts cannot identify which report was correct.
jq '.records[].cases += [{repository:"example/project",run_url:"other",status:"failed"}]' \
  "$work/report.json" > "$work/ambiguous.json"
jq -f scripts/dashboard-metrics.jq "$work/ambiguous.json" > "$work/result"
jq -e '.rates.end_to_end == [null,2] and .rates.precision == [1,2]' "$work/result" >/dev/null

# Round only for display. A result just below the target must still fail.
jq '.rates.scan = [99999,100000]' "$work/test site/content/data/dashboard.json" > "$work/close.json"
jq -r -f scripts/dashboard-tables.jq "$work/close.json" > "$work/close.md"
grep -q '100% (99999 of 100000) | Fail' "$work/close.md"

# Include credited months without scans and count shared overhead only once.
grep -Fq '| 2026-02 | 270 min | 85 min | <span data-seconds="5100" data-verdict="Fail">' "$work/test site/content/dashboard.md"
jq '.months |= with_entries(select(.key == "2026-01" or .key == "2026-02"))
    | .updated_at = "2026-02-28T00:00:00Z" | .months["2026-01"].lint = 25' "$work/test site/content/data/dashboard.json" \
  | jq -r -f scripts/dashboard-tables.jq > "$work/months.md"
grep -Fq '## Total Estimated Maintainer Time Saved' "$work/months.md"
grep -Fq 'All reported months</span> | 540 min | **110 min** | <span data-seconds="6600" data-verdict="Fail">' "$work/months.md"
jq '.months["2026-02"] = {lint:270}' "$work/test site/content/data/dashboard.json" \
  | jq -r -f scripts/dashboard-tables.jq > "$work/at-goal.md"
grep -Fq '| 2026-02 | 270 min | 270 min | <span data-seconds="16200" data-verdict="Pass">' "$work/at-goal.md"

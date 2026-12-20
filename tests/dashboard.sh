#!/bin/sh
set -eu

work=$(mktemp -d)
trap 'rm -rf -- "$work"' 0
trap 'exit 1' HUP INT TERM

# Two attempts at the same scan and fix must only earn credit once.
jq -n '
  {repository:"example/project", run_url:"run", workflow_id:1, status:"pr_proposed",
   pr_url:"pr", proposed_head_sha:"head", diagnosis_accuracy:{status:"pass"},
   fix_correctness:{judgment:{status:"pass"}},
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
  .rates == {coverage:[1,2],precision:[1,1],diagnosis:[1,1],
    style:[1,1],quality:[1,1],security:[0,0],fix:[1,1],post_merge:[1,1],end_to_end:[1,2]}
  and (.months["2026-01"] | add == 0)
  and (.months["2026-02"] | .lint * 60 == 700 and .sca * 60 == 2200 and .sast * 60 == 2200)
' "$work/test site/content/data/dashboard.json" >/dev/null
cmp docs/src/content/index.md "$work/test site/content/index.md"
jq -e '.id == 1 and .scanned == 1 and .failures == 1 and .proposed == 1 and .items == null' \
  "$work/test site/content/data/latest-run.json" >/dev/null
grep -Fq '<th colspan="2" scope="colgroup">Result</th><th scope="col">Judgement</th></tr></thead>' "$work/test site/content/dashboard.md"
grep -Fq '<td>No applicable proposals</td><td>—</td><td>None' "$work/test site/content/dashboard.md"
grep -Fq '1 of 1 fix successful' "$work/test site/content/dashboard.md"

# Older published reports still contribute their scores and credited fixes.
jq --arg legacy re'pair' '
  .records[].cases[] |= (.[$legacy + "_correctness"] = .fix_correctness | del(.fix_correctness))
  | .["historical_" + $legacy + "s"] = [
      (.records[0].cases[0] | .pr_url = "another-pr" | .fixes = [{id:"a",category:"lint"}])
    ]
' "$work/report.json" | jq -f scripts/dashboard-metrics.jq > "$work/legacy-metrics.json"
jq -e '.rates.fix == [1,1] and .rates.end_to_end == [1,2]
       and (.months["2026-02"].lint * 60 == 2200)' "$work/legacy-metrics.json" >/dev/null

# Explain the denominator and distinguish absent observations from zero successes.
jq '.rates |= map_values([0,0]) | .rates.post_merge = [4,8] | .rates.diagnosis = [0,9]' \
  "$work/test site/content/data/dashboard.json" | jq -r -f scripts/dashboard-tables.jq > "$work/results.md"
grep -Fq 'No verified failures</td><td>—</td><td>None' "$work/results.md"
grep -Fq 'No assessed reports</td><td>—</td><td>None' "$work/results.md"
grep -Fq 'No verified eligible failures</td><td>—</td><td>None' "$work/results.md"
grep -Fq '4 of 8 workflows passed</td><td><strong>50%</strong></td>' "$work/results.md"
grep -Fq '0 of 9 diagnoses correct</td><td><strong>0%</strong></td><td>Fail' "$work/results.md"
test "$(grep -c 'data-metric=' "$work/test site/content/dashboard.md")" -eq 14

# Aggregate audit counts cannot identify which report was correct.
jq '.records[].cases += [{repository:"example/project",run_url:"other",status:"failed"}]' \
  "$work/report.json" > "$work/ambiguous.json"
jq -f scripts/dashboard-metrics.jq "$work/ambiguous.json" > "$work/result"
jq -e '.rates.end_to_end == [null,2] and .rates.precision == [1,2]' "$work/result" >/dev/null

jq --slurpfile metrics "$work/result" '.rates = $metrics[0].rates' "$work/test site/content/data/dashboard.json" \
  | jq -r -f scripts/dashboard-tables.jq > "$work/ambiguous.md"
grep -Fq 'Outcome unknown for 2 verified eligible failures</td><td>—</td><td>None' "$work/ambiguous.md"

# Round only for display. A result just below the target must still fail.
jq '.rates.style = [99999,100000]' "$work/test site/content/data/dashboard.json" > "$work/close.json"
jq -r -f scripts/dashboard-tables.jq "$work/close.json" > "$work/close.md"
grep -Fq '99999 of 100000 proposals passed</td><td><strong>100%</strong></td><td>Fail' "$work/close.md"

# Include credited months without scans and count shared overhead only once.
grep -Fq '| <span data-month="2026-02">2026-02</span> | 270 min | 85 min | <span data-seconds="5100" data-verdict="Fail">' "$work/test site/content/dashboard.md"
jq '.months |= with_entries(select(.key == "2026-01" or .key == "2026-02"))
    | .updated_at = "2026-02-28T00:00:00Z" | .months["2026-01"].lint = 25' "$work/test site/content/data/dashboard.json" \
  | jq -r -f scripts/dashboard-tables.jq > "$work/months.md"
grep -Fxq '## Total Time Saved' "$work/months.md"
if grep -Fq "All reported months" "$work/months.md"; then exit 1; fi
jq '.months["2026-02"] = {lint:270}' "$work/test site/content/data/dashboard.json" \
  | jq -r -f scripts/dashboard-tables.jq > "$work/at-goal.md"
grep -Fq '| <span data-month="2026-02">2026-02</span> | 270 min | 270 min | <span data-seconds="16200" data-verdict="Pass">' "$work/at-goal.md"

# A January build adds the new month even without a January run.
mkdir "$work/bin"
printf '%s\n' '#!/bin/sh' 'echo 2027-01-01T00:00:00Z' > "$work/bin/date"
chmod +x "$work/bin/date"
jq '.records[].run.started_at = "2026-12-31"' "$work/report.json" > "$work/december.json"
PATH="$work/bin:$PATH" ./scripts/build-dashboard.sh "$work/december.json" "$work/january"
grep -Fq 'data-month="2027-01">2027-01</span> | 270 min | 0 min' "$work/january/tables.md"
grep -Fq 'data-month="2026-12">2026-12</span>' "$work/january/tables.md"

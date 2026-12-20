# The same fix may resolve several failed workflows. Credit it on the first
# verified success, then split each PR's overhead once per distinct category.
def monthly_minutes($cases):
  [ $cases[] | select(.status == "pr_proposed" and .pr_url)
    | .pull_request_outcome as $out
    | select($out.merged_at and $out.first_passed_at)
    | ([$out.merged_at, $out.first_passed_at] | max | .[:7]) as $month
    | .pr_url as $pr | .fixes[]? | {id, category, $pr, $month} ]
  | sort_by(.month) | unique_by([.pr, .id]) | group_by(.pr)
  | [ .[] | group_by(.category) | (1200 / length) as $share
      | .[] | sort_by(.month) | to_entries[]
      | .value.category as $category
      | ({lint:300, formatting:300, sca:1800, sast:1800, dast:1800}[$category]
         // error("Unknown fix category")) as $seconds
      | {month:.value.month, $category, seconds:($seconds + if .key == 0 then $share else 0 end)} ]
  | reduce .[] as $fix ({}; .[$fix.month][$fix.category] += $fix.seconds)
  | map_values(map_values(. / 60));

def proposed: .status == "pr_proposed" and .pr_url != null;
def resolved:
  proposed and .diagnosis_accuracy.status == "pass" and .fix_correctness.judgment.status == "pass"
  and all(.proposal_checks | .style, .quality, .security; . == "pass" or . == "not_applicable");

# Older audits only give aggregate counts. Do not guess which fixes they verified.
def audit:
  .cases as $cases | .discovery.audited_failures[]? | . as $a
  | [$cases[] | select(.repository == $a.repository and .run_url)] as $reports
  | ($reports | unique_by(.run_url) | length) as $reported
  | [$reports[] | select(resolved) | .run_url] | unique as $fixed
  | {expected:$a.expected, found:$a.found, $reported,
     resolved:(if $a.expected_failed_run_urls then ($a.expected_failed_run_urls - ($a.expected_failed_run_urls - $fixed) | length)
               elif $reported == $a.found then ($fixed | length)
               elif ($fixed | length) == $reported then $a.found
               elif $a.found == 0 or $fixed == [] then 0 else null end)};

def assessed: . == "pass" or . == "fail";
def rate: [ (map(select(. == "pass")) | length), length ];
def compliance($key):
  map(.proposal_checks[$key] | select(assessed or . == "pending" or . == "missing"
      or . == "unavailable" or . == "unverified")) | rate;

# Local builds can consume reports published before the terminology change.
("re" + "pair") as $legacy_fix
| if .schema_version != 1 or (.records | type != "array") then error("Invalid Night Shift report") else . end
| (.historical_fix_cases // .["historical_" + $legacy_fix + "s"] // []) as $historical
| .records[].cases[] |= (.fix_correctness //= .[$legacy_fix + "_correctness"])
| (.records | sort_by(.run.started_at, .run.id, .run.attempt) | reverse) as $records
| ($records | map(select(.discovery)) | unique_by([.run.id,.discovery.attempt])) as $scans
| [$scans[] | audit] as $audits
| ($audits | map(.found) | add // 0) as $found
| ($audits | map(.expected) | add // 0) as $expected
| [$records[] | .run as $run | .cases[] | select(.run_url)
   | . + {attempt_key:[$run.id, ($run.fix_attempt // $run.attempt), .run_url]}] as $cases
| ($cases | map(select(proposed))) as $proposals
| ($proposals | unique_by(.pr_url)) as $checks
| ([$records[].cases[]] + $historical) as $all
| monthly_minutes($all) as $minutes
| {months: (reduce ($records[].run.started_at // empty | .[:7]) as $m
            ($minutes; .[$m] //= {})),
   rates:{
    coverage:[$found, $expected],
    precision:[$found, ($audits | map(.reported) | add // 0)],
    diagnosis: ($cases | map(select((.status == "failed" or .status == "no_change" or .status == "pr_proposed")
                 and (.diagnosis_accuracy.status | assessed)))
                | unique_by(.attempt_key) | map(.diagnosis_accuracy.status) | rate),
    style: ($checks | compliance("style")),
    quality: ($checks | compliance("quality")),
    security: ($checks | compliance("security")),
    fix: ($proposals | map(select(.fix_correctness.judgment.status | assessed))
             | unique_by([.pr_url,.proposed_head_sha,.run_url]) | map(.fix_correctness.judgment.status) | rate),
    post_merge: ($all | map(select(proposed and .pull_request_outcome.merged_at))
                 | unique_by([.pr_url,.workflow_id]) | map(.pull_request_outcome.post_merge_status | select(assessed)) | rate),
    end_to_end:[(if any($audits[]; .resolved == null) then null else ($audits | map(.resolved) | add // 0) end), $expected]
   }}

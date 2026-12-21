#!/bin/sh
set -eu

readonly LOCK_NAME='.report.lock'
readonly OUTCOMES_NAME='.outcomes.json'
readonly INDEX_NAME='index.json'
readonly SITE_WORKSPACE_PREFIX='.night-shift-report'

check_file_target() {
  if [ -L "$1" ] || { [ -e "$1" ] && [ ! -f "$1" ]; }; then
    printf 'Report target must be a regular file: %s\n' "$1" >&2
    return 1
  fi
}

select_outcomes() {
  if [ -n "$outcomes_file" ]; then
    staged_outcomes=$history_workspace/outcomes.json
    # Retain the first verified pass even when a later rerun fails.
    previous=/dev/null
    if [ -f "$outcomes_history" ]; then
      previous=$outcomes_history
    fi
    jq -e --slurpfile previous "$previous" '
      def identity: [.url, .workflow_id] | @json;
      INDEX($previous[0].pull_requests[]?; identity) as $prior
      | .pull_requests |= map(
          $prior[identity] as $old
          | .first_passed_at = ([
              .first_passed_at,
              (if .post_merge_status == "pass" then .observed_at else null end),
              $old.first_passed_at,
              (if $old.post_merge_status == "pass" then $old.observed_at else null end)
            ] | map(strings) | min))
    ' "$outcomes_file" > "$staged_outcomes"
    outcome_snapshot=$staged_outcomes
  elif [ -f "$outcomes_history" ]; then
    outcome_snapshot=$outcomes_history
  else
    outcome_snapshot=/dev/null
  fi
}

stage_record() {
  jq -es --slurpfile evaluation "$evaluation_file" '
    def positive_integer: type == "number" and . >= 1 and floor == .;
    def valid_discovery:
      . == null or (
        (.attempt | positive_integer)
        and (.repositories | type == "array" and length == (unique_by(.repository) | length)
          and all(.[]; (.repository | type == "string" and test("\\A[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+\\z"))
            and (.scanned | type == "boolean"))));
    def public_evaluation($repository):
      ("https://github.com/" + $repository) as $prefix
      | {status, rubric_version, evidence: [
          .evidence[]? | strings | select(startswith($prefix + "/"))
          | select(ltrimstr($prefix) | test("\\A/(actions/runs|pull)/[1-9][0-9]*\\z"))
        ]}
      + (if .judgment == null then {} else
        {judgment: (.judgment | {status, rubric_version})} end);
    def public_case($scores):
      .repository as $repository
      | {repository, workflow, workflow_id: .source_run.workflow_id, run_url, status, pr_url, proposed_head_sha,
         fixes: [.fixes[]? | {id, category}]}
      + (if has("previous_pr_url") then {previous_pr_url} else {} end)
      + ($scores | {
        task_compliance: (.task_compliance | public_evaluation($repository)),
        diagnosis_accuracy: (.diagnosis_accuracy | public_evaluation($repository)),
        fix_correctness: (.fix_correctness | public_evaluation($repository))
      });
    def public_activity:
      .activity as $activity
      | if $activity == null then null
        elif ($activity | type) == "object"
          and ($activity.subagents_started == null
            or ($activity.subagents_started | type == "number" and . >= 0 and floor == .))
          and ($activity.skills | type == "array" and all(.[];
            (.name | type == "string" and length > 0)
            and (.reads | type == "number" and . >= 0 and floor == .)))
          and ($activity.tools | . == null or (type == "array" and all(.[];
            (.name | type == "string" and test("\\A[A-Za-z0-9_.:-]+\\z"))
            and (.calls | type == "number" and . >= 0 and floor == .))))
          and ($activity.agents | . == null or (type == "array" and all(.[];
            (.name | type == "string" and length > 0)
            and (.tools | type == "array" and all(.[];
              (.name | type == "string" and test("\\A[A-Za-z0-9_.:-]+\\z"))
              and (.calls | type == "number" and . >= 0 and floor == .)))
            and (.thread_cost_usd == null
              or (.thread_cost_usd | type == "number" and isfinite and . >= 0)))))
          and ($activity.totals | . == null or (type == "object"
            and (.cost_usd == null or (.cost_usd | type == "number" and isfinite and . >= 0)))) then
          {subagents_started: $activity.subagents_started,
           skills: [$activity.skills[] | {name, reads}],
           tools: ($activity.tools | if . == null then null else map({name, calls}) end),
           agents: ($activity.agents | if . == null then null else map({name, tools, thread_cost_usd}) end),
           totals: ($activity.totals | if . == null then null else {cost_usd} end)}
        else error("Invalid run activity") end;
    if length != 1 then error("Expected one measurement document") else .[0] end
    | if .schema_version != 1 or (.cases | type) != "array"
       or (.run.id | positive_integer | not) or (.run.attempt | positive_integer | not)
       or (.run.cohort | IN("baseline", "intervention") | not)
       or (.discovery | valid_discovery | not)
       or ($evaluation | length) != 1 or $evaluation[0].schema_version != 1
       or $evaluation[0].run != .run or ($evaluation[0].cases | type) != "array" then
      error("Invalid measurement or evaluation, or mismatched runs")
    else . end
    | INDEX($evaluation[0].cases[]; .run_url) as $scores
    | if ($scores | length) != ($evaluation[0].cases | length)
         or ($scores | length) != (.cases | length)
         or any(.cases[]; .run_url as $url | $scores[$url] == null) then
        error("Expected exactly one evaluation for each case")
      else . end
    | (all(.cases[]; .source_run.public == true)) as $all_public
    | {
        schema_version: 1,
        run: (.run | {id, url, branch, attempt, fix_attempt, cohort, started_at, finished_at, duration_seconds, conclusion}
          | if $all_public then . else del(.duration_seconds, .finished_at) end),
        cases: [.cases[] | select(.source_run.public == true) | public_case($scores[.run_url])],
        discovery: (.discovery | if . == null then null else
          {attempt, repositories: [.repositories[] | {repository, scanned}]} end),
        activity: public_activity,
        metrics: (if $all_public then .metrics else null end)
      }
  ' < "$measurement_file" > "$staged_record"
}

stage_index() {
  set --
  if [ -n "$record" ]; then
    set -- "$staged_record"
  fi
  for prior_record in "$history_directory"/*.json; do
    if [ -f "$prior_record" ] && [ "$prior_record" != "$record" ] &&
      [ "${prior_record##*/}" != "$INDEX_NAME" ]; then
      set -- "$@" "$prior_record"
    fi
  done
  if [ "$#" -eq 0 ]; then
    printf 'Cannot refresh a report without run history.\n' >&2
    return 1
  fi
  jq -se --slurpfile outcomes "$outcome_snapshot" --slurpfile maintainer_time "$maintainer_time_file" \
    --slurpfile historical "$historical_fix_cases_file" --slurpfile discovery_audits "$discovery_audits_file" '
    # History artifacts retain the original v1 score key.
    def normalize_fix_score:
      ("re" + "pair_correctness") as $legacy
      | if has($legacy) then .fix_correctness //= .[$legacy] | del(.[$legacy]) else . end;
    def outcome_key($url; $workflow): [$url, $workflow] | @json;
    def scan_key($id; $attempt): [$id, $attempt] | @json;
    def github_url($path):
      type == "string" and test("\\Ahttps://github\\.com/[A-Za-z0-9-]+/[A-Za-z0-9._-]+/" + $path + "/[1-9][0-9]*\\z");
    def timing_case:
      type == "object"
      and (.run_url | github_url("actions/runs"))
      and (.pr_url | github_url("pull"))
      and (.fix_count | type == "number" and . >= 1 and . <= 4294967295 and floor == .)
      and (.hands_on_minutes | type == "number" and isfinite and . >= 0)
      and (.categories | type == "array" and length > 0
        and length == (unique | length)
        and all(.[]; IN("lint", "formatting", "sca", "sast", "dast")));
    def valid_audit:
      .repository as $repo
      | (.run_id | type == "number" and . >= 1 and floor == .)
        and (.discovery_attempt | type == "number" and . >= 1 and floor == .)
        and ($repo | type == "string" and test("\\A[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+\\z"))
        and (.expected_failed_run_urls | type == "array" and length == (unique | length)
          and all(.[]; github_url("actions/runs")
            and startswith("https://github.com/" + $repo + "/actions/runs/")));
    def score_counts:
      {eligible: (map(select(. != "not_applicable")) | length),
       evaluated: (map(select(IN("pass", "fail"))) | length),
       passed: (map(select(. == "pass")) | length),
       failed: (map(select(. == "fail")) | length)};
    def counts:
      {task_compliance: (map(.task_compliance.status) | score_counts),
       diagnosis_accuracy: (map(.diagnosis_accuracy.status) | score_counts),
       fix_correctness: (map(.fix_correctness.status) | score_counts),
       post_merge_ci: (map(.pull_request_outcome // empty)
         | unique_by([.url, .workflow_id])
         | map(.post_merge_status) | score_counts)};
    def public_outcome:
      {url, workflow_id, state, merged_at, observed_at, first_passed_at, post_merge_status, post_merge_evidence_url, review_counts};

    if ($outcomes | length) > 1 or (($outcomes | length) == 1 and
       ($outcomes[0].schema_version != 1 or ($outcomes[0].pull_requests | type) != "array")) then
      error("Invalid outcomes")
    else . end
    | if ($maintainer_time | length) != 1 or ($maintainer_time[0] | type) != "array"
         or any($maintainer_time[0][]; timing_case | not)
         or ($maintainer_time[0] | length != (unique_by(.run_url) | length)) then
        error("Expected valid maintainer timing entries with one entry per failed workflow run")
      else . end
    | INDEX($outcomes[0].pull_requests[]?; outcome_key(.url; .workflow_id)) as $by_pr
    | INDEX($maintainer_time[0][]; .run_url) as $by_run
    | if ($discovery_audits | length) != 1 or ($discovery_audits[0] | type) != "array"
         or any($discovery_audits[0][]; valid_audit | not)
         or ($discovery_audits[0] | length != (unique_by([.run_id, .discovery_attempt, .repository]) | length)) then
        error("Expected one valid discovery audit per repository and scan attempt")
      else . end
    | ($discovery_audits[0] | group_by([.run_id, .discovery_attempt])
        | INDEX(.[]; scan_key(.[0].run_id; .[0].discovery_attempt))) as $audits_by_scan
    | sort_by(.run.started_at, .run.id, .run.attempt)
    | map(.cases |= map(
        normalize_fix_score
        | $by_pr[outcome_key(.pr_url; .workflow_id)] as $observation
        | $by_run[.run_url // ""] as $timing
        | if $observation == null then .
          else .proposed_head_sha as $head
            | . + {pull_request_outcome: ($observation | public_outcome),
                   proposal_checks: ([$observation.proposal_checks[]? | select(.head == $head) | .checks] | first)}
          end
        | if $timing != null and .pr_url == $timing.pr_url then
            . + {maintainer_time: ($timing | {fix_count: (.fix_count | floor), categories, hands_on_minutes})}
          else . end)
        | if .discovery == null then .
          else . as $record
            | .discovery.audited_failures = [
                $audits_by_scan[scan_key(.run.id; .discovery.attempt)][]?
                | .repository as $repo
                | select(any($record.discovery.repositories[]; .repository == $repo))
                | .expected_failed_run_urls as $expected
                | {repository, expected: ($expected | length),
                   found: ([$record.cases[] | select(.repository == $repo) | .run_url] | unique
                     | map(select(. as $url | $expected | index($url) != null)) | length)}
              ]
          end)
    | . as $records
    | INDEX(.[].cases[]? | select(.pr_url != null and (.fixes | length) > 0); .pr_url) as $tracked
    | (group_by([.run.cohort, .run.id, .run.fix_attempt])
       | map(max_by(.run.attempt))) as $cohort_records
    | {schema_version: 1,
       history_storage: "artifact",
       records: $records,
       historical_fix_cases: [$historical[0][] | select($tracked[.pr_url] == null)],
       kpis: {
         runs: [$records[] | {run, metrics, evaluations: (.cases | counts)}],
         cohorts: [$cohort_records | group_by(.run.cohort)[] |
           {cohort: .[0].run.cohort, executions: length, evaluations: (map(.cases[]) | counts)}]
       }}
  ' "$@" > "$staged_index"
}

backup_target() {
  if [ -f "$1" ]; then
    cp -p -- "$1" "$2"
  fi
}

restore_target() {
  if [ -f "$2" ]; then
    mv -f -- "$2" "$1"
  else
    rm -f -- "$1"
  fi
}

publish_file() {
  if mv -f -- "$1" "$2"; then
    return 0
  fi
  printf 'Could not publish report file: %s\n' "$2" >&2
  return 1
}

publish_report() {
  if [ -n "$record" ]; then
    check_file_target "$record"
    backup_target "$record" "$history_workspace/previous-record"
  fi
  check_file_target "$outcomes_history"
  check_file_target "$index_file"

  if [ -n "$staged_outcomes" ]; then
    backup_target "$outcomes_history" "$history_workspace/previous-outcomes"
  fi

  # Publish the index last. Until then the previous index remains usable.
  publication_started=true
  if [ -n "$record" ]; then
    publish_file "$staged_record" "$record"
  fi
  if [ -n "$staged_outcomes" ]; then
    publish_file "$staged_outcomes" "$outcomes_history"
  fi
  publish_file "$staged_index" "$index_file"
}

cleanup() {
  status=$?
  # A successful rename removes the staged index. If it is still there,
  # restore any history files that were replaced before publication failed.
  if [ "$publication_started" = true ] && [ -f "$staged_index" ]; then
    if [ -n "$record" ] && ! restore_target "$record" "$history_workspace/previous-record"; then
      printf 'Could not restore report history from %s\n' "$history_workspace" >&2
      exit 1
    fi
    if [ -n "$staged_outcomes" ] &&
      ! restore_target "$outcomes_history" "$history_workspace/previous-outcomes"; then
      printf 'Could not restore prior outcomes from %s\n' "$history_workspace" >&2
      exit 1
    fi
  fi
  if [ -n "$site_workspace" ]; then
    rm -rf -- "$site_workspace"
  fi
  if [ -n "$history_workspace" ]; then
    rm -rf -- "$history_workspace"
  fi
  exit "$status"
}

main() {
  if [ "${1-}" = --refresh ] && [ "$#" -eq 4 ] && [ -n "$4" ]; then
    measurement_file=
    history_directory=$2
    site_directory=$3
    outcomes_file=$4
  elif [ "${1-}" != --refresh ] && [ "$#" -ge 4 ] && [ "$#" -le 5 ] && [ -n "$1" ]; then
    measurement_file=$1
    evaluation_file=$2
    history_directory=$3
    site_directory=$4
    outcomes_file=${5-}
  else
    printf 'Usage: %s MEASUREMENT_JSON EVALUATION_JSON HISTORY_DIR SITE_DATA_DIR [OUTCOMES_JSON]\n' "${0##*/}" >&2
    printf '       %s --refresh HISTORY_DIR SITE_DATA_DIR OUTCOMES_JSON\n' "${0##*/}" >&2
    return 2
  fi

  historical_fix_cases_file=$history_directory/reference/historical-fix-cases.json
  if [ ! -e "$historical_fix_cases_file" ]; then
    historical_fix_cases_file=$history_directory/reference/historical-re'pair's.json
  fi
  maintainer_time_file=$history_directory/reference/maintainer-time.json
  discovery_audits_file=$history_directory/reference/discovery-audits.json
  outcomes_history=$history_directory/$OUTCOMES_NAME
  index_file=$site_directory/$INDEX_NAME

  mkdir -p -- "$history_directory" "$site_directory"
  check_file_target "$index_file"
  check_file_target "$outcomes_history"

  umask 077
  history_workspace=
  site_workspace=
  staged_outcomes=
  publication_started=false
  trap cleanup 0
  trap 'exit 1' HUP INT TERM

  lock=$history_directory/$LOCK_NAME
  if ! mkdir -m 700 -- "$lock"; then
    printf 'Could not acquire report lock: %s\n' "$lock" >&2
    return 1
  fi
  history_workspace=$lock

  workspace=$site_directory/$SITE_WORKSPACE_PREFIX.$$
  mkdir -m 700 -- "$workspace"
  site_workspace=$workspace

  staged_record=$history_workspace/record.json
  staged_index=$site_workspace/index.json
  select_outcomes
  record=
  if [ -n "$measurement_file" ]; then
    stage_record
    record_name=$(jq -r '.run | "\(.id)-\(.attempt).json"' "$staged_record")
    record=$history_directory/$record_name
  fi
  stage_index
  publish_report
}

main "$@"

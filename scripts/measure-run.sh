#!/bin/sh
set -eu

readonly FIX_JOB_NAME='Fix'
readonly FIND_JOB_NAME='Find'
readonly ACTIVITY_STEP_NAME='Upload activity'
readonly ACTIVITY_ARTIFACT_PREFIX='night-shift-activity'
readonly WORKSPACE_PREFIX='.night-shift-measure'

api() {
  endpoint=$1
  shift
  if gh api "$endpoint" "$@"; then
    return 0
  fi
  printf 'Could not read GitHub API endpoint %s\n' "$endpoint" >&2
  return 1
}

collect_case_observation() (
  case_json=$1
  case_file=$temporary_directory/case.json
  printf '%s\n' "$case_json" > "$case_file"
  repository=$(jq -r '.repository' "$case_file")
  run_url=$(jq -r '.run_url' "$case_file")
  source_id=${run_url##*/}
  pr_url=$(jq -r '.pr_url // empty' "$case_file")
  proposed_head=$(jq -r '.proposed_head_sha // empty' "$case_file")
  visibility_file=$temporary_directory/visibility/$repository
  mkdir -p -- "$(dirname -- "$visibility_file")"
  if [ ! -f "$visibility_file" ]; then
    api "repos/$repository" > "$temporary_directory/repository.json"
    jq -ces '
      if length == 1 and (.[0] | (.private | type == "boolean")
          and (.visibility | IN("public", "private", "internal"))) then
        .[0] | {public: (.visibility == "public" and .private == false)}
      else error("Invalid repository visibility response") end
    ' "$temporary_directory/repository.json" > "$visibility_file"
  fi

  printf '[]\n' > "$temporary_directory/workflow-runs.json"
  printf 'null\n' > "$temporary_directory/pull.json"
  printf '{}\n' > "$temporary_directory/source.json"
  if [ -n "$pr_url" ]; then
    collect_proposal
  fi

  jq -nc --argjson case "$case_json" --slurpfile visibility "$visibility_file" \
    --slurpfile source "$temporary_directory/source.json" \
    --slurpfile pull "$temporary_directory/pull.json" \
    --slurpfile runs "$temporary_directory/workflow-runs.json" '
    $case + {source_run: ($source[0] + $visibility[0]),
      pull_request: ($pull[0] | if . == null then null else . + {workflow_runs: $runs[0]} end)}
  '
)

collect_proposal() {
  api "repos/$repository/actions/runs/$source_id" > "$temporary_directory/response.json"
  jq -ces --arg id "$source_id" --arg url "$run_url" '
    if length == 1 and (.[0] | (.id | tostring) == $id and .html_url == $url
        and (.workflow_id | type == "number" and . > 0 and floor == .)) then
      .[0] | {workflow_id, head_sha, branch: .head_branch, url: .html_url}
    else error("Unexpected source workflow run") end
  ' "$temporary_directory/response.json" > "$temporary_directory/source.json"

  pr_number=${pr_url##*/}
  api "repos/$repository/pulls/$pr_number" > "$temporary_directory/response.json"
  jq -ces --arg number "$pr_number" --arg url "$pr_url" '
    if length == 1 and (.[0] | (.number | tostring) == $number and .html_url == $url) then
      .[0] | {number, url: .html_url, head_sha: .head.sha, base_sha: .base.sha,
              state, draft, created_at, updated_at, merged_at}
    else error("Unexpected pull request") end
  ' "$temporary_directory/response.json" > "$temporary_directory/pull.json"

  if [ -n "$proposed_head" ]; then
    collect_proposal_runs
  fi
}

collect_proposal_runs() {
  workflow_id=$(jq -r '.workflow_id' "$temporary_directory/source.json")
  api "repos/$repository/actions/workflows/$workflow_id/runs" --paginate --method GET \
    -f event=pull_request -f head_sha="$proposed_head" -f per_page=100 > "$temporary_directory/pages.json"
  jq -esc --argjson number "$pr_number" --argjson workflow "$workflow_id" \
    --arg head "$proposed_head" '
    if length == 0 or any(.[]; (.workflow_runs | type) != "array") then
      error("Invalid workflow runs response")
    else
      [.[].workflow_runs[]
       | select(.workflow_id == $workflow and .head_sha == $head and .event == "pull_request")
       | select(any(.pull_requests[]?; .number == $number))
       | {id, workflow_id, head_sha, status, conclusion, run_attempt,
          url: .html_url, created_at, updated_at, pull_request_number: $number}]
      | sort_by(.created_at, .id)
    end
  ' "$temporary_directory/pages.json" > "$temporary_directory/workflow-runs.json"
}

collect_fix_observations() {
  jq -sc '
    if length != 1 or (.[0] | .schema_version != 1 or (.cases | type) != "array") then
      error("Expected version 1 Fix results")
    elif (.[0].cases | map(.run_url) | length != (unique | length)) then
      error("Duplicate case in Fix results")
    else .[0].cases[] end
    | ("https://github.com/" + .repository) as $repo_url
    | if (.repository | test("\\A[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+\\z"))
         and (.repository | split("/") | last | IN(".", "..") | not)
         and (.run_url | startswith($repo_url + "/actions/runs/"))
         and (.run_url | test("/actions/runs/[1-9][0-9]*\\z"))
         and (.pr_url == null or
           (.pr_url | startswith($repo_url + "/pull/"))
           and (.pr_url | test("/pull/[1-9][0-9]*\\z")))
         and (.proposed_head_sha == null or
           (.proposed_head_sha | test("\\A[0-9a-f]{40}\\z")))
      then . else error("Invalid case identity") end
  ' < "$fix_results" > "$temporary_directory/cases.jsonl"
  while IFS= read -r case_json; do
    collect_case_observation "$case_json"
  done < "$temporary_directory/cases.jsonl" > "$temporary_directory/observations.jsonl"
}

read_model_usage() {
  printf 'null\n' > "$temporary_directory/usage.json"
  if [ -n "$model_usage" ]; then
    jq -es '
      def amount: . == null or (type == "number" and . >= 0);
      if length == 1 and (.[0] | type) == "object" then
        .[0] | {input_tokens, output_tokens, cost_usd, human_minutes}
        | if all(.[]; amount) then . else error("Invalid usage amount") end
      else error("Expected one model usage object") end
    ' < "$model_usage" > "$temporary_directory/usage.json"
  fi
}

read_activity() {
  printf 'null\n' > "$temporary_directory/activity.json"
  if [ -n "$activity_file" ] && [ -s "$activity_file" ]; then
    jq -es '
      def count_or_unknown: . == null or (type == "number" and . >= 0 and floor == .);
      def amount_or_unknown: . == null or (type == "number" and isfinite and . >= 0);
      if length != 1 or (.[0] | type) != "object"
         or (.[0].subagents_started | count_or_unknown | not)
         or (.[0].skills | type != "array"
           or any(.[]; (.name | type != "string" or length == 0)
             or (.reads | type != "number" or . < 0 or floor != .)))
         or (.[0].tools | . != null and (type != "array" or any(.[];
           (.name | type != "string" or (test("\\A[A-Za-z0-9_.:-]+\\z") | not))
           or (.calls | type != "number" or . < 0 or floor != .))))
         or (.[0].agents | . != null and (type != "array" or any(.[];
           (.name | type != "string" or length == 0)
           or (.tools | type != "array" or any(.[];
             (.name | type != "string" or (test("\\A[A-Za-z0-9_.:-]+\\z") | not))
             or (.calls | type != "number" or . < 0 or floor != .)))
           or (.thread_cost_usd | amount_or_unknown | not))))
         or (.[0].totals | . != null and (type != "object"
           or (.cost_usd | amount_or_unknown | not))) then
        error("Invalid Codex activity")
      else .[0] end
    ' "$activity_file" > "$temporary_directory/activity.json"
  fi
}

measure_fix_results() {
  cohort=${NIGHT_SHIFT_COHORT:-intervention}
  case $cohort in
    baseline|intervention) ;;
    *) printf 'Invalid NIGHT_SHIFT_COHORT: %s\n' "$cohort" >&2; return 2 ;;
  esac

  collect_fix_observations
  read_model_usage
  read_activity

  jq -e --argjson fix "$fix_job" --argjson attempt "$GITHUB_RUN_ATTEMPT" \
    --argjson fix_attempt "$attempt" --arg cohort "$cohort" \
    --arg branch "${GITHUB_REF_NAME:-}" \
    --slurpfile fix_results "$fix_results" \
    --slurpfile cases "$temporary_directory/observations.jsonl" \
    --slurpfile usage "$temporary_directory/usage.json" \
    --slurpfile activity "$temporary_directory/activity.json" '
    .run_started_at as $started
    | $fix.completed_at as $finished
    | ($fix_results[0].selection_known != false) as $selection_known
    | {
      schema_version: 1,
      run: {id, url: .html_url, $attempt, $fix_attempt, $cohort,
            branch: (if $branch == "" then null else $branch end),
            started_at: $started, finished_at: $finished,
            duration_seconds: (if $finished == null then null else
                (($finished | fromdateiso8601) - ($started | fromdateiso8601)) end),
            conclusion: $fix.conclusion},
      cases: $cases,
      discovery: $fix_results[0].discovery,
      activity: $activity[0],
      metrics: {
        discovered: ($cases | length),
        repositories_discovered: ($cases | map(.repository) | unique | length),
        $selection_known,
        selected: (if $selection_known then ($cases | map(select(.status != "unselected")) | length)
                   else null end),
        attempted: (if $selection_known then
                      ($cases | map(select(.status | IN("failed", "no_change", "pr_proposed"))) | length)
                    else null end),
        proposed: (if $selection_known then ($cases | map(select(.status == "pr_proposed")) | length)
                   else null end),
        verified_prs: (if $selection_known then
                         ($cases | map(.pull_request.url | select(. != null)) | unique | length)
                       else null end),
        usage: $usage[0]
      }
    }
  ' "$temporary_directory/run.json" > "$staged_output"
}

find_fix_job() {
  # A rerun of Measure alone can reuse the Fix job from an earlier attempt.
  while [ "$attempt" -ge 1 ]; do
    api "$run_endpoint/attempts/$attempt/jobs?per_page=100" --paginate \
      > "$temporary_directory/jobs.json"
    fix_job=$(jq -sc --arg name "$FIX_JOB_NAME" '
      if length == 0 or any(.[]; (.jobs | type) != "array") then
        error("Invalid workflow jobs response")
      else
        [.[].jobs[] | select(.name == $name)]
        | if length > 1 then error("Multiple Fix jobs found") else .[] end
      end
    ' "$temporary_directory/jobs.json")
    if [ -n "$fix_job" ]; then
      return 0
    fi
    attempt=$((attempt - 1))
  done
  printf 'Could not find the Fix job for run %s\n' "$GITHUB_RUN_ID" >&2
  return 1
}

read_run() {
  api "$run_endpoint/attempts/$attempt" > "$temporary_directory/response.json"
  jq -ces --arg run_id "$GITHUB_RUN_ID" '
    if length == 1 and (.[0] | (.id | tostring) == $run_id and
      (.run_started_at | type) == "string") then .[0]
    else error("Invalid workflow run response") end
  ' "$temporary_directory/response.json" > "$temporary_directory/run.json"
}

collect_legacy_activity() {
  uploaded=$(jq -nr --argjson fix "$fix_job" --arg name "$ACTIVITY_STEP_NAME" '
    any($fix.steps[]?; .name == $name and .conclusion == "success")
  ')
  if [ "$uploaded" = true ]; then
    gh run download "$GITHUB_RUN_ID" --repo "$GITHUB_REPOSITORY" \
      --name "$ACTIVITY_ARTIFACT_PREFIX-$attempt" --dir "$temporary_directory"
  else
    printf 'No activity artifact was recorded for run %s attempt %s\n' "$GITHUB_RUN_ID" "$attempt" >&2
    printf '{}\n' > "$temporary_directory/activity.json"
  fi
}

measure_legacy_activity() {
  collect_legacy_activity
  # The workflow is still running here. Measure through the end of Fix.
  jq -e --argjson fix "$fix_job" --slurpfile activity "$temporary_directory/activity.json" \
    --arg find_job "$FIND_JOB_NAME" --slurpfile jobs "$temporary_directory/jobs.json" '
    .run_started_at as $started
    | ($fix.completed_at //
        ([$jobs[].jobs[] | select(.name == $find_job) | .completed_at] | max) //
        $started) as $finished
    | {
        run_id: .id,
        run_url: .html_url,
        started_at: $started,
        finished_at: $finished,
        duration_seconds: (($finished | fromdateiso8601) - ($started | fromdateiso8601)),
        conclusion: ($fix.conclusion // error("The Fix job has no conclusion")),
        repos_selected: [],
        issues_created: {count: 0, urls: []},
        issues_closed: {count: 0, urls: []},
        issues_commented: {count: 0, urls: []},
        prs_opened: {count: 0, prs: []},
        agents: [],
        skills: [],
        tools: []
      } + ($activity[0] | {
        repos_selected, issues_created, issues_closed, issues_commented,
        prs_opened, agents, skills, tools
      } | with_entries(select(.value != null)))
  ' "$temporary_directory/run.json" > "$staged_output"
}

cleanup() {
  if [ -n "$temporary_directory" ]; then
    rm -rf -- "$temporary_directory"
  fi
}

check_output_path() {
  if [ -d "$output_file" ]; then
    printf 'Output path is a directory: %s\n' "$output_file" >&2
    return 1
  fi
}

main() {
  if [ "$#" -lt 1 ] || [ "$#" -gt 4 ] || [ -z "$1" ]; then
    printf 'Usage: %s OUTPUT [FIX_RESULTS_JSON [MODEL_USAGE_JSON [ACTIVITY_JSON]]]\n' "${0##*/}" >&2
    return 2
  fi

  : "${GITHUB_REPOSITORY:?Required GitHub repository}"
  : "${GITHUB_RUN_ID:?Required GitHub run ID}"
  case ${GITHUB_RUN_ATTEMPT-} in
    ''|0*|*[!0-9]*) printf 'Expected a positive GITHUB_RUN_ATTEMPT\n' >&2; return 2 ;;
  esac
  attempt=$GITHUB_RUN_ATTEMPT
  run_endpoint=repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID
  output_file=$1
  fix_results=${2-}
  model_usage=${3-}
  activity_file=${4-}

  check_output_path
  umask 077
  output_directory=$(dirname -- "$output_file")
  temporary_directory=
  trap cleanup 0
  trap 'exit 1' HUP INT TERM
  workspace=$output_directory/$WORKSPACE_PREFIX.$$
  mkdir -m 700 -- "$workspace"
  temporary_directory=$workspace
  staged_output=$temporary_directory/measurement.json

  find_fix_job
  read_run
  if [ -n "$fix_results" ]; then
    measure_fix_results
  else
    measure_legacy_activity
  fi
  check_output_path
  mv -f -- "$staged_output" "$output_file"
}

main "$@"

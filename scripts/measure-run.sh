#!/bin/sh
set -eu

attempt=$GITHUB_RUN_ATTEMPT
run_endpoint=repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID
output_file=$1
temporary_directory=$(mktemp -d)
trap 'rm -rf -- "$temporary_directory"' 0
trap 'exit 1' HUP INT TERM

# A rerun of measure alone can reuse the fix job from an earlier attempt.
fix_job=
while [ "$attempt" -ge 1 ]; do
  gh api --paginate "$run_endpoint/attempts/$attempt/jobs?per_page=100" \
    > "$temporary_directory/jobs.json"
  fix_job=$(jq -sc '
    [.[].jobs[] | select(.name == "Propose fixes")]
    | if length > 1 then error("Multiple fix jobs found") else .[] end
  ' "$temporary_directory/jobs.json")
  if [ -n "$fix_job" ]; then
    break
  fi
  attempt=$((attempt - 1))
done

if [ -z "$fix_job" ]; then
  printf 'Could not find the fix job for run %s\n' "$GITHUB_RUN_ID" >&2
  exit 1
fi

gh api "$run_endpoint/attempts/$attempt" > "$temporary_directory/run.json"

activity_file=$temporary_directory/activity.json
if printf '%s\n' "$fix_job" | jq -e '
  any(.steps[]?; .name == "Upload activity" and .conclusion == "success")
' > /dev/null; then
  gh run download "$GITHUB_RUN_ID" --repo "$GITHUB_REPOSITORY" \
    --name "night-shift-activity-$attempt" --dir "$temporary_directory"
else
  printf 'No activity artifact was recorded for run %s attempt %s\n' "$GITHUB_RUN_ID" "$attempt" >&2
  printf '{}\n' > "$activity_file"
fi

# The workflow is still running here. Measure through the end of fix.
jq -e --argjson fix "$fix_job" --slurpfile activity "$activity_file" \
  --slurpfile jobs "$temporary_directory/jobs.json" '
  .run_started_at as $started
  | ($fix.completed_at //
      ([$jobs[].jobs[] | select(.name == "Find problems") | .completed_at] | max) //
      $started) as $finished
  | {
      run_id: .id,
      run_url: .html_url,
      started_at: $started,
      finished_at: $finished,
      duration_seconds: (($finished | fromdateiso8601) - ($started | fromdateiso8601)),
      conclusion: ($fix.conclusion // error("The fix job has no conclusion")),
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
' "$temporary_directory/run.json" > "$temporary_directory/measurement.json"

mv -fT -- "$temporary_directory/measurement.json" "$output_file"

#!/bin/sh
set -eu

collect_jobs() {
  gh api "repos/$repository/actions/runs" --paginate --method GET \
    -f head_sha="$head" -f per_page=100 > "$scratch/check-runs.json" || return 1
  jq -sc --arg head "$head" --arg repository "$repository" --slurpfile pr "$pr_file" \
    --slurpfile checks "$scratch/check-map.json" '
    if length == 0 or any(.[]; (.workflow_runs | type) != "array") then
      error("Expected workflow runs for the proposal")
    else .[].workflow_runs[] end
    | select(.head_sha == $head)
    | select((.event == "pull_request" and any(.pull_requests[]?; .number == $pr[0].number))
      or (.event == "push" and .head_repository.full_name == $repository and .head_branch == $pr[0].head.ref))
    | .workflow = (.path | split("@")[0] | ltrimstr(".github/workflows/"))
    | select(.workflow as $name | any($checks[0][][]; .workflow == $name))
  ' "$scratch/check-runs.json" > "$scratch/matching-runs.jsonl" || return 1
  jq -sc 'group_by(.workflow)[] | max_by([.created_at, .id, .run_attempt])
    | if (.id | type == "number" and . >= 1 and floor == .) then {workflow, id, status}
      else error("Expected a workflow run ID") end' "$scratch/matching-runs.jsonl" \
    > "$scratch/latest-runs.jsonl" || return 1

  while IFS= read -r run; do
    id=$(printf '%s\n' "$run" | jq -r '.id') || return 1
    gh api "repos/$repository/actions/runs/$id/jobs?filter=latest&per_page=100" --paginate \
      > "$scratch/jobs.json" || return 1
    jq -sc --argjson run "$run" --arg head "$head" '
      if length == 0 or any(.[]; (.jobs | type) != "array") then
        error("Expected Actions jobs for the proposal")
      else $run + {jobs: [.[] | .jobs[] | select(.head_sha == $head)]} end
    ' "$scratch/jobs.json" || return 1
  done < "$scratch/latest-runs.jsonl"
}

summarize_checks() {
  jq -nc --slurpfile runs "$scratch/check-jobs.jsonl" --slurpfile checks "$scratch/check-map.json" '
    def check_status:
      if . == null then "missing"
      elif .status != "completed" then "pending"
      elif .conclusion == "success" then "pass"
      elif (.conclusion | IN("failure", "timed_out", "startup_failure")) then "fail"
      else "missing" end;
    def observation($check):
      ($runs | map(select(.workflow == $check.workflow)) | first) as $run
      | ($run.jobs // [] | map(select(.name == $check.job))) as $jobs
      | if ($jobs | length) > 1 then "unavailable"
        elif $run == null then "missing"
        elif ($jobs | length) == 0 then
          if $run.status == "completed" then "missing" else "pending" end
        elif $check.step == null then $jobs[0] | check_status
        else ($jobs[0].steps // [] | map(select(.name == $check.step))) as $steps
          | if ($steps | length) > 1 then "unavailable"
            elif ($steps | length) == 0 and $jobs[0].status != "completed" then "pending"
            else $steps[0] | check_status end
        end;
    $checks[0] | with_entries(.value |= (
      if length == 0 then "not_applicable"
      else map(observation(.))
        | if index("fail") != null then "fail"
          elif index("pending") != null then "pending"
          elif index("unavailable") != null then "unavailable"
          elif index("missing") != null then "missing"
          else "pass" end
      end))
  '
}

main() {
  if [ "$#" -ne 5 ]; then
    printf 'Usage: %s REPOSITORY SHA PR_JSON CONFIG_JSON SCRATCH_DIR\n' "${0##*/}" >&2
    return 2
  fi
  repository=$1
  head=$2
  pr_file=$3
  config=$4
  scratch=$5

  jq -ec --arg repository "$repository" '
    .[$repository] as $map
    | if $map == null or ($map | type) != "object" or ($map | keys) != ["quality","security","style"]
      or any($map[]; type != "array" or any(.[]; (.workflow | type != "string")
        or (.job | type != "string") or (.step != null and (.step | type != "string"))))
      then error("Expected style, quality, and security check mappings for the repository")
      else $map end
  ' "$config" > "$scratch/check-map.json"
  collect_jobs > "$scratch/check-jobs.jsonl" || return 1
  summarize_checks
}

main "$@"

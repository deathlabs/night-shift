#!/bin/sh
set -eu

readonly WORKSPACE_PREFIX='.refresh-repair-outcomes'
readonly INDEX_NAME='index.json'

usage() {
  printf 'Usage: %s HISTORY_DIR OUTPUT [MEASUREMENT_JSON]\n' "${0##*/}" >&2
  exit 2
}

fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

collect_targets() {
  history_directory=$1
  target_file=$2
  measurement=${3-}
  set -- "$history_directory"/*.json
  if [ -n "$measurement" ]; then
    set -- "$@" "$measurement"
  fi
  for history_record do
    [ -f "$history_record" ] && [ "${history_record##*/}" != "$INDEX_NAME" ] || continue
    jq -sc '
      if length != 1 or (.[0] | .schema_version != 1 or (.cases | type) != "array") then
        error("Expected one history record")
      else .[0].cases[] end
      | select((has("source_run") | not) or .source_run.public == true)
      | .workflow_id = (.workflow_id // .source_run.workflow_id)
      | select(.pr_url != null and .workflow_id != null)
      | ("https://github.com/" + .repository + "/pull/") as $prefix
      | if (.repository | test("\\A[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+\\z")
            and (split("/") | last | IN(".", "..") | not))
           and (.pr_url | startswith($prefix)
             and (ltrimstr($prefix) | test("\\A[1-9][0-9]*\\z")))
           and (.workflow_id | type == "number" and . > 0 and floor == .)
        then {url: .pr_url, repository, workflow_id,
              proposed_head_sha: ((.proposed_head_sha | strings | select(test("\\A[0-9a-f]{40}\\z"))) // null)}
        else error("Invalid PR or workflow identity in history") end
    ' "$history_record" >> "$target_file" || fail "Could not parse history record $history_record"
  done
  jq -sc 'group_by([.url, .workflow_id])[]
    | .[0] + {proposed_heads: (map(.proposed_head_sha | strings) | unique)}
    | del(.proposed_head_sha)' "$target_file" > "$target_file.unique" ||
    fail "Could not deduplicate repair targets"
}

collect_proposal_checks() {
  if ! jq -e --arg repository "$repository" 'has($repository)' "$check_config" >/dev/null; then
    return 0
  fi
  jq -r '.proposed_heads[]' "$target_file" > "$temporary_directory/check-heads"
  while IFS= read -r head; do
    if ! checks=$(sh "$check_script" "$repository" "$head" "$pr_file" "$check_config" "$temporary_directory"); then
      printf 'Could not assess proposal checks for %s at %s\n' "$pr_url" "$head" >&2
      checks=$(jq -c --arg repository "$repository" '
        .[$repository] | . as $map | reduce ["style", "quality", "security"][] as $category ({};
          .[$category] = (if $map[$category] == [] then "not_applicable" else "unavailable" end))
      ' "$check_config")
    fi
    jq -nc --arg head "$head" --argjson checks "$checks" '{$head, $checks}'
  done < "$temporary_directory/check-heads"
}

collect_one_outcome() (
  target_file=$temporary_directory/target.json
  printf '%s\n' "$1" > "$target_file"
  pr_url=$(jq -er '.url' "$target_file")
  repository=$(jq -er '.repository' "$target_file")
  workflow_id=$(jq -er '.workflow_id' "$target_file")
  pr_number=${pr_url##*/}
  response_file=$temporary_directory/response.json
  pr_file=$temporary_directory/pr.json
  reviews_file=$temporary_directory/reviews.json
  runs_file=$temporary_directory/runs.json

  gh api "repos/$repository" > "$response_file" ||
    fail "Could not retrieve repository visibility for $repository"
  jq -se 'length == 1 and (.[0] | (.visibility | IN("public", "private", "internal")) and (.private | type == "boolean"))' "$response_file" >/dev/null ||
    fail "Invalid repository response for $repository"
  if jq -e '.private == true or .visibility != "public"' "$response_file" >/dev/null; then
    jq -nc --arg url "$pr_url" --argjson workflow "$workflow_id" --arg observed "$observed_at" '
      {url:$url,workflow_id:$workflow,state:null,merged_at:null,observed_at:$observed,
       review_counts:null,post_merge_status:"unavailable",post_merge_evidence_url:null}
    '
    exit 0
  fi

  gh api "repos/$repository/pulls/$pr_number" > "$pr_file" ||
    fail "Could not retrieve pull request $pr_url"
  jq -se --arg url "$pr_url" 'length == 1 and (.[0] | .html_url == $url and (.merged_at == null or (.merged_at | type == "string")))' "$pr_file" >/dev/null ||
    fail "Invalid pull request response for $pr_url"

  gh api --paginate "repos/$repository/pulls/$pr_number/reviews?per_page=100" > "$reviews_file" ||
    fail "Could not retrieve review data for $pr_url"
  jq -se 'length > 0 and all(.[]; type == "array" and all(.[]; .state | type == "string"))' "$reviews_file" >/dev/null ||
    fail "Invalid review response for $pr_url"
  reviews=$(jq -s '[.[][] | .state | select(IN("APPROVED", "CHANGES_REQUESTED", "COMMENTED", "DISMISSED", "PENDING"))]
    | group_by(.) | map({key:.[0],value:length}) | from_entries' "$reviews_file")
  collect_proposal_checks > "$temporary_directory/proposal-checks.jsonl"

  status=not_applicable
  evidence=null
  first_pass=null
  if jq -e '.merged_at != null' "$pr_file" >/dev/null; then
    sha=$(jq -er '.merge_commit_sha | strings | select(length > 0)' "$pr_file") ||
      fail "Merged pull request $pr_url has no merge SHA"
    branch=$(jq -er '.base.ref | strings | select(length > 0)' "$pr_file") ||
      fail "Merged pull request $pr_url has no base branch"
    gh api --paginate --method GET "repos/$repository/actions/workflows/$workflow_id/runs" \
      -f event=push -f branch="$branch" -f head_sha="$sha" -f per_page=100 > "$runs_file" ||
      fail "Could not retrieve post-merge workflow results for $pr_url"
    jq -se 'length > 0 and all(.[]; (.workflow_runs | type == "array" and all(.[]; type == "object")))' "$runs_file" >/dev/null ||
      fail "Invalid post-merge workflow response for $pr_url"
    match_file=$temporary_directory/matching-run.json
    jq -s --arg sha "$sha" --arg branch "$branch" --argjson workflow "$workflow_id" '
      [.[].workflow_runs[]
       | select(.workflow_id == $workflow and .head_sha == $sha and .event == "push" and .head_branch == $branch)]
      | sort_by(.created_at, .id, .run_attempt)
      | (map(select(.status == "completed" and .conclusion == "success") | .updated_at | strings) | min) as $first
      | if length > 0 then last + {first_passed_at: $first} else null end
    ' "$runs_file" > "$match_file"
    status=$(jq -r '
      if . == null then "pending"
      elif .status != "completed" then "pending"
      elif .conclusion == "success" then "pass"
      elif (.conclusion | IN("failure", "timed_out", "startup_failure")) then "fail"
      else "unavailable" end
    ' "$match_file")
    first_pass=$(jq -c '.first_passed_at' "$match_file")
    evidence=$(jq -c '.html_url // null' "$match_file")
  fi

  jq -nc --arg url "$pr_url" --argjson workflow "$workflow_id" --arg status "$status" \
    --argjson first "$first_pass" --arg observed "$observed_at" --argjson reviews "$reviews" --argjson evidence "$evidence" \
    --slurpfile pr "$pr_file" --slurpfile checks "$temporary_directory/proposal-checks.jsonl" '
    {url:$url,workflow_id:$workflow,state:$pr[0].state,merged_at:$pr[0].merged_at,
     observed_at:$observed,first_passed_at:$first,review_counts:$reviews,post_merge_status:$status,
     post_merge_evidence_url:$evidence, proposal_checks: $checks}
  '
)

cleanup() {
  if [ -n "$temporary_directory" ]; then
    rm -rf -- "$temporary_directory"
  fi
}

main() {
  [ "$#" -ge 2 ] && [ "$#" -le 3 ] && [ -n "$1" ] && [ -n "$2" ] || usage
  history_directory=$1
  output_file=$2
  check_script=$(dirname -- "$0")/observe-proposal-checks.sh
  check_config=$(dirname -- "$0")/../dashboard/proposal-checks.json
  jq -e 'type == "object"' "$check_config" >/dev/null || fail "Expected repository check mappings"
  command -v gh >/dev/null 2>&1 || fail "gh is required"
  command -v jq >/dev/null 2>&1 || fail "jq is required"

  output_directory=$(dirname -- "$output_file")
  [ ! -d "$output_file" ] || fail "Output path is a directory: $output_file"
  umask 077
  temporary_directory=
  trap cleanup 0
  trap 'exit 1' HUP INT TERM
  workspace=$output_directory/$WORKSPACE_PREFIX.$$
  mkdir -m 700 -- "$workspace"
  temporary_directory=$workspace
  observed_at=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

  : > "$temporary_directory/targets.jsonl"
  collect_targets "$history_directory" "$temporary_directory/targets.jsonl" "${3-}"
  while IFS= read -r target; do
    collect_one_outcome "$target"
  done < "$temporary_directory/targets.jsonl.unique" > "$temporary_directory/outcomes.jsonl"

  jq -s '{schema_version: 1, pull_requests: .}' "$temporary_directory/outcomes.jsonl" > "$temporary_directory/result.json"
  [ ! -d "$output_file" ] || fail "Output path is a directory: $output_file"
  mv -f -- "$temporary_directory/result.json" "$output_file"
}

main "$@"

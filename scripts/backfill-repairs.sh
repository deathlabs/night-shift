#!/bin/sh
set -eu

readonly BOT='night-shift-writer[bot]'
REFERENCE=${1:?Specify the history artifact directory}/reference
readonly REFERENCE

api() {
  curl --fail --silent --show-error --retry 3 "https://api.github.com/$1"
}

verify_repair() {
  key=$1
  repository=deathlabs/${key%/*}
  number=${key##*/}
  url=https://github.com/$repository/pull/$number
  failed=$(jq -er --arg key "$key" '.[$key].failed_run | numbers' "$REFERENCE/historical-fixes.json")
  api "repos/$repository/pulls/$number" > "$work/pr"
  sha=$(jq -er --arg bot "$BOT" --arg url "$url" '
    select(.user.login == $bot and .html_url == $url and .base.repo.visibility == "public"
      and .merged == true and .merged_at != null)
    | .merge_commit_sha | strings | select(test("^[a-f0-9]{40}$"))
  ' "$work/pr")
  api "repos/$repository/actions/runs/$failed" > "$work/source"
  api "repos/$repository/actions/runs?head_sha=$sha" > "$work/runs"
  jq -en --arg repository "$repository" --arg key "$key" --arg sha "$sha" \
    --slurpfile pr "$work/pr" --slurpfile source "$work/source" \
    --slurpfile runs "$work/runs" --slurpfile catalog "$REFERENCE/historical-fixes.json" '
    $pr[0] as $pull | $source[0] as $failure | $catalog[0][$key] as $entry
    | if $failure.id != $entry.failed_run or $failure.conclusion != "failure"
         or $failure.head_branch != $pull.base.ref or $failure.created_at >= $pull.created_at
         or $failure.repository.full_name != $repository or $failure.workflow_id == null
      then error("Expected original failed workflow for " + $key) else . end
    | if $runs[0].total_count != ($runs[0].workflow_runs | length)
      then error("Incomplete workflow history for " + $key) else . end
    | [$runs[0].workflow_runs[] | select(.event == "push" and .head_sha == $sha
        and .head_branch == $pull.base.ref and .workflow_id == $failure.workflow_id
        and .status == "completed")] | sort_by(.updated_at) as $matches
    | ($matches | map(select(.conclusion == "success")) | first) as $pass
    | $matches[-1] as $latest
    | if $latest == null then error("Missing merge workflow for " + $key) else . end
    | [$entry | del(.failed_run) | to_entries[] | .key as $category
        | .value[] | {id: ., category: $category}] as $fixes
    | if ($pass != null and $fixes == []) or ($fixes | length != (unique_by(.id) | length))
        or any($fixes[]; .category | IN("lint","formatting","sca","sast","dast") | not)
      then error("Review fix categories for " + $key) else . end
    | {repository: $repository, status: "pr_proposed", pr_url: $pull.html_url,
       run_url: $failure.html_url, workflow_id: $failure.workflow_id, fixes: $fixes,
       pull_request_outcome: {
         merged_at: $pull.merged_at, merge_commit_sha: $sha,
         first_passed_at: $pass.updated_at,
         post_merge_status: (if $latest.conclusion == "success" then "pass"
           elif $latest.conclusion == "failure" then "fail" else "unavailable" end),
         post_merge_evidence_url: $latest.html_url
       }}
  ' >> "$work/cases"
}

main() {
  work=$(mktemp -d "$REFERENCE/.backfill.XXX")
  trap 'rm -rf -- "$work"' 0
  trap 'exit 1' HUP INT TERM
  # Structured reporting started on December 15. Keep this historical window fixed.
  api 'search/issues?q=org%3Adeathlabs+is%3Apr+author%3Anight-shift-writer%5Bbot%5D+is%3Apublic+created%3A%3C2026-12-15&per_page=100' > "$work/search"
  jq -er --arg bot "$BOT" '
    if .incomplete_results or .total_count != (.items | length)
    then error("Expected complete public PR search") else .items[] end
    | select(.user.login == $bot and .pull_request.merged_at != null)
    | .html_url | capture("^https://github.com/deathlabs/(?<repo>[A-Za-z0-9_.-]+)/pull/(?<number>[0-9]+)$")
    | .repo + "/" + .number
  ' "$work/search" > "$work/merged"
  while IFS= read -r key; do
    printf 'Verifying %s\n' "$key" >&2
    verify_repair "$key"
  done < "$work/merged"
  jq -es --slurpfile catalog "$REFERENCE/historical-fixes.json" '
    if length != ($catalog[0] | length) or length != (unique_by(.pr_url) | length)
    then error("Expected all reviewed pull requests") else sort_by(.pr_url) end
  ' "$work/cases" > "$work/verified"
  mv -- "$work/verified" "$REFERENCE/historical-repairs.json"
}

main "$@"

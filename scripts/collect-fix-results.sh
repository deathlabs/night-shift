#!/bin/sh
set -eu

readonly WORKSPACE_PREFIX='.collect-fix-results'

usage() {
  printf 'Usage: %s FAILING_WORKFLOWS_JSONL AGENT_RESULTS_JSON OUTPUT\n' "${0##*/}" >&2
  exit 2
}

cleanup() {
  if [ -n "${scratch_directory-}" ]; then
    rm -rf -- "$scratch_directory"
  fi
}

collect_results() {
  jq -n -e --slurpfile discoveries "$discovery_file" --slurpfile agent "$agent_file" '
    def nullable_string: . == null or type == "string";
    def valid_url($repository; $path):
      (("https://github.com/" + $repository + $path) as $prefix
       | type == "string" and startswith($prefix)
         and (ltrimstr($prefix) | test("\\A[1-9][0-9]*\\z")));
    def unique_runs: map(.run_url) | length == (unique | length);
    def valid_discovery:
      type == "object"
      and (.repository | type == "string"
        and test("\\A[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+\\z")
        and (split("/") | last | IN(".", "..") | not))
      and (.workflow | type == "string" and length > 0)
      and (.repository as $repository | .run_url | valid_url($repository; "/actions/runs/"));
    def valid_fixes:
      type == "array" and length == (unique_by(.id) | length)
      and all(.[];
        (.id | type == "string" and test("\\A[a-z0-9][a-z0-9_-]{0,79}\\z"))
        and (.category | IN("lint", "formatting", "sca", "sast", "dast")));
    def valid_result:
      type == "object"
      and (.run_url | type == "string")
      and (.status | IN("skipped", "failed", "no_change", "pr_proposed"))
      and ((.fixes // []) | valid_fixes)
      and (.status == "pr_proposed" or (.fixes // []) == [])
      and (.diagnosis | nullable_string) and (.reason | nullable_string)
      and (.previous_pr_url == null or (.status == "no_change" and (.previous_pr_url | type == "string")))
      and (.evidence | type == "array" and all(.[]; type == "string"))
      and (if .status == "pr_proposed" then (.pr_url | type == "string")
           else .pr_url == null and .proposed_head_sha == null end)
      and (.proposed_head_sha == null or
        (.proposed_head_sha | type == "string" and test("\\A[0-9a-f]{40}\\z")));
    if ($discoveries | all(.[]; valid_discovery) and unique_runs | not) then
      error("Invalid or duplicate discovered failure")
    elif ($agent | length) != 1 or ($agent[0].cases | type) != "array" then
      error("Invalid or duplicate agent result")
    elif any($agent[0].cases[];
      .previous_pr_url != null and .status != "no_change") then
      ($agent[0].cases[] | select(.previous_pr_url != null and .status != "no_change")
       | "Invalid agent result for \(.run_url): previous_pr_url must be null when status is \(.status)")
      | error(.)
    elif ($agent[0].cases | all(.[]; valid_result) and unique_runs | not) then
      error("Invalid or duplicate agent result")
    else
      INDEX($discoveries[]; .run_url) as $discovered
      | INDEX($agent[0].cases[]; .run_url) as $results
      | [$agent[0].cases[].pr_url | strings] as $new_prs
      | if any($agent[0].cases[]; .run_url as $url | $discovered[$url] == null) then
          error("Agent result refers to an unknown failure")
        else
          {schema_version: 1, cases: [
            $discoveries[] | . as $item | $results[.run_url] as $result
            | if $result.pr_url != null and
                 ($result.pr_url | valid_url($item.repository; "/pull/") | not) then
                error("PR must be in the repository of the discovered failure")
              elif $result.previous_pr_url != null and
                   (($result.previous_pr_url | valid_url($item.repository; "/pull/") | not)
                    or ($new_prs | index($result.previous_pr_url) != null)) then
                error("Previous PR must be in the same repository and distinct from new proposals")
              else
                {repository, workflow, run_url,
                 status: ($result.status // "unselected"), diagnosis: $result.diagnosis,
                 evidence: ($result.evidence // []), pr_url: $result.pr_url,
                 fixes: [$result.fixes[]? | {id, category}],
                 proposed_head_sha: $result.proposed_head_sha, reason: $result.reason,
                 previous_pr_url: ($result.previous_pr_url // null)}
              end
          ]}
        end
    end
  ' > "$staged_output"
}

main() {
  [ "$#" -eq 3 ] && [ -n "$3" ] || usage
  discovery_file=$1
  agent_file=$2
  output_file=$3
  output_directory=$(dirname -- "$output_file")
  [ -d "$output_directory" ] || {
    printf 'Output directory does not exist: %s\n' "$output_directory" >&2
    return 1
  }

  scratch_directory=
  trap cleanup 0
  trap 'exit 1' HUP INT TERM
  workspace=$output_directory/$WORKSPACE_PREFIX.$$
  umask 077
  mkdir -m 700 -- "$workspace"
  scratch_directory=$workspace
  staged_output=$scratch_directory/results.json

  collect_results


  # POSIX mv treats a destination directory as a target, so reject it first.
  [ ! -d "$output_file" ] || {
    printf 'Output path is a directory: %s\n' "$output_file" >&2
    return 1
  }
  mv -f -- "$staged_output" "$output_file"
}

main "$@"

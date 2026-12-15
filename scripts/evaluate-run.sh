#!/bin/sh
set -eu

readonly WORKSPACE_PREFIX='.evaluate-run'

usage() {
  printf 'Usage: %s MEASUREMENT_JSON OUTPUT [JUDGMENTS_JSON]\n' "${0##*/}" >&2
  exit 2
}

cleanup() {
  if [ -n "${scratch_directory-}" ]; then
    rm -rf -- "$scratch_directory"
  fi
}

evaluate_measurement() {
  jq -e -s --slurpfile judgments "$judgments_file" '
    def outcome($status; $evidence): {$status, $evidence};
    def diagnostic: (.diagnosis | type == "string" and length > 0) and (.evidence | length > 0);
    def compliance:
      if .status == "unselected" then outcome("not_applicable"; [])
      elif .status == "pr_proposed" then
        if (.pull_request.url != .pr_url) then outcome("unverified"; ["PR lookup did not verify the proposal"])
        elif diagnostic then outcome("pass"; [.pull_request.url])
        else outcome("fail"; ["Proposal is missing a diagnosis or evidence"]) end
      elif (.reason | type == "string" and length > 0) then
        outcome("unassessed"; ["No proposed repair to verify"])
      else outcome("fail"; ["Selected case has neither a proposal nor a reason"]) end;
    def ci_result:
      if .status != "pr_proposed" then outcome("not_applicable"; [])
      elif .proposed_head_sha == null or .source_run.workflow_id == null
           or .pull_request.url != .pr_url then
        outcome("unverified"; ["Proposal commit, PR, or source workflow unavailable"])
      else
        . as $case
        | ([.pull_request.workflow_runs[]?
            | select(.head_sha == $case.proposed_head_sha
                and .workflow_id == $case.source_run.workflow_id
                and .pull_request_number == $case.pull_request.number)]
           | sort_by(.created_at, .id, .run_attempt) | last) as $run
        | if $run == null then outcome("pending"; [])
          elif $run.status != "completed" then outcome("pending"; [$run.url])
          elif $run.conclusion == "success" then outcome("pass"; [$run.url])
          elif ($run.conclusion | IN("failure", "timed_out", "startup_failure")) then
            outcome("fail"; [$run.url])
          else outcome("unverified"; [$run.url]) end
      end;
    def valid_judgment:
      . == null or (type == "object"
        and (.status | IN("pass", "fail", "unassessed"))
        and (.evidence | type == "array" and all(.[]; type == "string"))
        and (.status == "unassessed" or (.evidence | length > 0)));
    def evaluation($judgment; $version):
      $judgment | {status, evidence, rubric_version: $version};
    if length != 1 or .[0].schema_version != 1
       or (.[0].run | type) != "object" or (.[0].cases | type) != "array" then
      error("Expected one valid measurement document")
    else .[0] end
    | . as $measurement
    | INDEX(.cases[]; .run_url) as $measured
    | ($judgments[0] // {cases: []}) as $rubric
    | (if ($judgments | length) > 1
         or (($judgments | length) == 1 and
             (($rubric.version | type != "string" or length == 0) or ($rubric.cases | type) != "array"))
         or any($rubric.cases[]; (.run_url | type) != "string"
            or (.run_url as $url | $measured[$url] == null)
            or (.diagnosis_accuracy | valid_judgment | not)
            or (.repair_correctness | valid_judgment | not))
         or ($rubric.cases | map(.run_url) | length != (unique | length)) then
        error("Invalid, duplicate, or unknown judgment")
      else INDEX($rubric.cases[]; .run_url) end) as $judged
    | {schema_version: 1, run: $measurement.run, cases: [
        $measurement.cases[] | $judged[.run_url] as $judge
        | {run_url, repository, workflow, pr_url,
           task_compliance: compliance,
           diagnosis_accuracy: (if .status == "unselected" then outcome("not_applicable"; [])
             elif $judge.diagnosis_accuracy == null then outcome("unassessed"; [])
             else evaluation($judge.diagnosis_accuracy; $rubric.version) end),
           repair_correctness: (ci_result | if $judge.repair_correctness == null then .
             else . + {judgment: evaluation($judge.repair_correctness; $rubric.version)} end)}
      ]}
  ' < "$measurement_file" > "$staged_output"
}

main() {
  [ "$#" -ge 2 ] && [ "$#" -le 3 ] && [ -n "$2" ] || usage
  measurement_file=$1
  output_file=$2
  judgments_file=${3:-/dev/null}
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
  staged_output=$scratch_directory/evaluation.json

  evaluate_measurement


  [ ! -d "$output_file" ] || {
    printf 'Output path is a directory: %s\n' "$output_file" >&2
    return 1
  }
  mv -f -- "$staged_output" "$output_file"
}

main "$@"

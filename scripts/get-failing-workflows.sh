#!/bin/sh
set -eu

readonly ORG_REPOSITORIES_ENDPOINT='orgs/%s/repos?per_page=100'
readonly REPOSITORY_WORKFLOWS_ENDPOINT='repos/%s/actions/workflows?per_page=100'
readonly WORKFLOW_RUNS_ENDPOINT='repos/%s/actions/workflows/%s/runs'
readonly REPORT_FILE='failing-workflows.jsonl'
readonly COVERAGE_FILE='discovery-coverage.json'

usage() {
  printf 'Usage: %s ORGANIZATION [WORKERS]\n' "${0##*/}" >&2
  printf 'WORKERS must be a positive integer. The default is 4.\n' >&2
  printf 'Writes %s in the current directory.\n' "$REPORT_FILE" >&2
  exit 2
}

validate_arguments() {
  if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    usage
  fi

  case $1 in
    ''|*[!A-Za-z0-9-]*) usage ;;
  esac

  if [ "$#" -eq 2 ]; then
    case $2 in
      ''|*[!0-9]*) usage ;;
    esac
    [ "$2" -gt 0 ] 2>/dev/null || usage
  fi
}

list_repositories() {
  repositories_endpoint=$(printf "$ORG_REPOSITORIES_ENDPOINT" "$1")
  if [ "${NIGHT_SHIFT_PUBLIC_ONLY:-false}" = true ]; then
    repositories_endpoint=$repositories_endpoint\&type=public
  fi
  repository_pages=$(gh api --paginate "$repositories_endpoint") || return "$?"
  printf '%s\n' "$repository_pages" | jq --compact-output \
    --arg public_only "${NIGHT_SHIFT_PUBLIC_ONLY:-false}" '
    .[]
    | select(.archived == false)
    | select($public_only != "true" or (.private == false and .visibility == "public"))
    | {full_name, default_branch}
  '
}

list_active_workflows() {
  workflows_endpoint=$(printf "$REPOSITORY_WORKFLOWS_ENDPOINT" "$1")
  gh api "$workflows_endpoint" \
    --paginate \
    --jq '
      .workflows[]
      | select(.state == "active")
      | .id
    '
}

scan_workflow() {
  repo=$1
  branch=$2
  workflow_id=$3
  runs_endpoint=$(printf "$WORKFLOW_RUNS_ENDPOINT" "$repo" "$workflow_id")

  if ! failure=$(
    gh api "$runs_endpoint" \
      --method GET \
      -f branch="$branch" \
      -f status=completed \
      -f exclude_pull_requests=true \
      -f per_page=1 \
      --jq '
        .workflow_runs[0]
        | select(.conclusion == "failure")
        | {repository: .repository.full_name, workflow: .name, run_url: .html_url}
      '
  ); then
    printf 'Could not check workflow %s in %s\n' "$workflow_id" "$repo" >&2
    return 1
  fi

  if [ -n "$failure" ]; then
    printf '%s\n' "$failure"
  fi
}

start_worker() {
  worker_fifo=$1
  worker_report=$2
  shift 2
  worker_workflow_id=$3

  # Open the writer before launching the worker so the reader can rely on EOF.
  {
    (
      worker_status=0
      scan_workflow "$@" 4>&- > "$worker_report" || worker_status=$?
      printf '%s %s\n' "$worker_workflow_id" "$worker_status" >&4
    ) 3<&- &
  } 4> "$worker_fifo"
}

scan_workflows() (
  repo=$1
  branch=$2
  worker_limit=$3
  workflow_ids=$4

  if [ -z "$workflow_ids" ]; then
    return 0
  fi

  worker_directory=${TMPDIR:-/tmp}/night-shift-workers.$$
  completion_fifo=$worker_directory/completed
  mkdir -m 700 -- "$worker_directory" || return 1
  trap 'rm -f -- "$completion_fifo" "$worker_directory"/*.jsonl; rmdir -- "$worker_directory"' 0
  trap 'exit 1' HUP INT TERM
  mkfifo -- "$completion_fifo" || return 1

  # Use an empty writer to open the reader, then keep only the reader open here.
  : > "$completion_fifo" &
  fifo_opener=$!
  exec 3< "$completion_fifo"
  wait "$fifo_opener" || return 1

  active_workers=0
  repository_scan_failed=0
  while :; do
    while [ "$active_workers" -lt "$worker_limit" ] && IFS= read -r workflow_id; do
      if [ -z "$workflow_id" ]; then
        continue
      fi

      if start_worker "$completion_fifo" "$worker_directory/$workflow_id.jsonl" \
        "$repo" "$branch" "$workflow_id"; then
        active_workers=$((active_workers + 1))
      else
        printf 'Could not start workflow %s in %s\n' "$workflow_id" "$repo" >&2
        repository_scan_failed=1
      fi
    done

    if [ "$active_workers" -eq 0 ]; then
      break
    fi

    if ! IFS=' ' read -r completed_workflow_id worker_status <&3; then
      printf 'A workflow check in %s exited without reporting its status\n' "$repo" >&2
      repository_scan_failed=1
      break
    fi

    active_workers=$((active_workers - 1))
    completed_report=$worker_directory/$completed_workflow_id.jsonl
    if [ "$worker_status" -ne 0 ]; then
      repository_scan_failed=1
    elif [ -s "$completed_report" ] && ! cat "$completed_report"; then
      repository_scan_failed=1
    fi
  done <<WORKFLOW_IDS
$workflow_ids
WORKFLOW_IDS

  wait
  return "$repository_scan_failed"
)

scan_repository() {
  if ! workflow_ids=$(list_active_workflows "$1"); then
    printf 'Could not list workflows for %s\n' "$1" >&2
    return 1
  fi

  scan_workflows "$1" "$2" "$3" "$workflow_ids"
}

scan_repositories() {
  repository_list=$1
  worker_limit=$2
  if [ -z "$repository_list" ]; then
    return 0
  fi

  scan_failed=0

  while IFS= read -r repository; do
    repository_name=$(printf '%s\n' "$repository" | jq -r '.full_name')
    default_branch=$(printf '%s\n' "$repository" | jq -r '.default_branch')

    scanned=true
    if ! scan_repository "$repository_name" "$default_branch" "$worker_limit"; then
      scanned=false
      scan_failed=1
    fi
    if [ -n "$coverage_rows" ]; then
      jq -nc --arg repository "$repository_name" --argjson scanned "$scanned" \
        '{$repository, $scanned}' >> "$coverage_rows" || return 2
    fi
  done <<REPOSITORIES
$repository_list
REPOSITORIES

  return "$scan_failed"
}

save_report() (
  if [ -d "$REPORT_FILE" ]; then
    printf 'Report path is a directory: %s\n' "$REPORT_FILE" >&2
    return 1
  fi

  report_directory=./.failing-workflows.$$
  staged_report=$report_directory/$REPORT_FILE
  mkdir -m 700 -- "$report_directory" || return 1
  coverage_rows=
  staged_coverage=$report_directory/$COVERAGE_FILE
  coverage_records=$report_directory/coverage.jsonl
  trap 'rm -f -- "$staged_report" "$staged_coverage" "$coverage_records"; rmdir -- "$report_directory"' 0
  trap 'exit 1' HUP INT TERM

  if [ -n "${NIGHT_SHIFT_DISCOVERY_ATTEMPT:-}" ]; then
    [ "${NIGHT_SHIFT_PUBLIC_ONLY:-false}" = true ] || return 2
    coverage_rows=$coverage_records
    : > "$coverage_rows"
  fi
  scan_status=0
  scan_repositories "$@" > "$staged_report" || scan_status=$?
  if [ -n "$coverage_rows" ] && [ "$scan_status" -le 1 ]; then
    jq -es --arg attempt "$NIGHT_SHIFT_DISCOVERY_ATTEMPT" '
      if ($attempt | test("\\A[1-9][0-9]*\\z")) then
        {attempt: ($attempt | tonumber), repositories: .}
      else error("Expected a positive discovery attempt") end
    ' "$coverage_rows" > "$staged_coverage"
    mv -f -- "$staged_coverage" "$COVERAGE_FILE"
    if [ "$scan_status" -eq 1 ]; then
      printf 'Some public repositories could not be fully scanned. Reporting partial coverage.\n' >&2
    fi
  elif [ "$scan_status" -ne 0 ]; then
    return "$scan_status"
  fi
  mv -f -- "$staged_report" "$REPORT_FILE"
)

main() {
  validate_arguments "$@"
  repositories=$(list_repositories "$1") || return "$?"
  save_report "$repositories" "${2-4}"
}

main "$@"

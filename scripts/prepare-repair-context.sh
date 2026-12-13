#!/bin/sh
set -eu

readonly REPORT_FILE='failing-workflows.jsonl'
readonly TARGET_DIR='.night-shift/targets'
readonly LOG_DIR='.night-shift/logs'

prepare_checkout() (
  repository=$1
  target=$TARGET_DIR/${repository#*/}
  scratch=$(mktemp -d "$TARGET_DIR/.checkout.XXXXXX") || exit "$?"
  trap 'rm -rf -- "$scratch"' 0
  trap 'exit 1' HUP INT TERM

  git -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
    clone --no-checkout --depth 1 -- "https://github.com/$repository.git" "$scratch/repo" || exit "$?"
  unset GH_TOKEN GITHUB_TOKEN
  GIT_LFS_SKIP_SMUDGE=1 git -C "$scratch/repo" -c core.hooksPath=/dev/null checkout --force HEAD || exit "$?"
  mv -T -- "$scratch/repo" "$target"
)

if [ "$#" -ne 0 ]; then
  printf 'Usage: %s\n' "${0##*/}" >&2
  exit 2
fi

if [ -z "${GH_TOKEN:-}" ]; then
  printf 'Set GH_TOKEN to the Night Shift reader token.\n' >&2
  exit 2
fi

runs=$(jq --raw-output --slurp '
  map(
    select(.repository | type == "string" and test("\\Adeathlabs/[A-Za-z0-9_.-]+\\z"))
    | select(.repository != "deathlabs/." and .repository != "deathlabs/..")
    | .repository as $repository
    | ("https://github.com/" + $repository + "/actions/runs/") as $prefix
    | select(.run_url | type == "string" and startswith($prefix))
    | (.run_url | ltrimstr($prefix)) as $run_id
    | select($run_id | test("\\A[0-9]+\\z"))
    | [$repository, $run_id]
  )
  | unique[]
  | @tsv
' "$REPORT_FILE")

mkdir -p -- "$TARGET_DIR" "$LOG_DIR"
if [ -z "$runs" ]; then
  exit 0
fi

previous_repository=''
checkout_ready=false
while read -r repository run_id; do
  if [ "$repository" != "$previous_repository" ]; then
    previous_repository=$repository
    checkout_ready=false
    if prepare_checkout "$repository"; then
      checkout_ready=true
    else
      printf 'Could not prepare a target checkout for %s.\n' "$repository" >&2
    fi
  fi
  if [ "$checkout_ready" = false ]; then
    continue
  fi

  log_file=$LOG_DIR/$run_id.log
  if ! gh run view "$run_id" --repo "$repository" --log-failed > "$log_file"; then
    printf 'Could not retrieve the failed-job logs for %s run %s.\n' "$repository" "$run_id" >&2
    rm -f -- "$log_file"
  fi
done <<RUNS
$runs
RUNS

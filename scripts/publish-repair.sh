#!/bin/sh
set -eu

usage() {
  printf 'Usage: %s deathlabs/REPOSITORY\n' "${0##*/}" >&2
  exit 2
}

fail() {
  printf '%s\n' "${0##*/}: $1" >&2
  exit 1
}

skip() {
  printf '%s\n' "${0##*/}: $1. Skipping."
  exit 0
}

fetch_repair_branch() {
  git fetch --quiet --no-tags --depth=2 origin \
    "$repair_branch_ref:refs/night-shift/repair"
}

check_repair_branch() {
  fetch_repair_branch \
    || fail "could not fetch the existing repair branch in $repository"
  existing_commit=$(git rev-parse refs/night-shift/repair) \
    || fail "could not resolve the existing repair branch in $repository"
  existing_parent=$(git rev-parse "$existing_commit^" 2>/dev/null || true)
  existing_tree=$(git rev-parse "$existing_commit^{tree}") \
    || fail "could not inspect the existing repair branch in $repository"

  if [ "$existing_parent" != "$current_base" ] || [ "$existing_tree" != "$expected_tree" ]; then
    fail "existing repair branch has different contents for $repository"
  fi
}

if [ "$#" -ne 1 ]; then
  usage
fi

repository=$1
case $repository in
  deathlabs/*) repository_name=${repository#deathlabs/} ;;
  *) fail 'repository must be in the deathlabs organization' ;;
esac

case $repository_name in
  ''|.|..|*[!A-Za-z0-9_.-]*) fail 'repository name contains unsupported characters' ;;
esac

if [ "${GITHUB_RUN_ID:-}" = '' ] || [ "${GITHUB_REPOSITORY:-}" = '' ] || [ "${GITHUB_SERVER_URL:-}" = '' ]; then
  fail 'GITHUB_RUN_ID, GITHUB_REPOSITORY, and GITHUB_SERVER_URL are required'
fi

case $GITHUB_RUN_ID in
  *[!0-9]*) fail 'GITHUB_RUN_ID must contain only digits' ;;
esac

if [ -z "${GH_TOKEN:-}" ]; then
  fail 'GH_TOKEN is required'
fi

patch_file=night-shift-patches/$repository_name.patch
base_file=night-shift-patches/$repository_name.base
verification_file=night-shift-patches/$repository_name.verification

for input_file in "$patch_file" "$base_file" "$verification_file"; do
  if [ ! -f "$input_file" ] || [ -L "$input_file" ]; then
    fail "required regular artifact file is missing: $input_file"
  fi
done

workspace_directory=$(pwd)
patch_file=$workspace_directory/$patch_file
base_file=$workspace_directory/$base_file
verification_file=$workspace_directory/$verification_file

base_sha=$(cat "$base_file") || fail "could not read $base_file"
if [ "${#base_sha}" -ne 40 ]; then
  fail "$base_file must contain one 40-character commit SHA"
fi
case $base_sha in
  *[!0-9A-Fa-f]*) fail "$base_file must contain one 40-character commit SHA" ;;
esac
base_sha=$(printf '%s' "$base_sha" | tr 'A-F' 'a-f')

if [ ! -s "$verification_file" ]; then
  fail "$verification_file must contain verification results"
fi

export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_TERMINAL_PROMPT=0
export GIT_TEMPLATE_DIR=/dev/null

default_branch=$(gh api "repos/$repository" --jq '.default_branch') \
  || fail "could not read the default branch for $repository"
if [ -z "$default_branch" ] || ! git check-ref-format --branch "$default_branch" >/dev/null 2>&1; then
  fail "GitHub returned an invalid default branch for $repository"
fi

scratch_directory=$(mktemp -d "${TMPDIR:-/tmp}/night-shift-publish.XXXXXX") \
  || fail 'could not create a temporary repository'
trap 'rm -rf "$scratch_directory"' 0
trap 'exit 1' HUP INT TERM

repository_directory=$scratch_directory/repository
git -c credential.helper='!gh auth git-credential' \
  clone --quiet --bare --depth=1 --single-branch --branch "$default_branch" \
  "https://github.com/$repository.git" "$repository_directory" \
  || fail "could not clone the default branch for $repository"

cd "$repository_directory"
git config --local credential.helper '!gh auth git-credential'
git config --local core.hooksPath /dev/null

current_base=$(git rev-parse "refs/heads/$default_branch^{commit}") \
  || fail "could not resolve the default branch for $repository"
if [ "$current_base" != "$base_sha" ]; then
  skip "default branch moved since this patch was verified for $repository"
fi

numstat_file=$scratch_directory/numstat
apply_error_file=$scratch_directory/apply-error
if git apply --numstat "$patch_file" > "$numstat_file" 2> "$apply_error_file"; then
  if [ ! -s "$numstat_file" ]; then
    skip "patch does not change files for $repository"
  fi
else
  if ! awk 'NF { found = 1 } END { exit found ? 0 : 1 }' "$patch_file"; then
    skip "patch is empty for $repository"
  fi
  cat "$apply_error_file" >&2
  fail "patch is invalid for $repository"
fi

export GIT_INDEX_FILE=$scratch_directory/index
git read-tree "$current_base" \
  || fail "could not prepare the verified base tree for $repository"
if ! git apply --cached --check "$patch_file" 2> "$apply_error_file"; then
  cat "$apply_error_file" >&2
  fail "patch does not apply cleanly to the verified base for $repository"
fi
if ! git apply --cached "$patch_file" 2> "$apply_error_file"; then
  cat "$apply_error_file" >&2
  fail "could not apply the verified patch for $repository"
fi

if git diff --cached --quiet "$current_base"; then
  skip "patch has no effect for $repository"
fi
expected_tree=$(git write-tree) || fail "could not calculate the patch tree for $repository"

branch_name=night-shift/repair-$GITHUB_RUN_ID
repair_branch_ref=refs/heads/$branch_name
remote_branch=$(git ls-remote --heads origin "$repair_branch_ref") \
  || fail "could not check for an existing repair branch in $repository"

if [ -n "$remote_branch" ]; then
  check_repair_branch
else
  git -c user.name='Night Shift[bot]' \
    -c user.email='night-shift[bot]@users.noreply.github.com' \
    commit-tree "$expected_tree" -p "$current_base" \
    -m 'Apply verified Night Shift repair' > "$scratch_directory/commit" \
    || fail "could not create the verified repair commit for $repository"
  repair_commit=$(cat "$scratch_directory/commit")

  if ! git push --quiet --force-with-lease="$repair_branch_ref:" origin "$repair_commit:$repair_branch_ref"; then
    remote_branch=$(git ls-remote --heads origin "$repair_branch_ref") \
      || fail "could not confirm the repair branch after a failed push in $repository"
    if [ -z "$remote_branch" ]; then
      fail "could not push the repair branch for $repository"
    fi
    check_repair_branch
  fi
fi

pull_requests=$(gh api "repos/$repository/pulls" --method GET \
  -f head="deathlabs:$branch_name" \
  -f state=all) \
  || fail "could not check for an existing PR in $repository"
if printf '%s' "$pull_requests" | jq -e \
  --arg branch "$branch_name" \
  --arg base "$default_branch" \
  'any(.[]; .head.ref == $branch and .base.ref == $base)' >/dev/null; then
  skip "matching PR already exists for $repository"
fi
if printf '%s' "$pull_requests" | jq -e 'length > 0' >/dev/null; then
  fail "a PR already uses the repair branch with a different base for $repository"
fi

run_url=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID
pull_request_body=$(printf 'This draft PR contains a verified Night Shift repair.\n\nWorkflow run: %s\n' "$run_url")
gh api "repos/$repository/pulls" --method POST \
  -f title='Verified Night Shift repair' \
  -f head="$branch_name" \
  -f base="$default_branch" \
  -f body="$pull_request_body" \
  -F draft=true \
  --jq '.html_url' \
  || fail "could not open a draft PR for $repository"

printf 'Opened a draft PR for %s from %s.\n' "$repository" "$branch_name"

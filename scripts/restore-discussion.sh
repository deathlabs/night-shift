#!/bin/sh
set -eu

# Only published, complete snapshots from this workflow can become the baseline.
main() {
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' 0
  gh api --paginate "repos/$GITHUB_REPOSITORY/actions/artifacts?per_page=100" \
    --jq '.artifacts[] | select(.name | startswith("night-shift-discussion-"))' > "$work/artifacts"
  jq -s --arg branch "$DEFAULT_BRANCH" --argjson repo "$GITHUB_REPOSITORY_ID" '
    map(select(.workflow_run.head_branch == $branch and .workflow_run.head_repository_id == $repo
      and (.expired == false) and (.name | test("^night-shift-discussion-[0-9]+$"))))
    | max_by(.id)
  ' "$work/artifacts" > "$work/latest"
  if jq -e '. == null' "$work/latest" >/dev/null; then
    cp tracked-items.json previous.json
    echo 'first=true' >> "$GITHUB_OUTPUT"
    return
  fi
  run=$(jq -er '.workflow_run.id' "$work/latest")
  name=$(jq -er '.name' "$work/latest")
  gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run" > "$work/run"
  jq -e '.path == ".github/workflows/night-shift.yml" and (.event | IN("schedule","workflow_dispatch"))' \
    "$work/run" >/dev/null
  gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "$name" --dir "$work/history"
  jq -e 'type == "array"' "$work/history/snapshot.json" >/dev/null
  mv "$work/history/snapshot.json" previous.json
}

main

#!/bin/sh
set -eu

# Last version of the reference data before it moved out of the source tree.
readonly SEED=f26c7a580ac732be3a0f12c626b71f31225ee8aa
readonly LEGACY_FIX_CASES=historical-re'pair's.json

import_legacy_history() {
  # Only the old site may trigger migration. Never roll back to a stale branch
  # after an artifact expires or a download fails.
  curl -fsSL --retry 3 https://deathlabs.github.io/night-shift/data/index.json -o "$work/published.json"
  jq -e '.schema_version == 1 and .history_storage == null and (.records | length > 0)' \
    "$work/published.json" >/dev/null || {
    printf 'No history artifact found. Restore the latest backup before publishing.\n' >&2
    exit 1
  }
  git init -q "$work/legacy"
  remote="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY.git"
  git -C "$work/legacy" fetch -q --depth=1 "$remote" refs/heads/night-shift-history
  git -C "$work/legacy" archive --output="$work/records.tar" FETCH_HEAD -- '*.json'
  tar -xf "$work/records.tar" -C "$history"
  git -C "$work/legacy" fetch -q --depth=1 "$remote" "$SEED"
  mkdir "$history/reference"
  for file in "$LEGACY_FIX_CASES" historical-fixes maintainer-time discovery-audits; do
    git -C "$work/legacy" show "$SEED:dashboard/$file.json" > "$history/reference/$file.json"
  done
  jq -se --slurpfile published "$work/published.json" '
    def identities: map([.run.id,.run.attempt]);
    (($published[0].records | identities) - identities) == []
  ' "$history"/*.json >/dev/null
}

main() {
  history=$1
  mkdir "$history"
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' 0
  trap 'exit 1' HUP INT TERM

  # A failed Pages build can still have saved a valid, newer snapshot.
  gh api --paginate "repos/$GITHUB_REPOSITORY/actions/artifacts?per_page=100" \
    --jq '.artifacts[] | select(.name | startswith("night-shift-history-"))' > "$work/artifacts"
  jq -s --arg branch "$DEFAULT_BRANCH" --argjson repo "$GITHUB_REPOSITORY_ID" '
    map(select(.workflow_run.head_branch == $branch and .workflow_run.head_repository_id == $repo))
    | max_by(.id)
  ' "$work/artifacts" > "$work/latest"
  if jq -e '. == null' "$work/latest" >/dev/null; then
    import_legacy_history
  else
    run=$(jq -er 'select(.expired == false) | .workflow_run.id' "$work/latest")
    name=$(jq -er '.name' "$work/latest")
    gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run" > "$work/run"
    jq -e '
      (.path == ".github/workflows/night-shift.yml" and (.event | IN("schedule", "workflow_dispatch")))
      or (.path == ".github/workflows/update-docs.yml" and .event == "workflow_dispatch")
    ' \
      "$work/run" >/dev/null
    gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "$name" --dir "$history"
  fi

  jq -se 'length > 0 and all(.[]; .schema_version == 1 and .run.id and (.cases | type == "array"))' \
    "$history"/*.json >/dev/null
  jq -e '.schema_version == 1 and (.pull_requests | type == "array")' "$history/.outcomes.json" >/dev/null
  jq -e 'type == "object"' "$history/reference/historical-fixes.json" >/dev/null
  if [ ! -e "$history/reference/historical-fix-cases.json" ] &&
    [ -f "$history/reference/$LEGACY_FIX_CASES" ]; then
    mv -- "$history/reference/$LEGACY_FIX_CASES" "$history/reference/historical-fix-cases.json"
  fi
  for file in historical-fix-cases maintainer-time discovery-audits; do
    jq -e 'type == "array"' "$history/reference/$file.json" >/dev/null
  done
}

main "$@"

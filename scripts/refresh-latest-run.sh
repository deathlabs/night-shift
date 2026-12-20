#!/bin/sh
set -eu

# The report builder orders records by start time, run ID and attempt.
# Refresh open items on both Night Shift and docs-only builds.
index=$1
jq -e '.records[-1].discovery | {repositories: (.repositories // [])}' "$index" > discovery-coverage.json
./scripts/get-tracked-items.sh --latest-run
jq -e --slurpfile items snapshot.json --arg updated "$(date -u +%FT%TZ)" '
  .inventory = {updated_at: $updated, items: $items[0]}
' "$index" > "$index.new"
mv -- "$index.new" "$index"

#!/bin/sh
set -eu

# The report builder orders records by start time, run ID and attempt.
# Refresh open items on both Night Shift and docs-only builds.
index=$1
jq -e '.records[-1].discovery | {repositories: (.repositories // [])}' "$index" > discovery-coverage.json
./scripts/get-tracked-items.sh --latest-run
./scripts/get-tracked-items.sh --latest-run-events
jq -e --slurpfile items snapshot.json --slurpfile events events.json --arg updated "$(date -u +%FT%TZ)" '
  .inventory = {updated_at: $updated, items: $items[0], events: $events[0]}
' "$index" > "$index.new"
mv -- "$index.new" "$index"

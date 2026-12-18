#!/bin/sh
set -eu

main() {
  if [ ! -f discovery-coverage.json ] || [ ! -f snapshot.json ] || [ ! -f previous.json ]; then
    printf '**Incomplete report.** The inventory or comparison data was unavailable. Check the workflow run for errors.\n'
    return
  fi
  if [ ! -f fix-results.json ]; then
    echo '{}' > fix-results.json
  fi
  jq -er --slurpfile config config/reporting.json --slurpfile previous previous.json \
    --slurpfile coverage discovery-coverage.json --slurpfile fix fix-results.json \
    --slurpfile failures failing-workflows.jsonl --argjson first "${FIRST:-false}" \
    -f scripts/discussion.jq snapshot.json
  if jq -e '(.repositories | length > 0) and all(.repositories[]; .scanned)' discovery-coverage.json >/dev/null; then
    echo 'complete=true' >> "$GITHUB_OUTPUT"
  fi
}

main

#!/bin/sh
set -eu

readonly REPORT_URL=https://deathlabs.github.io/night-shift/data/index.json

main() {
  report=${1-${REPORT-}}
  site=${2:-docs/build}
  mkdir -p -- "$site"
  cp -R docs/src/. "$site/"
  data=$site/content/data
  mkdir -p -- "$data"
  if [ -n "$report" ]; then
    cp -- "$report" "$data/index.json"
  else
    printf 'Downloading the published Night Shift report\n'
    curl --retry 3 --fail --silent --show-error --location --output "$data/index.json" "$REPORT_URL"
  fi

  jq -es -f scripts/validate-standards.jq config/standards.json > "$site/standards.json"
  jq -f scripts/latest-run.jq "$data/index.json" > "$data/latest-run.json"
  jq -e -f scripts/dashboard-metrics.jq "$data/index.json" > "$site/metrics.json"
  jq -e --slurpfile standards "$site/standards.json" --arg updated "$(date -u +%FT%TZ)" '
    .standards = $standards[0] | .updated_at = $updated
    | .months[$updated[:7]] //= {}
    | .months |= map_values(({lint:0, formatting:0, sca:0, sast:0, dast:0} + .))
  ' "$site/metrics.json" > "$data/dashboard.json"
  jq -er -f scripts/dashboard-tables.jq "$data/dashboard.json" > "$site/tables.md"
  awk -v tables="$site/tables.md" -f scripts/dashboard-index.awk docs/src/content/dashboard.md > "$site/content/dashboard.md"
}

main "$@"

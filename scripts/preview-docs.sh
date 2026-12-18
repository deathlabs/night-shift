#!/bin/sh
set -eu

sync_docs() {
  # Keep the generated report and expand the dashboard marker on the dashboard page.
  rsync -rc --delete --exclude=/data/ --exclude=/dashboard.md docs/src/content/ docs/build/content/
  rsync -c docs/src/zensical.toml docs/build/
  awk -v tables=docs/build/tables.md -f scripts/dashboard-index.awk docs/src/content/dashboard.md > "$work/dashboard.md"
  rsync -c "$work/dashboard.md" docs/build/content/
}

main() {
  command -v rsync >/dev/null || { printf 'Install rsync to preview the docs.\n' >&2; exit 1; }
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  sync_docs
  uvx --from "$(cat docs/requirements.txt)" zensical serve \
    --config-file docs/build/zensical.toml --dev-addr "127.0.0.1:$PORT" &
  server=$!
  trap 'kill "$server" 2>/dev/null || true; rm -rf -- "$work"' EXIT
  trap 'exit 0' INT
  trap 'exit 1' HUP TERM
  while kill -0 "$server" 2>/dev/null; do
    sleep 1
    sync_docs
  done
  wait "$server"
}

main "$@"

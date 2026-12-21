#!/bin/sh
set -eu

work=$(mktemp -d)
trap 'rm -rf -- "$work"' 0
trap 'exit 1' HUP INT TERM

# Simulate two consecutive runs without contacting GitHub.
export PATH="$work:$PATH" DEFAULT_BRANCH=main GITHUB_REPOSITORY_ID=123 GITHUB_REPOSITORY=example/project
export SNAPSHOT="$work/snapshot"
mkdir -p "$SNAPSHOT/reference"
printf '{"schema_version":1,"pull_requests":[]}\n' > "$SNAPSHOT/.outcomes.json"
printf '{}\n' > "$SNAPSHOT/reference/historical-fixes.json"
for file in historical-re'pair's maintainer-time discovery-audits; do
  printf '[]\n' > "$SNAPSHOT/reference/$file.json"
done
jq -n --arg legacy re'pair'_correctness '
  {schema_version:1,run:{id:1,attempt:1,cohort:"intervention"},
   cases:[{($legacy):{status:"pass",judgment:{status:"pass"}}}]}
' > "$SNAPSHOT/1-1.json"
cat > "$work/gh" <<'MOCK'
#!/bin/sh
set -eu
case "$1 $2" in
  'api --paginate')
    jq -nc '1,2,3 | {id:., expired:false, name:"night-shift-history-1",
      workflow_run:{id:.,head_branch:(if .==3 then "preview" else "main" end),head_repository_id:123}}'
    ;;
  'api repos/example/project/actions/runs/2')
    jq -nc --arg path "${WORKFLOW:-night-shift.yml}" --arg event "${EVENT:-schedule}" \
      '{path:(".github/workflows/" + $path), $event}'
    ;;
  'run download')
    test "$3" = 2
    test "$7" = night-shift-history-1
    cp -R "$SNAPSHOT/." "$9/"
    ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$work/gh"
./scripts/restore-history.sh "$work/restored"
test -f "$work/restored/reference/historical-fix-cases.json"
jq '.run.id = 2 | .cases = [] | .activity = {skills: [],
  tools: [{name:"exec", calls:3, id:"private call identifier"}]}' "$SNAPSHOT/1-1.json" > "$work/empty.json"
./scripts/build-report.sh "$work/empty.json" "$work/empty.json" "$work/restored" "$work/data"
jq -e --arg legacy re'pair'_correctness '
  .history_storage == "artifact" and (.records | length == 2)
  and .historical_fix_cases == []
  and (.records[0].cases[0] | .fix_correctness.judgment.status == "pass" and (has($legacy) | not))
  and .kpis.runs[0].evaluations.fix_correctness.passed == 1
  and .records[1].activity.tools == [{name:"exec",calls:3}]
' "$work/data/index.json" >/dev/null
test -s "$work/restored/.outcomes.json"

WORKFLOW=update-docs.yml EVENT=workflow_dispatch ./scripts/restore-history.sh "$work/refresh"
cmp "$SNAPSHOT/1-1.json" "$work/refresh/1-1.json"
if WORKFLOW=update-docs.yml EVENT=pull_request ./scripts/restore-history.sh "$work/untrusted" 2>/dev/null; then
  printf 'Accepted a history snapshot from a pull request\n' >&2
  exit 1
fi

rm "$SNAPSHOT/.outcomes.json"
if ./scripts/restore-history.sh "$work/broken" 2>/dev/null; then
  printf 'Accepted a snapshot without outcomes\n' >&2
  exit 1
fi

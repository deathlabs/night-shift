#!/bin/sh
set -eu

work=$(mktemp -d)
trap 'rm -rf -- "$work"' 0
trap 'exit 1' HUP INT TERM
history="$work/run history"
site="$work/public data"
mkdir -p "$history/reference"
for file in historical-fix-cases maintainer-time discovery-audits; do
  printf '[]\n' > "$history/reference/$file.json"
done
printf '{"schema_version":1,"pull_requests":[]}\n' > "$history/.outcomes.json"
cat > "$work/original.json" <<'JSON'
{"schema_version":1,"run":{"id":1,"attempt":1,"cohort":"intervention","fix_attempt":1},
 "cases":[{"repository":"example/project","workflow_id":7,"status":"pr_proposed",
 "pr_url":"https://github.com/example/project/pull/3","fixes":[{"id":"a","category":"lint"}]}]}
JSON
cp "$work/original.json" "$history/1-1.json"

# Simulate an approval, a merge with passing CI, and a failed rerun.
export PATH="$work:$PATH"
cat > "$work/gh" <<'MOCK'
#!/bin/sh
set -eu
case "$*" in
  'api repos/example/project') echo '{"visibility":"public","private":false}' ;;
  'api repos/example/project/pulls/3')
    jq -nc --arg result "$RESULT" '
      {html_url:"https://github.com/example/project/pull/3",
       merged_at:(if $result == "open" then null else "2026-01-01T00:00:00Z" end),
       merge_commit_sha:"abc", base:{ref:"main"}}' ;;
  'api --paginate repos/example/project/pulls/3/reviews?per_page=100')
    echo '[{"state":"APPROVED"}]' ;;
  'api --paginate --method GET repos/example/project/actions/workflows/7/runs '*)
    jq -nc --arg result "$RESULT" '
      {workflow_runs:[{head_sha:"abc",event:"push",head_branch:"main",workflow_id:7,
        status:"completed",conclusion:$result,updated_at:"2026-01-02T00:00:00Z"}]}' ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$work/gh"

refresh() {
  RESULT=$1 ./scripts/refresh-fix-outcomes.sh "$history" "$work/outcomes.json"
  ./scripts/build-report.sh --refresh "$history" "$site" "$work/outcomes.json"
  cmp "$work/original.json" "$history/1-1.json"
  jq -e '(.records | length) == 1 and .kpis.cohorts[0].executions == 1' "$site/index.json" >/dev/null
  jq -f scripts/dashboard-metrics.jq "$site/index.json" > "$work/metrics.json"
}

refresh open
jq -e '.records[0].cases[0].pull_request_outcome.review_counts.APPROVED == 1' "$site/index.json" >/dev/null
jq -e '.months == {}' "$work/metrics.json" >/dev/null

refresh success
jq -e '.months["2026-01"].lint == 25' "$work/metrics.json" >/dev/null
refresh failure
jq -e '.months["2026-01"].lint == 25' "$work/metrics.json" >/dev/null
jq -e '.pull_requests[0] | .post_merge_status == "fail" and .first_passed_at == "2026-01-02T00:00:00Z"' \
  "$history/.outcomes.json" >/dev/null

# A refresh cannot bootstrap a new history or replace a valid index with an empty one.
mkdir "$work/empty"
cp -R "$history/reference" "$work/empty/"
cp "$site/index.json" "$work/index.json"
if ./scripts/build-report.sh --refresh "$work/empty" "$site" "$work/outcomes.json" </dev/null 2>/dev/null; then
  printf 'Accepted empty run history\n' >&2
  exit 1
fi
cmp "$work/index.json" "$site/index.json"

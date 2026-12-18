#!/bin/sh
set -eu
work=$(mktemp -d)
trap 'rm -rf -- "$work"' 0
trap 'exit 1' HUP INT TERM
cp -R scripts config "$work/"
cd "$work"
export PATH="$work:$PATH" GITHUB_OUTPUT="$work/output" GITHUB_STEP_SUMMARY="$work/summary"
export GITHUB_REPOSITORY=deathlabs/night-shift GITHUB_REPOSITORY_ID=123 DEFAULT_BRANCH=main
export GITHUB_EVENT_NAME=schedule GITHUB_RUN_ID=44 RUN_STARTED_AT=2026-12-18T07:17:00Z GITHUB_SERVER_URL=https://github.com
cat > gh <<'MOCK'
#!/bin/sh
set -eu
case "$*" in
  *'query('*'discussionCategory('*)
    test "$4" = owner=deathlabs
    test "$6" = name=night-shift
    test "$8" = slug=general
    echo '{"data":{"repository":{"id":"repo","discussionCategory":{"id":"category"}}}}' ;;
  *'discussions(first:'*)
    test "$3" = --paginate
    echo '{"data":{"repository":{"discussions":{"nodes":[
      {"id":"human","title":"Night Shift: 2026-12-18 (Friday)","author":{"__typename":"User","login":"night-shift-writer"}},
      {"id":"invalid","title":"Night Shift: 2026-12-18 (Friday) | 10:46:53","author":{"__typename":"Bot","login":"night-shift-writer"}}
    ]}}}}'
    if [ -f thread ]; then
      jq -nc --arg title "$(cat thread)" '{data:{repository:{discussions:{nodes:[{id:"thread",title:$title,author:{__typename:"Bot",login:"night-shift-writer"}}]}}}}'
    fi ;;
  *'createDiscussion('*)
    for arg do case "$arg" in title=*) echo "${arg#title=}" > thread ;; esac; done
    echo create >> writes
    echo '{"data":{"createDiscussion":{"discussion":{"id":"thread"}}}}' ;;
  *'comments(first:'*)
    test "$3" = --paginate
    echo '{"data":{"node":{"comments":{"nodes":[]}}}}'
    jq -nc --rawfile body comment '{data:{node:{comments:{nodes:[{body:$body,author:{__typename:"Bot",login:"night-shift-writer"}}]}}}}' ;;
  *'addDiscussionComment('*)
    test "$4" = id=thread
    for arg do case "$arg" in body=*) printf '%s\n' "${arg#body=}" > comment ;; esac; done
    echo comment >> writes
    echo '{"data":{"addDiscussionComment":{"comment":{"url":"https://github.com/example"}}}}' ;;
  'api --paginate repos/deathlabs/night-shift/actions/artifacts?'*)
    if [ -f saved ]; then
      echo '{"name":"night-shift-discussion-1","id":1,"expired":false,"workflow_run":{"head_branch":"main","head_repository_id":123,"id":42}}'
    fi ;;
  'api repos/deathlabs/night-shift/actions/runs/42') echo '{"path":".github/workflows/night-shift.yml","event":"schedule"}' ;;
  'run download 42 '*)
    for dir do :; done
    mkdir "$dir"
    cp saved "$dir/snapshot.json" ;;
  'api repos/deathlabs/a --jq .visibility') echo "${VISIBILITY:-public}" ;;
  'api repos/deathlabs/a/pulls/2 --jq .head.sha') printf '%040d\n' 1 ;;
  'api --paginate repos/deathlabs/a/actions/runs?'*) echo '{"workflow_id":1,"id":2,"conclusion":"failure"}' ;;
  'api --paginate repos/deathlabs/a/issues?'*) jq -c "$5" items ;;
  'api --paginate repos/deathlabs/a/pulls/2/reviews?'*)
    echo '[{"id":3,"state":"CHANGES_REQUESTED","user":{"login":"cyberphor"},"body":"secret"}]' | jq -c "$5" ;;
  *'/comments?'*|*'/reviews?'*) ;;
  *) echo "Unexpected gh arguments $*" >&2; exit 1 ;;
esac
MOCK
chmod +x gh
jq -er -f scripts/discussion-config.jq config/reporting.json | grep -qx enabled=true
jq '.discussions.frequency="weekly"' config/reporting.json > unsupported
if jq -er -f scripts/discussion-config.jq unsupported 2>/dev/null; then exit 1; fi
jq '.triggers.manual=false' config/reporting.json > disabled
GITHUB_EVENT_NAME=workflow_dispatch jq -er -f scripts/discussion-config.jq disabled | grep -qx enabled=false
scripts/build-discussion.sh | grep -q 'Incomplete report'
echo '{"repositories":[{"repository":"deathlabs/a","scanned":true}]}' > discovery-coverage.json
echo '[]' > tracked-items.json
scripts/restore-discussion.sh
grep -qx first=true output
echo '{"cases":[{"pr_url":"https://github.com/deathlabs/a/pull/2"}]}' > fix-results.json
echo '{}' > failing-workflows.jsonl
cat > items <<'JSON'
[{"number":1,"user":{"login":"night-shift-writer[bot]"},"state":"open","title":"Issue"},
 {"number":2,"user":{"login":"night-shift-writer[bot]"},"state":"open","pull_request":{},"title":"Repair"},
 {"number":3,"user":{"login":"other"},"state":"open","title":"Ignore me"}]
JSON
if VISIBILITY=private scripts/get-tracked-items.sh --report; then exit 1; fi
scripts/get-tracked-items.sh --report
FIRST=true scripts/build-discussion.sh > report
grep -Fq 'Open pull requests **1**' report
grep -Fq 'Open issues **1**' report
grep -Fq 'Repairs proposed **1**' report
grep -q 'Changes requested' report
grep -q 'Failing Actions checks' report
grep -q 'cyberphor · changes requested' report
if grep -E 'secret|Ignore me' snapshot.json report; then exit 1; fi
scripts/publish-discussion.sh report preview
test ! -f writes
scripts/publish-discussion.sh report publish
grep -Fxq 'Night Shift: 2026-12-18 (Friday)' thread
grep -qx '## 02:17:00 - Scheduled run' comment
scripts/publish-discussion.sh report publish
test "$(wc -l < writes)" -eq 2
RUN_STARTED_AT=2026-12-19T04:59:59Z GITHUB_EVENT_NAME=workflow_dispatch GITHUB_RUN_ID=45 scripts/publish-discussion.sh report publish
grep -Fxq 'Night Shift: 2026-12-18 (Friday)' thread
grep -qx '## 23:59:59 - Manual run' comment
test "$(wc -l < writes)" -eq 3
RUN_STARTED_AT=2026-12-21T03:00:00Z scripts/publish-discussion.sh report preview
grep -qx '## 22:00:00 - Scheduled run' summary
RUN_STARTED_AT=2026-12-19T05:00:00Z GITHUB_RUN_ID=46 scripts/publish-discussion.sh report publish
grep -Fxq 'Night Shift: 2026-12-19 (Saturday)' thread
grep -qx '## 00:00:00 - Scheduled run' comment
test "$(wc -l < writes)" -eq 5
RUN_STARTED_AT=2027-07-01T04:05:09Z GITHUB_RUN_ID=47 scripts/publish-discussion.sh report publish
grep -Fxq "Night Shift: 2027-07-01 (Thursday)" thread
grep -Fxq "## 00:05:09 - Scheduled run" comment
cp snapshot.json saved
scripts/restore-discussion.sh
cmp saved previous.json
jq '.[1].state="closed" | .[1].pull_request.merged_at="2026-12-18T18:00:00Z"' items > changed
mv changed items
scripts/get-tracked-items.sh --report
scripts/build-discussion.sh > report
grep -q 'Merged' report
if grep -q 'cyberphor' report; then exit 1; fi
echo '{"repositories":[{"repository":"deathlabs/a","scanned":false}]}' > discovery-coverage.json
: > output
scripts/build-discussion.sh | grep -q 'Incomplete coverage'
test ! -s output
echo '[]' > snapshot.json
jq '.sections.issues=false' config/reporting.json > settings
mv settings config/reporting.json
scripts/build-discussion.sh > report
grep -Fq 'Open pull requests **0**' report
if grep -q '### Issues' report; then exit 1; fi

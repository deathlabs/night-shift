#!/bin/sh
set -eu

root=$PWD
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir config
cp "$root/config/tracked-users.json" config/
ln -s "$root/scripts" scripts
export PATH="$work:$PATH"
cat > gh <<'MOCK'
#!/bin/sh
set -eu
case "$*" in
  'api repos/deathlabs/a --jq .visibility') echo "${VISIBILITY:-public}" ;;
  'api --paginate repos/deathlabs/a/issues?state=open&per_page=100 '*)
    [ "${FAIL:-}" != true ] || exit 1
    jq -c "$5" items ;;
  'api --paginate repos/deathlabs/a/issues?state=all&per_page=100 '*) jq -c "$5" items ;;
  'api repos/deathlabs/a/pulls/'*) echo ;;
  *) exit 2 ;;
esac
MOCK
chmod +x gh
cat > items <<'JSON'
[{"number":5,"state":"open","user":{"login":"night-shift-writer[bot]"},"title":"Issue","created_at":"2026-02-28T23:58:00Z","body":"secret"},
 {"number":2,"state":"closed","user":{"login":"night-shift-writer[bot]"}},
 {"number":3,"state":"open","user":{"login":"other"}}]
[{"number":7,"state":"open","user":{"login":"night-shift-writer[bot]"},"title":"<script> | &","created_at":"2026-03-01T00:00:00Z","pull_request":{}}]
JSON
cat > index.json <<'JSON'
{"records":[{"run":{"id":1}},{"run":{"id":2,"attempt":2},
 "discovery":{"repositories":[{"repository":"deathlabs/a","scanned":true}]},
 "metrics":{"selection_known":true},
 "cases":[{"status":"pr_proposed","pr_url":"https://github.com/deathlabs/a/pull/7"},
          {"status":"pr_proposed","pr_url":"https://github.com/deathlabs/a/pull/7"},
          {"status":"no_change","previous_pr_url":"https://github.com/deathlabs/a/pull/8"},
          {"status":"no_change","previous_pr_url":"https://github.com/deathlabs/a/pull/8"},
          {"status":"no_change","previous_pr_url":null}]}]}
JSON
scripts/refresh-latest-run.sh index.json
jq -e '(.records|length)==2 and (.inventory.items|length)==2 and (.inventory.items[0]|has("body")|not)' index.json >/dev/null
jq '.inventory.updated_at="2026-03-01T00:05:00Z"' index.json | jq -f scripts/latest-run.jq > latest
jq -e '.id==2 and .failures==5 and .scanned==1 and .previous==1 and .proposed==1 and
  (.incomplete|not) and [.items[].days]==[1,0] and [.items[].type]==["issue","pull_request"]
  and .items[1].title=="<script> | &"' latest >/dev/null

# Failed or private reads must not replace the report with partial results.
cp index.json saved
if VISIBILITY=private scripts/refresh-latest-run.sh index.json; then exit 1; fi
if FAIL=true scripts/refresh-latest-run.sh index.json; then exit 1; fi
cmp saved index.json
echo '[]' > items
scripts/refresh-latest-run.sh index.json
jq -f scripts/latest-run.jq index.json | jq -e '.items==[]' >/dev/null

jq 'del(.inventory, .records[-1].cases[].previous_pr_url)' saved | jq -f scripts/latest-run.jq |
  jq -e '.previous==null and .items==null and .proposed==1' >/dev/null
jq '.records[-1] |= (.metrics.selection_known=false | .discovery.repositories[0].scanned=false)' saved |
  jq -f scripts/latest-run.jq | jq -e '.previous==null and .proposed==null and .scanned==0 and .incomplete' >/dev/null
jq '.records[-1].cases=[]' saved | jq -f scripts/latest-run.jq |
  jq -e '.previous==0 and .proposed==0 and .failures==0' >/dev/null

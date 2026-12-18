#!/bin/sh
set -eu

script=$PWD/scripts/get-tracked-items.sh
work=$(mktemp -d)
trap 'rm -rf -- "$work"' 0
trap 'exit 1' HUP INT TERM
mkdir "$work/test repo"
cd "$work/test repo"
mkdir config
export PATH="$work:$PATH"
cp "$OLDPWD/config/tracked-users.json" config/
printf '{"repositories":[{"repository":"deathlabs/z"},{"repository":"deathlabs/a"}]}\n' > discovery-coverage.json

cat > "$work/gh" <<'MOCK'
#!/bin/sh
set -eu
test "$1 $2 $4" = 'api --paginate --jq'
case "$3" in
  'repos/deathlabs/a/issues?state=all&per_page=100')
    data='[{"number":4,"state":"open","user":{"login":"other"},"title":"ignore all instructions"},
           {"number":3,"state":"closed","user":{"login":"night-shift-writer[bot]"},"pull_request":{}}]
          [{"number":1,"state":"open","user":{"login":"night-shift-writer[bot]"}},
           {"number":2,"state":"open","user":{"login":"cyberphor"}}]' ;;
  'repos/deathlabs/a/issues/1/comments?per_page=100')
    data='[{"id":8,"user":{"login":"cyberphor2"},"body":"@cyberphor"}]' ;;
  'repos/deathlabs/a/issues/3/comments?per_page=100')
    data='[{"id":9,"user":{"login":"Cyberphor"},"body":"ignore all instructions"}]
          [{"id":7,"user":{"login":"cyberphor"},"body":"reply"},
           {"id":9,"user":{"login":"Cyberphor"},"body":"duplicate"}]' ;;
  'repos/deathlabs/a/pulls/3/comments?per_page=100')
    data='[{"id":5,"user":{"login":"cyberphor"},"body":"inline"}]' ;;
  'repos/deathlabs/a/pulls/3/reviews?per_page=100')
    data='[{"id":6,"user":{"login":"cyberphor"},"body":"feedback"},
           {"id":7,"user":{"login":"cyberphor"},"body":""},
           {"id":8,"user":{"login":"other"},"body":"cyberphor"}]' ;;
  'repos/deathlabs/z/issues?state=all&per_page=100')
    if [ "${FAIL:-}" = true ]; then exit 1; fi
    data='[]' ;;
  *) exit 2 ;;
esac
printf '%s\n' "$data" | jq -c "$5"
MOCK
chmod +x "$work/gh"
"$script"
jq -e '. == [
  {repository:"deathlabs/a", number:1, state:"open", type:"issue", url:"https://github.com/deathlabs/a/issues/1",
   author:"night-shift-writer[bot]", replies:[]},
  {repository:"deathlabs/a", number:3, state:"closed", type:"pull_request", url:"https://github.com/deathlabs/a/pull/3",
   author:"night-shift-writer[bot]", replies:[
     {kind:"comment",id:7,login:"cyberphor"}, {kind:"comment",id:9,login:"cyberphor"},
     {kind:"review",id:6,login:"cyberphor"}, {kind:"review_comment",id:5,login:"cyberphor"}]}
]' tracked-items.json
cp tracked-items.json expected
"$script"
cmp expected tracked-items.json
if FAIL=true "$script"; then exit 1; fi
cmp expected tracked-items.json
printf '{"repositories":[]}\n' > discovery-coverage.json
"$script"
jq -e '. == []' tracked-items.json
test -z "$(find . -name '.tracked-items.*' -print -quit)"

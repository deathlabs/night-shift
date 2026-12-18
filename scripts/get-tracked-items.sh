#!/bin/sh
set -eu

case ${1:-} in
  --report) report=true; OUTPUT=snapshot.json ;;
  '') report=false; OUTPUT=tracked-items.json ;;
  *) exit 2 ;;
esac
readonly USERS=config/tracked-users.json

collect_replies() {
  gh api --paginate "repos/$repo/$1?per_page=100" --jq '
    .[] | select(.state != "PENDING")
    | {id, login: .user.login, state, submitted_at, nonempty: (.body != null and .body != "")}
  ' > "$work/page"
  jq -c --arg kind "$2" --argjson report "$report" --slurpfile users "$USERS" '
    (.login // "" | ascii_downcase) as $login
    | select($users[0].responders | map(ascii_downcase) | index($login))
    | select(.nonempty or ($report and $kind == "review" and (.state | IN("CHANGES_REQUESTED","APPROVED","DISMISSED"))))
    | {kind: $kind, id, login: $login} + (if $report and $kind == "review" then {state, submitted_at} else {} end)
  ' "$work/page" >> "$work/replies"
}

collect_checks() {
  sha=$(gh api "repos/$repo/pulls/$number" --jq '.head.sha')
  printf '%s\n' "$sha" | grep -Eq '^[0-9a-f]{40}$'
  gh api --paginate "repos/$repo/actions/runs?head_sha=$sha&per_page=100" \
    --jq '.workflow_runs[] | {workflow_id, id, conclusion}' > "$work/runs"
  jq -s 'group_by(.workflow_id) | map(max_by(.id))
    | any(.[]; .conclusion | IN("failure","timed_out","action_required","startup_failure"))' \
    "$work/runs" > "$work/failing"
}

collect_repository() {
  repo=$1
  if [ "$report" = true ]; then
    gh api "repos/$repo" --jq '.visibility' > "$work/visibility"
    grep -qx public "$work/visibility"
  fi
  # Project each page before storing it. Never pass discussion text to Codex here.
  gh api --paginate "repos/$repo/issues?state=all&per_page=100" --jq '
    .[] | {number, state, author: .user.login, pr: (.pull_request != null), merged: (.pull_request.merged_at != null), title, draft}
  ' > "$work/items"
  jq -c --arg author "$author" '
    select((.author // "" | ascii_downcase) == $author)
    | select(.state == "open" or .state == "closed")
  ' "$work/items" > "$work/authored"

  while IFS= read -r item; do
    number=$(printf '%s\n' "$item" | jq -er '.number | select(type == "number" and . > 0 and . == floor)')
    : > "$work/replies"
    echo false > "$work/failing"
    collect_replies "issues/$number/comments" comment
    if printf '%s\n' "$item" | jq -e '.pr' >/dev/null; then
      collect_replies "pulls/$number/comments" review_comment
      collect_replies "pulls/$number/reviews" review
      if [ "$report" = true ] && printf '%s\n' "$item" | jq -e '.state == "open"' >/dev/null; then
        collect_checks
      fi
    fi
    jq -nc --arg repo "$repo" --argjson item "$item" --slurpfile replies "$work/replies" \
      --argjson report "$report" --slurpfile failing "$work/failing" '
      $item | {repository: $repo, number, state, author,
        type: (if .pr then "pull_request" else "issue" end),
        url: ("https://github.com/" + $repo + (if .pr then "/pull/" else "/issues/" end) + (.number | tostring)),
        replies: ($replies | unique_by([.kind, .id]))}
      + (if $report then {title, draft, merged, failing: $failing[0]} else {} end)
    ' >> "$work/rows"
  done < "$work/authored"
}

main() {
  work=$(mktemp -d ./.tracked-items.XXX)
  trap 'rm -rf -- "$work"' 0
  trap 'exit 1' HUP INT TERM
  author=$(jq -ers '
    def login: type == "string" and test("\\A[A-Za-z0-9-]+(\\[bot\\])?\\z"; "i");
    if length == 1 and (.[0].author | login) and
      (.[0].responders | type == "array" and length > 0 and all(.[]; login))
    then .[0].author | ascii_downcase
    else error("Expected an author and a list of responders") end
  ' "$USERS")
  jq -r '
    [.repositories[].repository
      | if test("\\Adeathlabs/[A-Za-z0-9_.-]+\\z"; "i") then .
        else error("Unexpected repository in discovery coverage") end]
    | unique[]
  ' discovery-coverage.json > "$work/repos"
  : > "$work/rows"
  while IFS= read -r repository; do
    collect_repository "$repository"
  done < "$work/repos"
  jq -s 'unique_by([.repository, .number])' "$work/rows" > "$work/result"
  mv -- "$work/result" "$OUTPUT"
}

main

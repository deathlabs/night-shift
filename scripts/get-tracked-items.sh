#!/bin/sh
set -eu

case ${1:-} in
  --latest-run) latest=true; OUTPUT=snapshot.json ;;
  --latest-run-events) latest=true; latest_events=true; OUTPUT=events.json ;;
  '') latest=false; OUTPUT=tracked-items.json ;;
  *) exit 2 ;;
esac
latest_events=${latest_events:-false}
readonly USERS=config/tracked-users.json

collect_replies() {
  gh api --paginate "repos/$repo/$1?per_page=100" --jq '
    .[] | select(.state != "PENDING")
    | {id, login: .user.login, state, submitted_at, nonempty: (.body != null and .body != "")}
  ' > "$work/page"
  jq -c --arg kind "$2" --slurpfile users "$USERS" '
    (.login // "" | ascii_downcase) as $login
    | select($users[0].responders | map(ascii_downcase) | index($login))
    | select(.nonempty)
    | {kind: $kind, id, login: $login}
  ' "$work/page" >> "$work/replies"
}

collect_repository() {
  repo=$1
  if [ "$latest_events" = true ]; then
    gh api "repos/$repo" --jq '.visibility' > "$work/visibility"
    grep -qx public "$work/visibility"
    gh api --paginate "repos/$repo/issues?state=all&per_page=100" --jq '
      .[] | {number, author: .user.login, pr: (.pull_request != null), created_at}
    ' > "$work/items"
    jq -c --arg author "$author" '
      select((.author // "" | ascii_downcase) == $author and (.created_at | type == "string"))
      | {number, type: (if .pr then "pull_request" else "issue" end), created_at, pr}
    ' "$work/items" > "$work/authored"
    while IFS= read -r item; do
      number=$(printf '%s\n' "$item" | jq -er '.number | select(type == "number" and . > 0 and . == floor)')
      merged_at=
      if printf '%s\n' "$item" | jq -e '.pr' >/dev/null; then
        merged_at=$(gh api "repos/$repo/pulls/$number" --jq '.merged_at // empty')
      fi
      jq -nc --arg repo "$repo" --argjson item "$item" --arg merged_at "$merged_at" '
        {repository: $repo, number: $item.number, type: $item.type,
         created_at: $item.created_at, merged_at: ($merged_at | select(length > 0) // null)}
      ' >> "$work/rows"
    done < "$work/authored"
    return
  fi
  if [ "$latest" = true ]; then
    gh api "repos/$repo" --jq '.visibility' > "$work/visibility"
    grep -qx public "$work/visibility"
    gh api --paginate "repos/$repo/issues?state=open&per_page=100" --jq '
      .[] | {number, state, author: .user.login, pr: (.pull_request != null), title, created_at}
    ' > "$work/items"
    jq -c --arg author "$author" --arg repo "$repo" '
      select((.author // "" | ascii_downcase) == $author and .state == "open")
      | {repository: $repo, number, type: (if .pr then "pull_request" else "issue" end), title, created_at}
    ' "$work/items" >> "$work/rows"
    return
  fi
  gh api --paginate "repos/$repo/issues?state=all&per_page=100" --jq '
    .[] | {number, state, author: .user.login, pr: (.pull_request != null)}
  ' > "$work/items"
  jq -c --arg author "$author" '
    select((.author // "" | ascii_downcase) == $author)
    | select(.state == "open" or .state == "closed")
  ' "$work/items" > "$work/authored"

  while IFS= read -r item; do
    number=$(printf '%s\n' "$item" | jq -er '.number | select(type == "number" and . > 0 and . == floor)')
    : > "$work/replies"
    collect_replies "issues/$number/comments" comment
    if printf '%s\n' "$item" | jq -e '.pr' >/dev/null; then
      collect_replies "pulls/$number/comments" review_comment
      collect_replies "pulls/$number/reviews" review
    fi
    jq -nc --arg repo "$repo" --argjson item "$item" --slurpfile replies "$work/replies" '
      $item | {repository: $repo, number, state, author,
        type: (if .pr then "pull_request" else "issue" end),
        url: ("https://github.com/" + $repo + (if .pr then "/pull/" else "/issues/" end) + (.number | tostring)),
        replies: ($replies | unique_by([.kind, .id]))}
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
      | if test("\\Adeathlabs/[A-Za-z0-9_.-]+\\z"; "i") and (split("/") | last | IN(".", "..") | not) then .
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

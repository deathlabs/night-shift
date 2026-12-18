#!/bin/sh
# GraphQL variables are bound by gh, not expanded by the shell.
# shellcheck disable=SC2016
set -eu
export LC_ALL=C

find_thread() {
  ids=$(gh api graphql -f owner="$owner" -f name="$repo" -f slug="$slug" -f query='
    query($owner:String!, $name:String!, $slug:String!) {
      repository(owner:$owner, name:$name) { id discussionCategory(slug:$slug) { id } }
    }')
  repository=$(printf '%s' "$ids" | jq -er '.data.repository.id')
  category=$(printf '%s' "$ids" | jq -er '.data.repository.discussionCategory.id')
  gh api graphql --paginate -f owner="$owner" -f name="$repo" -f category="$category" -f query='
    query($owner:String!, $name:String!, $category:ID!, $endCursor:String) {
      repository(owner:$owner, name:$name) {
        discussions(first:100, after:$endCursor, categoryId:$category, orderBy:{field:CREATED_AT,direction:DESC}) {
          nodes { id title author { __typename login } }
          pageInfo { hasNextPage endCursor }
        }
      }
    }' > "$work/threads"
  thread=$(jq -sr --arg title "$title" --arg bot "$bot" '
    first(.[].data.repository.discussions.nodes[] | select(.title == $title and .author.__typename == "Bot" and .author.login == $bot) | .id) // empty
  ' "$work/threads")
}

create_thread() {
  intro="Each Night Shift run adds a report here. [Read the guide](https://deathlabs.github.io/night-shift/user-guide/weekly-reports/) · [View the dashboard](https://deathlabs.github.io/night-shift/dashboard/)"
  result=$(gh api graphql -f repo="$repository" -f category="$category" -f title="$title" -f body="$intro" -f query='
    mutation($repo:ID!, $category:ID!, $title:String!, $body:String!) {
      createDiscussion(input:{repositoryId:$repo, categoryId:$category, title:$title, body:$body}) {
        discussion { id }
      }
    }')
  thread=$(printf '%s' "$result" | jq -er '.data.createDiscussion.discussion.id')
}

check_comments() {
  gh api graphql --paginate -f id="$thread" -f query='
    query($id:ID!, $endCursor:String) {
      node(id:$id) { ... on Discussion {
        comments(first:100, after:$endCursor) {
          nodes { author { __typename login } body }
          pageInfo { hasNextPage endCursor }
        }
      } }
    }' > "$work/comments"
  existing=$(jq -sr --arg marker "$marker" --arg bot "$bot" '
    any(.[].data.node.comments.nodes[]; .author.__typename == "Bot" and .author.login == $bot and (.body | contains($marker)))
  ' "$work/comments")
  if [ "$existing" = true ]; then
    echo "Report already published for run $GITHUB_RUN_ID"
    exit 0
  fi
}

main() {
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' 0
  config=config/reporting.json
  owner=$(jq -er '.discussions.organization' "$config")
  repo=$(jq -er '.discussions.repository' "$config")
  slug=$(jq -er '.discussions.category' "$config")
  # GraphQL represents the REST [bot] suffix with a separate actor type.
  bot=$(jq -er '.author | rtrimstr("[bot]")' config/tracked-users.json)
  TZ=$(jq -er '.discussions.timezone' "$config")
  export TZ
  day=$(date -d "$RUN_STARTED_AT" +%F)
  weekday=$(date -d "$day" +%a)
  first=$(date -d "$(jq -er '.discussions.week_starts_on' "$config")" +%u)
  offset=$(( ($(date -d "$day" +%u) - first + 7) % 7 ))
  start=$(date -d "$day -$offset days" +%F)
  end=$(date -d "$start +6 days" +%F)
  title="$start - $end | Night Shift"
  case "$GITHUB_EVENT_NAME" in
    schedule) kind='Scheduled Run' ;;
    workflow_dispatch) kind='Manual Run' ;;
    *) exit 2 ;;
  esac
  marker="<!-- night-shift:$GITHUB_REPOSITORY:$GITHUB_RUN_ID -->"
  body=$(cat -- "$1")
  comment="## $day | $weekday | $kind

$body

[View workflow run]($GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID)

$marker"
  printf '%s\n' "$comment" >> "$GITHUB_STEP_SUMMARY"
  [ "$2" = publish ] || exit 0
  find_thread
  if [ -z "$thread" ]; then create_thread; else check_comments; fi
  result=$(gh api graphql -f id="$thread" -f body="$comment" -f query='
    mutation($id:ID!, $body:String!) {
      addDiscussionComment(input:{discussionId:$id, body:$body}) { comment { url } }
    }')
  printf '%s' "$result" | jq -er '.data.addDiscussionComment.comment.url'
  echo 'published=true' >> "$GITHUB_OUTPUT"
}

main "$@"

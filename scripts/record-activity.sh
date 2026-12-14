#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  printf 'Usage: %s EVENT_TYPE VALUE\n' "${0##*/}" >&2
  exit 2
fi

event_type=$1
value=$2
repository_pattern='[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+'
github_pattern="https://github\\.com/$repository_pattern"
issue_pattern="$github_pattern/issues/[1-9][0-9]*"

case $event_type in
  repository_selected)
    field=repository
    pattern=$repository_pattern
    ;;
  issue_created|issue_closed)
    field=url
    pattern=$issue_pattern
    ;;
  issue_commented)
    field=url
    pattern="$issue_pattern#issuecomment-[1-9][0-9]*"
    ;;
  pr_opened)
    field=url
    pattern="$github_pattern/pull/[1-9][0-9]*"
    ;;
  skill_used)
    field=name
    pattern='[A-Za-z0-9][A-Za-z0-9_.:-]*'
    ;;
  *)
    printf 'Unknown event type: %s\n' "$event_type" >&2
    exit 2
    ;;
esac

event=$(jq -cn --arg type "$event_type" --arg field "$field" --arg value "$value" \
  --arg pattern "\A($pattern)\z" '
  if $value | test($pattern) then
    {type: $type, ($field): $value}
  else
    error("Invalid value for " + $type + " (" + $field + ")")
  end
')

workspace=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
activity_log=$workspace/.night-shift-activity.jsonl

{
  flock -x 3
  printf '%s\n' "$event" >&3
} 3>> "$activity_log"

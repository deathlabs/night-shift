#!/bin/sh
set -eu

session_directory=$1
activity_log=$2
output_file=$3

temporary_directory=$(mktemp -d)
trap 'rm -rf -- "$temporary_directory"' 0
trap 'exit 1' HUP INT TERM
session_events=$temporary_directory/session-events.jsonl

: > "$session_events"
if [ -d "$session_directory" ]; then
  # Keep only names and identifiers from local Codex logs.
  find "$session_directory" -type f -name 'rollout-*.jsonl' -exec jq -Rc '
    fromjson?
    | .payload as $event
    | if .type == "session_meta" and ($event.source | type) == "object"
         and ($event.source.subagent | type) == "object"
         and $event.source.subagent.thread_spawn != null then
        {type: "agent", id: $event.id,
         name: ($event.agent_role // $event.source.subagent.thread_spawn.agent_role // "default")}
      elif .type == "response_item"
           and ($event.type == "function_call" or $event.type == "custom_tool_call") then
        {type: "tool", id: $event.call_id, name: $event.name}
      elif .type == "response_item" and ([
             "local_shell_call", "tool_search_call", "web_search_call", "image_generation_call"
           ] | index($event.type)) != null then
        {type: "tool", id: ($event.call_id // $event.id), name: ($event.type | rtrimstr("_call"))}
      else empty
      end
    | select(.id != null and .name != null)
  ' {} + > "$session_events"
fi

activity_events=$temporary_directory/activity-events.jsonl
: > "$activity_events"
if [ -f "$activity_log" ]; then
  jq -Rc 'fromjson? | objects' "$activity_log" > "$activity_events"
fi

jq -n --slurpfile activity "$activity_events" --slurpfile sessions "$session_events" '
  def counts:
    group_by(.name) | map({name: .[0].name, count: length});
  def urls($pattern):
    map(.url | strings | select(test($pattern))) | unique;
  def issues($type; $pattern):
    map(select(.type == $type)) | urls($pattern) | {count: length, urls: .};
  def repository: "[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+";
  def github: "^https://github\\.com/";
  def issue_url: github + repository + "/issues/[1-9][0-9]*";
  def pr_pattern: github + "(?<repository>" + repository + ")/pull/(?<number>[1-9][0-9]*)$";

  {
    repos_selected: ($activity | map(
      select(.type == "repository_selected")
      | .repository | strings | select(test("^" + repository + "$"))
    ) | unique_by(ascii_downcase)),
    issues_created: ($activity | issues("issue_created"; issue_url + "$")),
    issues_closed: ($activity | issues("issue_closed"; issue_url + "$")),
    issues_commented: ($activity | issues("issue_commented"; issue_url + "#issuecomment-[1-9][0-9]*$")),
    prs_opened: ($activity
      | map(select(.type == "pr_opened")) | urls(pr_pattern)
      | map(. as $url | capture(pr_pattern) | {repository, number: (.number | tonumber), url: $url})
      | {count: length, prs: .}),
    agents: ($sessions | map(select(.type == "agent")) | unique_by(.id) | counts),
    skills: ($activity | map(select(.type == "skill_used") | select(.name | strings | length > 0)) | counts),
    tools: ($sessions | map(select(.type == "tool")) | unique_by(.id) | counts)
  }
' > "$output_file"

#!/bin/sh
set -eu

usage() {
  printf 'Usage: %s SESSIONS_DIRECTORY OUTPUT\n' "${0##*/}" >&2
  exit 2
}

main() {
  [ "$#" -eq 2 ] || usage
  sessions_directory=$1
  output_file=$2
  output_directory=$(dirname -- "$output_file")
  [ -d "$output_directory" ] || {
    printf 'Output directory does not exist: %s\n' "$output_directory" >&2
    return 1
  }

  umask 077
  workspace=$(mktemp -d "$output_directory/.codex-activity.XXX")
  trap 'rm -rf -- "$workspace"' 0
  trap 'exit 1' HUP INT TERM
  summaries=$workspace/sessions.jsonl
  : > "$summaries"

  if [ -d "$sessions_directory" ]; then
    find "$sessions_directory" -type f -name '*.jsonl' -print > "$workspace/files"
    while IFS= read -r transcript; do
      [ -n "$transcript" ] || continue
      jq -sc '
        def meta:
          ([.[] | select(.type == "session_meta") | .payload][0] // {});
        def skill_name:
          . as $record
          | select($record.type == "response_item")
          | ($record.payload // {}) as $payload
          | select(($payload.type // "") == "function_call")
          | select(($payload.name // "") | IN("read_file", "exec_command", "shell", "read"))
          | ($payload.arguments // "" | tostring)
          | try capture("\\.agents/skills/(?<name>[^/]+)/SKILL\\.md").name catch empty;
        meta as $session
        | {
            thread_id: ($session.id // null),
            parent_thread_id: ($session.parent_thread_id // null),
            skills: ([.[] | skill_name] | unique)
          }
      ' "$transcript" >> "$summaries"
    done < "$workspace/files"
  fi

  jq -sc '
    if length == 0 then
      {subagents_started: null, skills: []}
    else
      {
        subagents_started: ([.[] | select(.parent_thread_id != null) | .thread_id] | unique | length),
        skills: ([.[] as $session | $session.skills[]? | {name: ., thread_id: $session.thread_id}]
          | unique_by([.name, .thread_id])
          | group_by(.name)
          | map({name: .[0].name, reads: length})
          | sort_by(.name))
      }
    end
  ' "$summaries" > "$workspace/activity.json"
  mv -f -- "$workspace/activity.json" "$output_file"
}

main "$@"

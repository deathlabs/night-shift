#!/bin/sh
# Prints the shape of Codex session transcripts: record types, how threads link,
# where token counts live, and which tools run inside "exec".
# Output holds names, numbers, and metadata only. No prompts, tool output, or
# file contents are printed, so it is safe to paste into a chat.
#
# Usage: sh inspect-sessions.sh FILE_OR_DIR [FILE_OR_DIR ...]
set -eu

[ "$#" -ge 1 ] || { printf 'Usage: %s FILE_OR_DIR...\n' "${0##*/}" >&2; exit 2; }
command -v jq >/dev/null || { printf 'jq is required\n' >&2; exit 1; }

list=$(mktemp)
trap 'rm -f -- "$list"' EXIT
for target in "$@"; do
  if [ -d "$target" ]; then
    find "$target" -type f -name '*.jsonl' | sort >> "$list"
  else
    printf '%s\n' "$target" >> "$list"
  fi
done

while IFS= read -r f; do
  [ -n "$f" ] || continue
  printf '\n==================== %s ====================\n' "$f"
  jq -s -r '
    def section($t): "\n--- " + $t + " ---";
    def meta: ([.[] | select(.type == "session_meta") | .payload // .] | .[0] // {});

    # session_meta may keep its fields at the top level or under .payload.
    (meta) as $m
    | (if ($m | has("payload")) then $m.payload else $m end) as $meta

    | section("records in file"),
      "lines: \(length)",
      "session_meta count: \([.[] | select(.type == "session_meta")] | length)",

    section("session_meta (identity and linking fields only)"),
      ($meta | {id, session_id, source, thread_source, originator, cli_version,
                parent_thread_id, agent_role, agent_nickname, model_provider}
             | with_entries(select(.value != null)) | tojson),
      "all keys: \($meta | keys | join(","))",

    section("distinct thread_id values seen anywhere (count of records)"),
      ([.. | objects | select(has("thread_id")) | .thread_id | strings]
        | group_by(.) | map("\(.[0])  \(length)") | .[]),

    section("record shapes (type / payload.type / name : count)"),
      ([.[] | "\(.type) / \(.payload.type // "-") / \(.payload.name // .name // "-")"]
        | group_by(.) | map("\(length)\t\(.[0])") | .[]),

    section("turn_context (model, effort, multi_agent_version)"),
      ([.[] | select(.type == "turn_context")
        | (.payload // .) | {model, effort, multi_agent_version}]
        | unique | .[] | tojson),

    section("token_usage_record: last one (numbers only)"),
      ([.[] | select(.type == "token_usage_record")] | last // null
        | if . == null then "none"
          else ((.payload // .) | {model, usage, thread_token_usage, turn_token_usage} | tojson) end),

    section("token_usage_record: how many per thread_id"),
      ([.[] | select(.type == "token_usage_record") | (.payload // .).thread_id]
        | group_by(.) | map("\(.[0])  \(length)") | .[]),

    section("event_msg token_count: last info (keys and numbers)"),
      ([.[] | select(.type == "event_msg" and (.payload.type // "") == "token_count")
        | .payload.info | select(. != null)] | last // "none" | tojson),

    section("function_call names and argument keys"),
      ([.[] | select(.type == "response_item" and .payload.type == "function_call")
        | .payload as $p
        | "\($p.namespace // "-") / \($p.name) -> args keys: "
          + (try ($p.arguments | fromjson | keys | join(",")) catch "unparseable")]
        | group_by(.) | map("\(length)\t\(.[0])") | .[]),

    section("agent_message author / recipient (no content)"),
      ([.[] | select(.type == "response_item" and .payload.type == "agent_message")
        | "\(.payload.author // "-") -> \(.payload.recipient // "-")"]
        | group_by(.) | map("\(length)\t\(.[0])") | .[]),

    section("exec: inner tools.* calls found in exec inputs"),
      ([.[] | select(.type == "response_item" and .payload.type == "custom_tool_call"
                     and .payload.name == "exec")
        | .payload.input | tostring
        | [scan("tools\\.[A-Za-z0-9_]+\\s*\\(")] | .[]]
        | group_by(.) | map("\(length)\t\(.[0])") | .[]),
      "exec calls total: \([.[] | select(.type == "response_item" and .payload.type == "custom_tool_call" and .payload.name == "exec")] | length)",
      "exec calls with no tools.* inside: \([.[] | select(.type == "response_item" and .payload.type == "custom_tool_call" and .payload.name == "exec") | .payload.input | tostring | select(test("tools\\.[A-Za-z0-9_]+\\s*\\(") | not)] | length)"
  ' "$f" || printf 'FAILED to parse %s\n' "$f" >&2
done < "$list"
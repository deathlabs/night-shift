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
      # One summary per Codex thread. Only names, counts, and record shapes are kept;
      # no prompt, tool output, or repository content leaves the transcript.
      jq -sc '
        def meta:
          ([.[] | select(.type == "session_meta") | .payload][0] // {});
        def tool_call:
          select(.type == "response_item") | .payload
          | .type as $type
          | select($type | type == "string" and endswith("_call"))
          | {
              id: ((.call_id // .id) | if type == "string" and length > 0 then . else null end),
              name: (.name // ($type | sub("_call$"; "")))
            }
          | select(.name | type == "string" and test("\\A[A-Za-z0-9_.:-]+\\z"));
        def skill_name:
          select(.type == "response_item") | .payload
          | if .type == "custom_tool_call" and .name == "exec" then .input
            elif .type == "function_call" and (.name | IN("read_file", "exec_command", "shell", "read")) then .arguments
            else empty end
          | tostring
          | capture("\\.agents/skills/(?<name>[^/]+)/SKILL\\.md"; "g").name
          # A shell command can open several skills with one brace-expanded path.
          | if test("^\\{[A-Za-z0-9_.-]+(,[A-Za-z0-9_.-]+)+\\}$")
            then .[1:-1] | split(",")[]
            else . end;
        def last_usage:
          [.[]
           | select(.type == "event_msg" and ((.payload // {}).type // "") == "token_count")
           | (.payload.info // {}).total_token_usage
           | select(type == "object")]
          | last // null;
        meta as $session
        | last_usage as $usage
        | {
            thread_id: ($session.id // null),
            parent_thread_id: ($session.parent_thread_id // null),
            agent: ($session.agent_role // $session.agent_nickname // null),
            skills: ([.[] | skill_name] | unique),
            tool_calls: [.[] | tool_call],
            input_tokens: ($usage.input_tokens // null),
            output_tokens: ($usage.output_tokens // null),
            record_types: ([.[] | .type | strings] | unique),
            meta_keys: ($session | keys)
          }
      ' "$transcript" >> "$summaries"
    done < "$workspace/files"
  fi

  jq -sc '
    def total(f): [.[] | f | numbers] | if length == 0 then null else add end;
    def exposure: {
      threads: length,
      thread_input_tokens: total(.input_tokens),
      thread_output_tokens: total(.output_tokens)
    };
    if length == 0 then
      {collected: false, subagents_started: null, skills: [], tools: null, agents: [], totals: null, diagnostics: null}
    else
      # A resumed session can appear in more than one file. Keep one summary per known thread.
      ((map(select(.thread_id != null)) | unique_by(.thread_id)) + map(select(.thread_id == null))) as $threads
      | {
          collected: true,
          subagents_started: ([$threads[] | select(.parent_thread_id != null) | .thread_id] | unique | length),
          # reads is the number of threads that opened the skill. The token fields are the
          # whole-thread totals of those threads: an upper bound for the skill, not its own cost.
          skills: ([$threads[] as $thread | $thread.skills[]? | {name: ., thread: $thread}]
            | group_by(.name)
            | map({name: .[0].name, reads: length} + ([.[].thread] | exposure
                | {thread_input_tokens, thread_output_tokens}))
            | sort_by(.name)),
          # Resumed transcripts can repeat calls and contain new calls in later files.
          # For records without a call ID, use the same per-thread snapshot as skills.
          tools: (([to_entries[] as $summary | $summary.value.tool_calls[]
            | select(.id != null) | . + {thread: ($summary.value.thread_id // $summary.key)}]
            | unique_by([.thread, .id]))
            + [$threads[].tool_calls[] | select(.id == null)]
            | group_by(.name) | map({name: .[0].name, calls: length})),
          agents: ([$threads[] | select(.agent != null)]
            | group_by(.agent)
            | map({name: .[0].agent,
                   skills: ([.[].skills[]] | unique)} + exposure)
            | sort_by(.name)),
          totals: ({threads: ($threads | length),
                    input_tokens: ($threads | total(.input_tokens)),
                    output_tokens: ($threads | total(.output_tokens)),
                    unattributed: ([$threads[] | select(.skills | length == 0)] | {
                      threads: length,
                      input_tokens: total(.input_tokens),
                      output_tokens: total(.output_tokens)})}),
          diagnostics: {
            threads_with_usage: ([$threads[] | select(.input_tokens != null)] | length),
            threads_with_agent: ([$threads[] | select(.agent != null)] | length),
            record_types: ([$threads[].record_types[]] | unique),
            session_meta_keys: ([$threads[].meta_keys[]] | unique)
          }
        }
    end
  ' "$summaries" > "$workspace/activity.json"
  mv -f -- "$workspace/activity.json" "$output_file"
}

main "$@"

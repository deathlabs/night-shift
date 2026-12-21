#!/bin/sh
set -eu

usage() {
  printf 'Usage: %s SESSIONS_DIRECTORY OUTPUT [PRICING_FILE]\n' "${0##*/}" >&2
  exit 2
}

main() {
  [ "$#" -ge 2 ] && [ "$#" -le 3 ] || usage
  sessions_directory=$1
  output_file=$2
  pricing_file=${3:-$(dirname -- "$0")/../config/pricing.json}
  # Without a pricing file, or for a model it does not list, cost is reported as null.
  if [ -f "$pricing_file" ]; then
    pricing=$(jq -c . "$pricing_file")
  else
    pricing='{}'
  fi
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
      python3 "$(dirname -- "$0")/extract-commands.py" < "$transcript" > "$workspace/commands.json"
      jq -sc --slurpfile commands "$workspace/commands.json" '
        def meta:
          ([.[] | select(.type == "session_meta") | (.payload // .)][0] // {});
        def call_id:
          (.call_id // .id) | if type == "string" and length > 0 then . else null end;
        # A custom exec call wraps the real tools as tools.<name>(...) inside its input.
        def inner_names:
          [scan("(?<![A-Za-z0-9_.])tools\\.([A-Za-z0-9_]+)\\s*\\(") | .[0]];
        def tool_payload:
          select(.type == "response_item") | .payload
          | select((.type | type) == "string" and (.type | endswith("_call")));
        def tool_call($index):
          tool_payload
          | .type as $type
          | {
              id: call_id,
              name: (.name // ($type | sub("_call$"; ""))),
              inner: (if $type == "custom_tool_call" and .name == "exec"
                      then (.input | tostring | inner_names) else [] end)
            }
          | .called = ($commands[0][$index | tostring] // [.name])
          | select(.name | type == "string" and test("\\A[A-Za-z0-9_.:-]+\\z"));
        def skill_read:
          select(.type == "response_item") | .payload
          | . as $payload
          | ($payload | call_id) as $id
          | $payload
          | if .type == "custom_tool_call" and .name == "exec" then .input
            elif .type == "function_call" and (.name | IN("read_file", "exec_command", "shell", "read")) then .arguments
            else empty end
          | tostring
          | capture("\\.agents/skills/(?<name>[^/]+)/SKILL\\.md"; "g").name
          # A shell command can open several skills with one brace-expanded path.
          | if test("^\\{[A-Za-z0-9_.-]+(,[A-Za-z0-9_.-]+)+\\}$")
            then .[1:-1] | split(",")[]
            else . end
          | {id: $id, name: .};
        def normalize($usage; $model; $source):
          if $usage == null then null
          else {
            input_tokens: ($usage.input_tokens // null),
            cached_input_tokens: ($usage.cached_input_tokens // 0),
            output_tokens: ($usage.output_tokens // null),
            reasoning_output_tokens: ($usage.reasoning_output_tokens // 0),
            total_tokens: ($usage.total_tokens // null),
            model: $model,
            source: $source
          } end;
        # token_usage_record holds each thread own usage. A forked subagent keeps the
        # parent history in token_count totals, so prefer the record when it exists.
        def thread_usage:
          ([.[] | select(.type == "token_usage_record") | (.payload // .)
            | select((.thread_token_usage | type) == "object")] | last) as $record
          | if $record != null then
              normalize($record.thread_token_usage; $record.model; "token_usage_record")
            else
              ([.[]
                | select(.type == "event_msg" and ((.payload // {}).type // "") == "token_count")
                | (.payload.info // {}).total_token_usage
                | select(type == "object")] | last) as $count
              | normalize($count;
                  ([.[] | select(.type == "turn_context") | (.payload // .).model | strings] | last);
                  "token_count")
            end;
        meta as $meta
        | (try $meta.source.subagent.thread_spawn catch null) as $spawn
        | (($spawn // {}) + ($meta | with_entries(select(.value != null)))) as $session
        | ($session.agent_path
            | if type == "string" then split("/") | map(select(length > 0)) | last else null end) as $path_name
        | {
            thread_id: ($session.id // null),
            parent_thread_id: ($session.parent_thread_id // null),
            is_child: ((($session.parent_thread_id // null) != null)
                       or ($spawn != null) or (($session.thread_source // "") == "subagent")),
            agent: ([$session.agent_role, ($path_name | select(. != "root")), $session.agent_nickname]
              | map(strings | select(length > 0)) | first),
            records: length,
            skill_reads: [.[] | skill_read],
            tool_calls: [range(length) as $index | .[$index] | tool_call($index)],
            tool_records: ([.[] | tool_payload] | length),
            usage: thread_usage,
            record_types: ([.[] | .type | strings] | unique),
            meta_keys: ($session | keys)
          }
      ' "$transcript" >> "$summaries"
    done < "$workspace/files"
  fi

  jq -L "$(dirname -- "$0")" -sc --argjson pricing "$pricing" '
    include "pricing";
    def total(f): [.[] | f | numbers] | if length == 0 then null else add end;
    def full_cost: if all(.[]; .cost != null) then total(.cost) | round6 else null end;
    def exposure: {
      threads: length,
      thread_input_tokens: total(.usage.input_tokens),
      thread_cached_input_tokens: total(.usage.cached_input_tokens),
      thread_output_tokens: total(.usage.output_tokens),
      thread_reasoning_output_tokens: total(.usage.reasoning_output_tokens),
      thread_cost_usd: full_cost
    };
    def tool_rollup:
      [.[].tool_calls[]] | group_by(.name) | map({name: .[0].name, calls: length});
    def called_rollup:
      [.[].tool_calls[].called[]] | group_by(.) | map({name: .[0], calls: length});
    def inner_rollup:
      [.[].tool_calls[].inner[]] | group_by(.) | map({name: .[0], calls: length});
    # One thread can appear in several files when a session is resumed. Calls with an ID
    # are unioned (one call can read several skills). Calls without one come from the longest
    # file so they are not repeated.
    def merge_thread:
      (max_by(.records)) as $main
      | ((map(select(.usage != null))
          | max_by((.usage.input_tokens // 0) + (.usage.output_tokens // 0))) | .usage) as $usage
      | $main + {
          tool_calls: (([.[].tool_calls[] | select(.id != null)] | unique_by(.id))
                       + [$main.tool_calls[] | select(.id == null)]),
          skill_reads: (([.[].skill_reads[] | select(.id != null)] | unique_by([.id, .name]))
                        + [$main.skill_reads[] | select(.id == null)]),
          tool_records: ([.[].tool_records] | max),
          usage: $usage,
          record_types: ([.[].record_types[]] | unique),
          meta_keys: ([.[].meta_keys[]] | unique)
        };
    # A forked subagent transcript starts with a copy of its parent history, so the same
    # call ID can appear in both files. Give each call to the first thread that has it,
    # looking at parent threads before subagent threads.
    def own:
      INDEX(.[] | select(.thread_id != null); .thread_id) as $by_id
      | def depth($seen):
          .parent_thread_id as $id
          | if $id == null or $seen[$id] or $by_id[$id] == null then (if .is_child then 1 else 0 end)
            else 1 + ($by_id[$id] | depth($seen + {($id): true})) end;
      reduce (sort_by(depth({}))[]) as $thread ({seen: {}, skipped: 0, threads: []};
        . as $state
        | ($thread.tool_calls | map(select(.id == null or ($state.seen[.id] | not)))) as $calls
        | ($thread.skill_reads | map(select(.id == null or ($state.seen[.id] | not)))) as $reads
        | .skipped += (($thread.tool_calls | length) - ($calls | length))
        | .seen += ([$thread.tool_calls[], $thread.skill_reads[]
                     | select(.id != null) | {key: .id, value: true}] | from_entries)
        | .threads += [$thread + {tool_calls: $calls, skill_reads: $reads}]);
    if length == 0 then
      {collected: false, subagents_started: null, skills: [], tools: null, inner_tools: null, called_tools: null,
       agents: [], totals: null, diagnostics: null}
    else
      ((map(select(.thread_id != null)) | group_by(.thread_id) | map(merge_thread))
        + map(select(.thread_id == null))) as $merged
      | ($merged | own) as $owned
      | ($owned.threads | map(. + {skills: ([.skill_reads[].name] | unique)} | . + {cost: (.usage | cost($pricing))})) as $threads
      | {
          collected: true,
          subagents_started: ([$threads[] | select(.is_child)] | length),
          # reads is the number of threads that opened the skill. The token fields are the
          # whole-thread totals of those threads: an upper bound for the skill, not its own cost.
          skills: ([$threads[] as $thread | $thread.skills[]? | {name: ., thread: $thread}]
            | group_by(.name)
            | map({name: .[0].name, reads: length} + ([.[].thread] | exposure
                | {thread_input_tokens, thread_output_tokens}))
            | sort_by(.name)),
          # Each call counts once, for the thread that made it. A call that exec wraps is
          # counted under inner_tools as well, because exec is a single recorded invocation.
          tools: ($threads | tool_rollup),
          inner_tools: ($threads | inner_rollup),
          called_tools: ($threads | called_rollup),
          # main is a thread nobody spawned. Subagents are named by role, then agent path,
          # then nickname.
          agents: ($threads
            | group_by(.agent // (if .is_child then "unnamed-subagent" else "main" end))
            | map({name: (.[0].agent // (if .[0].is_child then "unnamed-subagent" else "main" end)),
                   skills: ([.[].skills[]] | unique),
                   tools: tool_rollup,
                   inner_tools: inner_rollup,
                   called_tools: called_rollup} + exposure)
            | sort_by(.name)),
          totals: ({threads: ($threads | length),
                    input_tokens: ($threads | total(.usage.input_tokens)),
                    cached_input_tokens: ($threads | total(.usage.cached_input_tokens)),
                    output_tokens: ($threads | total(.usage.output_tokens)),
                    reasoning_output_tokens: ($threads | total(.usage.reasoning_output_tokens)),
                    cost_usd: ($threads | full_cost),
                    unattributed: ([$threads[] | select(.skills | length == 0)] | {
                      threads: length,
                      input_tokens: total(.usage.input_tokens),
                      output_tokens: total(.usage.output_tokens)})}),
          diagnostics: {
            threads_with_usage: ([$threads[] | select(.usage != null)] | length),
            threads_with_agent: ([$threads[] | select(.agent != null)] | length),
            usage_sources: ([$threads[] | .usage.source | strings] | unique),
            unpriced_models: ([$threads[] | select(.usage != null and .cost == null) | .usage.model | strings] | unique),
            inherited_calls_skipped: $owned.skipped,
            tool_records_dropped: (([$threads[].tool_records] | add // 0) - ([$threads[].tool_calls | length] | add // 0) - $owned.skipped),
            record_types: ([$threads[].record_types[]] | unique),
            session_meta_keys: ([$threads[].meta_keys[]] | unique)
          }
        }
    end
  ' "$summaries" > "$workspace/activity.json"
  mv -f -- "$workspace/activity.json" "$output_file"
}

main "$@"

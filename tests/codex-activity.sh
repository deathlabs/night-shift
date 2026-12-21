#!/bin/sh
set -eu

root=$PWD
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
sessions=$work/codex-home/sessions
mkdir -p "$sessions"
cat > "$sessions/main.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"main-thread"}}
{"type":"response_item","payload":{"type":"function_call","name":"read_file","arguments":"{\"file_path\":\".agents/skills/python/SKILL.md\"}"}}
{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":500,"output_tokens":50}}}}
{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"output_tokens":200}}}}
JSON
cat > "$sessions/child.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"child-thread","parent_thread_id":"main-thread","agent_role":"security-reviewer"}}
{"type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"cat .agents/skills/markdown/SKILL.md\"}"}}
{"type":"response_item","payload":{"type":"custom_tool_call","call_id":"exec-first","name":"exec","input":"await tools.exec_command({cmd: 'cat .agents/skills/{markdown,github-actions}/SKILL.md .agents/skills/github-actions/SKILL.md'});"}}
{"type":"response_item","payload":{"type":"custom_tool_call_output","call_id":"exec-first","output":"private tool output"}}
{"type":"response_item","payload":{"type":"custom_tool_call","name":"apply_patch","input":".agents/skills/ignored/SKILL.md"}}
{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":400,"output_tokens":50}}}}
JSON
cat > "$sessions/writer.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"writer-thread","parent_thread_id":"main-thread","agent_role":"docs-writer"}}
{"type":"event_msg","payload":{"type":"token_count","info":null}}
{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"output_tokens":10}}}}
JSON
# A resumed session repeats a thread that already appears in another file.
cp "$sessions/child.jsonl" "$sessions/child-resumed.jsonl"
cat >> "$sessions/child-resumed.jsonl" <<'JSON'
{"type":"response_item","payload":{"type":"custom_tool_call","call_id":"exec-second","name":"exec","input":"another exec call"}}
{"type":"response_item","payload":{"type":"web_search_call","id":"search-first","status":"failed"}}
JSON

"$root/scripts/collect-codex-activity.sh" "$sessions" "$work/activity.json"
jq -e '.collected == true and .subagents_started == 2 and
  .skills == [
    {name:"github-actions",reads:1,thread_input_tokens:400,thread_output_tokens:50},
    {name:"markdown",reads:1,thread_input_tokens:400,thread_output_tokens:50},
    {name:"python",reads:1,thread_input_tokens:1000,thread_output_tokens:200}] and
  (.agents | map(del(.tools, .inner_tools, .called_tools))) == [
    {name:"docs-writer",skills:[],threads:1,thread_input_tokens:100,thread_cached_input_tokens:0,thread_output_tokens:10,thread_reasoning_output_tokens:0,thread_cost_usd:null},
    {name:"main",skills:["python"],threads:1,thread_input_tokens:1000,thread_cached_input_tokens:0,thread_output_tokens:200,thread_reasoning_output_tokens:0,thread_cost_usd:null},
    {name:"security-reviewer",skills:["github-actions","markdown"],threads:1,thread_input_tokens:400,thread_cached_input_tokens:0,thread_output_tokens:50,thread_reasoning_output_tokens:0,thread_cost_usd:null}] and
  .tools == [
    {name:"apply_patch",calls:1}, {name:"exec",calls:2}, {name:"exec_command",calls:1},
    {name:"read_file",calls:1}, {name:"web_search",calls:1}] and
  .inner_tools == [{name:"exec_command",calls:1}] and
  .totals == {threads:3,input_tokens:1500,cached_input_tokens:0,output_tokens:260,
    reasoning_output_tokens:0,cost_usd:null,
    unattributed:{threads:1,input_tokens:100,output_tokens:10}} and
  .diagnostics.threads_with_usage == 3 and .diagnostics.threads_with_agent == 2 and
  .diagnostics.usage_sources == ["token_count"] and
  (.diagnostics.record_types | index("event_msg") != null) and
  (.diagnostics.session_meta_keys | index("agent_role") != null)' "$work/activity.json" >/dev/null

# A forked subagent starts with a copy of its parent history. Its own usage comes from
# token_usage_record, its inherited calls belong to the parent, and a missing role falls
# back to the agent path. Cost uses the pricing file and treats cached input separately.
mkdir "$work/fork" "$work/fork-out"
cat > "$work/fork/parent.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"P","session_id":"P","source":"vscode","thread_source":"user"}}
{"type":"response_item","payload":{"type":"custom_tool_call","call_id":"c1","name":"exec","input":"await tools.exec_command({cmd:'cat .agents/skills/python/SKILL.md'}); await tools.apply_patch({})"}}
{"type":"response_item","payload":{"type":"function_call","call_id":"c2","name":"spawn_agent","namespace":"collaboration","arguments":"{}"}}
{"type":"response_item","payload":{"type":"custom_tool_call","call_id":"c3","name":"exec","input":"await tools.mcp__codex_apps__github_fetch({})"}}
{"type":"token_usage_record","payload":{"model":"gpt-6.2-sol","thread_token_usage":{"input_tokens":1000000,"cached_input_tokens":900000,"output_tokens":10000,"reasoning_output_tokens":500,"total_tokens":1010000}}}
{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000000,"cached_input_tokens":900000,"output_tokens":10000}}}}
JSON
cat > "$work/fork/child.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"C","session_id":"P","thread_source":"subagent","parent_thread_id":"P","agent_role":null,"agent_nickname":"Confucius","agent_path":"/root/qa_analyst"}}
{"type":"response_item","payload":{"type":"custom_tool_call","call_id":"c1","name":"exec","input":"await tools.exec_command({cmd:'cat .agents/skills/python/SKILL.md'}); await tools.apply_patch({})"}}
{"type":"response_item","payload":{"type":"function_call","call_id":"c2","name":"spawn_agent","namespace":"collaboration","arguments":"{}"}}
{"type":"response_item","payload":{"type":"custom_tool_call","call_id":"c9","name":"exec","input":"await tools.exec_command({cmd:'ls'}); await tools.write_stdin({})"}}
{"type":"token_usage_record","payload":{"model":"gpt-6.2-sol","thread_token_usage":{"input_tokens":50000,"cached_input_tokens":40000,"output_tokens":300,"reasoning_output_tokens":0,"total_tokens":50300}}}
{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1050000,"cached_input_tokens":940000,"output_tokens":10300}}}}
JSON
cat > "$work/pricing.json" <<'JSON'
{"models":{"gpt-6.2-sol":{"input_per_million":2.0,"cached_input_per_million":0.1,"output_per_million":10.0}}}
JSON
"$root/scripts/collect-codex-activity.sh" "$work/fork" "$work/fork-out/activity.json" "$work/pricing.json"
jq -e '.subagents_started == 1 and
  .tools == [{name:"exec",calls:3},{name:"spawn_agent",calls:1}] and
  .inner_tools == [{name:"apply_patch",calls:1},{name:"exec_command",calls:2},
    {name:"mcp__codex_apps__github_fetch",calls:1},{name:"write_stdin",calls:1}] and
  .skills == [{name:"python",reads:1,thread_input_tokens:1000000,thread_output_tokens:10000}] and
  ([.agents[] | {name, calls: ([.tools[].calls] | add)}] ==
    [{name:"main",calls:3},{name:"qa_analyst",calls:1}]) and
  (.agents | map(select(.name == "qa_analyst")) | .[0]
    | .inner_tools == [{name:"exec_command",calls:1},{name:"write_stdin",calls:1}]
      and .thread_input_tokens == 50000 and .thread_cost_usd == 0.027) and
  .totals.input_tokens == 1050000 and .totals.cached_input_tokens == 940000 and
  .totals.output_tokens == 10300 and .totals.reasoning_output_tokens == 500 and
  .totals.cost_usd == 0.417 and
  ([.agents[].thread_cost_usd] | add | . * 1000000 | round) == 417000 and
  ([.called_tools[].name] == ["apply_patch","cat","ls","mcp__codex_apps__github_fetch","spawn_agent","write_stdin"]) and
  (.agents[1].called_tools == [{name:"ls",calls:1},{name:"write_stdin",calls:1}]) and
  .diagnostics.usage_sources == ["token_usage_record"] and
  .diagnostics.inherited_calls_skipped == 2 and .diagnostics.tool_records_dropped == 0 and
  .diagnostics.unpriced_models == []' "$work/fork-out/activity.json" >/dev/null

# Without a pricing file, or for an unlisted model, cost is unknown and the model is reported.
"$root/scripts/collect-codex-activity.sh" "$work/fork" "$work/fork-out/unpriced.json" "$work/missing-pricing.json"
jq -e '.totals.cost_usd == null and .totals.input_tokens == 1050000 and
  .diagnostics.unpriced_models == ["gpt-6.2-sol"]' "$work/fork-out/unpriced.json" >/dev/null

# A resumed file keeps the longest transcript for calls without an ID and the highest usage.
mkdir "$work/resume" "$work/resume-out"
cat > "$work/resume/a.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"R"}}
{"type":"response_item","payload":{"type":"function_call","name":"read","arguments":"x"}}
{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10,"output_tokens":1}}}}
JSON
cat > "$work/resume/b.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"R"}}
{"type":"response_item","payload":{"type":"function_call","name":"read","arguments":"x"}}
{"type":"response_item","payload":{"type":"function_call","call_id":"later","name":"shell","arguments":"y"}}
{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":30,"output_tokens":3}}}}
JSON
"$root/scripts/collect-codex-activity.sh" "$work/resume" "$work/resume-out/activity.json"
jq -e '.tools == [{name:"read",calls:1},{name:"shell",calls:1}] and
  .totals.input_tokens == 30 and .totals.output_tokens == 3 and .totals.threads == 1' \
  "$work/resume-out/activity.json" >/dev/null

# Historical reports can have a shared count for several skills in a shell brace group.
cat > "$work/report.json" <<'JSON'
{"records":[
  {"run":{"id":1,"started_at":"2026-12-19T00:00:00Z"},"cases":[]},
  {"run":{"id":2,"started_at":"2026-12-20T00:00:00Z"},"cases":[],
   "activity":{"tools":[{"name":"exec","calls":2},{"name":"read_file","calls":1}],"skills":[
     {"name":"codex-subagents","reads":4},
     {"name":"{github-actions,github-pull-requests}","reads":4}
   ]}}
]}
JSON
jq -f "$root/scripts/latest-run.jq" "$work/report.json" > "$work/latest.json"
jq -e '.skill_reads == 12 and [.run_history[].skill_reads] == [null,12] and
  .tool_calls == 3 and [.run_history[].tool_calls] == [null,3] and
  .run_history[-1].tools == [{name:"exec",calls:2},{name:"read_file",calls:1}]' "$work/latest.json" >/dev/null
jq '.records[-1].activity.tools = []' "$work/report.json" | jq -f "$root/scripts/latest-run.jq" |
  jq -e '.tool_calls == 0 and [.run_history[].tool_calls] == [null,0]' >/dev/null

# Threads without a session id must not be merged into one.
mkdir "$work/anonymous"
for name in a b; do
  cat > "$work/anonymous/$name.jsonl" <<'JSON'
{"type":"response_item","payload":{"type":"function_call","name":"read","arguments":"/work/.agents/skills/python/SKILL.md"}}
JSON
done
"$root/scripts/collect-codex-activity.sh" "$work/anonymous" "$work/anonymous.json"
jq -e '.skills == [{name:"python",reads:2,thread_input_tokens:null,thread_output_tokens:null}] and
  .diagnostics.threads_with_usage == 0' "$work/anonymous.json" >/dev/null

mkdir "$work/empty-sessions"
"$root/scripts/collect-codex-activity.sh" "$work/empty-sessions" "$work/empty.json"
jq -e '.collected == false and .subagents_started == null and .skills == [] and
  .tools == null and .agents == [] and .totals == null' "$work/empty.json" >/dev/null

# A transcript that cannot be parsed fails the collector instead of reporting zero activity.
mkdir "$work/broken"
printf 'not json\n' > "$work/broken/bad.jsonl"
if "$root/scripts/collect-codex-activity.sh" "$work/broken" "$work/broken.json" 2>/dev/null; then
  printf 'Expected the collector to reject an invalid transcript\n' >&2
  exit 1
fi
[ ! -e "$work/broken.json" ]

# Nested forks may sort before their parents by ID. Preserve command ownership.
mkdir "$work/nested sessions"
cat > "$work/nested sessions/parent.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"P"}}
{"type":"token_usage_record","payload":{"model":"gpt-6.2-sol","thread_token_usage":{"input_tokens":0,"output_tokens":0}}}
JSON
cat > "$work/nested sessions/child.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"Z","source":{"subagent":{"thread_spawn":{"parent_thread_id":"P","agent_role":"reviewer","agent_nickname":"Nickname"}}}}}
{"type":"response_item","payload":{"type":"custom_tool_call","name":"exec","call_id":"shared","input":"await tools.exec_command({cmd: 'gh issue list | jq .'});"}}
JSON
cat > "$work/nested sessions/grandchild.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"A","parent_thread_id":"Z","agent_role":"writer"}}
{"type":"response_item","payload":{"type":"custom_tool_call","name":"exec","call_id":"shared","input":"await tools.exec_command({cmd: 'gh issue list | jq .'});"}}
{"type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"python -V; git status\"}"}}
JSON
"$root/scripts/collect-codex-activity.sh" "$work/nested sessions" "$work/nested.json"
jq -e '.subagents_started == 2 and .diagnostics.inherited_calls_skipped == 1
  and .agents[0].thread_cost_usd == 0 and .totals.cost_usd == null
  and .agents[1].name == "reviewer" and [.agents[1].called_tools[].name] == ["gh","jq"]
  and [.agents[2].called_tools[].name] == ["git","python"]' "$work/nested.json" >/dev/null
jq -n --slurpfile activity "$work/nested.json" '
  {records:[{run:{id:1,started_at:"2026-01-01T00:00:00Z"},cases:[],activity:$activity[0]}]}
' | jq -f "$root/scripts/latest-run.jq" | jq -e '
  .tool_calls == 4 and .unique_tools_called == 4 and
  [.run_history[0].agent_tool_calls[].calls] == [0,2,2]' >/dev/null

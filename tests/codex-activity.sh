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
{"type":"response_item","payload":{"type":"custom_tool_call","name":"exec","input":"await tools.exec_command({cmd: 'cat .agents/skills/markdown/SKILL.md .agents/skills/github-actions/SKILL.md .agents/skills/markdown/SKILL.md'});"}}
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

"$root/scripts/collect-codex-activity.sh" "$sessions" "$work/activity.json"
jq -e '.collected == true and .subagents_started == 2 and
  .skills == [
    {name:"github-actions",reads:1,thread_input_tokens:400,thread_output_tokens:50},
    {name:"markdown",reads:1,thread_input_tokens:400,thread_output_tokens:50},
    {name:"python",reads:1,thread_input_tokens:1000,thread_output_tokens:200}] and
  .agents == [
    {name:"docs-writer",skills:[],threads:1,thread_input_tokens:100,thread_output_tokens:10},
    {name:"security-reviewer",skills:["github-actions","markdown"],threads:1,thread_input_tokens:400,thread_output_tokens:50}] and
  .totals == {threads:3,input_tokens:1500,output_tokens:260,
    unattributed:{threads:1,input_tokens:100,output_tokens:10}} and
  .diagnostics.threads_with_usage == 3 and .diagnostics.threads_with_agent == 2 and
  (.diagnostics.record_types | index("event_msg") != null) and
  (.diagnostics.session_meta_keys | index("agent_role") != null)' "$work/activity.json" >/dev/null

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
  .agents == [] and .totals == null' "$work/empty.json" >/dev/null

# A transcript that cannot be parsed fails the collector instead of reporting zero activity.
mkdir "$work/broken"
printf 'not json\n' > "$work/broken/bad.jsonl"
if "$root/scripts/collect-codex-activity.sh" "$work/broken" "$work/broken.json" 2>/dev/null; then
  printf 'Expected the collector to reject an invalid transcript\n' >&2
  exit 1
fi
[ ! -e "$work/broken.json" ]

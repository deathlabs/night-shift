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
JSON
cat > "$sessions/child.jsonl" <<'JSON'
{"type":"session_meta","payload":{"id":"child-thread","parent_thread_id":"main-thread"}}
{"type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"cat .agents/skills/markdown/SKILL.md\"}"}}
JSON

"$root/scripts/collect-codex-activity.sh" "$sessions" "$work/activity.json"
jq -e '.subagents_started == 1 and
  .skills == [{name:"markdown",reads:1},{name:"python",reads:1}]' "$work/activity.json" >/dev/null

mkdir "$work/empty-sessions"
"$root/scripts/collect-codex-activity.sh" "$work/empty-sessions" "$work/empty.json"
jq -e '.subagents_started == null and .skills == []' "$work/empty.json" >/dev/null

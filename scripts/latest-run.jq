# Older reports lack an inventory or an explicit previous PR field.
def day: fromdateiso8601 / 86400 | floor;
def skill_reads:
  if type == "array" then
    [ .[] | .reads as $reads | .name
      # Older reports could record several skills as one shell brace group.
      | if type == "string" and test("^\\{[A-Za-z0-9_.-]+(,[A-Za-z0-9_.-]+)+\\}$")
        then (.[1:-1] | split(",") | unique | length) * $reads
        else $reads end ]
    | add // 0
  else null end;
def unique_tools_called:
  if (.called_tools | type) == "array" then ([.called_tools[] | select(.calls > 0) | .name] | unique | length)
  elif ((.tools | type) == "array" or (.inner_tools | type) == "array") then
    if (.inner_tools | type) != "array" and any(.tools[]?; .name == "exec") then null
    else ([.tools[]?, .inner_tools[]?] | map(select(.name != "exec" and (.calls // 0) > 0) | .name) | unique | length)
    end
  else null end;
def called_tools:
  if (.called_tools | type) == "array" then .called_tools
  elif ((.tools | type) == "array" or (.inner_tools | type) == "array") then
    (.inner_tools as $inner | [.tools[]? | select(.name != "exec" or $inner == null)] + [.inner_tools[]?]
      | group_by(.name) | map({name: .[0].name, calls: (map(.calls) | add)}))
  else null end;
def tool_count:
  (if .called_tools != null or .inner_tools != null then called_tools else .tools end)
  | if type == "array" then map(.calls) | add // 0 else null end;
def item($today):
  if (.repository | test("\\Adeathlabs/[A-Za-z0-9_.-]+\\z"; "i"))
     and (.repository | split("/") | last | IN(".", "..") | not)
     and (.number | type == "number" and . > 0 and floor == .)
     and (.type | IN("issue", "pull_request")) and (.title | type == "string")
  then {repository, number, type, title, created_at, days: ([$today - (.created_at | day), 0] | max)}
  else error("Invalid public inventory item") end;

.inventory as $inventory
| ([.records[] | {run: .run.id, time: (.run.finished_at // .run.started_at), failures: (.cases | length),
    subagents_started: .activity.subagents_started,
    skills: (if (.activity.skills | type) == "array" then .activity.skills else null end),
    skill_reads: (.activity.skills | skill_reads),
    tools: .activity.tools,
    inner_tools: .activity.inner_tools,
    called_tools: (.activity | called_tools),
    agent_tool_calls: [.activity.agents[]? | {name, calls: tool_count, cost_usd: .thread_cost_usd}],
    cost_usd: .activity.totals.cost_usd,
    tool_calls: (.activity | tool_count)}]) as $run_history
| ([.inventory.events[]? | select(.type == "issue") | {time: .created_at, value: 1}]) as $issues_created
| ([.inventory.events[]? | select(.type == "pull_request") | {time: .created_at, value: 1}]) as $prs_submitted
| ([.inventory.events[]? | select(.type == "pull_request" and .merged_at) | {time: .merged_at, value: 1}]) as $prs_merged
| .records[-1] as $record
| if $record == null then null else
    $record
    | .discovery.repositories as $repos
    | (if $repos and ($repos | length) > 0 and ($inventory.items | type) == "array"
       then $inventory.items else null end) as $open_items
    | (try (.run.started_at | fromdateiso8601) catch null) as $run_started
    | (try ((.run.finished_at // .run.started_at) | fromdateiso8601) catch null) as $run_finished
    | ([$inventory.events[]? | select(.type == "issue")]) as $issue_events
    | (.metrics.selection_known != false and all(.cases[]; .status != "unselected")) as $known
    | {
        id: .run.id,
        run_history: $run_history,
        trend_events: {issues_created: $issues_created, prs_submitted: $prs_submitted, prs_merged: $prs_merged},
        open_issues: (if $open_items == null then null else
          [$open_items[] | select(.type == "issue")] | length end),
        open_pull_requests: (if $open_items == null then null else
          [$open_items[] | select(.type == "pull_request")] | length end),
        new_issues: (if .issues_created.count != null then .issues_created.count
          elif $run_started == null or $run_finished == null then null else
          [$issue_events[] | select((.created_at | fromdateiso8601) >= $run_started and
            (.created_at | fromdateiso8601) <= $run_finished)] | length end),
        scanned: (if $repos then [$repos[] | select(.scanned)] | length else null end),
        incomplete: (($repos | length) == 0 or any($repos[]?; .scanned != true)),
        failures: (.cases | length),
        subagents_started: .activity.subagents_started,
        skill_reads: $run_history[-1].skill_reads,
        tool_calls: $run_history[-1].tool_calls,
        unique_tools_called: (.activity | unique_tools_called),
        previous: (if $known and all(.cases[] | select(.status == "no_change"); has("previous_pr_url")) then
          [.cases[].previous_pr_url | strings] | unique | length else null end),
        proposed: (if $known then [.cases[] | select(.status == "pr_proposed") | .pr_url | strings] | unique | length
          else null end),
        updated_at: ($inventory.updated_at // .run.finished_at),
        items: (if $open_items != null then
          ($inventory.updated_at | day) as $today | $open_items | map(item($today))
          else null end)
      }
  end

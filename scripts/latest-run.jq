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
    tool_calls: (.activity.tools | if type == "array" then (map(.calls) | add // 0) else null end)}]) as $run_history
| ([.inventory.events[]? | select(.type == "issue") | {time: .created_at, value: 1}]) as $issues_created
| ([.inventory.events[]? | select(.type == "pull_request") | {time: .created_at, value: 1}]) as $prs_submitted
| ([.inventory.events[]? | select(.type == "pull_request" and .merged_at) | {time: .merged_at, value: 1}]) as $prs_merged
| .records[-1] as $record
| if $record == null then null else
    $record
    | .discovery.repositories as $repos
    | (if $repos and ($repos | length) > 0 and ($inventory.items | type) == "array"
       then $inventory.items else null end) as $open_items
    | (.run.started_at | fromdateiso8601) as $run_started
    | ((.run.finished_at // .run.started_at) | fromdateiso8601) as $run_finished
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
        new_issues: (if .issues_created.count != null then .issues_created.count else
          [$issue_events[] | select((.created_at | fromdateiso8601) >= $run_started and
            (.created_at | fromdateiso8601) <= $run_finished)] | length end),
        scanned: (if $repos then [$repos[] | select(.scanned)] | length else null end),
        incomplete: (($repos | length) == 0 or any($repos[]?; .scanned != true)),
        failures: (.cases | length),
        subagents_started: .activity.subagents_started,
        skill_reads: $run_history[-1].skill_reads,
        tool_calls: $run_history[-1].tool_calls,
        proposed: (if $known then [.cases[] | select(.status == "pr_proposed") | .pr_url | strings] | unique | length
          else null end),
        updated_at: ($inventory.updated_at // .run.finished_at),
        items: (if $open_items != null then
          ($inventory.updated_at | day) as $today | $open_items | map(item($today))
          else null end)
      }
  end

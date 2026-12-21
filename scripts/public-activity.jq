def valid_tool_counts:
  . == null or (type == "array" and all(.[];
    (.name | type == "string" and test("\\A[A-Za-z0-9_.:+-]+\\z"))
    and (.calls | type == "number" and . >= 0 and floor == .)));
def public_tools: if . == null then null else map({name, calls}) end;
def public_activity:
  .activity as $activity
  | if $activity == null then null
    elif ($activity | type) == "object"
      and ($activity.subagents_started == null
        or ($activity.subagents_started | type == "number" and . >= 0 and floor == .))
      and ($activity.skills | type == "array" and all(.[];
        (.name | type == "string" and length > 0)
        and (.reads | type == "number" and . >= 0 and floor == .)))
      and ($activity.tools | valid_tool_counts)
      and ($activity.called_tools | valid_tool_counts)
      and ($activity.inner_tools | valid_tool_counts)
      and ($activity.agents | . == null or (type == "array" and all(.[];
        (.name | type == "string" and length > 0)
        and (.tools | valid_tool_counts)
        and (.called_tools | valid_tool_counts)
        and (.inner_tools | valid_tool_counts)
        and (.thread_cost_usd == null
          or (.thread_cost_usd | type == "number" and isfinite and . >= 0)))))
      and ($activity.totals | . == null or (type == "object"
        and (.cost_usd == null or (.cost_usd | type == "number" and isfinite and . >= 0)))) then
      {subagents_started: $activity.subagents_started,
       skills: [$activity.skills[] | {name, reads}],
       tools: ($activity.tools | public_tools),
       called_tools: ($activity.called_tools | public_tools),
       inner_tools: ($activity.inner_tools | public_tools),
       agents: ($activity.agents | if . == null then null else map({name, tools: (.tools | public_tools), inner_tools: (.inner_tools | public_tools),
         called_tools: (.called_tools | public_tools), thread_cost_usd}) end),
       totals: ($activity.totals | if . == null then null else {cost_usd} end)}
    else error("Invalid run activity") end;

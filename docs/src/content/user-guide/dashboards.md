# Reviewing the Dashboards

Night Shift runs daily at 07:17 UTC and can also run manually. [Latest run](../dashboards/latest-run.md) links to the most recent Night Shift run included in the published report.

[Trends](../dashboards/trends.md) plots failing workflows discovered, issues created, and pull requests submitted and merged over time.

## Summary

| Card | What it counts |
| --- | --- |
| Repositories scanned | Repositories Night Shift successfully checked |
| Failing workflows discovered | Workflows whose latest completed non-PR run on the default branch failed |
| Open issues | Night Shift issues that remain open in the latest inventory |
| Open pull requests | Night Shift pull requests that remain open in the latest inventory |
| New pull requests proposed | Distinct pull requests opened to fix failures during this run |
| New issues created | Issues created by Night Shift during the latest run |
| Subagents invoked | Child Codex sessions observed in the latest run |
| Skills read | Distinct agent-thread skill-file references |

Open counts show the current inventory. New counts show items opened during the latest run. A new item can appear in both counts if it remains open. One pull request may address several failures. A failure may also need no change, be skipped, or remain unresolved. A dash means the result is unavailable.

## Issues and Pull Requests

These tables show open items created by Night Shift in the repositories from the latest scan. An existing fix from another author can count in the summary without appearing here.

Age counts calendar days in UTC at the last inventory refresh. Both tables start with the oldest items first. Select a column heading to sort and select it again to reverse the order.

The timestamp in the footer shows when the inventory was refreshed. Update Docs can refresh the tables without starting a new Night Shift run.

## Agent and Skill Activity

The latest run shows how many subagents were invoked, skill reads were recorded, and tools were called. Older runs may lack some activity counts.

Trends shows these counts over time and ranks the ten most frequently read skills and called tools during the selected period. Each recorded tool call counts, including repeated and failed calls. A tool that performs several operations counts as one call when Codex records a single invocation. Skill reads represent recorded skill-file references and count once per skill per agent thread.

## Metrics

Use [Metrics](../dashboard.md) to track time saved and fix success. The [success criteria](success-criteria.md) explain when a proposed fix earns credit.

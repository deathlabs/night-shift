# Reviewing the Dashboards

Night Shift runs daily at 07:17 UTC and can also run manually. [Latest run](../dashboards/latest-run.md) links to the most recent Night Shift run included in the published report.

[Trends](../dashboards/trends.md) plots failing workflows discovered, issues created, and pull requests submitted and merged over time.

## Summary

| Card | What it counts |
| --- | --- |
| Repositories scanned | Repositories Night Shift successfully checked |
| Failing workflows discovered | Workflows whose latest completed non-PR run on the default branch failed |
| Existing pull requests proposed | Distinct existing pull requests identified during the investigation as addressing a failure |
| New pull requests proposed | Distinct pull requests opened to fix failures during this run |

One pull request may address several failures. A failure may also need no change, be skipped, or remain unresolved. The two pull request counts may therefore add up to a different number than the workflow count. A dash means the result is unavailable, including when an older run did not record previous proposals.

## Issues and Pull Requests

These tables show open items created by Night Shift in the repositories from the latest scan. An existing fix from another author can count in the summary without appearing here.

Age counts calendar days in UTC at the last inventory refresh. Both tables start with the oldest items first. Select a column heading to sort and select it again to reverse the order.

The timestamp in the footer shows when the inventory was refreshed. Update Docs can refresh the tables without starting a new Night Shift run.

## Metrics

Use [Metrics](../dashboard.md) to track time saved and fix success. The [success criteria](success-criteria.md) explain when a proposed fix earns credit.

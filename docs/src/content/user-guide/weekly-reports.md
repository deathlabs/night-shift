# Weekly Reports

Night Shift posts reports in the [General category in Night Shift Discussions](https://github.com/deathlabs/night-shift/discussions/categories/general). Each week has one discussion. Each run on the default branch adds a comment to that discussion, including manually started runs.

## Find a run report

The first run of the week opens a discussion such as `2026-12-14 - 2026-12-20 | Night Shift`.
Weeks run from Monday through Sunday in Eastern time. Each comment links to its workflow run.
Even when Night Shift finds no new work, it posts a report.

Each comment starts with the run date, a three-letter weekday, and the run type.

```text
2026-12-18 | Fri | Scheduled Run
2026-12-18 | Fri | Manual Run
```

## Read a report

Reports cover issues and pull requests authored by Night Shift. They summarize activity since the previous complete report and list outstanding work.

| Section | What to look for |
|---|---|
| Summary | Repositories scanned, open items, and changes |
| Needs attention | Failing GitHub Actions workflows on the latest commit and changes requested by tracked reviewers |
| Pull requests | Open pull requests and newly opened, reopened, closed, or merged pull requests |
| Issues | Open issues and newly opened, reopened, or closed issues |
| New feedback | Comments and reviews from tracked responders, with links to the affected items |
| Run results | Workflow failures, proposed repairs, and failed repair attempts |

The first report lists open items and changes observed during that run. If repository discovery is incomplete, the report marks that coverage as incomplete. An incomplete report does not advance the comparison baseline.

Use the [dashboard](../dashboard.md) for historical performance measures.

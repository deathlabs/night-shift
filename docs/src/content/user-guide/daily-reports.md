# Daily Reports

Night Shift posts reports in the [General category in Night Shift Discussions](https://github.com/deathlabs/night-shift/discussions/categories/general). Each day has one discussion. The first run of the day creates it, and each later run adds a comment to the same discussion, including manually started runs.

The title uses the original run's creation date in the configured time zone. For example, a run created at 10:46:53 a.m. Eastern on Friday, December 18, 2026, gives the discussion this title.

```text
Night Shift: 2026-12-18 (Friday)
```

Night Shift finds the discussion by its title date and full weekday and the writer bot's authorship. Each comment links to its workflow run and starts with the original run's creation time in the configured time zone and the run type.

```text
10:46:53 - Manual run
02:17:00 - Scheduled run
```

Even when Night Shift finds no new work, it posts a report.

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

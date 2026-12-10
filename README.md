# `night-shift`

## Overview

Night Shift reviews GitHub Actions results for lint, formatting, SAST, and SCA failures. It also reads existing DAST reports.

```mermaid
flowchart TD
    accTitle: Night Shift workflow and daily issue history
    accDescr: Night Shift checks repositories, verifies fixes, and records each 24-hour period in one GitHub issue with attributed subagent comments.
    trigger["Nightly or manual run"] --> collect["Read default-branch CI results<br/>across configured organizations"]
    collect --> triage["Codex triages findings"]
    agents["Pinned copy of ~/.codex/agents"] --> triage
    skills["Pinned copy of ~/.agents/skills"] --> triage
    triage --> match["Match causes across repositories<br/>and look up prior fixes"]
    match -->|"Report-only or needs review"| summary["Summarize outcomes and trends"]
    match -->|"Fix eligible"| patch["Reuse or prepare one fix<br/>for the group"]
    patch --> verify["Verify per repository<br/>with read-only GitHub access"]
    verify -->|"Verification failed or preview only"| summary
    verify -->|"Checks pass in draft PR mode"| publisher["Check base and existing PRs<br/>with a repo-scoped App token"]
    publisher -->|"Stale base or existing PR"| summary
    publisher -->|"Ready to publish"| draft["Open draft PR"]
    draft --> summary
    summary -->|"Manual dry run"| preview["Preview planned updates"]
    summary -->|"Issue recording enabled"| daily["One Night Shift issue<br/>per 24-hour window"]
    daily --> comments["One findings comment<br/>per participating subagent"]
    daily -.->|"Later runs"| match
```

Run checks in an isolated job. A separate publisher uses a repository-scoped GitHub App token to open draft PRs for maintainer review.

## Episodic Memory and Cross-Repository Trends

* **Daily issue.** Use the UTC date as the key for each 24-hour window. Create one issue per window, including windows with zero failures. Retries and reruns update the issue for the original window. Summarize repository coverage, outcomes, recurring causes, and linked fixes in the issue body.
* **Subagent findings.** The coordinator posts through its own GitHub identity and names each participating subagent in its findings comment. Include the affected repositories, findings, and evidence links. If the same subagent runs again in the same window, add distinct findings to its existing comment.
* **Trends.** Match normalized failure signatures across repositories and link related daily issues. Check relevant versions and configuration before treating a match as a shared cause.
* **Fix reuse.** Repositories with the same failure signature and compatible pilot policies share one patch candidate. Verify it independently in each repository. On later runs, reuse a matching PR patch after GitHub confirms its merge and a passing workflow at the merge commit. Report shared workflow causes for a fix at the source.

Report-only runs record findings and outcomes in the daily issue. A manual dry run previews issue, comment, and PR updates. Record only evidence that readers of this repository can access.

## GitHub Setup

The workflow runs on the default branch at 3:17 a.m. Eastern. It uses the run's original UTC date for the issue key. Enable Issues in this repository. [Night Shift Workflow](.github/workflows/night-shift.yml)

1. Install a read-only GitHub App in each configured organization. Grant it access to the repositories Night Shift should inspect. Set `NIGHT_SHIFT_READ_APP_ID` as a repository variable and `NIGHT_SHIFT_READ_APP_KEY` as an Actions secret. Grant the App read access to Actions, Checks, Contents, and Pull requests.
2. Add the OpenAI project key as the `OPENAI_API_KEY` Actions secret. Night Shift loads the agent TOMLs and skill directories from the pinned commits in [night-shift.json](night-shift.json).
3. Run the workflow with **Preview issue updates and draft PRs** selected. Review the workflow summary before a scheduled run or a publishing pilot.

The default mode writes a daily issue and subagent comments in this repository. It reviews recent default-branch runs using failed steps, check annotations, and existing reports. Security report support includes Semgrep SARIF, Grype JSON, and ZAP JSON artifacts.

Private repository findings contribute to counts by default. To include their details, set `include_private_details` to `true` in a private Night Shift repository with the appropriate readership.

## Draft PR Pilot

Enable `NIGHT_SHIFT_DRAFTS=true` after setting an explicit pilot policy. Install a separate GitHub App with Contents and Pull requests write access on the pilot repositories. Set its ID as `NIGHT_SHIFT_WRITE_APP_ID` and its key as the `NIGHT_SHIFT_WRITE_APP_KEY` Actions secret.

Add an entry like this to `pilot` in the configuration.

```json
{
  "deathlabs/example": {
    "categories": ["format"],
    "paths": ["src/**/*.py", "src/*.py"],
    "checks": [["ruff", "format", "--check"]],
    "reuse_group": "python-format"
  }
}
```

The pilot handles linting and formatting changes to existing allowlisted files. Use `["ruff", "check"]` or `["ruff", "format", "--check"]` for Python and `["gofmt", "-l", "."]` for Go formatting. Night Shift verifies a failing check at the base and passing checks after the patch. A shared `reuse_group` opts into reuse when the failure signature, paths, and verification commands also match.

## Local Checks

Use Python 3.12 and Ruff. Run `make check` and `make test`.

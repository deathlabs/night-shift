# Workflow

Night Shift runs on a schedule or by manual dispatch. Scheduled runs and manual runs with preview off must run from the Night Shift repository's default branch. A manual [dry run](../GLOSSARY.md#dry-run) can use any branch in the Night Shift repository. GitHub Actions starts the collection, triage, repair, and reporting jobs. Collection still checks CI runs on each target repository's default branch. See the [workflow definition](https://github.com/deathlabs/night-shift/blob/main/.github/workflows/night-shift.yml) for dependencies, timeouts, and job permissions.

```mermaid
flowchart TD
    accTitle: Night Shift workflow and daily issue history
    accDescr: Night Shift collects CI evidence, triages findings, and verifies eligible fixes. Draft mode can publish verified fixes. The workflow records reports in daily issues or previews them in the run summary.
    trigger["Scheduled or manual run"] --> collect["Collect default-branch CI evidence"]
    collect -->|"Reportable findings"| triage["Codex triages findings"]
    assets["Pinned Codex agents and skills"] --> triage
    collect -->|"Eligible repair candidates"| propose["Reuse or propose a patch"]
    assets --> propose
    propose --> verify["Verify the patch in each repository"]
    verify -->|"Verified in draft mode"| publish["Check the base and existing PRs"]
    publish -->|"Ready to publish"| draft["Open a draft pull request"]
    collect --> summary["Summarize the run"]
    triage --> summary
    verify --> summary
    publish -->|"Stale base or existing PR"| summary
    draft --> summary
    summary -->|"Dry run"| preview["Preview planned updates"]
    summary -->|"Report or draft mode"| daily["Create or update the daily issue"]
    daily --> comments["Update attributed findings comments"]
    daily -.->|"Later runs"| collect
```

## Collect and Triage Evidence

The [reader GitHub App](../GLOSSARY.md#reader-github-app) gives collection read access to the repositories in each configured organization. Night Shift skips archived and disabled repositories, repositories listed in `exclude_repositories`, and the Night Shift repository itself.

Collection uses the latest eligible completed default-branch run for each active workflow, up to 30 days old. It considers pushes, scheduled runs, and manual dispatches from the target repository. For failures, it collects failed step names, check annotations, and excerpts from artifacts and failed job logs.

Night Shift collects readable UTF-8 output regardless of the tool or artifact name. It reads single files and members of ZIP archives within size limits. Artifact excerpts cite the workflow run's artifact. Log excerpts cite the failed job. The evidence records explain when an output was too large, unreadable, or unavailable.

The workflow uploads excerpts in a short-lived `triage-evidence` artifact for read-only triage. The [daily issue](../GLOSSARY.md#daily-issue) records summaries and source links. Night Shift uses structured diagnostic identifiers for [failure signatures](../GLOSSARY.md#failure-signature).

If the report contains findings, Codex delegates triage to the named [subagents](../GLOSSARY.md#subagent). The triage job uses read-only workspace permissions and receives the evidence artifact.

The triage and patch proposal jobs install agent definitions and skills from pinned commits. The setup step writes `~/.codex/AGENTS.md` from the global instructions in the agents README. [Agents repository](https://github.com/cyberphor/agents) · [Skills repository](https://github.com/cyberphor/skills)

By default, private and internal findings contribute only to counts. Night Shift collects detailed private evidence when `include_private_details` is enabled in a private reporting repository. Verify who can read the workflow artifacts and daily issues before enabling this setting. See [Configuration Reference](configuration-reference.md).

## Verify and Publish Fixes

A [dry run](../GLOSSARY.md#dry-run) or draft-mode run can propose lint or formatting fixes that match a repository’s [pilot policy](../GLOSSARY.md#pilot-policy). When repositories opt into the same reuse group and share a [failure signature](../GLOSSARY.md#failure-signature), category, allowed paths, and check commands, Night Shift prepares one candidate patch for the group.

The verification job checks out the recorded failing commit with repository-scoped read access. At least one approved check must fail on that commit, and all approved checks must pass after the patch. Night Shift performs these checks for each target repository.

In draft mode, the final job uses the [writer GitHub App](../GLOSSARY.md#writer-github-app) to publish verified patches. It checks that the failing commit is still the default-branch tip and looks for an existing repair pull request. If the checks pass, it opens a [draft pull request](../GLOSSARY.md#draft-pull-request) for maintainer review. The same job uses the publication results to write the report.

In [report-only mode](../GLOSSARY.md#report-only-mode), the workflow records the report and skips repair planning. See [Configuring Draft Pull Requests](configuring-draft-pull-requests.md) to set up the optional pilot.

## Record the Run and Reuse Prior Fixes

When reporting is enabled, the workflow uses its GitHub Actions identity to create or update one [daily issue](../GLOSSARY.md#daily-issue) per UTC date. Successful reporting also records days with zero failures. Retries and reruns of the same Actions run use the original run date. Each subagent with an accepted finding gets one named comment. Later runs for the same date add distinct findings to that comment.

Night Shift uses the reports as [episodic memory](../GLOSSARY.md#episodic-memory). It looks for matching signatures across repositories and links earlier issues. Check tool versions and workflow configuration when deciding whether the signatures indicate a shared cause.

When planning a repair with a matching record, Night Shift checks that GitHub shows the prior pull request as merged. It also checks that the original workflow passed at the merge commit. Night Shift verifies the reused patch independently in each new target repository.

## Source Files

| File | Responsibility |
|------|----------------|
| [night_shift/__main__.py](https://github.com/deathlabs/night-shift/blob/main/night_shift/__main__.py) | Provides commands that the Actions jobs call. |
| [night_shift/config.py](https://github.com/deathlabs/night-shift/blob/main/night_shift/config.py) | Loads and validates repository configuration. |
| [night_shift/discovery.py](https://github.com/deathlabs/night-shift/blob/main/night_shift/discovery.py) | Collects CI evidence and computes signatures. |
| [night_shift/codex.py](https://github.com/deathlabs/night-shift/blob/main/night_shift/codex.py) | Loads pinned Codex assets and prepares prompts. |
| [night_shift/pipeline.py](https://github.com/deathlabs/night-shift/blob/main/night_shift/pipeline.py) | Coordinates evidence, repair candidates, verification records, and reporting. |
| [night_shift/repair.py](https://github.com/deathlabs/night-shift/blob/main/night_shift/repair.py) | Verifies patches and publishes drafts. |
| [night_shift/memory.py](https://github.com/deathlabs/night-shift/blob/main/night_shift/memory.py) | Maintains report history and matches trends. |

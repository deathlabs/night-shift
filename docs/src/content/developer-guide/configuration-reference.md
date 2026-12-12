# Configuration Reference

This page lists the settings that control Night Shift. Store credentials as repository-level Actions secrets and variables in `deathlabs/night-shift`.

## Actions Secrets and Variables

| Name | Type | Required for report-only | Required for draft publishing | Description |
|------|------|--------------------------|------------------------------|-------------|
| `NIGHT_SHIFT_READ_APP_ID` | Variable | Yes | Yes | Numeric [reader GitHub App](../GLOSSARY.md#reader-github-app) ID. |
| `NIGHT_SHIFT_READ_APP_KEY` | Secret | Yes | Yes | Complete reader app PEM private key. |
| `OPENAI_API_KEY` | Secret | Yes | Yes | OpenAI project key with model inference access. |
| `NIGHT_SHIFT_WRITE_APP_ID` | Variable | No | Yes | Numeric [writer GitHub App](../GLOSSARY.md#writer-github-app) ID. |
| `NIGHT_SHIFT_WRITE_APP_KEY` | Secret | No | Yes | Complete writer app PEM private key. |
| `NIGHT_SHIFT_DRAFTS` | Variable | No | Set to `true` | Enables draft mode for scheduled runs and manual runs with the preview option cleared. |

The workflow uses the repository `GITHUB_TOKEN` for run metadata, issue history, and issue updates. Its permissions are set per job.

## Workflow Modes

| Mode | How it is selected | Effect |
|------|--------------------|--------|
| [Dry run](../GLOSSARY.md#dry-run) | A manual run with `dry_run=true`. | Previews issue, comment, and pull request updates. It can invoke Codex and incur API charges. |
| [Report-only mode](../GLOSSARY.md#report-only-mode) | A scheduled run or a manual run with `dry_run=false`. Draft mode is off. | Records the [daily issue](../GLOSSARY.md#daily-issue) and findings comments. |
| Draft | A scheduled run or a manual run with `dry_run=false`. `NIGHT_SHIFT_DRAFTS` is set to `true`. | Records the daily issue and findings comments. It checks eligible patches and can publish verified [draft pull requests](../GLOSSARY.md#draft-pull-request). |

Manual runs default to `dry_run=true`. A manual dry run can use any branch in the Night Shift repository. Scheduled runs and manual runs with `dry_run=false` must use the Night Shift repository's default branch.

## `night-shift.json`

The configuration file is at the repository root. [Night Shift configuration file](https://github.com/deathlabs/night-shift/blob/main/night-shift.json)

| Key | Type | Purpose |
|-----|------|---------|
| `organizations` | Non-empty list of organization names | Organizations where the reader app finds repositories. |
| `exclude_repositories` | List of `owner/repository` names | Repositories to skip. Defaults to an empty list. |
| `include_private_details` | Boolean | Include detailed nonpublic repository findings in reports. Defaults to `false`. |
| `assets.agents` | 40-character lowercase commit SHA | Pins the agents repository revision. |
| `assets.skills` | 40-character lowercase commit SHA | Pins the skills repository revision. |
| `pilot` | Object keyed by `owner/repository` | A [pilot policy](../GLOSSARY.md#pilot-policy) for each approved repository. Defaults to an empty object. |

Pilot repositories must belong to an organization in `organizations`. Each policy requires non-empty `paths` and `checks` lists. See [Configuring Draft Pull Requests](configuring-draft-pull-requests.md#define-a-pilot-policy) for a complete example and field details.

`include_private_details` should remain `false` unless the Night Shift repository is private and its readers are allowed to see the private repository details. Private findings still contribute to aggregate counts when details are disabled.

## Credential Permissions

The reader app needs repository read access to Actions, Checks, Contents, and Pull requests, plus required Metadata read access. The writer app needs Contents and Pull requests write access, plus Metadata read access. Install the writer app only on pilot repositories.

OpenAI project budgets and alerts report usage. A hard limit can stop API requests after tracked usage reaches the limit, but enforcement can be delayed. Review [Deploying Night Shift](deploying-night-shift.md#create-the-openai-project-and-key) for current setup guidance.

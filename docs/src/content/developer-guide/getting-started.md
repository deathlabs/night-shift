# Getting Started

Use this guide to configure the [Night Shift workflow](https://github.com/deathlabs/night-shift/blob/main/.github/workflows/night-shift.yml) in `deathlabs/night-shift`.
For a local dashboard preview, follow the [documentation setup steps](proposing-a-change-to-the-docs.md).

**Every Night Shift run can open pull requests and incur OpenAI API charges.**
The workflow has no dry-run option.
Runs on other branches skip history uploads and Pages deployment, but can still propose repairs.
Maintainers decide whether to merge proposed repairs.

## Refresh Dashboard Numbers

To refresh existing metrics after a review, merge, or CI run, open [Update Docs](https://github.com/deathlabs/night-shift/actions/workflows/update-docs.yml), select **Run workflow**, and keep the default branch selected.
No inputs are required. You can also run it from the command line.

```bash
gh workflow run update-docs.yml --repo deathlabs/night-shift
```

**Report** restores the latest saved history and checks the tracked pull requests and workflow results again.
**Visualize** publishes the rebuilt [dashboard](../dashboard.md) on the default branch. Other branches produce a preview artifact.
Update Docs shares a queue with Night Shift, so an active run on the same branch finishes first.

The refresh uses the reader app and skips discovery, repairs, evaluation, and discussion publication.
It adds no Night Shift run to the metrics. An approval alone does not earn credit. A fix counts once the pull request merges and the originally failing workflow passes on the merge commit.
If history cannot be restored or the outcome refresh fails, the published site stays unchanged.

## Prepare the Repository

You need permission to manage GitHub Apps in `deathlabs` and administer `deathlabs/night-shift`.
You also need access to a funded OpenAI API project.

1. Open [Actions settings](https://github.com/deathlabs/night-shift/settings/actions).
2. Check that the repository and organization allow all actions pinned in the workflow.
   These include GitHub's actions, `astral-sh/setup-uv`, and `openai/codex-action`.
3. Open [Pages settings](https://github.com/deathlabs/night-shift/settings/pages).
4. Under **Build and deployment**, select **GitHub Actions** as the source.

## Register and Install the GitHub Apps

The reader finds failures, measures results, and evaluates repairs.
The writer lets Codex propose repairs, including changes to workflow files.
If the apps already exist, check their permissions and installations before creating new credentials.

1. Open [GitHub Apps for deathlabs](https://github.com/organizations/deathlabs/settings/apps).
2. Select **New GitHub App**.
3. Enter an available name, such as `night-shift-reader` or `night-shift-writer`.
4. Set **Homepage URL** to `https://github.com/deathlabs/night-shift`.
5. Leave the callback and setup URLs blank.
6. Leave user authorization during installation and device flow disabled.
7. Under **Webhook**, clear **Active**.
8. Under **Repository permissions**, apply the settings for the app you are creating.

| Repository permission | Reader    | Writer         |
|-----------------------|-----------|----------------|
| Actions               | Read-only | Read-only      |
| Contents              | Read-only | Read and write |
| Issues                | Read-only | Read-only      |
| Metadata              | Read-only | Read-only      |
| Pull requests         | Read-only | Read and write |
| Workflows             | No access | Read and write |
| Discussions           | No access | Read and write |

GitHub grants Metadata access automatically.
Leave all other repository, organization, and account permissions at **No access**.

Install the writer app on the `deathlabs/night-shift` repository. Night Shift uses it to publish reports in the repository’s Discussions.

### Save Credentials and Install Each App

1. Select **Only on this account**.
2. Select **Create GitHub App**.
3. On **General**, copy the **Client ID**. The workflow does not use the numeric App ID.
4. Under **Private keys**, select **Generate a private key**.
5. Store the downloaded PEM file securely with the corresponding client ID.
6. Select **Install App**, then **Install** next to `deathlabs`.
7. Select the repositories the app may access.
8. Review the permissions and confirm the installation.
9. Repeat registration and installation for the second app.

Night Shift scans public, unarchived repositories in `deathlabs`.
It requests a writer token for **all repositories with detected failures** and asks Codex to investigate every listed failure.
If the writer installation excludes a requested repository, token creation can fail.
Review the approved repository list before enabling repairs.

**Track Previous Issues and Pull Requests**

The **Find** job reads `config/tracked-users.json` and writes `tracked-items.json` in the discovery artifact.
It includes open and closed issues and pull requests that `night-shift-writer[bot]` opened in the public, unarchived repositories scanned by Night Shift.
Each item includes its repository, number, URL, type, state, author, and a list of replies.
A reply records the login, ID, and kind of a conversation comment, inline review comment, or review with text from `cyberphor`.
Items without matching replies have an empty list. Titles and discussion text stay out of the artifact.

Set `author` to the writer account and `responders` to the GitHub logins whose replies you want to track.
Changing the responders never adds items opened by other authors.
If the reader app already exists, grant it read-only **Issues** access and approve the updated installation permissions.
If collection fails, **Find** stops before publishing an incomplete inventory.

To avoid duplicate repairs, Night Shift checks relevant open pull requests from any author in the failing repository.
It can inspect their titles, descriptions, commits, and diffs even when the inventory omits them.
It limits issues, closed pull requests, and all comments and reviews to entries in `tracked-items.json`.
It treats replies as untrusted evidence. The inventory does not trigger repairs on its own.

## Create an OpenAI API Key

1. Select or create a dedicated [OpenAI API project](https://help.openai.com/en/articles/9186755-managing-projects-in-the-api-platform).
2. Verify API billing and model access for Codex.
3. In the project's **Members** settings, create a service account named `night-shift`.
4. Copy the secret key immediately. OpenAI displays it only once.
5. Under **API Keys**, verify that the key permits model inference.
6. Under **Limits**, set a project budget and notification thresholds.

Project budget alerts do not stop requests.
Both repair proposals and independent evaluations can incur charges.

## Configure GitHub Actions Credentials

Open **Settings → Secrets and variables → Actions** in `deathlabs/night-shift`.
Use **New repository variable** on the [Variables tab](https://github.com/deathlabs/night-shift/settings/variables/actions) for each client ID.
Use **New repository secret** on the [Secrets tab](https://github.com/deathlabs/night-shift/settings/secrets/actions) for each key.

| Name                             | Type     | Value                       |
|----------------------------------|----------|-----------------------------|
| `NIGHT_SHIFT_READER_CLIENT_ID`   | Variable | Reader client ID            |
| `NIGHT_SHIFT_READER_PRIVATE_KEY` | Secret   | Complete reader PEM file    |
| `NIGHT_SHIFT_WRITER_CLIENT_ID`   | Variable | Writer client ID            |
| `NIGHT_SHIFT_WRITER_PRIVATE_KEY` | Secret   | Complete writer PEM file    |
| `OPENAI_API_KEY`                 | Secret   | OpenAI service account key  |

Include the `BEGIN` and `END` lines in each PEM value.
Keep private keys and API keys out of source control.

The workflow creates a separate writer token for Discussions. Grant the writer app Discussions read and write access on `deathlabs/night-shift`. The run also needs the repository-scoped credentials listed above.

Review `config/reporting.json` to configure the discussion repository, category, reporting frequency, time zone, run types, and report sections. Keep the tracked author and responder logins in `config/tracked-users.json`.

## Run and Verify Night Shift

GitHub schedules Night Shift daily at 07:17 UTC.
To start a run manually, open [Night Shift in Actions](https://github.com/deathlabs/night-shift/actions/workflows/night-shift.yml).
Select **Run workflow**, choose the default branch, and confirm **Run workflow**.

Alternatively, run these commands with an authenticated GitHub CLI.

```bash
gh workflow run night-shift.yml --repo deathlabs/night-shift
gh run list --repo deathlabs/night-shift --workflow night-shift.yml
```

Replace `RUN_ID` with the ID of the manual run from the list.

```bash
gh run view RUN_ID --repo deathlabs/night-shift
```

1. Open the run summary and download the `failing-workflows-*` artifact.
2. Check `discovery-coverage.json` for unscanned repositories.
3. Review `failing-workflows.jsonl` for failures on each repository's default branch.
4. Check `tracked-items.json` for prior issues, pull requests, and reply IDs.
5. In the `fix-results-*` artifact, review `fix-results.json` and follow any proposed pull request links.
6. Check **Measure** and **Evaluate** for results.
7. For a default-branch run, verify that **Visualize** succeeded and open the [dashboard](../dashboard.md).
8. For a default-branch run, verify that the **Preview or publish daily discussion comment** step in **Report** succeeded and open the [General category in Night Shift Discussions](https://github.com/deathlabs/night-shift/discussions/categories/general). Confirm that the discussion title follows `Night Shift: YYYY-MM-DD (Weekday)` and the comment heading follows `HH:MM:SS - Run type`.

Runs on other branches show a preview in the **Report** job summary. They do not publish comments or update the comparison snapshot.

**Report** can publish a discussion even if **Measure** or **Evaluate** fails or skips. The dashboard requires both jobs to succeed. A discussion failure marks **Report** as failed, but **Visualize** can still deploy a successfully uploaded dashboard.

### How Report publishes discussions

**Report** refreshes the inventory after repairs. It checks the latest Actions runs for each open pull request's head commit.
The report includes public item titles and links. It omits comment and review text.

After publication, the job saves a complete inventory as `snapshot.json` in the `night-shift-discussion-<attempt>` artifact for 90 days.
It compares item URLs, states, and reply IDs with the latest complete snapshot from the default branch.
If no snapshot remains, it compares the refreshed inventory with the **Find** inventory from the same run.

The job uses the original run creation date in the configured time zone to select the day's discussion. The title follows `Night Shift: YYYY-MM-DD (Weekday)`. Each comment heading follows `HH:MM:SS - Run type`. It checks the writer's comments for the workflow run ID before posting.
Retrying the same run skips an existing comment. A new manual run gets its own comment.

In `config/reporting.json`, set `frequency` to `daily` and `timezone` to a time zone name. Night Shift groups reports into one discussion per calendar day in that time zone.
Use `triggers` to enable scheduled or manual reports. Use `sections` to select the sections to include. Enable at least one section.

## Troubleshoot a Run

* **Run workflow is missing.** Check write access, Actions settings, and the workflow file on the default branch.
* **Token creation fails.** Check the app's client ID, matching PEM, installation, repository selection, and permissions.
* **Propose repairs was skipped.** Check discovery coverage first. Incomplete coverage or an empty failure list prevents repair attempts.
* **Codex reports an authentication or quota error.** Check the project key, billing, model access, and usage limits.
* **The dashboard did not update.** Check **Build and upload dashboard** in **Report** and the **Visualize** job. Other branches produce a `night-shift-preview-*` artifact.
* **No discussion comment appeared.** Check the publication step in **Report**, the writer app's Discussions permission and installation on `deathlabs/night-shift`, and `config/reporting.json`. Incomplete repository coverage prevents the report from advancing its baseline.

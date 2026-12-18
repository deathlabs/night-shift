# Getting Started

Use this guide to configure the [Night Shift workflow](https://github.com/deathlabs/night-shift/blob/main/.github/workflows/night-shift.yml) in `deathlabs/night-shift`.
For a local dashboard preview, follow the [documentation setup steps](proposing-a-change-to-the-docs.md).

**Every run can open pull requests and incur OpenAI API charges.**
The workflow has no dry-run option.
Runs on other branches skip history uploads and Pages deployment, but can still propose repairs.
Maintainers decide whether to merge proposed repairs.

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

GitHub grants Metadata access automatically.
Leave all other repository, organization, and account permissions at **No access**.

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

The repair prompt limits follow-up to listed items related to a detected CI failure.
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
6. Check **Measure output** and **Evaluate value added** for results.
7. For a default-branch run, verify that **Update dashboard** succeeded and open the [dashboard](../dashboard.md).

## Troubleshoot a Run

* **Run workflow is missing.** Check write access, Actions settings, and the workflow file on the default branch.
* **Token creation fails.** Check the app's client ID, matching PEM, installation, repository selection, and permissions.
* **Propose repairs was skipped.** Check discovery coverage first. Incomplete coverage or an empty failure list prevents repair attempts.
* **Codex reports an authentication or quota error.** Check the project key, billing, model access, and usage limits.
* **The dashboard did not update.** Check **Report results** and the Pages deployment. Other branches produce a `night-shift-preview-*` artifact.

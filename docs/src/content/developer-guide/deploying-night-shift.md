# Deploying Night Shift

Use this guide to configure Night Shift for Deathlabs developers. You need organization and repository administration access.

Night Shift reads Actions results in configured repositories. It uses Codex to review findings and records them in a [daily issue](../GLOSSARY.md#daily-issue). The initial configuration uses [report-only mode](../GLOSSARY.md#report-only-mode). Draft publishing is optional and uses a separate [writer GitHub App](../GLOSSARY.md#writer-github-app).

## Before You Start

* GitHub Actions and Issues are enabled for `deathlabs/night-shift`.
* You can create and install GitHub Apps in the `deathlabs` organization.
* An OpenAI API organization has active billing or credits. You have access to create a project and service account.
* The Night Shift workflow is on the repository's default branch.

The workflow runs daily at 3:17 a.m. Eastern from the Night Shift repository's default branch. GitHub Actions scheduling can be delayed. Scheduled runs and manual runs with preview off must use that branch. Manual [dry runs](../GLOSSARY.md#dry-run) can use any branch in the Night Shift repository.

## Create the Reader GitHub App

The [reader GitHub App](../GLOSSARY.md#reader-github-app) collects Actions results and checks out target revisions. Register it under the `deathlabs` organization.

Registration creates the app. Complete the installation to give it access to repositories in `deathlabs`.

1. Open [Deathlabs GitHub Apps](https://github.com/organizations/deathlabs/settings/apps).
2. Select **New GitHub App**.
3. Enter `night-shift-reader` as the app name, or choose another available name.
4. Apply the [GitHub App registration settings](#github-app-registration-settings).
5. Under **Repository permissions**, set the permissions in this table. Leave the other permissions at **No access**.

    | Permission    | Access              |
    |---------------|---------------------|
    | Actions       | Read-only           |
    | Checks        | Read-only           |
    | Contents      | Read-only           |
    | Metadata      | Read-only, required |
    | Pull requests | Read-only           |

6. Click **Create GitHub App**.
7. Copy the numeric **App ID** from the app's **General** page.
8. Under **Private keys**, click **Generate a private key**. Store the complete PEM file securely.
9. Select **Install App**, then click **Install** next to `deathlabs`.
10. Select **All repositories** or choose **Only select repositories** and select each target repository.
11. Review the permissions and click **Install**.

### Verify the App Installation

1. Open **Settings** for the `deathlabs` organization.
2. Under **Third-party Access**, select **GitHub Apps**.
3. Select **Configure** next to the app.
4. Confirm that **Repository access** includes each target repository.

If the app is absent from the list, complete the **Install App** steps above. If the installation lookup returns HTTP 404, confirm that the App ID and private key identify the app installed in `deathlabs`.

[Register a GitHub App](https://docs.github.com/en/apps/creating-github-apps/registering-a-github-app/registering-a-github-app) · [Manage private keys](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/managing-private-keys-for-github-apps) · [Install a GitHub App](https://docs.github.com/en/apps/using-github-apps/installing-your-own-github-app) · [Review an installation](https://docs.github.com/en/apps/using-github-apps/reviewing-and-modifying-installed-github-apps)

### GitHub App Registration Settings

Use these settings for both Night Shift apps.

| Setting                     | Value |
|-----------------------------|-------|
| Homepage URL                | `https://github.com/deathlabs/night-shift` |
| Description                 | Optional. Describe the app’s read or publishing role. |
| Callback URL and Setup URL  | Leave blank. |
| OAuth authorization, device flow, and redirect on update | Leave unchecked. |
| Expire user authorization tokens | Leave enabled if shown. |
| Webhook                     | Clear **Active**. Night Shift starts from a schedule or a manual run. |
| Installation scope          | Select **Only on this account**. |

## Create the OpenAI Project and Key

OpenAI bills API usage separately from a ChatGPT subscription.

1. Open [OpenAI organization settings](https://platform.openai.com/settings/organization/general).
2. Create a project named `night-shift` from the project selector. Project creation requires an organization owner.
3. Review the project's data residency setting. Night Shift uses the default API endpoint.
4. In the project's **Members** settings, select **Service account**. Create an account named `night-shift`.
5. Copy and securely store the generated API key. OpenAI displays the secret only when it is created.
6. In the project's **API Keys** settings, confirm the key permits model inference. Service account keys default to read and write access to project API resources. Restrict access if the required inference operations remain enabled.
7. In the project's **Limits** settings, enable the models used by the pinned Codex action and set rate limits as needed.
8. Set a monthly spend limit and alert thresholds.
9. Confirm active billing or credits on the [OpenAI Billing page](https://platform.openai.com/settings/organization/billing/overview).

Use the service account for unattended runs. You can also create a project-scoped personal key in the selected project's [API Keys settings](https://platform.openai.com/api-keys).

Enable **Enforce a hard limit** to stop requests after tracked project spend reaches the limit. If available, you can also set a monthly limit on the individual API key. Enforcement can lag behind usage. [OpenAI project and spend limit instructions](https://help.openai.com/en/articles/9186755-managing-projects-in-the-api-platform)

## Add Repository Secrets and Variables

Open **Settings > Secrets and variables > Actions** in `deathlabs/night-shift`. Use **New repository secret** on the **Secrets** tab and **New repository variable** on the **Variables** tab. [Night Shift Actions settings](https://github.com/deathlabs/night-shift/settings/secrets/actions)

| Name | Type | Value |
|------|------|-------|
| `NIGHT_SHIFT_READ_APP_ID` | Variable | Numeric reader App ID |
| `NIGHT_SHIFT_READ_APP_KEY` | Secret | Complete reader PEM private key, including the BEGIN and END lines |
| `OPENAI_API_KEY` | Secret | OpenAI project API key |

Paste each name and value into its corresponding field. Store the keys only in the GitHub secret fields. [Actions secrets](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets) · [Actions variables](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-variables)

Keep `NIGHT_SHIFT_DRAFTS` unset or set it to `false` for report-only operation.

## Check Repository Features and Configuration

1. Confirm **Issues** is enabled under repository **Settings > General > Features**. The finish job needs it to create or update the daily issue.
2. Confirm the organization Actions policy allows the workflow's pinned actions, including `openai/codex-action`, checkout, and artifact actions.
3. Review [`night-shift.json`](https://github.com/deathlabs/night-shift/blob/main/night-shift.json).
4. Confirm `organizations` includes the intended organizations and that the reader app is installed in each one.
5. Use `exclude_repositories` to skip repositories. Leave `include_private_details` false unless the Night Shift repository is private and has suitable readership.
6. Keep `assets.agents` and `assets.skills` pinned to full commit SHAs.
7. Leave `pilot` empty during initial deployment.

The workflow sets `GITHUB_TOKEN` permissions per job. The finish job uses `issues: write`. The reader app gets access through its installation.

## Run a Manual Dry Run

A dry run previews issue, comment, and [draft pull request](../GLOSSARY.md#draft-pull-request) updates. It can invoke Codex for eligible findings or repair candidates and incur API charges.

1. Open **Actions > Night Shift** in the repository.
2. Select **Run workflow** and choose any branch in the Night Shift repository.
3. Keep **Preview issue updates and draft PRs** checked.
4. Start the workflow and review its summary, logs, and artifacts.

To confirm issue reporting, run Night Shift on the default branch with the preview option cleared. Night Shift creates or updates the issue for the run's UTC date. Scheduled runs use report-only mode when `NIGHT_SHIFT_DRAFTS` is unset or `false`.

For CLI commands and failure checks, see [Running Night Shift](../user-guide/running-night-shift.md) and [Troubleshooting](../user-guide/troubleshooting.md).

## Deployment Checklist

Complete these steps in order:

* [ ] Enable Actions and Issues in `deathlabs/night-shift`.
* [ ] Create and install the reader GitHub App with the required repository access.
* [ ] Store the reader App ID and private key in repository settings.
* [ ] Create the OpenAI project, service account key, model access, and usage controls.
* [ ] Store the OpenAI key in repository settings.
* [ ] Review `night-shift.json` and leave the [pilot policy](../GLOSSARY.md#pilot-policy) empty.
* [ ] Run and review a manual dry run.
* [ ] Run report-only mode and confirm the daily issue is recorded.

## Next Steps

After report-only results show reliable findings, follow [Configuring Draft Pull Requests](configuring-draft-pull-requests.md) to define a limited pilot and separate writer credentials.

# Configuring Draft Pull Requests

Enable draft publishing after you review the results from [report-only mode](../GLOSSARY.md#report-only-mode). Night Shift uses a [pilot policy](../GLOSSARY.md#pilot-policy) to select lint and formatting repairs. Each patch must pass configured checks before the separate publisher can open a [draft pull request](../GLOSSARY.md#draft-pull-request).

## Create the Writer GitHub App

Create a separate [writer GitHub App](../GLOSSARY.md#writer-github-app) with its own private key.

Registration creates the app. Complete the installation to give it access to the approved repositories in `deathlabs`.

1. Open [Deathlabs GitHub Apps](https://github.com/organizations/deathlabs/settings/apps).
2. Select **New GitHub App**.
3. Enter `night-shift-writer` as the app name, or choose another available name.
4. Apply the [GitHub App registration settings](deploying-night-shift.md#github-app-registration-settings).
5. Set these **Repository permissions**. Leave the other permissions at **No access**.

    | Permission    | Access              |
    |---------------|---------------------|
    | Contents      | Read and write      |
    | Metadata      | Read-only, required |
    | Pull requests | Read and write      |

6. Click **Create GitHub App**.
7. Copy the numeric **App ID** from the app's **General** page.
8. Under **Private keys**, click **Generate a private key**. Store the complete writer PEM securely.
9. Select **Install App**, then click **Install** next to `deathlabs`.
10. Select **Only select repositories** and choose each approved pilot repository.
11. Review the permissions and click **Install**.

Confirm the writer can access each approved repository using the [installation verification steps](deploying-night-shift.md#verify-the-app-installation).

The publisher requests a short-lived installation token scoped to one target repository. The [reader GitHub App](../GLOSSARY.md#reader-github-app) supplies read access for the verification job's checkout.

## Define a Pilot Policy

Add an entry to the existing `pilot` object for each approved repository. This excerpt shows the object with one example entry. [Night Shift configuration file](https://github.com/deathlabs/night-shift/blob/main/night-shift.json)

```json
{
  "pilot": {
    "deathlabs/example": {
      "categories": ["format"],
      "paths": ["src/**/*.py", "src/*.py"],
      "checks": [["ruff", "format", "--check"]],
      "reuse_group": "python-format"
    }
  }
}
```

Replace `deathlabs/example` with an actual repository in a configured organization. Confirm the named executable and arguments work from the repository root. The workflow currently installs Ruff 0.16.2 in the verification job.

| Field | Requirement and effect |
|-------|------------------------|
| `categories` | Optional list. Values can be `lint` or `format`. The default allows both categories. |
| `paths` | Required non-empty list of glob patterns. Every changed file must match an allowed pattern. |
| `checks` | Required non-empty list of command argument lists. Every command must run on the base revision, and at least one must fail. Every command must pass after the patch. |
| `reuse_group` | Optional string up to 80 characters. To share a candidate, the value, category, [failure signature](../GLOSSARY.md#failure-signature), paths, and checks must all match. |

Night Shift selects configured lint or formatting failures with evidence. A patch can modify only existing files that match the allowlist. [Repair implementation](https://github.com/deathlabs/night-shift/blob/main/night_shift/repair.py) · [Pipeline implementation](https://github.com/deathlabs/night-shift/blob/main/night_shift/pipeline.py)

For Python, use `["ruff", "check"]` for linting or `["ruff", "format", "--check"]` for formatting. For Go formatting, use `["gofmt", "-l", "."]`.

## Add Writer Credentials and Enable Publishing

Add these repository-level Actions entries in `deathlabs/night-shift`.

| Name | Type | Value |
|------|------|-------|
| `NIGHT_SHIFT_WRITE_APP_ID` | Variable | Numeric writer App ID |
| `NIGHT_SHIFT_WRITE_APP_KEY` | Secret | Complete writer PEM private key |
| `NIGHT_SHIFT_DRAFTS` | Variable | `true` only when publishing is approved |

Use the [Actions settings steps](deploying-night-shift.md#add-repository-secrets-and-variables) to add credentials.

Before enabling `NIGHT_SHIFT_DRAFTS`, commit the pilot policy to the default branch. Start a [dry run](../GLOSSARY.md#dry-run) and review the proposed patches and verification results.

Set `NIGHT_SHIFT_DRAFTS` to `true` when you are ready to publish. Run the workflow with the preview option cleared, or wait for the next scheduled run. Review the resulting draft pull requests in the pilot repositories.

To stop draft publishing, set `NIGHT_SHIFT_DRAFTS` to `false` or remove it. Keep the writer app installed only in approved pilot repositories. To troubleshoot publishing, see [Troubleshooting](../user-guide/troubleshooting.md).

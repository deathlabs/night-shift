# Troubleshooting

Check the [Night Shift Actions run](https://github.com/deathlabs/night-shift/actions) for its summary, job logs, and artifacts.

| Symptom                        | What to check |
|--------------------------------|---------------|
| **Run workflow** is missing    | Confirm you have write access. Ask a maintainer to confirm that Actions is enabled and the workflow is on the default branch. |
| GitHub authentication fails    | Ask a maintainer to check the App ID, matching PEM, installation account, and permissions. See [Deploying Night Shift](../developer-guide/deploying-night-shift.md). |
| A repository is missing        | Check the omitted count for private and internal findings. Ask a maintainer to check installation access and `exclude_repositories`. |
| OpenAI reports an API error    | Ask a maintainer to check the project API key, billing, model access, and usage limits. See [Deploying Night Shift](../developer-guide/deploying-night-shift.md). |
| The triage job is skipped      | Review **Collect CI evidence**. Triage runs when there are findings eligible for reporting. |
| The report is missing          | Confirm that you ran on the default branch and that the run was outside [dry run](../GLOSSARY.md#dry-run) mode. Ask a maintainer to check whether Issues is enabled and the **Record the daily issue** job succeeded. |
| Drafts are missing             | Review verification and publishing results. Ask a maintainer to check draft mode, the writer installation, and the [pilot policy](../GLOSSARY.md#pilot-policy). See [Configuring Draft Pull Requests](../developer-guide/configuring-draft-pull-requests.md). |

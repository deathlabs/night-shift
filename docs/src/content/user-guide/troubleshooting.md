# Troubleshooting

Check the [Night Shift Actions run](https://github.com/deathlabs/night-shift/actions) for its summary, job logs, and artifacts.

The run summary and [daily issue](../GLOSSARY.md#daily-issue) show the discovery status. Use that status to check coverage.

* **Discovery failed.** An error prevented all repository scans. **Collect CI evidence** saves the report and fails. A live run still records the daily issue. Check the operation and HTTP status in the collection log. Review the [reader GitHub App](../GLOSSARY.md#reader-github-app) setup.
* **Partial coverage.** Some repository scans succeeded. Night Shift continues with the available findings. Review the reported errors to restore coverage.
* **No eligible repositories.** Check the app installation's repository access and the configured exclusions. Night Shift excludes its own repository.
* **Complete.** All eligible repository scans finished. The summary gives a reason if triage skipped.

| Symptom                        | What to check |
|--------------------------------|---------------|
| **Run workflow** is missing    | Confirm you have write access. Ask a maintainer to confirm that Actions is enabled and the workflow is on the default branch. |
| GitHub authentication fails    | Ask a maintainer to check the App ID, matching PEM, installation account, and permissions. See [Deploying Night Shift](../developer-guide/deploying-night-shift.md). |
| A repository is missing        | Check the omitted count for private and internal findings. Ask a maintainer to check installation access and `exclude_repositories`. |
| A failure has little evidence  | Check the source links in the daily issue. For omission reasons, download the `triage-evidence` artifact from the Night Shift run. |
| OpenAI reports an API error    | Ask a maintainer to check the project API key, billing, model access, and usage limits. See [Deploying Night Shift](../developer-guide/deploying-night-shift.md). |
| The triage job is skipped      | Read the reason in the run summary. Triage runs when there are findings eligible for reporting. |
| The report is missing          | Confirm that a non-preview run used the Night Shift repository's default branch. For a manual [dry run](../GLOSSARY.md#dry-run), open the run summary. Ask a maintainer to check whether Issues is enabled and the **Publish draft PRs and record the daily issue** job succeeded. |
| Drafts are missing             | Review verification results. Ask a maintainer to check the **Publish draft PRs and record the daily issue** job and its [writer GitHub App](../GLOSSARY.md#writer-github-app) errors. Review draft mode and the [pilot policy](../GLOSSARY.md#pilot-policy). See [Configuring Draft Pull Requests](../developer-guide/configuring-draft-pull-requests.md). |

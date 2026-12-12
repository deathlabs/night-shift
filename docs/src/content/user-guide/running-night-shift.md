# Running Night Shift

GitHub Actions schedules Night Shift every day at 3:17 a.m. Eastern from the Night Shift repository's default branch. GitHub may delay the run. Manual runs require write access to the Night Shift repository. A manual [dry run](../GLOSSARY.md#dry-run) can use any branch. Scheduled runs and manual runs with preview off must use the Night Shift repository's default branch. [GitHub Docs on manual runs](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow) · [Night Shift workflow](https://github.com/deathlabs/night-shift/blob/main/.github/workflows/night-shift.yml)

## Preview a Run

A dry run previews issue, comment, and eligible repair updates in the run summary. It can invoke Codex and incur API charges.

### GitHub

1. Open [Night Shift Actions](https://github.com/deathlabs/night-shift/actions).
2. Select **Night Shift** from the workflow list.
3. Click **Run workflow**.
4. Select the branch to preview. Use any branch in this repository.
5. Keep **Preview issue updates and draft PRs** selected.
6. Click **Run workflow**.
7. Open the resulting run. Review its summary, job logs, and available artifacts.

### GitHub CLI

If needed, sign in with `gh auth login`. Start the preview and list recent runs.

```bash
gh workflow run night-shift.yml \
  --repo deathlabs/night-shift \
  --ref YOUR_BRANCH \
  -f dry_run=true
gh run list --repo deathlabs/night-shift --workflow night-shift.yml
```

Replace `YOUR_BRANCH` with the branch name, for example `feature/my-preview`. Replace `RUN_ID` with the ID from the list.

```bash
gh run view RUN_ID --repo deathlabs/night-shift
```

## Record a Report

In [report-only mode](../GLOSSARY.md#report-only-mode), Night Shift creates or updates the [daily issue](../GLOSSARY.md#daily-issue) and any attributed findings comments. This mode applies when the workflow preview is off and `NIGHT_SHIFT_DRAFTS` is unset or `false`.

Confirm the current mode with a maintainer if you need a report-only run. With `NIGHT_SHIFT_DRAFTS` set to `true`, the following steps can also publish verified [draft pull requests](../GLOSSARY.md#draft-pull-request).

To create or update the daily issue, use the Night Shift repository's default branch and clear **Preview issue updates and draft PRs**, or run this GitHub CLI command.

```bash
gh workflow run night-shift.yml \
  --repo deathlabs/night-shift \
  --ref main \
  -f dry_run=false
```

Open **Daily report** in the run summary. Reruns of the same workflow run use its original UTC date.

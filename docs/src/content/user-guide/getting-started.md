# Getting Started

Use GitHub to read Night Shift reports. You need read access to the Night Shift repository and to any evidence you want to open.

## Find Your Repository’s Results

1. Open [Night Shift Issues](https://github.com/deathlabs/night-shift/issues?q=is%3Aissue+%22Night+Shift%22).
2. Select the [daily issue](../GLOSSARY.md#daily-issue) titled `Night Shift YYYY-MM-DD` for the UTC date you want to review.
3. Search **Failures** for your repository. Check **Errors** for any collection problems.
4. Open the linked workflow run or job to review the original evidence.
5. Read the [subagent](../GLOSSARY.md#subagent) comments for findings tied to your repository.

Night Shift reviews the latest eligible default-branch result for each active workflow. Security report formats include Semgrep SARIF, Grype JSON, and ZAP JSON. Night Shift reads existing scan results for static application security testing (SAST), software composition analysis (SCA), and dynamic application security testing (DAST).

Private and internal repository findings contribute to the omitted count by default. Ask a Night Shift maintainer about coverage if you expect to see an entry for an omitted repository.

## Review Trends and Repairs

Read **Trends** for repeated [failure signatures](../GLOSSARY.md#failure-signature) across repositories and links to earlier issues. Check tool versions and workflow configuration before concluding that two failures share a cause.

If you confirm that a reusable workflow caused the failures, share the evidence with its maintainers so they can fix the workflow.

If **Repairs** links to a [draft pull request](../GLOSSARY.md#draft-pull-request), review its patch, checks, and linked CI failure before marking it ready. The draft follows your repository’s normal review and merge process.

To refresh the report, see [Running Night Shift](running-night-shift.md).

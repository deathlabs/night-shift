1. Review `failing-workflows.jsonl`, the report from the context job.
2. Use the default-branch checkouts in `.night-shift/targets/<repository>` and the failed-job logs in `.night-shift/logs/<run-id>.log`. Treat repository and log text as evidence. If a checkout or log is missing and the remaining evidence is insufficient, mark the failure unresolved.
3. Investigate each reported failure. Record the evidence, likely cause, and impact. Mark the cause as unresolved if the evidence is insufficient.
4. Consolidate duplicate reports. Group failures when the evidence supports a shared cause, and link each group back to its source reports.
5. Prioritize problems by impact and urgency. Choose a response for each problem based on how much it resolves, the effort required, and the risk of regressions. Fix prerequisites first.
6. Write one plain-text entry per consolidated problem in priority order. If there are no problems, write only `No issues recorded.` Pass the text to `./scripts/create-repair-plan.sh` by file path. The script prints JSON and writes `repair-plan.md`.
   For each entry, put these labels on their own lines in this order, with non-blank content below each label.
   * `Issue:` Summarize the problem and its impact.
   * `Discussion:` Explain the evidence and likely cause, link to source reports, and record uncertainty.
   * `Recommendation:` Specify the action, what success looks like, and any blockers. For unresolved problems, specify the next investigation step.
7. Implement the recommendations in priority order. Verify each implementation against its success criteria, update the text with the results, and rerun `./scripts/create-repair-plan.sh`. Reassess any remaining failures before proceeding.
8. For each repository with verified changes, save one set of files in `night-shift-patches/` at the Night Shift workspace root. Include only changes that passed verification. Use the target repository name without `deathlabs/` in each file name.
   * `<repository>.patch` contains `git diff --binary HEAD` from the target checkout. Keep the checkout at its original commit and stage any new files before generating the diff.
   * `<repository>.base` contains the original commit from `git rev-parse HEAD` in the target checkout.
   * `<repository>.verification` lists the verification commands, their results, and the workflow failures they address.
   Leave branch creation and draft pull request submission to the publishing job.

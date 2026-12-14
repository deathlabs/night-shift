1. Review open issues in the `night-shift` repository that were submitted by the `night-shift-writer` bot. Issues in this repository represent challenges you encountered before and you may encounter again shortly. They are specific to the `night-shift`'s capabilities, not the projects the `night-shift` is being used to support. If you find evidence later suggesting these issues are still applicable, add a short comment to support your claim. Otherwise, close the issues that no longer appear to be valid at the end of this session.
2. Pick two repositories from `failing-workflows.jsonl`. 
3. Review the open issues, open pull requests, code (in the default branch), and failing workflows in the repositories you selected. For every problem you discover:
  * If there is an existing issue for it, insert any additional details that aren't already captured in the issue. Otherwise, create an issue for it. 
  * If there is an existing pull request for it, determine if anything in the pull request needs to be added, modified, or removed to help resolve the problem. Otherwise, propose a solution via pull request. Make sure the pull request links to related issues.  
4. If you encounter any issues during this run, create an issue in the `night-shift` repository.
5. Record each event once as it happens with `./scripts/record-activity.sh TYPE VALUE`. Have subagents use its absolute path to record their own activity.
   * Use `repository_selected` with `owner/repo` and `skill_used` with the skill name.
   * After a successful GitHub change, use `issue_created`, `issue_closed`, `issue_commented`, or `pr_opened` with the issue, comment, or pull request URL.

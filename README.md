# `night-shift`
Night Shift is a meta-harness for keeping [deathlabs](https://github.com/deathlabs) alive and secure. It combines Codex with cyberphor's [agent files](https://github.com/cyberphor/agents) and [agent skills](https://github.com/cyberphor/skills) to resolve GitHub Action Workflow failures.

## Record maintainer time

Add one entry per measured workflow failure to [dashboard/maintainer-time.json](dashboard/maintainer-time.json) once the Night Shift-assisted pull request is ready for review. Record hands-on minutes, including time spent verifying and reworking the proposed changes. Count the fixes needed and list all applicable categories from `lint`, `formatting`, `sca`, `sast`, and `dast`.

```json
{
  "run_url": "https://github.com/deathlabs/example/actions/runs/123",
  "pr_url": "https://github.com/deathlabs/example/pull/45",
  "fix_count": 2,
  "categories": ["lint", "formatting"],
  "hands_on_minutes": 18.5
}
```

The next report build links the entry to the failed workflow and pull request in the public run history. Repeated sightings of the same failed workflow count once. The dashboard shows median time, savings, and case count for single-fix and multiple-fix cases within each category. The report tracks mixed-category cases separately.

## Capability measurements

Repository scan coverage counts completed scans of public, non-archived repositories. A repository scan completes when Night Shift can list its active workflows and check the latest completed run for each one on the default branch. The dashboard counts observations per discovery run, including repositories where it finds no failures.

To measure missed failures, independently check a repository's workflows using the same criteria and the run state at the time of the discovery scan. Add the result to [dashboard/discovery-audits.json](dashboard/discovery-audits.json). Use the scan's GitHub Actions run ID and discovery attempt. Include an empty list when the independently checked repository had no failures.

```json
{
  "run_id": 123,
  "discovery_attempt": 1,
  "repository": "deathlabs/example",
  "expected_failed_run_urls": ["https://github.com/deathlabs/example/actions/runs/456"]
}
```

[dashboard/proposal-checks.json](dashboard/proposal-checks.json) defines which GitHub Actions jobs or steps measure style, quality, and security for each repository. Use the workflow filename and the exact job and step display names. Omit `step` to use the whole job. Use an empty array for a category that does not apply. Each configured check must pass on the proposed commit for its category to pass. Proposals with no mapping are unassessed. Pending checks and missing results are counted separately.

Diagnosis accuracy and repair correctness use independent verdicts. The dashboard shows assessed and eligible counts for both. Post-merge CI shows how often the original failing workflow passed on the merge commit, alongside the number of merged repair workflows verified.

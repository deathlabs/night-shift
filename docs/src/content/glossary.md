# Glossary

## Benchmark

For time savings, the benchmark is the estimated time per fix. For a performance metric, it is the number of eligible observations.

## Composite action

A composite action bundles several steps into one reusable GitHub Actions step.

## Credited fix

A distinct fix whose pull request has merged and whose originally failing workflow passes on the merge commit. A fix counts once in one maintenance category.

Credit goes to the month when both conditions first hold. Reruns and revisions earn no extra credit.
If a pull request includes several categories, each receives an equal share of the overhead in its first credited month.

## Fix

A change that aims to restore a failing workflow's intended behavior by addressing the root cause. A pull request can contain multiple fixes. See [Credited fix](#credited-fix) for when a fix counts toward time saved.

## Judgement

Pass means the value meets or exceeds the standard. Fail means it falls short. None means the value is unavailable, including when a percentage has a zero benchmark.

## Measures of Effectiveness (MOE)

Measures that estimate how much maintenance time Night Shift saves developers each month. A fix counts once the pull request merges and the originally failing workflow passes on the merge commit.

## Measures of Performance (MOP)

Measures that show how reliably Night Shift finds workflow failures, identifies their causes, and proposes fixes that meet repository requirements. Percentages cover all reported runs.

## Performance calculations

Divide the successful count by the benchmark and multiply by 100. The dashboard rounds only the displayed percentage.
Under **Result**, the percentage appears beside the count it represents. For example, `50%` appears beside `4 of 8 workflows passed`. Empty results mean there were no eligible observations. Unknown counts mean the available data could not establish the number of eligible or successful observations, so the percentage is unavailable.

| Metric | Successful count | Benchmark |
| --- | --- | --- |
| Workflow failure detection coverage | Verified failures found | Independently verified failures |
| Workflow failure detection precision | Correct reports | Assessed reports |
| Root cause identification accuracy | Correct diagnoses | Assessed diagnoses |
| Style compliance | Proposals passing every applicable style check | Proposals subject to style checks |
| Quality compliance | Proposals passing every applicable quality check | Proposals subject to quality checks |
| Security compliance | Proposals passing every applicable security check | Proposals subject to security checks |
| Root cause resolution rate | Fixes that completely resolve the cause | Assessed fixes |
| Post-merge workflow success rate | Originally failing workflows that pass on the merge commit | Originally failing workflows with verified post-merge results |
| End-to-end fix success rate | Verified failures found, correctly diagnosed, and resolved with compliant pull requests | Independently verified eligible failures |

A pending or missing required check counts toward the benchmark. A check marked inapplicable does not.
When an audit cannot identify which failures with fixes were verified, the end-to-end result is unavailable.

## Standard

The target for a metric. Official standards are stored with the project. Dashboard visitors may adjust their local standards, which are saved in their browser.

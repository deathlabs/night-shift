## Purpose

* Reduce the maintenance burden associated with the number of projects under the `deathlabs` GitHub organization

## Desired Outcomes

* Developers spend less time doing routine maintenance tasks like removing lint, formatting code, updating dependencies, and/or addressing vulnerabilities

## Capabilities

* Dynamically find failing GitHub Actions Workflows within the `deathlabs` GitHub organization
* Accurately identify the root cause of a failing GitHub Actions Workflow
* Produce software that align's with `deathlabs`'s style, quality, and security requirements 
* Propose changes that address the root cause of a failing GitHub Actions Workflow completely

## Success Criteria

### Measures of Effectiveness (MOE)

Estimate the manual work Night Shift completes on behalf of maintainers each calendar month. The estimates use fixed benchmarks and require no measurement of actual maintainer time.

**Crediting completed fixes**

* Credit a fix only after its pull request merges and the originally failing workflow passes on the merge commit. Assign credit to the month in which both conditions are first satisfied.
* Count each distinct fix once in one maintenance category. Repeated scans, workflow reruns, and revisions to the same pull request do not earn additional credit.
* Add 20 minutes of overhead once per credited pull request for cloning the repository, creating a branch, and submitting the pull request. Exclude time spent identifying fixes, testing fixes, and committing changes.
* Divide the overhead equally among the distinct categories represented by credited fixes in that pull request, regardless of the number of fixes in each category. Include each share in its category total. Keep fractional minutes until reporting so the shares sum to 20 minutes.

**Monthly evaluation**

Compare each category’s estimated minutes saved with its monthly standard. Compare the total minutes saved with the sum of the five category standards. Record Pass when the estimate meets or exceeds the applicable standard and Fail otherwise. A category with no credited fixes contributes zero minutes.

| Metric                                                                     | Eval                                                                                                                             | Benchmark                     | Standard                            |
| -------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- | ----------------------------- | ----------------------------------- |
| Total maintainer time saved                                                | Sum the estimated maintainer time saved across all five maintenance categories for the month.                                    | Sum of all category standards | 4 hours, 30 minutes saved per month |
| Maintainer time saved on lint fixes                                        | Multiply the number of credited lint fixes for the month by the benchmark and add the overhead allocated to this category.       | 5 minutes per fix             | 1 hour saved per month              |
| Maintainer time saved on formatting fixes                                  | Multiply the number of credited formatting fixes for the month by the benchmark and add the overhead allocated to this category. | 5 minutes per fix             | 30 minutes saved per month          |
| Maintainer time saved on Software Composition Analysis (SCA) fixes         | Multiply the number of credited SCA fixes for the month by the benchmark and add the overhead allocated to this category.        | 30 minutes per fix            | 1 hour saved per month              |
| Maintainer time saved on Static Application Security Testing (SAST) fixes  | Multiply the number of credited SAST fixes for the month by the benchmark and add the overhead allocated to this category.       | 30 minutes per fix            | 1 hour saved per month              |
| Maintainer time saved on Dynamic Application Security Testing (DAST) fixes | Multiply the number of credited DAST fixes for the month by the benchmark and add the overhead allocated to this category.       | 30 minutes per fix            | 1 hour saved per month              |

**Example month**

Four qualifying pull requests contain eight fixes. Each pull request in this example covers a single category.

| Pull Request | Credited Fixes   | Fix Time | Overhead | Estimated Time Saved |
| ------------ | ---------------- | -------- | -------- | -------------------- |
| #1           | 3 lint fixes     | 15 min   | 20 min   | 35 min               |
| #2           | 2 lint fixes     | 10 min   | 20 min   | 30 min               |
| #3           | 1 formatting fix | 5 min    | 20 min   | 25 min               |
| #4           | 2 SCA fixes      | 60 min   | 20 min   | 80 min               |
| Total        | 8 fixes          | 90 min   | 80 min   | 170 min              |

Lint saves 65 minutes and passes its 60-minute standard. Formatting saves 25 minutes and falls short of its 30-minute standard. SCA saves 80 minutes and passes its 60-minute standard. SAST and DAST each save zero minutes and fail their standards. The total of 2 hours, 50 minutes falls short of the 4-hour, 30-minute monthly standard.

**Example pull request spanning two categories**

A separate pull request contains one lint fix and one SCA fix. Each category receives half of the 20-minute overhead.

| Category | Fix Time | Allocated Overhead | Estimated Time Saved |
| -------- | -------- | ------------------ | -------------------- |
| Lint     | 5 min    | 10 min             | 15 min               |
| SCA      | 30 min   | 10 min             | 40 min               |
| Total    | 35 min   | 20 min             | 55 min               |

### Measures of Performance (MOP)

For each metric, count successes only within the group defined by the benchmark. Report the number of successes, the benchmark count, and the percentage. Compare the unrounded percentage with the standard. Record Pass when the percentage meets or exceeds the standard and Fail otherwise. If the benchmark count is zero, report the result as unavailable and the judgement as None.

| Metric                               | Eval                                                                                                                                                                                          | Benchmark                                                                     | Standard     |
| ------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- | ------------ |
| Repository scan coverage             | Divide the number of successfully scanned repositories by the benchmark and multiply by 100.                                                                                                  | Total number of eligible repositories                                         | 100%         |
| Workflow failure detection coverage  | Divide the number of independently verified workflow failures Night Shift discovered by the benchmark and multiply by 100.                                                                    | Total number of independently verified workflow failures                      | At least 95% |
| Workflow failure detection precision | Divide the number of assessed reports that correctly identified a workflow failure by the benchmark and multiply by 100.                                                                      | Total number of workflow failure reports assessed                             | At least 95% |
| Root cause identification accuracy   | Divide the number of assessed diagnoses that correctly identified the root cause by the benchmark and multiply by 100.                                                                        | Total number of assessed diagnoses                                            | At least 90% |
| Style compliance                     | Divide the number of proposed pull requests passing all applicable style checks by the benchmark and multiply by 100.                                                                         | Total number of proposed pull requests subject to style checks                | 100%         |
| Quality compliance                   | Divide the number of proposed pull requests passing all applicable quality checks by the benchmark and multiply by 100.                                                                       | Total number of proposed pull requests subject to quality checks              | 100%         |
| Security compliance                  | Divide the number of proposed pull requests passing all applicable security checks by the benchmark and multiply by 100.                                                                      | Total number of proposed pull requests subject to security checks             | 100%         |
| Root cause resolution rate           | Divide the number of assessed repairs that completely address the root cause by the benchmark and multiply by 100.                                                                            | Total number of assessed repairs                                              | At least 90% |
| Post-merge workflow success rate     | Divide the number of originally failing workflows that pass on the merge commit by the benchmark and multiply by 100.                                                                         | Total number of originally failing workflows with verified post-merge results | At least 95% |
| End-to-end repair success rate       | Divide the number of eligible workflow failures that Night Shift discovered, correctly diagnosed, and completely resolved with a compliant pull request by the benchmark and multiply by 100. | Total number of independently verified eligible workflow failures             | At least 80% |

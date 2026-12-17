# `night-shift`
Night Shift is a meta-harness for keeping [deathlabs](https://github.com/deathlabs) alive and secure. It combines Codex with cyberphor's [agent files](https://github.com/cyberphor/agents) and [agent skills](https://github.com/cyberphor/skills) to resolve GitHub Action Workflow failures.

## Preview the dashboard

Run `make preview` from the repository root with Make, curl, jq, Python 3 and Rust installed through rustup. The first build installs the WebAssembly target and matching wasm-bindgen CLI. Open [the local dashboard](http://127.0.0.1:8000) and press Ctrl+C in the terminal to stop the server.

Each preview downloads the [published report](https://deathlabs.github.io/night-shift/data/index.json) unless `dashboard/data/index.json` exists or you specify a file. Use `make preview REPORT=/path/to/index.json PORT=8080` to inspect a downloaded report, or `make preview REPORT=dashboard/target/report/index.json` to reuse the last download. Run `make build` to generate the site in `dashboard/target/preview` without starting a server.

## How the dashboard gets its data

The Night Shift workflow combines the current measurement and evaluation with saved history and refreshed pull request outcomes. It passes the resulting report to the same `make build` target for GitHub Pages and branch previews.

Select a UTC month to see estimated savings. Night Shift records a public ID and category for each maintenance fix it proposes. A fix earns credit once per pull request when the pull request merges and the original workflow passes on the merge commit. Lint and formatting fixes earn five minutes each. SCA, SAST and DAST fixes earn 30 minutes each. Each pull request adds 20 minutes divided equally among credited categories, with each share assigned to the first month that category qualifies.

The dashboard uses fixed benchmarks, so maintainers do not need to log time. Performance rates cover all reported runs. A rate with no eligible observations appears as unavailable.

## Recheck historical repairs

Run `make backfill` to verify public pull requests that `night-shift-writer[bot]` opened before December 15, 2026. Then run `make preview`. The script uses the public GitHub API. An incomplete search or a failed request leaves the previous snapshot in place.

[The review file](dashboard/historical-fixes.json) links each merged pull request to an earlier failure on its base branch. For the three credited pull requests, the linked issues identify the original failures. For the four unsuccessful repairs, the review uses the preceding failed CI run on the base branch. The script checks that the workflow ID matches the push run on the merge commit.

The review counts each affected package upgrade once per pull request. It groups repeated Ruff corrections by the change required across files. The original issues and diffs provide the evidence for [Swordfish](https://github.com/deathlabs/swordfish/pull/12), [Kaiju](https://github.com/deathlabs/kaiju/pull/12) and [Dolores](https://github.com/deathlabs/dolores/pull/12). To revise a classification, edit the review file and rerun `make backfill`.

Local and GitHub Actions builds include [the verified snapshot](dashboard/historical-repairs.json). Historical repairs contribute to monthly savings and post-merge results. They add no synthetic scans or diagnoses. A structured proposal with recorded fixes takes precedence over the same historical pull request.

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

Diagnosis accuracy and repair correctness use independent verdicts. Post-merge success counts verified outcomes for originally failing workflows on the merge commit.

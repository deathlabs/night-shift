# Updating the Workflow

## Updating an Action

### Updating the Action Version

If you need to update an action version, start with the `uses:` entry in the affected job. Night Shift pins each external action to a full commit SHA so GitHub Actions runs the same revision until you update it. The version comment identifies the release associated with that SHA.

The **Fix** job gets agent files and skills from pinned releases. It downloads `agents.tar.gz` from `cyberphor/agents` and extracts it into `.codex/agents`. It downloads `skills.tar.gz` from `cyberphor/skills` and extracts it into `.agents/skills`. To update either pin, review the release, then update its tag and asset name together with this workflow. Confirm the release archive has the directory layout the consumer expects.

### Recording Agent and Skill Activity

The **Fix** job keeps Codex session files in a run-specific `CODEX_HOME`. After Codex exits, `scripts/collect-codex-activity.sh` counts child sessions, skill-file references, and tool calls. The activity data records aggregate counts and tool and skill names.

The activity artifact passes to **Measure** and becomes run-level activity data. Subagent counts represent child sessions observed in the transcript. Skill counts deduplicate each skill by agent thread and represent observed reads. Tool counts include each recorded invocation and deduplicate repeated call IDs across resumed transcripts.

A forked subagent transcript begins with a copy of its parent's history. The collector gives each call ID to the first thread that has it, parents before subagents, so inherited calls and skill reads are not credited to the child. The `inner_tools` counts list the tools that Codex's `exec` wrapper calls as `tools.<name>(...)`, because `exec` is recorded as one invocation however many tools it runs. The `agents` data has a `main` entry for threads that no one spawned, and each entry has its own `tools` and `inner_tools`.

Token usage comes from each thread's `token_usage_record`. The older `token_count` totals in a forked subagent include its parent's context, so the collector uses them only when no record exists. Cost is computed per thread from `config/pricing.json`, with cached input priced separately. It is `null` for a model that file does not list, and it ignores long-context, Fast, and Batch rates, so treat it as a floor. Update the pricing file when OpenAI changes rates or the model in `.github/.codex/config.toml` changes. The parser depends on Codex session JSONL fields, so verify it when updating the pinned Codex Action.

If the job calls a [composite action](../glossary.md#composite-action), check its `action.yml` under `runs.steps` to find the dependency. If an external composite action brings in the dependency, update the composite action’s pin to a release that includes the change you need.

Review the replacement’s release notes and `action.yml` for changes to its inputs, outputs, or runtime. Update the SHA and version comment wherever the affected workflows use that pin. Then run the affected jobs and check that they still produce the expected results. If a warning prompted the update, check the new run’s annotations to confirm it’s gone.

**Example**

The **Report** job builds and uploads the dashboard. If GitHub Actions shows a warning in that job that `actions/upload-artifact` targets Node.js 20, check the `actions/upload-pages-artifact` dependency in the dashboard action. Update the Pages upload action to a release that uses a Node.js 24 uploader. If GitHub Actions also flags `actions/configure-pages` or `actions/deploy-pages` in the **Visualize** job, update those pins to releases that declare `runs.using: node24`.

Once the changes reach the default branch, run **Update Docs**. Confirm that **Report** uploads the dashboard, **Visualize** publishes it, and the warnings are gone from both jobs’ annotations.

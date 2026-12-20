# Evaluating the Night Shift

The **Evaluate** job checks whether fix attempts meet the task requirements and records CI results for proposed fixes. When available, a separate read-only Codex evaluation uses workflow logs, pull request diffs, and CI checks to judge whether the diagnosis is accurate and the fix addresses the cause. Cases with insufficient evidence can remain unassessed. The workflow publishes the measured checks even when the independent evaluation is unavailable.

The **Fix** and **Evaluate** jobs use the model (`gpt-6.2-sol`) and reasoning effort (`medium`) pinned in `.github/.codex/config.toml`. Keeping both settings fixed makes results easier to compare across runs. If diagnosis or fix quality drops on comparable cases after a Night Shift change, maintainers can investigate a possible regression without a change in the model or reasoning effort also affecting the comparison.

See the [success criteria](success-criteria.md) for how Night Shift measures performance and credits completed fixes.

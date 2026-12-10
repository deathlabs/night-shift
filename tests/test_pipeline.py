"""Test planning and summary mode boundaries."""

# Standard library imports.
import tempfile
import unittest
from contextlib import nullcontext
from pathlib import Path
from unittest.mock import Mock, patch

# Local imports.
from night_shift.config import Config
from night_shift.pipeline import (
    collect,
    finish,
    issue_window,
    plan_targets,
    prior_patch,
    write_json,
)


def failure(
    repository: str, category: str = "lint", signature: str = "ruff:F401"
) -> dict:
    return {
        "repository": repository,
        "workflow": "CI",
        "job": "Lint",
        "category": category,
        "signature": signature,
        "base_sha": "a" * 40,
        "evidence": ["Ruff F401"],
    }


class PipelineTests(unittest.TestCase):
    def setUp(self) -> None:
        policy = {
            "categories": ["lint", "format"],
            "paths": ["src/*.py"],
            "checks": [["ruff", "check"]],
            "reuse_group": "python",
        }
        self.config = Config(
            ["deathlabs"],
            [],
            False,
            {},
            {f"deathlabs/{name}": policy for name in ("alpha", "beta", "gamma")},
        )

    def test_only_matching_eligible_repositories_share_one_proposal(self) -> None:
        report = {
            "mode": "draft",
            "failures": [
                failure("deathlabs/alpha"),
                failure("deathlabs/beta"),
                failure("deathlabs/gamma", category="dast"),
                failure("deathlabs/outside-pilot"),
            ],
            "errors": [],
        }
        targets, groups = plan_targets(report, self.config)
        self.assertEqual(len(groups), 1)
        self.assertEqual(len(targets), 2)
        self.assertEqual(
            {item["source"] for item in targets.values()}, set(groups.values())
        )

    def test_empty_signatures_do_not_share_proposals(self) -> None:
        report = {
            "mode": "draft",
            "failures": [
                failure("deathlabs/alpha", signature=""),
                failure("deathlabs/beta", signature=""),
            ],
            "errors": [],
        }
        self.assertEqual(len(plan_targets(report, self.config)[1]), 2)
        report["mode"] = "report"
        self.assertEqual(plan_targets(report, self.config), ({}, {}))

    def test_date_uses_original_actions_run_time_in_utc(self) -> None:
        client = Mock()
        client.request.return_value = {"created_at": "2026-12-09T23:00:00-05:00"}
        self.assertEqual(
            issue_window(client, "deathlabs/night-shift", "1"), "2026-12-10"
        )

    def test_reuse_requires_a_successful_run_of_the_same_workflow(self) -> None:
        current = {
            "mode": "draft",
            "failures": [failure("deathlabs/beta")],
            "errors": [],
        }
        targets, _ = plan_targets(current, self.config)
        target = next(iter(targets.values()))
        history = [
            {
                "repairs": [
                    {
                        "scope": target["scope"],
                        "status": "created",
                        "repository": "deathlabs/alpha",
                        "pr_number": 17,
                        "workflow_id": 41,
                    }
                ]
            }
        ]
        pr = {"merged": True, "merge_commit_sha": "b" * 40, "base": {"ref": "main"}}
        unrelated = {"workflow_id": 42, "conclusion": "success", "event": "push"}
        expected = {"workflow_id": 41, "conclusion": "success", "event": "push"}
        client = Mock()
        client.request.side_effect = [
            pr,
            {"workflow_runs": [unrelated]},
            pr,
            {"workflow_runs": [expected]},
        ]
        client.paginate.return_value = [
            {
                "filename": "src/main.py",
                "status": "modified",
                "patch": "@@ -1 +1 @@\n-old\n+new",
            }
        ]
        with (
            patch(
                "night_shift.pipeline.repository_token",
                return_value=nullcontext("token"),
            ),
            patch("night_shift.pipeline.GitHub", return_value=client),
        ):
            self.assertIsNone(prior_patch(target, history, self.config))
            candidate = prior_patch(target, history, self.config)
        self.assertIn(b"diff --git a/src/main.py b/src/main.py", candidate)

    def test_dry_run_writes_summary_without_publishing_issue(self) -> None:
        with tempfile.TemporaryDirectory() as scratch:
            directory = Path(scratch)
            write_json(
                directory / "report.json",
                {
                    "mode": "dry-run",
                    "window": "2026-12-10",
                    "failures": [],
                    "errors": [],
                    "trends": [],
                    "repositories_checked": 4,
                    "private_failures": 0,
                },
            )
            write_json(directory / "targets.json", {})
            summary = directory / "summary.md"
            with (
                patch("night_shift.pipeline.publish_daily") as publish,
                patch.dict("os.environ", {"GITHUB_STEP_SUMMARY": str(summary)}),
                patch("builtins.print"),
            ):
                finish(
                    directory,
                    directory / "findings.json",
                    directory / "verified",
                    directory / "published.json",
                )
            publish.assert_not_called()
            self.assertIn("Planned updates", summary.read_text(encoding="utf-8"))

    def test_collection_reports_whether_discovery_failed(self) -> None:
        cases = (
            (0, ["Reader GitHub App installation lookup failed."], "Discovery failed"),
            (2, ["Repository CI scan failed (HTTP 403)."], "Partial coverage"),
            (0, [], "No eligible repositories"),
            (2, [], "Complete"),
        )
        for count, errors, status in cases:
            with self.subTest(status=status), tempfile.TemporaryDirectory() as scratch:
                directory = Path(scratch)
                summary = directory / "summary.md"
                outputs = directory / "outputs"
                environment = {
                    "GH_TOKEN": "token",
                    "GITHUB_REPOSITORY": "deathlabs/night-shift",
                    "GITHUB_RUN_ID": "1",
                    "GITHUB_STEP_SUMMARY": str(summary),
                    "GITHUB_OUTPUT": str(outputs),
                }
                discovery = {
                    "repositories_checked": count,
                    "failures": [],
                    "errors": errors,
                    "warnings": [],
                }
                with (
                    patch.dict("os.environ", environment),
                    patch(
                        "night_shift.pipeline.issue_window", return_value="2026-12-10"
                    ),
                    patch("night_shift.pipeline.load_history", return_value=[]),
                    patch("night_shift.pipeline.discover", return_value=discovery),
                    patch(
                        "night_shift.pipeline.publish_daily", return_value="issue"
                    ) as publish,
                    patch("builtins.print"),
                ):
                    collect(self.config, directory, "report")
                    finish(
                        directory,
                        directory / "findings.json",
                        directory / "verified",
                        directory / "published.json",
                    )

                expected_failure = "true" if status == "Discovery failed" else "false"
                self.assertIn(
                    f"discovery_failed={expected_failure}",
                    outputs.read_text(encoding="utf-8").splitlines(),
                )
                publish.assert_called_once()
                self.assertEqual(publish.call_args.args[3]["discovery_status"], status)
                content = summary.read_text(encoding="utf-8")
                self.assertIn(f"Discovery status: {status}", content)
                self.assertIn("Subagent triage skipped", content)
                for error in errors:
                    self.assertIn(error, content)

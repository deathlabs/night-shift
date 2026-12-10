from __future__ import annotations

import unittest
from collections.abc import Iterator
from typing import Any

from night_shift.memory import find_trends, load_history, publish_daily


class FakeGitHub:
    def __init__(self) -> None:
        self.issues: list[dict[str, Any]] = []
        self.comments: dict[int, list[dict[str, Any]]] = {}
        self.calls: list[tuple[str, str, dict[str, Any] | None]] = []
        self.next_issue_number = 1
        self.next_comment_id = 1

    def paginate(
        self,
        path: str,
        *,
        query: dict[str, Any] | None = None,
        key: str | None = None,
    ) -> Iterator[dict[str, Any]]:
        if path.endswith("/issues"):
            return iter(self.issues.copy())
        issue_number = int(path.split("/")[-2])
        return iter(self.comments.get(issue_number, []).copy())

    def request(
        self,
        method: str,
        path: str,
        data: dict[str, Any] | None = None,
        *,
        query: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        self.calls.append((method, path, data))
        if path.endswith("/issues") and method == "POST":
            issue = {
                "number": self.next_issue_number,
                "title": data["title"],
                "body": data["body"],
                "html_url": f"https://github.com/acme/app/issues/{self.next_issue_number}",
                "user": {"login": "night-shift-bot"},
                "created_at": "2026-12-10T00:00:00Z",
            }
            self.next_issue_number += 1
            self.issues.append(issue)
            self.comments[issue["number"]] = []
            return issue
        if "/issues/comments/" in path and method == "PATCH":
            comment_id = int(path.rsplit("/", 1)[1])
            comment = next(
                comment
                for values in self.comments.values()
                for comment in values
                if comment["id"] == comment_id
            )
            comment["body"] = data["body"]
            return comment
        if "/comments" in path and method == "POST":
            issue_number = int(path.split("/")[-2])
            comment = {
                "id": self.next_comment_id,
                "body": data["body"],
                "user": {"login": "night-shift-bot"},
            }
            self.next_comment_id += 1
            self.comments[issue_number].append(comment)
            return comment
        if method == "PATCH":
            issue_number = int(path.rsplit("/", 1)[1])
            issue = next(item for item in self.issues if item["number"] == issue_number)
            issue["body"] = data["body"]
            return issue
        raise AssertionError(f"Unexpected request: {method} {path}")


class MemoryTests(unittest.TestCase):
    def test_publish_daily_updates_issue_and_merges_agent_findings(self) -> None:
        client = FakeGitHub()
        findings = [{"repository": "acme/app", "finding": "first"}]
        report = {"repositories_checked": 1, "failures": [], "repairs": []}

        issue_url = publish_daily(
            client,
            "acme/app",
            "2026-12-10",
            report,
            {
                "data-engineer": findings,
                "deployment-engineer": [
                    {"repository": "acme/app", "finding": "deployment"}
                ],
            },
            author="night-shift-bot",
        )
        client.issues[0]["body"] += "\nManual note."
        publish_daily(
            client,
            "acme/app",
            "2026-12-10",
            {**report, "repositories_checked": 2},
            {
                "data-engineer": [*findings, {"finding": "second"}],
                "deployment-engineer": [
                    {"repository": "acme/app", "finding": "deployment"}
                ],
            },
            author="night-shift-bot",
        )

        self.assertEqual(issue_url, "https://github.com/acme/app/issues/1")
        self.assertEqual(len(client.issues), 1)
        self.assertEqual(client.issues[0]["body"].count("night-shift:daily:"), 1)
        self.assertIn("Repositories checked: 2", client.issues[0]["body"])
        self.assertIn("Manual note.", client.issues[0]["body"])
        self.assertEqual(len(client.comments[1]), 2)
        self.assertIn("first", client.comments[1][0]["body"])
        self.assertIn("second", client.comments[1][0]["body"])
        self.assertIn("deployment", client.comments[1][1]["body"])
        self.assertEqual(
            [
                call[1]
                for call in client.calls
                if call[0] == "PATCH" and "/comments/" in call[1]
            ],
            [
                "/repos/acme/app/issues/comments/1",
                "/repos/acme/app/issues/comments/2",
            ],
        )

    def test_load_history_requires_bot_authorship_and_stable_daily_marker(self) -> None:
        client = FakeGitHub()
        publish_daily(
            client,
            "acme/app",
            "2026-12-10",
            {
                "repositories_checked": 0,
                "failures": [],
                "repairs": [{"status": "merged"}],
            },
            {},
            author="night-shift-bot",
        )
        client.issues.append(
            {
                "number": 9,
                "title": "Night Shift 2026-12-09",
                "body": "<!-- night-shift:daily:2026-12-09 -->",
                "user": {"login": "human"},
            }
        )

        history = load_history(
            client, "acme/app", "2026-12-10", author="night-shift-bot"
        )

        self.assertEqual(len(history), 1)
        self.assertEqual(history[0]["window"], "2026-12-10")
        self.assertEqual(history[0]["repairs"], [{"status": "merged"}])

    def test_find_trends_requires_matching_stable_signature_across_repositories(
        self,
    ) -> None:
        failures = [
            {"repository": "acme/one", "category": "lint", "signature": "rule-x"},
            {"repository": "acme/two", "category": "sast", "signature": " RULE-X "},
            {"repository": "acme/three", "category": "lint"},
        ]

        trends = find_trends(failures, [])

        self.assertEqual(
            trends,
            [
                {
                    "signature": "rule-x",
                    "category": "lint",
                    "repositories": ["acme/one", "acme/two"],
                    "issue_urls": [],
                }
            ],
        )

    def test_find_trends_matches_prior_repositories_and_returns_issue_links(
        self,
    ) -> None:
        failures = [
            {"repository": "acme/current", "signature": "rule-x", "category": "sast"}
        ]
        history = [
            {
                "window": "2026-12-09",
                "issue_url": "https://github.com/acme/current/issues/1",
                "report": {
                    "failures": [{"repository": "acme/old", "signature": "rule-x"}]
                },
            }
        ]

        trends = find_trends(failures, history)

        self.assertEqual(trends[0]["repositories"], ["acme/current", "acme/old"])
        self.assertEqual(
            trends[0]["issue_urls"], ["https://github.com/acme/current/issues/1"]
        )

    def test_rerun_preserves_successful_pr_metadata_after_partial_failure(self) -> None:
        client = FakeGitHub()
        prior = {
            "candidate_id": "fix-1",
            "repository": "acme/app",
            "signature": "rule-x",
            "status": "merged",
            "pr_url": "https://github.com/acme/app/pull/7",
            "pr_number": 7,
        }
        publish_daily(
            client,
            "acme/app",
            "2026-12-10",
            {"repairs": [prior]},
            {},
            author="night-shift-bot",
        )
        publish_daily(
            client,
            "acme/app",
            "2026-12-10",
            {"repairs": [{**prior, "status": "failed", "pr_url": ""}]},
            {},
            author="night-shift-bot",
        )

        history = load_history(
            client, "acme/app", "2026-12-10", author="night-shift-bot"
        )

        self.assertEqual(history[0]["repairs"][0]["status"], "merged")
        self.assertEqual(
            history[0]["repairs"][0]["pr_url"],
            "https://github.com/acme/app/pull/7",
        )


if __name__ == "__main__":
    unittest.main()

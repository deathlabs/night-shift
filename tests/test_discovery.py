from __future__ import annotations

import io
import json
import unittest
import zipfile
from datetime import UTC, datetime, timedelta
from unittest.mock import Mock, patch
from urllib.error import HTTPError

from night_shift import discovery
from night_shift.github import GitHub, GitHubError, installation_token


class GitHubTests(unittest.TestCase):
    def test_http_error_does_not_expose_response_body(self) -> None:
        error = HTTPError(
            "https://api.github.com/secret",
            403,
            "Forbidden",
            {},
            io.BytesIO(b"installation token: do-not-print"),
        )
        with patch("night_shift.github._open", side_effect=error):
            with self.assertRaises(GitHubError) as raised:
                GitHub("never-return-this").request("GET", "/user")

        self.assertEqual(raised.exception.status, 403)
        self.assertNotIn("do-not-print", str(raised.exception))
        self.assertNotIn("never-return-this", str(raised.exception))

    def test_authorization_is_not_a_redirect_forwarded_header(self) -> None:
        captured = []

        def fail(request, **kwargs):
            captured.append(request)
            raise HTTPError(request.full_url, 403, "Forbidden", {}, io.BytesIO())

        with patch("night_shift.github._open", side_effect=fail):
            with self.assertRaises(GitHubError):
                GitHub("secret-token").download(
                    "/repos/acme/repo/actions/artifacts/1/zip",
                    max_bytes=1024,
                )

        request = captured[0]
        self.assertNotIn("Authorization", request.headers)
        self.assertEqual(
            request.unredirected_hdrs["Authorization"], "Bearer secret-token"
        )

    def test_pagination_rejects_external_next_link(self) -> None:
        self.assertRaises(
            GitHubError,
            GitHub._next_link,
            '<https://example.com/steal>; rel="next"',
            "https://api.github.com/repos/x/y",
        )

    def test_installation_error_identifies_the_failed_operation(self) -> None:
        cases = (
            ([], "installation lookup"),
            ([{"id": 7}], "installation token creation"),
        )
        for responses, operation in cases:
            with (
                self.subTest(operation=operation),
                patch("night_shift.github._app_jwt", return_value="token"),
                patch.object(
                    GitHub,
                    "request",
                    side_effect=[
                        *responses,
                        GitHubError("GitHub API returned HTTP 403", 403),
                    ],
                ),
                self.assertRaisesRegex(GitHubError, f"{operation} failed") as raised,
            ):
                installation_token(123, "private-key", "acme")
            self.assertEqual(raised.exception.status, 403)


class DiscoveryTests(unittest.TestCase):
    def test_generic_evidence_collection_skips_nonpublic_repositories_by_default(
        self,
    ) -> None:
        public = {"full_name": "acme/public", "visibility": "public"}
        private = {"full_name": "acme/private", "visibility": "private"}
        client = Mock()
        client.paginate.return_value = [public, private]
        with (
            patch.object(discovery, "installation_token", return_value="token"),
            patch.object(discovery, "GitHub", return_value=client),
            patch.object(discovery, "_discover_repository", return_value=[]),
            patch.object(discovery, "EvidenceCollector") as collector,
        ):
            collector.return_value.collect.return_value = []
            discovery.discover(
                1, "private-key", ["acme"], [], collect_triage_evidence=True
            )

        collector.return_value.collect.assert_called_once_with(
            client, "acme/public", []
        )

    def test_reports_failed_job_with_github_evidence_links(self) -> None:
        repository = {
            "full_name": "acme/service",
            "default_branch": "main",
            "visibility": "public",
        }
        run_url = "https://github.com/acme/service/actions/runs/7"
        run = {
            "id": 7,
            "status": "completed",
            "conclusion": "failure",
            "event": "push",
            "head_branch": "main",
            "head_repository": {"full_name": "acme/service"},
            "head_sha": "a" * 40,
            "html_url": run_url,
            "created_at": datetime.now(UTC).isoformat(),
        }
        client = Mock()
        client.paginate.side_effect = [
            iter([{"id": 5, "name": "CI", "state": "active"}]),
            iter([{"title": "F401: unused import"}]),
        ]
        client.request.side_effect = [
            {"workflow_runs": [run]},
            {
                "jobs": [
                    {
                        "conclusion": "failure",
                        "name": "Lint",
                        "html_url": f"{run_url}/job/9",
                        "check_run_url": "https://api.github.com/repos/acme/service/check-runs/9",
                    }
                ]
            },
        ]

        with patch.object(
            discovery, "_artifact_evidence", return_value=[("dast", ["zap:10021"])]
        ):
            [failure] = discovery._discover_repository(client, repository)

        self.assertEqual(failure["workflow_id"], 5)
        self.assertEqual(failure["run_url"], run_url)
        self.assertEqual(failure["job_url"], f"{run_url}/job/9")
        self.assertEqual(failure["category"], "lint")
        self.assertIn("annotation:python-lint:F401", failure["evidence"])
        self.assertNotIn("zap:10021", failure["evidence"])
        self.assertTrue(failure["signature"])

    def test_run_must_be_recent_trusted_and_from_repository_default_branch(
        self,
    ) -> None:
        repository = {"full_name": "acme/service"}
        run = {
            "status": "completed",
            "conclusion": "failure",
            "event": "push",
            "head_branch": "main",
            "head_repository": {"full_name": "acme/service"},
            "head_sha": "a" * 40,
            "id": 123,
            "created_at": datetime.now(UTC).isoformat(),
        }
        self.assertTrue(discovery._eligible_run(run, repository, "main"))
        self.assertFalse(
            discovery._eligible_run(
                {**run, "event": "pull_request"}, repository, "main"
            )
        )
        self.assertFalse(
            discovery._eligible_run(
                {
                    **run,
                    "created_at": (datetime.now(UTC) - timedelta(days=60)).isoformat(),
                },
                repository,
                "main",
            )
        )

    def test_zap_report_emits_only_identifiers_and_normalized_fields(self) -> None:
        report = {
            "site": [
                {
                    "@name": "https://internal.example/secret-path",
                    "alerts": [
                        {
                            "pluginid": "10021",
                            "riskdesc": "High (Medium)",
                            "confidence": "Medium",
                            "instances": [
                                {
                                    "uri": "https://internal.example/secret-path",
                                    "request": "raw",
                                }
                            ],
                        }
                    ],
                }
            ]
        }
        stream = io.BytesIO()
        with zipfile.ZipFile(stream, "w") as archive:
            archive.writestr("../../report.json", json.dumps(report))
        evidence = discovery._parse_archive(stream.getvalue(), "zap")
        self.assertEqual(
            evidence, ["zap:10021 severity=high confidence=medium count=1"]
        )
        self.assertNotIn("internal.example", " ".join(evidence))
        self.assertNotIn("raw", " ".join(evidence))

    def test_signature_requires_structured_finding_identifier(self) -> None:
        self.assertEqual(discovery._signature(["failed_job:lint"]), "")
        evidence = ["semgrep:python.lang.security.audit level=error"]
        self.assertEqual(
            discovery._signature(evidence),
            discovery._signature(list(reversed(evidence))),
        )
        lint_evidence = ["annotation:python-lint:F401"]
        self.assertTrue(discovery._signature(lint_evidence))

    def test_missing_reader_credentials_are_reported_without_accessing_github(
        self,
    ) -> None:
        with patch.object(discovery, "installation_token") as installation_token:
            result = discovery.discover("", "", ["acme"], [])
        installation_token.assert_not_called()
        self.assertEqual(result["repositories_checked"], 0)
        self.assertIn("NIGHT_SHIFT_READ_APP_ID", result["errors"][0])

    def test_repository_listing_error_revokes_token_and_omits_private_details(
        self,
    ) -> None:
        with (
            patch.object(discovery, "installation_token", return_value="token"),
            patch.object(discovery, "GitHub") as github,
        ):
            github.return_value.paginate.side_effect = discovery.GitHubError(
                "acme/private-project", 403
            )
            result = discovery.discover(1, "private-key", ["acme"], [])
        github.return_value.revoke.assert_called_once()
        self.assertEqual(result["repositories_checked"], 0)
        self.assertIn("repository listing failed (HTTP 403)", result["errors"][0])
        self.assertNotIn("private-project", result["errors"][0])

    def test_successful_latest_run_prevents_reporting_older_failure(self) -> None:
        now = datetime.now(UTC)
        runs = [
            {
                "id": 2,
                "status": "completed",
                "conclusion": "success",
                "event": "push",
                "head_branch": "main",
                "head_repository": {"full_name": "acme/service"},
                "head_sha": "b" * 40,
                "created_at": now.isoformat(),
                "run_attempt": 1,
            },
            {
                "id": 1,
                "status": "completed",
                "conclusion": "failure",
                "event": "push",
                "head_branch": "main",
                "head_repository": {"full_name": "acme/service"},
                "head_sha": "a" * 40,
                "created_at": (now - timedelta(hours=1)).isoformat(),
                "run_attempt": 1,
            },
        ]

        class FakeGitHub:
            def paginate(self, path: str, **kwargs: object):
                if path == "/installation/repositories":
                    yield {
                        "full_name": "acme/service",
                        "default_branch": "main",
                        "visibility": "private",
                    }
                if path.endswith("/actions/workflows"):
                    yield {"id": 5, "name": "CI lint", "state": "active"}

            def request(self, method: str, path: str, **kwargs: object):
                if path.endswith("/workflows/5/runs"):
                    return {"workflow_runs": runs}
                self.fail(f"Unexpected request: {path}")

            def revoke(self) -> None:
                return None

            def fail(self, message: str) -> None:
                raise AssertionError(message)

        with patch.object(discovery, "installation_token", return_value="token"):
            with patch.object(discovery, "GitHub", return_value=FakeGitHub()):
                result = discovery.discover(1, "private-key", ["acme"], [])

        self.assertEqual(result["repositories_checked"], 1)
        self.assertEqual(result["failures"], [])


if __name__ == "__main__":
    unittest.main()

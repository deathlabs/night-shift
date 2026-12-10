from __future__ import annotations

import io
import unittest
import zipfile
from unittest.mock import Mock

from night_shift.evidence import EvidenceCollector
from night_shift.github import GitHubError


def failure(**updates: object) -> dict:
    return {
        "repository": "acme/service",
        "run_id": 17,
        "run_attempt": 1,
        "run_url": "https://github.com/acme/service/actions/runs/17",
        "job_id": 29,
        "job_url": "https://github.com/acme/service/actions/runs/17/job/29",
        "failed_steps": ["Run checks"],
        **updates,
    }


def archive_with(member: str, content: bytes) -> bytes:
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr(member, content)
    return stream.getvalue()


class EvidenceCollectorTests(unittest.TestCase):
    def setUp(self) -> None:
        self.client = Mock()
        self.client.request.return_value = {
            "artifacts": [{"id": 3, "name": "opaque-upload-934", "size_in_bytes": 64}]
        }

    def test_collects_unknown_raw_artifact_and_job_log_with_provenance(self) -> None:
        self.client.download.side_effect = [
            b"build failed\nAPI_KEY=top-secret\nfinished",
            b"Starting: Run checks\nassertion failed\ncomplete job",
        ]

        records = EvidenceCollector().collect(self.client, "acme/service", [failure()])

        artifact, log = records
        self.assertEqual(artifact["kind"], "artifact")
        self.assertEqual(artifact["status"], "included")
        self.assertEqual(artifact["label"], "opaque-upload-934")
        self.assertEqual(
            artifact["source_url"],
            "https://github.com/acme/service/actions/runs/17/artifacts/3",
        )
        self.assertIn("build failed", artifact["text"])
        self.assertNotIn("top-secret", artifact["text"])
        self.assertEqual(log["kind"], "job_log")
        self.assertEqual(log["job_id"], 29)
        self.assertEqual(log["source_url"], failure()["job_url"])
        self.assertIn("assertion failed", log["text"])
        self.assertNotIn("complete job", log["text"])
        self.client.request.assert_called_once_with(
            "GET",
            "/repos/acme/service/actions/runs/17/artifacts",
            query={"per_page": 100},
        )
        self.assertEqual(
            self.client.download.call_args_list[0].args[0],
            "/repos/acme/service/actions/artifacts/3/zip",
        )
        self.assertEqual(
            self.client.download.call_args_list[1].args[0],
            "/repos/acme/service/actions/jobs/29/logs",
        )

    def test_reads_text_from_zip_without_trusting_member_path_or_name(self) -> None:
        payload = archive_with("../../strange.data", b"compiler error: no target")
        self.client.download.side_effect = [payload, b"test failed"]

        [artifact, _log] = EvidenceCollector().collect(
            self.client, "acme/service", [failure()]
        )

        self.assertEqual(artifact["status"], "included")
        self.assertIn("compiler error", artifact["text"])

    def test_large_generic_artifact_excerpt_keeps_diagnostics_from_the_tail(
        self,
    ) -> None:
        report = (
            "component inventory entry\n" * 4000
        ) + "VULNERABILITY: CVE-2026-12345"
        data = report.encode("utf-8")
        self.client.request.return_value = {
            "artifacts": [
                {
                    "id": 3,
                    "name": "cyclonedx-bundle",
                    "size_in_bytes": len(data),
                }
            ]
        }
        self.client.download.side_effect = [data, b"assertion failed"]

        [artifact, _log] = EvidenceCollector().collect(
            self.client, "acme/service", [failure()]
        )

        self.assertEqual(artifact["status"], "truncated")
        self.assertLessEqual(len(artifact["text"]), 8 * 1024)
        self.assertIn("VULNERABILITY: CVE-2026-12345", artifact["text"])

    def test_redacts_multiline_private_key_before_selecting_log_excerpt(self) -> None:
        self.client.request.return_value = {"artifacts": []}
        self.client.download.return_value = (
            b"Starting: Run checks\n"
            b"-----BEGIN PRIVATE KEY-----\n"
            b"private-material\n"
            b"-----END PRIVATE KEY-----\n"
            b'{"api_key": "json-secret", "OPENAI_API_KEY": "sk-proj-abcdefghijklmnopqrstuv"}\n'
            b'{"Authorization": "Bearer header-credential", "password": "multi word credential"}\n'
            b"assertion failed\ncomplete job\n"
        )

        [log] = EvidenceCollector().collect(self.client, "acme/service", [failure()])

        self.assertEqual(log["status"], "included")
        self.assertNotIn("private-material", log["text"])
        self.assertNotIn("json-secret", log["text"])
        self.assertNotIn("sk-proj-", log["text"])
        self.assertNotIn("header-credential", log["text"])
        self.assertNotIn("multi word credential", log["text"])
        self.assertIn("[REDACTED]", log["text"])

    def test_binary_payload_is_unreadable_and_nonlist_steps_are_safe(self) -> None:
        self.client.request.return_value = {"artifacts": []}
        self.client.download.return_value = b"error\x00binary"

        [log] = EvidenceCollector().collect(
            self.client,
            "acme/service",
            [failure(failed_steps={"name": "Run checks"})],
        )

        self.assertEqual(log["status"], "unreadable")
        self.assertNotIn("text", log)

    def test_artifact_names_are_ranked_by_overlap_with_failure_metadata(self) -> None:
        self.client.request.return_value = {
            "artifacts": [
                {"id": number, "name": f"build-{number}", "size_in_bytes": 4}
                for number in range(1, 12)
            ]
            + [{"id": 12, "name": "lint-report", "size_in_bytes": 4}]
        }
        self.client.download.return_value = b"lint error"

        records = EvidenceCollector().collect(
            self.client, "acme/service", [failure(job="Lint")]
        )

        artifact_records = [item for item in records if item["kind"] == "artifact"]
        self.assertEqual(artifact_records[0]["label"], "lint-report")
        self.assertTrue(any(item["kind"] == "job_log" for item in records))

    def test_malformed_artifact_list_is_unavailable_and_metadata_is_capped(
        self,
    ) -> None:
        self.client.request.return_value = {"artifacts": "malformed"}
        self.client.download.return_value = b"assertion failed"
        [artifact, log] = EvidenceCollector().collect(
            self.client, "acme/service", [failure()]
        )
        self.assertEqual(artifact["status"], "unavailable")
        self.assertEqual(log["kind"], "job_log")

        self.client.request.return_value = {
            "artifacts": [
                {"id": number, "name": f"expired-{number}", "expired": True}
                for number in range(1, 50)
            ]
        }
        records = EvidenceCollector().collect(self.client, "acme/service", [failure()])
        self.assertLessEqual(len(records), 100)
        self.assertTrue(any(item["status"] == "budget_exhausted" for item in records))
        self.assertTrue(any(item["kind"] == "job_log" for item in records))

    def test_reports_expired_oversized_and_download_failures(self) -> None:
        self.client.request.return_value = {
            "artifacts": [
                {"id": 1, "name": "expired", "expired": True},
                {"id": 2, "name": "too-large", "size_in_bytes": 2**21},
                {"id": 3, "name": "denied", "size_in_bytes": 5},
            ]
        }
        self.client.download.side_effect = GitHubError(
            "GitHub API returned HTTP 403", 403
        )

        records = EvidenceCollector().collect(
            self.client, "acme/service", [failure(job_id=None)]
        )

        self.assertEqual(
            [record["status"] for record in records],
            ["expired", "oversized", "unavailable"],
        )
        self.assertTrue(all("text" not in record for record in records))

    def test_rerun_artifacts_are_marked_run_level_and_not_downloaded(self) -> None:
        self.client.download.return_value = b"assertion failed"
        records = EvidenceCollector().collect(
            self.client,
            "acme/service",
            [failure(run_attempt=2)],
        )

        self.assertEqual(records[0]["status"], "unavailable")
        self.assertEqual(records[0]["source_url"], failure()["run_url"])
        self.assertEqual(records[0]["run_attempt"], 2)
        self.client.request.assert_not_called()
        self.client.download.assert_called_once_with(
            "/repos/acme/service/actions/jobs/29/logs", max_bytes=1024 * 1024
        )

    def test_invalid_repository_and_nonpositive_job_ids_are_ignored(self) -> None:
        self.client.download.return_value = b"text"
        collector = EvidenceCollector()
        self.assertEqual(collector.collect(self.client, "not-a-repo", [failure()]), [])
        records = collector.collect(self.client, "acme/service", [failure(job_id=0)])
        self.assertEqual(len(records), 1)
        self.assertEqual(records[0]["kind"], "artifact")
        self.client.download.assert_called_once_with(
            "/repos/acme/service/actions/artifacts/3/zip", max_bytes=1024 * 1024
        )


if __name__ == "__main__":
    unittest.main()

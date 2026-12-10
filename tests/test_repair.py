"""Boundary tests for local repair verification."""

from __future__ import annotations

import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

from night_shift.repair import publish, verify


class RepairTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.repository = self.root / "repository"
        self.repository.mkdir()
        self._git("init", "-q")
        self._git("config", "user.name", "Test")
        self._git("config", "user.email", "test@example.invalid")
        (self.repository / "example.py").write_text("bad = True\n", encoding="utf-8")
        self._git("add", "example.py")
        self._git("commit", "-qm", "base")
        self.sha = self._git("rev-parse", "HEAD").stdout.strip()
        self.failure = {
            "repository": "owner/project",
            "visibility": "public",
            "default_branch": "main",
            "base_sha": self.sha,
            "category": "lint",
            "signature": "lint finding",
            "evidence": ["ruff found bad assignment"],
        }
        self.policy = {"paths": ["*.py"], "checks": [["ruff", "check"]]}
        self.bin = self.root / "bin"
        self.bin.mkdir()
        checker = self.bin / "ruff"
        checker.write_text(
            "#!/usr/bin/env python3\n"
            "from pathlib import Path\n"
            "raise SystemExit(1 if 'bad = True' in Path('example.py').read_text() else 0)\n",
            encoding="utf-8",
        )
        checker.chmod(0o755)
        self.old_path = os.environ.get("PATH", "")
        os.environ["PATH"] = f"{self.bin}:{self.old_path}"
        self.patch = self.root / "change.patch"
        self._make_patch("bad = True\n", "good = False\n")

    def tearDown(self) -> None:
        os.environ["PATH"] = self.old_path
        self.temporary.cleanup()

    def _git(self, *arguments: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["git", *arguments],
            cwd=self.repository,
            check=True,
            text=True,
            capture_output=True,
        )

    def _make_patch(
        self, original: str, changed: str, path: str = "example.py"
    ) -> None:
        source = self.repository / path
        source.parent.mkdir(parents=True, exist_ok=True)
        tracked = (
            subprocess.run(
                ["git", "ls-files", "--error-unmatch", path],
                cwd=self.repository,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            ).returncode
            == 0
        )
        if tracked:
            self._git("checkout", "--", path)
        else:
            source.write_text(original, encoding="utf-8")
            self._git("add", path)
            self._git("commit", "-qm", "add fixture")
            self.sha = self._git("rev-parse", "HEAD").stdout.strip()
            self.failure["base_sha"] = self.sha
        source.write_text(changed, encoding="utf-8")
        diff = subprocess.run(
            ["git", "diff", "--", path],
            cwd=self.repository,
            check=True,
            text=True,
            stdout=subprocess.PIPE,
        )
        self.patch.write_text(diff.stdout, encoding="utf-8")
        self._git("checkout", "--", path)

    def _checkout(self, target: Path) -> None:
        subprocess.run(
            ["git", "clone", "-q", str(self.repository), str(target)], check=True
        )
        subprocess.run(["git", "checkout", "-q", self.sha], cwd=target, check=True)

    def test_verifies_only_when_a_base_failure_is_repaired(self) -> None:
        checkout = self.root / "checkout"
        self._checkout(checkout)

        result = verify(self.failure, self.policy, self.patch, checkout)

        self.assertEqual(result["status"], "verified")
        self.assertEqual(result["before"][0]["status"], "failed")
        self.assertEqual(result["after"][0]["status"], "passed")
        self.assertEqual(result["paths"], ["example.py"])

    def test_rejects_missing_path_allowlist_and_unapproved_commands(self) -> None:
        checkout = self.root / "checkout"
        self._checkout(checkout)

        missing_paths = verify(
            self.failure, {"checks": [["ruff", "check"]]}, self.patch, checkout
        )
        arbitrary = verify(
            self.failure,
            {"paths": ["*.py"], "checks": [["sh", "-c", "true"]]},
            self.patch,
            checkout,
        )

        self.assertEqual(missing_paths["status"], "invalid")
        self.assertEqual(arbitrary["status"], "invalid")

    def test_rejects_workflow_even_when_policy_allows_it(self) -> None:
        self._make_patch("name: old\n", "name: new\n", ".github/workflows/ci.yml")
        checkout = self.root / "checkout"
        self._checkout(checkout)
        policy = {"paths": [".github/workflows/**"], "checks": [["ruff", "check"]]}

        result = verify(self.failure, policy, self.patch, checkout)

        self.assertEqual(result["status"], "invalid")
        self.assertIn("workflow", result["reason"])

    def test_rejects_root_tool_configuration_even_when_policy_allows_it(self) -> None:
        self._make_patch(
            "[tool.ruff]\nline-length = 88\n",
            "[tool.ruff]\nline-length = 90\n",
            "pyproject.toml",
        )
        checkout = self.root / "checkout"
        self._checkout(checkout)
        policy = {"paths": ["pyproject.toml"], "checks": [["ruff", "check"]]}

        result = verify(self.failure, policy, self.patch, checkout)

        self.assertEqual(result["status"], "invalid")
        self.assertIn("configuration", result["reason"])

    def test_requires_post_patch_pass_and_pre_patch_failure(self) -> None:
        checkout = self.root / "checkout"
        self._checkout(checkout)
        self.patch.write_text("", encoding="utf-8")
        no_patch = verify(self.failure, self.policy, self.patch, checkout)
        self.assertEqual(no_patch["status"], "invalid")

        self._make_patch("bad = True\n", "still_bad = True\n")
        still_failing_checkout = self.root / "still-failing"
        self._checkout(still_failing_checkout)
        still_failing = verify(
            self.failure, self.policy, self.patch, still_failing_checkout
        )
        self.assertEqual(still_failing["status"], "failed")
        self.assertEqual(still_failing["after"][0]["status"], "failed")

    def test_gofmt_list_output_is_a_formatting_failure(self) -> None:
        self._make_patch(
            "package main\nfunc main( ){ }\n",
            "package main\nfunc main() {}\n",
            "example.go",
        )
        formatter = self.bin / "gofmt"
        formatter.write_text(
            "#!/usr/bin/env python3\n"
            "from pathlib import Path\n"
            "if 'main( ){ }' in Path('example.go').read_text(): print('example.go')\n",
            encoding="utf-8",
        )
        formatter.chmod(0o755)
        checkout = self.root / "checkout"
        self._checkout(checkout)
        failure = dict(self.failure, category="format")
        policy = {"paths": ["*.go"], "checks": [["gofmt", "-l", "."]]}

        result = verify(failure, policy, self.patch, checkout)

        self.assertEqual(result["status"], "verified")
        self.assertEqual(result["before"][0]["status"], "failed")
        self.assertEqual(result["after"][0]["status"], "passed")

    def test_publisher_recovers_a_matching_branch_without_an_existing_pr(self) -> None:
        self._git("apply", str(self.patch))
        self._git("add", "example.py")
        tree = self._git("write-tree").stdout.strip()
        self._git("reset", "--hard", self.sha)
        remote_branch = "b" * 40
        client = Mock()
        client.paginate.return_value = iter([])

        def request(method: str, path: str, data: dict | None = None) -> dict:
            if method == "POST":
                self.assertEqual(path, "/repos/owner/project/pulls")
                self.assertTrue(data["draft"])
                return {"draft": True, "number": 21}
            if path == "/repos/owner/project":
                return {"default_branch": "main"}
            if path.endswith("/commits/main"):
                return {"sha": self.sha}
            if "/git/ref/heads/" in path:
                return {"object": {"sha": remote_branch}}
            self.assertTrue(path.endswith(f"/git/commits/{remote_branch}"))
            return {"parents": [{"sha": self.sha}], "tree": {"sha": tree}}

        client.request.side_effect = request
        failure = dict(
            self.failure,
            workflow="CI",
            job="Lint",
            run_id=10,
            run_url="https://github.com/owner/project/actions/runs/10",
        )
        with (
            patch("night_shift.repair.GitHub", return_value=client),
            patch(
                "night_shift.repair.checkout",
                side_effect=lambda _failure, _token, directory: self._checkout(
                    directory
                ),
            ),
        ):
            result = publish(
                failure, self.policy, self.patch, self.root / "publish", "token"
            )

        self.assertEqual(result["status"], "created")
        self.assertEqual(result["pr_number"], 21)


if __name__ == "__main__":
    unittest.main()

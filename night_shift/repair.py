"""Stage, verify, and publish conservative lint or formatting repairs."""

from __future__ import annotations

import fnmatch
import hashlib
import os
import re
import subprocess
import tempfile
from pathlib import Path, PurePosixPath
from typing import Any
from urllib.parse import quote, urlsplit

from night_shift.github import GitHub, GitHubError

# Constants.
GITHUB_HOST = "github.com"
COMMAND_TIMEOUT = 120
CHECKS = {
    ("ruff", "check"),
    ("ruff", "format", "--check"),
    ("black", "--check"),
    ("isort", "--check-only"),
    ("flake8",),
    ("gofmt", "-l", "."),
}
SENSITIVE_CONFIG_NAMES = {
    ".pre-commit-config.yaml",
    ".pre-commit-config.yml",
    "pyproject.toml",
    "setup.cfg",
    "tox.ini",
    ".ruff.toml",
    "ruff.toml",
    ".flake8",
    ".isort.cfg",
    ".editorconfig",
}
SAFE_ENV_KEYS = ("PATH", "SYSTEMROOT", "WINDIR", "PATHEXT")


class RepairError(Exception):
    """Raised when a repair operation cannot safely continue."""


def _repository(failure: dict[str, Any]) -> str:
    repository = failure.get("repository")
    if not isinstance(repository, str) or not re.fullmatch(
        r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository
    ):
        raise RepairError("failure.repository must be an owner/repository name")
    if any(part in {".", ".."} for part in repository.split("/")):
        raise RepairError("failure.repository must be an owner/repository name")
    return repository


def _base_sha(failure: dict[str, Any]) -> str:
    sha = failure.get("base_sha")
    if not isinstance(sha, str) or not re.fullmatch(r"[0-9a-fA-F]{40}", sha):
        raise RepairError("failure.base_sha must be a full commit SHA")
    return sha.lower()


def _fresh_directory(directory: Path) -> None:
    directory = Path(directory)
    if directory.exists() and (not directory.is_dir() or any(directory.iterdir())):
        raise RepairError(f"checkout directory is not empty: {directory}")
    directory.mkdir(parents=True, exist_ok=True)


def _git_env(token: str | None = None, home: Path | None = None) -> dict[str, str]:
    environment = {key: os.environ[key] for key in SAFE_ENV_KEYS if key in os.environ}
    environment.update(
        {
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": os.devnull,
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_TEMPLATE_DIR": os.devnull,
            "GIT_CONFIG_COUNT": "1" if token else "0",
        }
    )
    if home is not None:
        environment["HOME"] = str(home)
        environment["XDG_CONFIG_HOME"] = str(home)
    if token:
        import base64

        encoded = base64.b64encode(f"x-access-token:{token}".encode()).decode("ascii")
        environment["GIT_CONFIG_KEY_0"] = "http.https://github.com/.extraheader"
        environment["GIT_CONFIG_VALUE_0"] = f"AUTHORIZATION: basic {encoded}"
    return environment


def _run_git(
    arguments: list[str],
    *,
    cwd: Path | None = None,
    token: str | None = None,
    home: Path | None = None,
    timeout: int = COMMAND_TIMEOUT,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *arguments],
        cwd=cwd,
        env=_git_env(token, home),
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=timeout,
        check=False,
    )


def _require_git(
    arguments: list[str], **kwargs: Any
) -> subprocess.CompletedProcess[str]:
    result = _run_git(arguments, **kwargs)
    if result.returncode:
        detail = result.stderr.strip().splitlines()
        raise RepairError(detail[-1] if detail else "git operation failed")
    return result


def checkout(failure: dict[str, Any], token: str, directory: Path) -> None:
    """Clone the exact failure base into an empty directory without saving credentials."""
    repository = _repository(failure)
    sha = _base_sha(failure)
    if not isinstance(token, str) or not token:
        raise RepairError("a scoped GitHub token is required")
    _fresh_directory(directory)
    url = f"https://{GITHUB_HOST}/{repository}.git"
    with tempfile.TemporaryDirectory(prefix="night-shift-git-home-") as home_name:
        home = Path(home_name)
        _require_git(["init", "--quiet", str(Path(directory).resolve())], home=home)
        _require_git(["remote", "add", "origin", url], cwd=directory, home=home)
        _require_git(
            ["fetch", "--depth=1", "--no-tags", "origin", sha],
            cwd=directory,
            token=token,
            home=home,
            timeout=COMMAND_TIMEOUT * 5,
        )
        _require_git(
            ["-c", "core.hooksPath=/dev/null", "checkout", "--detach", "FETCH_HEAD"],
            cwd=directory,
            home=home,
        )
    actual = _require_git(["rev-parse", "HEAD"], cwd=directory).stdout.strip().lower()
    if actual != sha:
        raise RepairError("GitHub returned a checkout different from failure.base_sha")
    remote = _require_git(["remote", "get-url", "origin"], cwd=directory).stdout.strip()
    if remote != url:
        raise RepairError("checkout remote is not the fixed HTTPS GitHub URL")


def _validate_policy(
    failure: dict[str, Any], policy: dict[str, Any]
) -> tuple[list[str], list[list[str]]]:
    category = str(failure.get("category", "")).lower()
    if category not in {"lint", "format", "formatting"}:
        raise RepairError("automatic repair is limited to lint and formatting failures")
    if not failure.get("evidence"):
        raise RepairError("failure evidence is required")
    patterns = policy.get("paths")
    if (
        not isinstance(patterns, list)
        or not patterns
        or any(not isinstance(item, str) or not item for item in patterns)
    ):
        raise RepairError(
            "policy.paths must be a non-empty list of allowlisted glob patterns"
        )
    commands = policy.get("checks")
    if not isinstance(commands, list) or not commands:
        raise RepairError(
            "policy.checks must be a non-empty list of lint or format commands"
        )
    normalized: list[list[str]] = []
    for command in commands:
        if not isinstance(command, list) or any(
            not isinstance(arg, str) or not arg for arg in command
        ):
            raise RepairError("each policy check must be a non-empty argv list")
        if tuple(command) not in CHECKS:
            raise RepairError("policy check is not an approved lint or format check")
        normalized.append(command)
    return patterns, normalized


def _patch_paths(patch: Path, directory: Path) -> list[str]:
    if not patch.is_file() or patch.is_symlink():
        raise RepairError("patch must be a regular file")
    if patch.stat().st_size > 2_000_000:
        raise RepairError("patch exceeds the 2 MB pilot limit")
    try:
        text = patch.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as exc:
        raise RepairError("patch must be readable UTF-8 text") from exc
    if not text or "GIT binary patch" in text or "Binary files " in text:
        raise RepairError("binary or empty patches are not accepted")
    # Mode changes, renames, copies, and submodule edits are outside this pilot.
    forbidden_headers = (
        "new file mode ",
        "deleted file mode ",
        "old mode ",
        "new mode ",
        "rename ",
        "copy ",
        "Subproject commit ",
    )
    if any(header in text for header in forbidden_headers):
        raise RepairError(
            "patch contains a file mode, rename, copy, or submodule change"
        )
    result = _run_git(["apply", "--numstat", str(Path(patch).resolve())])
    if result.returncode:
        raise RepairError("patch is not a valid git patch")
    paths: list[str] = []
    for line in result.stdout.splitlines():
        fields = line.split("\t", 2)
        if len(fields) != 3 or fields[0] == "-" or fields[1] == "-":
            raise RepairError("patch contains an unsupported or binary file change")
        path = fields[2]
        if path.startswith('"') or "\\" in path or any(ord(char) < 32 for char in path):
            raise RepairError("patch contains an ambiguous file path")
        pure_path = PurePosixPath(path)
        if pure_path.is_absolute() or any(
            part in {"", ".", ".."} for part in pure_path.parts
        ):
            raise RepairError("patch contains a path outside the checkout")
        if path == "/dev/null":
            raise RepairError("patch cannot create or delete files")
        paths.append(path)
    if not paths:
        raise RepairError("patch does not change any files")
    if len(paths) != len(set(paths)):
        raise RepairError("patch contains duplicate paths")
    return paths


def _path_allowed(path: str, patterns: list[str]) -> bool:
    if any(
        fnmatch.fnmatchcase(path, pattern) or PurePosixPath(path).match(pattern)
        for pattern in patterns
    ):
        return True
    return False


def _is_sensitive(path: str) -> bool:
    parts = PurePosixPath(path).parts
    if path.startswith((".github/workflows/", ".github/actions/")):
        return True
    if any(part in {"hook", "hooks"} for part in parts):
        return True
    return PurePosixPath(path).name in SENSITIVE_CONFIG_NAMES


def _validate_paths(paths: list[str], patterns: list[str]) -> None:
    for path in paths:
        if not _path_allowed(path, patterns):
            raise RepairError(f"patch path is outside policy.paths: {path}")
        if _is_sensitive(path):
            raise RepairError(
                f"patch changes a workflow, hook, or tool configuration file: {path}"
            )


def _check_environment(home: Path) -> dict[str, str]:
    environment = {key: os.environ[key] for key in SAFE_ENV_KEYS if key in os.environ}
    environment.update(
        {
            "HOME": str(home),
            "XDG_CONFIG_HOME": str(home),
            "CI": "1",
            "NO_COLOR": "1",
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": os.devnull,
        }
    )
    return environment


def _run_check(command: list[str], directory: Path, home: Path) -> dict[str, Any]:
    try:
        result = subprocess.run(
            command,
            cwd=directory,
            env=_check_environment(home),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            timeout=COMMAND_TIMEOUT,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return {
            "command": command,
            "status": "timeout",
            "output": "check exceeded timeout",
        }
    except OSError as exc:
        return {"command": command, "status": "error", "output": str(exc)}
    gofmt = tuple(command) == ("gofmt", "-l", ".")
    if result.returncode == 0:
        status = "failed" if gofmt and result.stdout.strip() else "passed"
    else:
        status = "failed" if result.returncode == 1 and not gofmt else "error"
    return {"command": command, "status": status, "output": result.stdout[-4000:]}


def _changed_paths(directory: Path) -> list[str]:
    result = _require_git(
        ["diff", "--no-ext-diff", "--no-textconv", "--name-status", "--no-renames"],
        cwd=directory,
    )
    paths: list[str] = []
    for line in result.stdout.splitlines():
        fields = line.split("\t", 1)
        if len(fields) != 2 or fields[0] != "M":
            raise RepairError("patch may only modify existing tracked files")
        paths.append(fields[1])
    raw = _require_git(
        ["diff", "--no-ext-diff", "--raw", "--no-renames"], cwd=directory
    ).stdout
    for line in raw.splitlines():
        if line.startswith(":"):
            fields = line.split()
            if len(fields) < 5 or fields[0][1:] != fields[1]:
                raise RepairError("patch changes file mode or file type")
    status = _require_git(
        ["status", "--porcelain", "--untracked-files=all"], cwd=directory
    ).stdout
    for line in status.splitlines():
        if line.startswith("??"):
            raise RepairError("verification created an untracked file")
        if line[0] != " ":
            raise RepairError("verification staged changes outside the patch")
    return paths


def _require_clean_checkout(directory: Path, base_sha: str) -> None:
    head = _require_git(["rev-parse", "HEAD"], cwd=directory).stdout.strip().lower()
    if head != base_sha:
        raise RepairError("checkout is not at failure.base_sha")
    status = _require_git(
        ["status", "--porcelain", "--untracked-files=all"], cwd=directory
    ).stdout
    if status:
        raise RepairError("checkout must be clean before verification")


def _require_clean_checkout_after_checks(directory: Path, base_sha: str) -> None:
    head = _require_git(["rev-parse", "HEAD"], cwd=directory).stdout.strip().lower()
    if head != base_sha:
        raise RepairError("verification check changed the local commit")
    status = _require_git(
        ["status", "--porcelain", "--untracked-files=all"], cwd=directory
    ).stdout
    if status:
        raise RepairError("verification check modified the checkout")


def verify(
    failure: dict[str, Any], policy: dict[str, Any], patch: Path, directory: Path
) -> dict[str, Any]:
    """Apply a safe lint or formatting patch and prove the configured checks pass."""
    try:
        patterns, commands = _validate_policy(failure, policy)
        _repository(failure)
        base_sha = _base_sha(failure)
        _require_clean_checkout(Path(directory), base_sha)
        paths = _patch_paths(Path(patch), Path(directory))
        _validate_paths(paths, patterns)
        checked = _run_git(
            ["apply", "--check", str(Path(patch).resolve())], cwd=directory
        )
        if checked.returncode:
            raise RepairError("patch does not apply cleanly to failure.base_sha")
        with tempfile.TemporaryDirectory(prefix="night-shift-check-home-") as home_name:
            home = Path(home_name)
            before = [
                _run_check(command, Path(directory), home) for command in commands
            ]
            _require_clean_checkout_after_checks(Path(directory), base_sha)
            if any(check["status"] not in {"failed", "passed"} for check in before):
                raise RepairError("a configured check could not run on the base")
            if not any(check["status"] == "failed" for check in before):
                raise RepairError(
                    "configured checks do not reproduce a pre-patch failure"
                )
            _require_git(
                ["-c", "core.hooksPath=/dev/null", "apply", str(Path(patch).resolve())],
                cwd=directory,
            )
            actual_paths = _changed_paths(Path(directory))
            if sorted(actual_paths) != sorted(paths):
                raise RepairError("applied patch changed unexpected files")
            diff = ["diff", "--no-ext-diff", "--no-textconv", "--binary", "HEAD", "--"]
            applied = _require_git(diff, cwd=directory).stdout
            after = [_run_check(command, Path(directory), home) for command in commands]
            actual_paths = _changed_paths(Path(directory))
            if (
                sorted(actual_paths) != sorted(paths)
                or _require_git(diff, cwd=directory).stdout != applied
            ):
                raise RepairError("verification checks altered the applied patch")
        if any(check["status"] != "passed" for check in after):
            return {
                "status": "failed",
                "reason": "one or more configured checks failed after the patch",
                "before": before,
                "after": after,
                "paths": paths,
            }
        return {"status": "verified", "before": before, "after": after, "paths": paths}
    except RepairError as exc:
        return {"status": "invalid", "reason": str(exc)}
    except (OSError, subprocess.SubprocessError) as exc:
        return {"status": "error", "reason": str(exc)}


def _fingerprint(failure: dict[str, Any]) -> str:
    digest = hashlib.sha256()
    signature = failure.get("signature")
    if not signature:
        signature = failure.get("base_sha", "")
    for value in (
        failure.get("repository", ""),
        failure.get("workflow", ""),
        failure.get("job", ""),
        failure.get("category", ""),
        signature,
    ):
        digest.update(str(value).encode("utf-8"))
        digest.update(b"\0")
    return digest.hexdigest()


def _current_default_sha(client: Any, repository: str, branch: str) -> str:
    encoded_branch = quote(branch, safe="")
    response = client.request("GET", f"/repos/{repository}/commits/{encoded_branch}")
    sha = response.get("sha") if isinstance(response, dict) else None
    if not isinstance(sha, str):
        raise RepairError("GitHub did not return the current default branch SHA")
    return sha.lower()


def _repair_pull_requests(
    client: GitHub, repository: str, owner: str, branch: str
) -> list[dict[str, Any]]:
    result = client.paginate(
        f"/repos/{repository}/pulls",
        query={"state": "all", "head": f"{owner}:{branch}"},
    )
    return [item for item in result if isinstance(item, dict)]


def _existing_ref(client: GitHub, path: str) -> str | None:
    """Return the existing bot branch SHA if the branch is present."""
    try:
        value = client.request("GET", path)
    except GitHubError as exc:
        if exc.status == 404:
            return None
        raise
    sha = value.get("object", {}).get("sha") if isinstance(value, dict) else None
    if not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise RepairError("GitHub did not return a valid repair branch SHA")
    return sha


def _run_url(failure: dict[str, Any], repository: str) -> str:
    run_id = failure.get("run_id")
    url = failure.get("run_url")
    if (
        not isinstance(run_id, (str, int))
        or not str(run_id).isdigit()
        or not isinstance(url, str)
    ):
        raise RepairError(
            "failure must include a valid GitHub Actions run URL and run ID"
        )
    parsed = urlsplit(url)
    expected_path = f"/{repository}/actions/runs/{run_id}"
    if (
        parsed.scheme != "https"
        or parsed.netloc != GITHUB_HOST
        or parsed.path != expected_path
        or parsed.username
        or parsed.password
    ):
        raise RepairError(
            "failure.run_url must link to this repository's GitHub Actions run"
        )
    return url


def _pull_request_result(
    status: str, pull_request: Any, branch: str, fingerprint: str
) -> dict[str, Any]:
    if not isinstance(pull_request, dict) or not isinstance(
        pull_request.get("number"), int
    ):
        raise RepairError("GitHub did not return a pull request number")
    return {
        "status": status,
        "url": pull_request.get("html_url"),
        "pr_number": pull_request["number"],
        "branch": branch,
        "fingerprint": fingerprint,
    }


def publish(
    failure: dict[str, Any],
    policy: dict[str, Any],
    patch: Path,
    directory: Path,
    token: str,
) -> dict[str, Any]:
    """Publish an already verified lint or format patch as a draft pull request."""
    try:
        patterns, _ = _validate_policy(failure, policy)
        repository = _repository(failure)
        base_sha = _base_sha(failure)
        run_url = _run_url(failure, repository)
        default_branch = failure.get("default_branch")
        if (
            not isinstance(default_branch, str)
            or not default_branch
            or default_branch.startswith("-")
        ):
            raise RepairError(
                "failure.default_branch is required for draft publication"
            )
        if not isinstance(token, str) or not token:
            raise RepairError("a scoped GitHub token is required")
        client = GitHub(token)
        metadata = client.request("GET", f"/repos/{repository}")
        if metadata.get("default_branch") != default_branch:
            return {"status": "stale"}
        current_sha = _current_default_sha(client, repository, default_branch)
        if current_sha != base_sha:
            return {"status": "stale", "base_sha": base_sha, "current_sha": current_sha}
        paths = _patch_paths(Path(patch), Path(directory))
        _validate_paths(paths, patterns)
        fingerprint = _fingerprint(failure)
        owner = repository.split("/", 1)[0]
        branch = f"night-shift/fix-{fingerprint[:16]}"
        marker = f"<!-- night-shift-fix:{fingerprint} -->"
        for pull_request in _repair_pull_requests(client, repository, owner, branch):
            body = str(pull_request.get("body", ""))
            head = pull_request.get("head", {})
            if marker in body or (isinstance(head, dict) and head.get("ref") == branch):
                status = (
                    "duplicate" if pull_request.get("state") == "open" else "closed"
                )
                return _pull_request_result(status, pull_request, branch, fingerprint)

        ref_path = f"/repos/{repository}/git/ref/heads/{quote(branch, safe='/')}"
        checkout(failure, token, Path(directory))
        checked = _run_git(
            ["apply", "--check", str(Path(patch).resolve())], cwd=directory
        )
        if checked.returncode:
            raise RepairError("patch does not apply cleanly to failure.base_sha")
        _require_git(
            ["-c", "core.hooksPath=/dev/null", "apply", str(Path(patch).resolve())],
            cwd=directory,
        )
        actual_paths = _changed_paths(Path(directory))
        if sorted(actual_paths) != sorted(paths):
            raise RepairError("applied patch changed unexpected files")

        with tempfile.TemporaryDirectory(
            prefix="night-shift-publish-home-"
        ) as home_name:
            home = Path(home_name)
            _require_git(
                ["config", "user.name", "Night Shift"], cwd=directory, home=home
            )
            _require_git(
                ["config", "user.email", "night-shift[bot]@users.noreply.github.com"],
                cwd=directory,
                home=home,
            )
            _require_git(["add", "--", *actual_paths], cwd=directory, home=home)
            _require_git(
                [
                    "-c",
                    "core.hooksPath=/dev/null",
                    "commit",
                    "-m",
                    f"Apply verified {failure['category']} fix",
                ],
                cwd=directory,
                home=home,
            )
            latest_sha = _current_default_sha(client, repository, default_branch)
            if latest_sha != base_sha:
                return {
                    "status": "stale",
                    "base_sha": base_sha,
                    "current_sha": latest_sha,
                }
            branch_sha = _existing_ref(client, ref_path)
            if branch_sha is None:
                _require_git(
                    [
                        "-c",
                        "core.hooksPath=/dev/null",
                        "push",
                        "origin",
                        f"HEAD:refs/heads/{branch}",
                    ],
                    cwd=directory,
                    token=token,
                    home=home,
                    timeout=COMMAND_TIMEOUT * 5,
                )
                branch_sha = _require_git(
                    ["rev-parse", "HEAD"], cwd=directory
                ).stdout.strip()
            else:
                # A previous attempt can push successfully before PR creation fails.
                existing = client.request(
                    "GET", f"/repos/{repository}/git/commits/{branch_sha}"
                )
                tree = _require_git(
                    ["rev-parse", "HEAD^{tree}"], cwd=directory
                ).stdout.strip()
                parents = [item.get("sha") for item in existing.get("parents", [])]
                if existing.get("tree", {}).get("sha") != tree or parents != [base_sha]:
                    return {"status": "conflict", "branch": branch}
            latest_sha = _current_default_sha(client, repository, default_branch)
            if latest_sha != base_sha:
                return {
                    "status": "stale",
                    "base_sha": base_sha,
                    "current_sha": latest_sha,
                }
            if _existing_ref(client, ref_path) != branch_sha:
                return {"status": "conflict", "branch": branch}
            pull_request = client.request(
                "POST",
                f"/repos/{repository}/pulls",
                data={
                    "title": f"Night Shift: {failure['category']} fix",
                    "head": branch,
                    "base": default_branch,
                    "draft": True,
                    "body": (
                        f"Automated lint or formatting repair for [run {failure.get('run_id')}]({run_url}).\n\n"
                        f"Review this change and verify it in CI before merging.\n\n{marker}"
                    ),
                },
            )
        if not isinstance(pull_request, dict) or pull_request.get("draft") is not True:
            raise RepairError("GitHub did not confirm creation of a draft pull request")
        return _pull_request_result("created", pull_request, branch, fingerprint)
    except RepairError as exc:
        return {"status": "invalid", "reason": str(exc)}
    except GitHubError as exc:
        status = f" (HTTP {exc.status})" if exc.status is not None else ""
        print(f"Draft publishing GitHub API request failed{status}.")
        return {"status": "error", "reason": "GitHub API request failed"}
    except (OSError, subprocess.SubprocessError):
        return {"status": "error", "reason": "repair publication failed"}

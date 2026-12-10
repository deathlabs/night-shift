"""Coordinate discovery, fix reuse, and verified publication."""

# Standard library imports.
import hashlib
import json
import re
import subprocess
from collections.abc import Iterator
from contextlib import contextmanager, suppress
from datetime import UTC, datetime
from os import environ, getenv
from pathlib import Path
from tempfile import TemporaryDirectory

# Local imports.
from night_shift import repair
from night_shift.codex import REQUIRED_AGENTS
from night_shift.config import SHA, Config
from night_shift.discovery import discover
from night_shift.evidence import redact_diagnostics
from night_shift.github import GitHub, GitHubError, installation_token
from night_shift.memory import find_trends, load_history, publish_daily

MAX_PATCH_BYTES = 120_000
MAX_TARGETS = 12
SAFE_PATCH_PATH = re.compile(r"[a-zA-Z0-9/_\.\-]+\Z")


def read_json(path: Path) -> dict:
    """Read a JSON object."""
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError(f"Expected a JSON object in {path.name}")
    return value


def write_json(path: Path, value: dict) -> None:
    """Write a portable workflow artifact."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(value, ensure_ascii=True, indent=2) + "\n", encoding="utf-8"
    )


def output(name: str, value: object) -> None:
    """Write an Actions step output."""
    if (path := getenv("GITHUB_OUTPUT")) is not None:
        encoded = (
            value
            if isinstance(value, str)
            else json.dumps(value, separators=(",", ":"))
        )
        with Path(path).open("a", encoding="utf-8") as stream:
            stream.write(f"{name}={encoded}\n")


def digest(*parts: object) -> str:
    """Hash stable configuration and finding fields."""
    return hashlib.sha256(json.dumps(parts, sort_keys=True).encode()).hexdigest()


def issue_window(client: GitHub, repository: str, run_id: str) -> str:
    """Use the original Actions run timestamp for every retry."""
    run = client.request("GET", f"/repos/{repository}/actions/runs/{int(run_id)}")
    created = datetime.fromisoformat(run["created_at"].replace("Z", "+00:00"))
    return created.astimezone(UTC).date().isoformat()


@contextmanager
def repository_token(repository: str, *, write: bool = False) -> Iterator[str]:
    """Mint a short-lived installation token for one target repository."""
    owner, name = repository.split("/", 1)
    kind = "WRITE" if write else "READ"
    app_id_name = f"NIGHT_SHIFT_{kind}_APP_ID"
    app_key_name = f"NIGHT_SHIFT_{kind}_APP_KEY"
    app_id = environ.get(app_id_name)
    app_key = environ.get(app_key_name)
    if not app_id:
        raise GitHubError(
            f"Missing {app_id_name}. Configure the numeric GitHub App ID."
        )
    if not app_key:
        raise GitHubError(
            f"Missing {app_key_name}. Configure the complete GitHub App PEM private key."
        )
    permissions = (
        {"contents": "write", "pull_requests": "write"}
        if write
        else {"contents": "read", "pull_requests": "read", "actions": "read"}
    )
    token = installation_token(
        app_id,
        app_key,
        owner,
        repositories=[name],
        permissions=permissions,
    )
    try:
        yield token
    finally:
        with suppress(GitHubError):
            GitHub(token).request("DELETE", "/installation/token")


def plan_targets(report: dict, config: Config) -> tuple[dict, dict]:
    """Plan one repair per repository and share compatible candidates."""
    targets: dict[str, dict] = {}
    groups: dict[str, str] = {}
    if report["mode"] == "report":
        return targets, groups
    selected = set()
    for failure in sorted(
        report["failures"],
        key=lambda item: (item["repository"], item["workflow"], item["job"]),
    ):
        repo = failure["repository"].lower()
        policy = config.pilot.get(repo)
        if (
            not policy
            or repo in selected
            or failure["category"] not in policy["categories"]
            or not failure["evidence"]
        ):
            continue
        if not SHA.fullmatch(failure["base_sha"]):
            continue
        if len(targets) == MAX_TARGETS:
            report["errors"].append(f"Draft repair limit reached ({MAX_TARGETS}).")
            break
        signature = failure.get("signature") or ""
        shared = policy["reuse_group"] and signature
        scope = digest(
            policy["reuse_group"] if shared else repo,
            failure["category"],
            signature,
            policy["paths"],
            policy["checks"],
        )
        if not signature:
            scope = digest(scope, failure["workflow"], failure["job"])
        target_id = digest(
            repo, failure["workflow"], failure["job"], failure["category"]
        )[:20]
        group = groups.setdefault(scope, target_id)
        targets[target_id] = {
            "id": target_id,
            "source": group,
            "scope": scope,
            "policy": policy,
            "failure": failure,
        }
        selected.add(repo)
    return targets, groups


def pull_request_patch(client: GitHub, repository: str, number: int) -> bytes | None:
    """Build a patch from GitHub's recorded PR file diffs."""
    sections = []
    for entry in client.paginate(f"/repos/{repository}/pulls/{number}/files"):
        filename = entry["filename"]
        lines = entry.get("patch")
        if (
            entry["status"] != "modified"
            or not lines
            or not SAFE_PATCH_PATH.fullmatch(filename)
        ):
            return None
        sections.append(
            f"diff --git a/{filename} b/{filename}\n"
            f"--- a/{filename}\n+++ b/{filename}\n{lines}\n"
        )
        if len(sections) > 30:
            return None
    result = "".join(sections).encode()
    return result if 0 < len(result) <= MAX_PATCH_BYTES else None


def prior_patch(target: dict, history: list[dict], config: Config) -> bytes | None:
    """Reuse a compatible merged repair when its workflow passed on the merge."""
    if not target["failure"].get("signature"):
        return None
    for record in reversed(history):
        for prior in record.get("repairs", []):
            if prior.get("scope") != target["scope"] or prior.get("status") not in {
                "created",
                "duplicate",
                "closed",
            }:
                continue
            repository = prior.get("repository", "").lower()
            number = prior.get("pr_number")
            if repository not in config.pilot or type(number) is not int or number < 1:
                continue
            try:
                with repository_token(repository) as token:
                    client = GitHub(token)
                    pr = client.request("GET", f"/repos/{repository}/pulls/{number}")
                    sha = pr.get("merge_commit_sha") or ""
                    if not pr.get("merged") or not SHA.fullmatch(sha):
                        continue
                    runs = client.request(
                        "GET",
                        f"/repos/{repository}/actions/runs",
                        query={
                            "head_sha": sha,
                            "branch": pr["base"]["ref"],
                            "status": "completed",
                            "per_page": 100,
                        },
                    )
                    relevant = [
                        run
                        for run in runs["workflow_runs"]
                        if run["workflow_id"] == prior.get("workflow_id")
                        and run["event"] in {"push", "schedule", "workflow_dispatch"}
                    ]
                    if relevant and relevant[0]["conclusion"] == "success":
                        if patch := pull_request_patch(client, repository, number):
                            return patch
            except GitHubError:
                continue
    return None


def collect(
    config: Config,
    directory: Path,
    mode: str,
    *,
    triage_evidence: Path | None = None,
) -> None:
    """Collect CI evidence, optionally including diagnostics for read-only triage."""
    repository = environ["GITHUB_REPOSITORY"]
    client = GitHub(environ["GH_TOKEN"])
    window = issue_window(client, repository, environ["GITHUB_RUN_ID"])
    author = getenv("NIGHT_SHIFT_ISSUE_AUTHOR", "github-actions[bot]")
    include_private = config.include_private_details
    if include_private:
        metadata = client.request("GET", f"/repos/{repository}")
        if metadata.get("visibility") != "private":
            raise ValueError(
                "Private findings require a private Night Shift repository"
            )
    history = load_history(client, repository, window, author=author)
    if not include_private:
        for entry in history:
            observations = entry["report"].get("failures", [])
            public_repositories = {
                item["repository"]
                for item in observations
                if item.get("visibility") == "public"
            }
            entry["report"]["failures"] = [
                item
                for item in observations
                if item["repository"] in public_repositories
            ]
            entry["repairs"] = [
                item
                for item in entry["repairs"]
                if item["repository"] in public_repositories
            ]
    result = discover(
        environ.get("NIGHT_SHIFT_READ_APP_ID", ""),
        environ.get("NIGHT_SHIFT_READ_APP_KEY", ""),
        config.organizations,
        [repository.lower(), *config.exclusions],
        collect_triage_evidence=triage_evidence is not None,
        include_private_details=include_private,
    )
    failures = result["failures"]
    visible = (
        failures
        if include_private
        else [failure for failure in failures if failure["visibility"] == "public"]
    )
    errors = result["errors"]
    repositories_checked = result["repositories_checked"]
    if not repositories_checked:
        discovery_status = "Discovery failed" if errors else "No eligible repositories"
    else:
        discovery_status = "Partial coverage" if errors else "Complete"
    if discovery_status == "No eligible repositories":
        errors = [
            "Check the reader GitHub App's repository access and Night Shift exclusions."
        ]
    diagnostics = [*errors, *result["warnings"]]
    for diagnostic in diagnostics:
        print(diagnostic)
    report = {
        "window": window,
        "mode": mode,
        "repositories_checked": repositories_checked,
        "discovery_status": discovery_status,
        "failures": visible,
        "private_failures": len(failures) - len(visible),
        "errors": diagnostics,
        "trends": find_trends(visible, history),
    }
    if triage_evidence is not None:
        visible_runs = {
            (item["repository"], item["run_id"], item["run_attempt"])
            for item in visible
        }
        evidence = [
            item
            for item in result["triage_evidence"]
            if (item["repository"], item["run_id"], item["run_attempt"]) in visible_runs
        ]
        sources: dict[str, set[str]] = {}
        for item in evidence:
            sources.setdefault(item["repository"], set()).add(item["source_url"])
        report["triage_sources"] = {
            repository: sorted(urls) for repository, urls in sources.items()
        }
        write_json(triage_evidence, {"evidence": evidence})

    targets, groups = plan_targets(report, config)
    for target_id in groups.values():
        if patch := prior_patch(targets[target_id], history, config):
            cached = directory / "previous" / f"{target_id}.patch"
            cached.parent.mkdir(parents=True, exist_ok=True)
            cached.write_bytes(patch)
    write_json(directory / "report.json", report)
    write_json(directory / "targets.json", targets)
    output("mode", mode)
    output("discovery_failed", str(discovery_status == "Discovery failed").lower())
    output("has_findings", str(bool(visible)).lower())
    output("has_targets", str(bool(targets)).lower())
    output("proposal_matrix", {"include": [{"id": item} for item in groups.values()]})
    output("verify_matrix", {"include": [{"id": item} for item in targets]})


def checkout_target(target: dict, directory: Path) -> None:
    """Check out the selected base without saving GitHub credentials."""
    failure = target["failure"]
    with repository_token(failure["repository"]) as token:
        repair.checkout(failure, token, directory)


def matching_patch(target: dict, report_dir: Path, checkout: Path) -> Path | None:
    """Check whether a historically verified patch still applies locally."""
    cached = report_dir / "previous" / f"{target['id']}.patch"
    if not cached.is_file():
        return None
    process = subprocess.run(
        ["git", "apply", "--check", str(cached.resolve())],
        cwd=checkout,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
        timeout=30,
    )
    return cached if process.returncode == 0 else None


def capture_patch(
    target: dict, report_dir: Path, checkout: Path, output_dir: Path
) -> None:
    """Collect the historical patch or the changes in the working tree."""
    cached = matching_patch(target, report_dir, checkout)
    if cached is not None:
        patch = cached.read_bytes()
    else:
        patch = subprocess.run(
            ["git", "diff", "--no-textconv", "--no-ext-diff", "--binary", "HEAD", "--"],
            cwd=checkout,
            check=True,
            stdout=subprocess.PIPE,
            timeout=30,
        ).stdout
    output_dir.mkdir(parents=True, exist_ok=True)
    if 0 < len(patch) <= MAX_PATCH_BYTES:
        (output_dir / "candidate.patch").write_bytes(patch)


def repair_record(target: dict, result: dict) -> dict:
    """Attach trusted identity and compatibility fields to a repair result."""
    failure = target["failure"]
    fields = {"status", "url", "pr_number", "patch_sha", "agent_finding"}
    return {
        **{key: value for key, value in result.items() if key in fields},
        "candidate_id": target["id"],
        "scope": target["scope"],
        "repository": failure["repository"],
        "workflow": failure["workflow"],
        "workflow_id": failure.get("workflow_id"),
        "category": failure["category"],
        "signature": failure.get("signature", ""),
        "base_sha": failure["base_sha"],
    }


def verify_target(
    target: dict, directory: Path, patches: Path, destination: Path
) -> None:
    """Run isolated checks for one target and save the checked patch."""
    source = patches / f"patch-{target['source']}"
    patch = source / "candidate.patch"
    result = {"status": "no-patch"}
    if (
        patch.is_file()
        and not patch.is_symlink()
        and patch.stat().st_size <= MAX_PATCH_BYTES
    ):
        content = patch.read_bytes()
        result = repair.verify(target["failure"], target["policy"], patch, directory)
        if result["status"] == "verified":
            destination.mkdir(parents=True, exist_ok=True)
            (destination / "verified.patch").write_bytes(content)
            result["patch_sha"] = hashlib.sha256(content).hexdigest()
    if target["id"] == target["source"]:
        with suppress(OSError, ValueError):
            finding = read_json(source / "findings.json")
            if finding.get("agent") == "software-engineer" and isinstance(
                finding.get("finding"), str
            ):
                result["agent_finding"] = finding["finding"]
    write_json(destination / "result.json", repair_record(target, result))


def verify_results(directory: Path, targets: dict) -> list[dict]:
    """Load repair results by their expected repository job ID."""
    results = []
    for target_id, target in targets.items():
        path = directory / f"verified-{target_id}" / "result.json"
        result = (
            read_json(path)
            if path.is_file()
            else {"status": "verification-unavailable"}
        )
        if path.is_file() and (
            result.get("candidate_id") != target_id
            or result.get("scope") != target["scope"]
            or result.get("base_sha") != target["failure"]["base_sha"]
        ):
            result = {"status": "verification-unavailable"}
        results.append(repair_record(target, result))
    return results


def publish_verified(targets: dict, verified: Path, result_path: Path) -> None:
    """Publish each verified patch from a fresh GitHub checkout."""
    results = []
    for result in verify_results(verified, targets):
        target_id = result["candidate_id"]
        target = targets[target_id]
        patch = verified / f"verified-{target_id}" / "verified.patch"
        if result["status"] == "verified":
            try:
                if (
                    not patch.is_file()
                    or patch.is_symlink()
                    or patch.stat().st_size > MAX_PATCH_BYTES
                    or hashlib.sha256(patch.read_bytes()).hexdigest()
                    != result.get("patch_sha")
                ):
                    raise ValueError("Verified patch artifact is missing or changed")
                with TemporaryDirectory(prefix="night-shift-publish-") as scratch:
                    with repository_token(
                        target["failure"]["repository"], write=True
                    ) as token:
                        published = repair.publish(
                            target["failure"],
                            target["policy"],
                            patch,
                            Path(scratch) / "source",
                            token,
                        )
                    result = repair_record(target, published)
            except GitHubError as exc:
                print(f"Writer GitHub App could not open a draft pull request. {exc}")
                result = repair_record(target, {"status": "publication-failed"})
            except (
                KeyError,
                OSError,
                subprocess.SubprocessError,
                ValueError,
            ):
                result = repair_record(target, {"status": "publication-failed"})
        results.append(result)
        write_json(result_path, {"repairs": results})


def findings_by_agent(path: Path, report: dict) -> dict[str, list[dict]]:
    """Accept attributable findings for repositories in the current report."""
    findings: dict[str, list[dict]] = {}
    if not path.is_file():
        return findings
    allowed_urls: dict[str, set[str]] = {}
    for failure in report["failures"]:
        allowed_urls.setdefault(failure["repository"], set()).update(
            (failure["run_url"], failure["job_url"])
        )
    for repo, urls in report.get("triage_sources", {}).items():
        if repo in allowed_urls:
            allowed_urls[repo].update(urls)
    for item in read_json(path).get("findings", [])[:120]:
        agent = item.get("agent")
        repo = item.get("repository")
        finding = item.get("finding")
        if (
            agent not in REQUIRED_AGENTS
            or repo not in allowed_urls
            or not isinstance(finding, str)
        ):
            continue
        normalized = " ".join(redact_diagnostics(finding).split())[:700]
        if not normalized:
            continue
        findings.setdefault(agent, []).append(
            {
                "repository": repo,
                "finding": normalized,
                "evidence_urls": [
                    url
                    for url in item.get("evidence_urls", [])
                    if isinstance(url, str) and url in allowed_urls[repo]
                ][:4],
            }
        )
    return findings


def finish(report_dir: Path, findings: Path, verified: Path, published: Path) -> None:
    """Write the run summary and update this period's issue when enabled."""
    report = read_json(report_dir / "report.json")
    targets = read_json(report_dir / "targets.json")
    verifications = verify_results(verified, targets)
    report["repairs"] = (
        read_json(published)["repairs"] if published.is_file() else verifications
    )
    for item in report["repairs"]:
        item.pop("agent_finding", None)
        item.pop("patch_sha", None)
    try:
        agents = findings_by_agent(findings, report)
    except (ValueError, OSError):
        agents = {}
    if report["failures"] and not agents:
        report["errors"].append("Codex findings were unavailable for this run.")
    for item in verifications:
        if finding := item.get("agent_finding"):
            target = targets[item["candidate_id"]]
            agents.setdefault("software-engineer", []).append(
                {
                    "repository": item["repository"],
                    "finding": " ".join(finding.split())[:700],
                    "evidence_urls": [target["failure"]["run_url"]],
                }
            )
    discovery_status = report.get("discovery_status")
    lines = [
        f"## Night Shift {report['window']}",
        "",
    ]
    if discovery_status:
        lines.append(f"Discovery status: {discovery_status}")
    lines.extend(
        [
            f"Repositories checked: {report['repositories_checked']}",
            f"Reported failures: {len(report['failures'])}",
            f"Private findings omitted: {report['private_failures']}",
            f"Cross-repository trends: {len(report['trends'])}",
            f"Repair candidates: {len(report['repairs'])}",
        ]
    )
    if not report["failures"]:
        if discovery_status == "Discovery failed":
            triage_reason = "discovery could not scan any repositories"
        elif discovery_status == "No eligible repositories":
            triage_reason = "the reader app had no eligible repositories to scan"
        elif report["private_failures"]:
            triage_reason = "all findings were private and omitted"
        else:
            triage_reason = "collection returned no reportable findings"
        lines.append(f"Subagent triage skipped because {triage_reason}.")
    for error in report["errors"]:
        lines.append(f"- {error}")
    if report["mode"] != "dry-run":
        issue_url = publish_daily(
            GitHub(environ["GH_TOKEN"]),
            environ["GITHUB_REPOSITORY"],
            report["window"],
            report,
            agents,
            author=getenv("NIGHT_SHIFT_ISSUE_AUTHOR", "github-actions[bot]"),
        )
        lines.extend(("", f"[Daily report]({issue_url})"))
    else:
        lines.extend(("", "### Planned updates", ""))
        lines.extend(
            f"- {item['repository']} · {item['category']} · {item['status']}"
            for item in report["repairs"]
        )
        lines.append(f"- Daily issue with {len(agents)} attributed findings comments.")
    content = "\n".join(lines) + "\n"
    if (summary := getenv("GITHUB_STEP_SUMMARY")) is not None:
        Path(summary).write_text(content, encoding="utf-8")
    print(content, end="")

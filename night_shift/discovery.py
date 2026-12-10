"""Read-only discovery of failed default-branch GitHub Actions checks."""

from __future__ import annotations

import hashlib
import io
import json
import re
import zipfile
from datetime import UTC, datetime, timedelta
from typing import Any
from urllib.parse import urlsplit

from .evidence import EvidenceCollector, redact_diagnostics
from .github import GitHub, GitHubError, installation_token

# Constants.
MAX_RUN_AGE = timedelta(days=30)
MAX_ARTIFACT_BYTES = 4 * 1024 * 1024
MAX_TOTAL_ARTIFACT_BYTES = 8 * 1024 * 1024
MAX_ARTIFACT_COUNT = 8
MAX_ARCHIVE_FILES = 40
MAX_REPORT_BYTES = 2 * 1024 * 1024
MAX_TOTAL_REPORT_BYTES = 4 * 1024 * 1024
MAX_EVIDENCE = 12
SAFE_IDENTIFIER = re.compile(r"^[A-Za-z0-9_.:/@+-]{1,120}$")
TRUSTED_EVENTS = {"push", "schedule", "workflow_dispatch"}
FAILED_CONCLUSIONS = {"failure", "timed_out", "action_required", "startup_failure"}
CATEGORY_TERMS = {
    "format": ("format", "fmt", "black", "gofmt", "rustfmt"),
    "lint": ("lint", "ruff", "flake8", "golangci", "eslint"),
    "sast": ("sast", "semgrep", "codeql", "bandit", "sarif"),
    "dast": ("dast", "zap", "zaproxy", "owasp"),
    "sca": ("sca", "grype", "dependabot", "dependency", "trivy", "osv"),
}
ARTIFACT_NAMES = {
    "zap": ("zap-report", "zap-json", "owasp-zap", "dast-report"),
    "semgrep": ("semgrep", "semgrep-report", "semgrep-sarif"),
    "grype": ("grype", "grype-report", "grype-json"),
}


def discover(
    app_id: str | int,
    private_key: str,
    organizations: list[str],
    excluded_repositories: list[str],
    *,
    collect_triage_evidence: bool = False,
    include_private_details: bool = False,
) -> dict[str, Any]:
    """Discover recent trusted failures and return safe, bounded evidence."""
    result: dict[str, Any] = {
        "repositories_checked": 0,
        "failures": [],
        "triage_evidence": [],
        "errors": [],
        "warnings": [],
    }
    if not app_id or not private_key:
        result["errors"].append(
            "Reader GitHub App credentials are missing. Set NIGHT_SHIFT_READ_APP_ID "
            "and NIGHT_SHIFT_READ_APP_KEY in the Night Shift repository."
        )
        return result

    excluded = set(excluded_repositories)
    collector = EvidenceCollector() if collect_triage_evidence else None
    for organization in organizations:
        try:
            token = installation_token(
                app_id,
                private_key,
                organization,
                permissions={"actions": "read", "checks": "read", "metadata": "read"},
            )
        except GitHubError as exc:
            result["errors"].append(f"Reader GitHub App. {exc}")
            continue

        client = GitHub(token)
        try:
            repositories = list(
                client.paginate(
                    "/installation/repositories",
                    query={"per_page": 100},
                    key="repositories",
                )
            )
        except GitHubError as exc:
            result["errors"].append(
                _error_text("Reader GitHub App repository listing", exc)
                + " Check the installation's repository access."
            )
            repositories = []

        for repository in repositories:
            full_name = (
                repository.get("full_name") if isinstance(repository, dict) else None
            )
            if not isinstance(full_name, str) or _excluded(full_name, excluded):
                continue
            if repository.get("archived") or repository.get("disabled"):
                continue
            if full_name.split("/", 1)[0].casefold() != organization.casefold():
                continue
            try:
                failures = _discover_repository(client, repository)
            except GitHubError as exc:
                result["errors"].append(_error_text("Repository CI scan", exc))
                continue
            result["repositories_checked"] += 1
            result["failures"].extend(failures)
            if collector is not None and (
                include_private_details or repository.get("visibility") == "public"
            ):
                result["triage_evidence"].extend(
                    collector.collect(client, full_name, failures)
                )
        try:
            client.revoke()
        except GitHubError as exc:
            result["warnings"].append(
                _error_text("Reader GitHub App token revocation", exc)
            )
    return result


def _discover_repository(
    client: GitHub, repository: dict[str, Any]
) -> list[dict[str, Any]]:
    owner, name = repository["full_name"].split("/", 1)
    default_branch = repository.get("default_branch")
    if not isinstance(default_branch, str) or not default_branch:
        return []
    prefix = f"/repos/{owner}/{name}"
    workflows = client.paginate(
        f"{prefix}/actions/workflows",
        query={"per_page": 100},
        key="workflows",
    )
    failures: list[dict[str, Any]] = []
    for workflow in workflows:
        if not isinstance(workflow, dict) or workflow.get("state") != "active":
            continue
        workflow_id = workflow.get("id")
        if not workflow_id:
            continue
        runs = client.request(
            "GET",
            f"{prefix}/actions/workflows/{workflow_id}/runs",
            query={
                "branch": default_branch,
                "status": "completed",
                "per_page": 30,
            },
        )
        if not isinstance(runs, dict) or not isinstance(
            runs.get("workflow_runs"), list
        ):
            continue
        candidates = sorted(
            (run for run in runs["workflow_runs"] if isinstance(run, dict)),
            key=lambda run: (str(run.get("created_at", "")), run.get("run_attempt", 0)),
            reverse=True,
        )
        for run in candidates:
            if not _eligible_run(run, repository, default_branch):
                continue
            if run.get("conclusion") not in FAILED_CONCLUSIONS:
                break
            jobs = client.request(
                "GET",
                f"{prefix}/actions/runs/{run['id']}/jobs",
                query={"per_page": 100},
            )
            if not isinstance(jobs, dict) or not isinstance(jobs.get("jobs"), list):
                break
            annotations = _run_annotations(client, prefix, jobs["jobs"])
            reports = _artifact_evidence(client, prefix, run)
            for job in jobs["jobs"]:
                if (
                    not isinstance(job, dict)
                    or job.get("conclusion") not in FAILED_CONCLUSIONS
                ):
                    continue
                step_names = [
                    str(step.get("name", ""))
                    for step in job.get("steps") or []
                    if isinstance(step, dict)
                    and step.get("conclusion") in FAILED_CONCLUSIONS
                ]
                names = [
                    *step_names,
                    str(job.get("name", "")),
                    str(workflow.get("name", "")),
                ]
                category = next(
                    (kind for name in names if (kind := _category(name)) != "unknown"),
                    "unknown",
                )
                evidence = _job_evidence(
                    job,
                    annotations,
                    [data for kind, data in reports if kind == category],
                )
                if category == "unknown" and any(
                    item.startswith("annotation:python-lint:") for item in evidence
                ):
                    category = "lint"
                signature = _signature(evidence)
                failures.append(
                    {
                        "repository": repository["full_name"],
                        "visibility": _safe_enum(
                            repository.get("visibility"),
                            {"public", "private", "internal"},
                        )
                        or "unknown",
                        "default_branch": default_branch,
                        "base_sha": run.get("head_sha", ""),
                        "run_id": run.get("id"),
                        "run_attempt": run.get("run_attempt", 1),
                        "workflow_id": workflow_id,
                        "run_url": _safe_url(run.get("html_url")) or "",
                        "workflow": _safe_display(workflow.get("name")) or "unknown",
                        "job": _safe_display(job.get("name")) or "unknown",
                        "job_id": job.get("id"),
                        "job_url": _safe_url(job.get("html_url")) or "",
                        "failed_steps": [
                            name
                            for step in step_names[:MAX_EVIDENCE]
                            if (name := _safe_display(step))
                        ],
                        "category": category,
                        "signature": signature,
                        "evidence": evidence[:MAX_EVIDENCE],
                    }
                )
            break
    return failures


def _eligible_run(run: dict[str, Any], repository: dict[str, Any], branch: str) -> bool:
    meaningful = FAILED_CONCLUSIONS | {"success"}
    if run.get("status") != "completed" or run.get("conclusion") not in meaningful:
        return False
    if run.get("event") not in TRUSTED_EVENTS or run.get("head_branch") != branch:
        return False
    head_repository = run.get("head_repository") or {}
    run_repository = head_repository.get("full_name", "").casefold()
    expected_repository = repository.get("full_name", "").casefold()
    if run_repository != expected_repository:
        return False
    created = _parse_time(run.get("created_at"))
    if created is None or datetime.now(UTC) - created > MAX_RUN_AGE:
        return False
    return bool(run.get("head_sha") and run.get("id"))


def _run_annotations(
    client: GitHub, prefix: str, jobs: list[Any]
) -> dict[int, list[str]]:
    result: dict[int, list[str]] = {}
    check_ids: set[int] = set()
    for job in jobs:
        if not isinstance(job, dict):
            continue
        check_run = job.get("check_run_url", "")
        match = re.search(r"/check-runs/(\d+)$", check_run)
        if match:
            check_ids.add(int(match.group(1)))
    for check_id in check_ids:
        try:
            annotations = client.paginate(
                f"{prefix}/check-runs/{check_id}/annotations", query={"per_page": 100}
            )
            values: list[str] = []
            for annotation in annotations:
                if not isinstance(annotation, dict):
                    continue
                # Annotation message text is arbitrary repository content.
                title = annotation.get("title")
                if isinstance(title, str):
                    match = re.match(r"\s*([A-Z]{1,4}\d{2,4})(?:\s|:|$)", title)
                    if match:
                        values.append(f"annotation:python-lint:{match.group(1)}")
                if len(values) >= MAX_EVIDENCE:
                    break
            result[check_id] = values
        except GitHubError:
            result[check_id] = []
    return result


def _artifact_evidence(
    client: GitHub, prefix: str, run: dict[str, Any]
) -> list[tuple[str, list[str]]]:
    try:
        artifact_response = client.request(
            "GET",
            f"{prefix}/actions/runs/{run['id']}/artifacts",
            query={"per_page": 100},
        )
    except GitHubError:
        return []
    artifacts = (
        artifact_response.get("artifacts", [])
        if isinstance(artifact_response, dict)
        else []
    )
    parsed: list[tuple[str, list[str]]] = []
    total_bytes = 0
    downloaded_count = 0
    for artifact in artifacts:
        if downloaded_count >= MAX_ARTIFACT_COUNT:
            break
        if not isinstance(artifact, dict) or artifact.get("expired"):
            continue
        artifact_name = artifact.get("name", "")
        tool = _artifact_tool(artifact_name)
        size = artifact.get("size_in_bytes")
        remaining = MAX_TOTAL_ARTIFACT_BYTES - total_bytes
        if (
            not tool
            or not isinstance(size, int)
            or size > min(MAX_ARTIFACT_BYTES, remaining)
        ):
            continue
        try:
            archive = client.download(
                f"{prefix}/actions/artifacts/{artifact['id']}/zip",
                max_bytes=min(MAX_ARTIFACT_BYTES, remaining),
            )
            total_bytes += len(archive)
            downloaded_count += 1
            evidence = _parse_archive(archive, tool)
        except (GitHubError, KeyError, ValueError, zipfile.BadZipFile):
            continue
        if evidence:
            run_url = _safe_url(run.get("html_url"))
            artifact_url = _safe_url(artifact.get("url"))
            links = [f"artifact:{tool}"]
            if run_url:
                links.append(f"run:{run_url}")
            if artifact_url:
                links.append(f"artifact_link:{artifact_url}")
            parsed.append((tool, links + evidence))
    return parsed


def _parse_archive(data: bytes, tool: str) -> list[str]:
    values: list[str] = []
    total_size = 0
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        members = [member for member in archive.infolist() if not member.is_dir()]
        if len(members) > MAX_ARCHIVE_FILES:
            return []
        accepted = (".json", ".sarif")
        for member in members:
            if (
                member.file_size > MAX_REPORT_BYTES
                or not member.filename.lower().endswith(accepted)
            ):
                continue
            if total_size + member.file_size > MAX_TOTAL_REPORT_BYTES:
                break
            with archive.open(member) as report_file:
                raw = report_file.read(MAX_REPORT_BYTES + 1)
            if len(raw) > MAX_REPORT_BYTES:
                continue
            total_size += len(raw)
            try:
                report = json.loads(raw)
            except (json.JSONDecodeError, UnicodeDecodeError):
                continue
            if tool == "zap":
                values.extend(_zap_evidence(report))
            elif tool == "semgrep":
                values.extend(_sarif_evidence(report))
            elif tool == "grype":
                values.extend(_grype_evidence(report))
            if len(values) >= MAX_EVIDENCE:
                break
    return values[:MAX_EVIDENCE]


def _zap_evidence(report: Any) -> list[str]:
    evidence: list[str] = []
    sites = report.get("site", []) if isinstance(report, dict) else []
    for site in sites if isinstance(sites, list) else []:
        for alert in site.get("alerts", []) if isinstance(site, dict) else []:
            if not isinstance(alert, dict):
                continue
            identifier = _safe_identifier(alert.get("pluginid"))
            if not identifier:
                continue
            severity = _safe_enum(
                alert.get("riskdesc"), {"informational", "low", "medium", "high"}
            )
            confidence = _safe_enum(
                alert.get("confidence"), {"false positive", "low", "medium", "high"}
            )
            instances = alert.get("instances", [])
            count = len(instances) if isinstance(instances, list) else 0
            evidence.append(
                f"zap:{identifier} severity={severity or 'unknown'} "
                f"confidence={confidence or 'unknown'} count={count}"
            )
    return evidence


def _sarif_evidence(report: Any) -> list[str]:
    evidence: list[str] = []
    runs = report.get("runs", []) if isinstance(report, dict) else []
    for run in runs if isinstance(runs, list) else []:
        if not isinstance(run, dict):
            continue
        for item in (
            run.get("results", []) if isinstance(run.get("results", []), list) else []
        ):
            if not isinstance(item, dict):
                continue
            identifier = _safe_identifier(item.get("ruleId"))
            if not identifier:
                continue
            level = (
                _safe_enum(item.get("level"), {"none", "note", "warning", "error"})
                or "unknown"
            )
            evidence.append(f"semgrep:{identifier} level={level}")
    return evidence


def _grype_evidence(report: Any) -> list[str]:
    evidence: list[str] = []
    matches = report.get("matches", []) if isinstance(report, dict) else []
    for match in matches if isinstance(matches, list) else []:
        if not isinstance(match, dict):
            continue
        vulnerability = match.get("vulnerability", {})
        identifier = (
            _safe_identifier(vulnerability.get("id"))
            if isinstance(vulnerability, dict)
            else None
        )
        if not identifier:
            continue
        severity = _safe_enum(
            vulnerability.get("severity"),
            {"negligible", "low", "medium", "high", "critical"},
        )
        evidence.append(f"grype:{identifier} severity={severity or 'unknown'}")
    return evidence


def _job_evidence(
    job: dict[str, Any],
    annotations: dict[int, list[str]],
    reports: list[list[str]],
) -> list[str]:
    evidence: list[str] = []
    name = _safe_identifier(job.get("name"))
    if name:
        evidence.append(f"failed_job:{name}")
    check_match = re.search(r"/check-runs/(\d+)$", job.get("check_run_url", ""))
    if check_match:
        evidence.extend(annotations.get(int(check_match.group(1)), []))
    for report_evidence in reports:
        evidence.extend(report_evidence)
    return list(dict.fromkeys(evidence))[:MAX_EVIDENCE]


def _artifact_tool(name: Any) -> str | None:
    if not isinstance(name, str):
        return None
    normalized = name.casefold()
    for tool, names in ARTIFACT_NAMES.items():
        if normalized in names:
            return tool
    return None


def _category(value: str) -> str:
    normalized = value.casefold()
    for category, terms in CATEGORY_TERMS.items():
        if any(term in normalized for term in terms):
            return category
    return "unknown"


def _signature(evidence: list[str]) -> str:
    identifiers = [
        item
        for item in evidence
        if item.startswith(("zap:", "semgrep:", "grype:", "annotation:python-lint:"))
    ]
    if not identifiers:
        return ""
    fingerprint = "\n".join(sorted(set(identifiers)))
    return hashlib.sha256(fingerprint.encode("utf-8")).hexdigest()[:24]


def _safe_identifier(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    value = value.strip()
    return value if SAFE_IDENTIFIER.fullmatch(value) else None


def _safe_enum(value: Any, allowed: set[str]) -> str | None:
    if not isinstance(value, str):
        return None
    normalized = value.split("[", 1)[0].split("(", 1)[0].strip().casefold()
    return normalized if normalized in allowed else None


def _safe_display(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    cleaned = re.sub(r"[^A-Za-z0-9 ._/@+-]", "?", redact_diagnostics(value).strip())[
        :120
    ]
    return cleaned or None


def _safe_url(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    parsed = urlsplit(value)
    if parsed.scheme != "https" or parsed.netloc not in {
        "github.com",
        "api.github.com",
    }:
        return None
    if "?" in value or "#" in value:
        return None
    return value[:300]


def _parse_time(value: Any) -> datetime | None:
    if not isinstance(value, str):
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=UTC)
    return parsed.astimezone(UTC)


def _excluded(full_name: str, excluded: set[str]) -> bool:
    normalized = {item.casefold() for item in excluded}
    return (
        full_name.casefold() in normalized
        or full_name.split("/", 1)[-1].casefold() in normalized
    )


def _error_text(operation: str, error: GitHubError) -> str:
    status = f" (HTTP {error.status})" if error.status is not None else ""
    return f"{operation} failed{status}."

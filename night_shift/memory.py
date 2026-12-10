"""Store daily Night Shift reports and find recurring cross-repository failures."""

from __future__ import annotations

import base64
import hashlib
import json
import re
from datetime import date, timedelta
from typing import TYPE_CHECKING, Any
from urllib.parse import urlparse

if TYPE_CHECKING:
    from night_shift.github import GitHub


# Constants.
LOOKBACK_DAYS = 30
MAX_BODY_LENGTH = 60_000
MAX_MACHINE_RECORD_LENGTH = 30_000
DAILY_MARKER = "<!-- night-shift:daily:{} -->"
DATA_MARKER = re.compile(r"<!-- night-shift:data:([A-Za-z0-9_=-]+) -->")
MANAGED_START = "<!-- night-shift:managed:start -->"
MANAGED_END = "<!-- night-shift:managed:end -->"
COMMENT_MARKER = "<!-- night-shift:agent:{} -->"


def load_history(
    client: GitHub,
    repository: str,
    window: str,
    *,
    author: str,
) -> list[dict[str, Any]]:
    """Load trusted daily reports within the bounded UTC lookback window."""
    end = _parse_window(window)
    start = end - timedelta(days=LOOKBACK_DAYS - 1)
    issues = client.paginate(
        f"/repos/{repository}/issues",
        query={"state": "all", "per_page": 100},
    )
    history: list[dict[str, Any]] = []
    for issue in issues:
        issue_author = _dig(issue, "user", "login")
        if issue_author != author:
            continue
        body = issue.get("body") or ""
        match = DATA_MARKER.search(body)
        if not match:
            continue
        record = _decode_record(match.group(1))
        if not record:
            continue
        record_window = record.get("window")
        try:
            record_date = _parse_window(record_window)
        except (TypeError, ValueError):
            continue
        if not start <= record_date <= end:
            continue
        if DAILY_MARKER.format(record_window) not in body:
            continue
        if issue.get("title") != f"Night Shift {record_window}":
            continue
        report = record.get("report", {})
        history.append(
            {
                "window": record_window,
                "issue_url": issue.get("html_url", ""),
                "issue_number": issue.get("number"),
                "report": report,
                "repairs": report.get("repairs", [])
                if isinstance(report, dict)
                else [],
            }
        )
    history.sort(key=lambda item: item["window"])
    return history


def publish_daily(
    client: GitHub,
    repository: str,
    window: str,
    report: dict[str, Any],
    agent_findings: dict[str, list[dict[str, Any]]],
    *,
    author: str,
) -> str:
    """Create or update the daily issue and merge named findings comments."""
    _parse_window(window)
    marker = DAILY_MARKER.format(window)
    issue = _find_daily_issue(client, repository, window, marker, author)
    if issue:
        previous = _daily_record(issue.get("body") or "")
        report = _preserve_successful_repairs(report, previous.get("report", {}))
    body = _daily_body(window, report)
    if issue:
        body = _replace_managed(issue.get("body") or "", body)
        issue = client.request(
            "PATCH",
            f"/repos/{repository}/issues/{issue['number']}",
            {"body": body},
        )
    else:
        issue = client.request(
            "POST",
            f"/repos/{repository}/issues",
            {"title": f"Night Shift {window}", "body": body},
        )
    issue_number = issue.get("number")
    issue_url = issue.get("html_url", "")
    if issue_number is None:
        raise ValueError("GitHub did not return a daily issue number")
    _publish_agent_comments(
        client,
        repository,
        issue_number,
        agent_findings,
        author=author,
    )
    return issue_url


def find_trends(
    failures: list[dict[str, Any]],
    history: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    """Group failures only when they share an explicit stable signature."""
    current_by_signature: dict[str, dict[str, Any]] = {}
    for failure in failures:
        signature = _normalized_signature(failure.get("signature"))
        repository = str(failure.get("repository", "")).strip()
        if not signature or not repository:
            continue
        group = current_by_signature.setdefault(
            signature,
            {"failures": [], "repositories": set()},
        )
        group["failures"].append(failure)
        group["repositories"].add(repository)

    history_by_signature: dict[str, list[dict[str, Any]]] = {}
    for entry in history:
        report = entry.get("report", {})
        for failure in report.get("failures", []) if isinstance(report, dict) else []:
            signature = _normalized_signature(failure.get("signature"))
            repository = str(failure.get("repository", "")).strip()
            if signature and repository:
                history_by_signature.setdefault(signature, []).append(
                    {"repository": repository, "issue_url": entry.get("issue_url", "")}
                )

    trends: list[dict[str, Any]] = []
    for signature, group in sorted(current_by_signature.items()):
        current_repositories = group["repositories"]
        historical = history_by_signature.get(signature, [])
        all_repositories = set(current_repositories)
        issue_urls: set[str] = set()
        for item in historical:
            all_repositories.add(item["repository"])
            if item["issue_url"]:
                issue_urls.add(item["issue_url"])
        if len(current_repositories) < 2 and len(all_repositories) < 2:
            continue
        sample = group["failures"][0]
        trend = {
            "signature": signature,
            "category": sample.get("category", ""),
            "repositories": sorted(all_repositories),
            "issue_urls": sorted(issue_urls),
        }
        trends.append(trend)
    return trends


def _find_daily_issue(
    client: GitHub,
    repository: str,
    window: str,
    marker: str,
    author: str,
) -> dict[str, Any] | None:
    issues = client.paginate(
        f"/repos/{repository}/issues",
        query={"state": "all", "per_page": 100},
    )
    matches = [
        issue
        for issue in issues
        if _dig(issue, "user", "login") == author
        and issue.get("title") == f"Night Shift {window}"
        and marker in (issue.get("body") or "")
        and issue.get("number") is not None
    ]
    if not matches:
        return None
    matches.sort(key=lambda item: (item.get("created_at", ""), item["number"]))
    return matches[0]


def _publish_agent_comments(
    client: GitHub,
    repository: str,
    issue_number: int,
    agent_findings: dict[str, list[dict[str, Any]]],
    *,
    author: str,
) -> None:
    path = f"/repos/{repository}/issues/{issue_number}/comments"
    comments = list(client.paginate(path, query={"per_page": 100}) or [])
    for agent_name, findings in sorted(agent_findings.items()):
        marker = COMMENT_MARKER.format(_agent_key(agent_name))
        existing = next(
            (
                comment
                for comment in comments
                if _dig(comment, "user", "login") == author
                and marker in (comment.get("body") or "")
                and comment.get("id") is not None
            ),
            None,
        )
        old_findings = _comment_findings(existing.get("body", "")) if existing else []
        merged = _unique_findings([*old_findings, *findings])
        managed = _agent_comment(agent_name, merged)
        old_body = existing.get("body", "") if existing else ""
        new_body = _replace_managed(old_body, managed) if existing else managed
        if existing:
            client.request(
                "PATCH",
                f"/repos/{repository}/issues/comments/{existing['id']}",
                {"body": new_body},
            )
        else:
            client.request("POST", path, {"body": new_body})


def _daily_body(window: str, report: dict[str, Any]) -> str:
    record_report = _compact_report(report)
    record = {"window": window, "report": record_report}
    encoded = _encode_record(record)
    while len(encoded) > MAX_MACHINE_RECORD_LENGTH:
        _trim_report(record_report)
        encoded = _encode_record(record)
    lines = [
        DAILY_MARKER.format(window),
        MANAGED_START,
        f"<!-- night-shift:data:{encoded} -->",
        f"## Night Shift report for {window}",
        "",
    ]
    if status := report.get("discovery_status"):
        lines.append(f"Discovery status: {_markdown_text(status)}")
    lines += [
        f"Repositories checked: {_markdown_text(report.get('repositories_checked', 0))}",
        f"Private findings omitted: {_markdown_text(report.get('private_failures', 0))}",
        "",
    ]
    sections = (
        ("Failures", "failures"),
        ("Errors", "errors"),
        ("Trends", "trends"),
        ("Repairs", "repairs"),
    )
    for title, key in sections:
        lines.extend([f"### {title}", ""])
        values = record_report.get(key, [])
        if not isinstance(values, list) or not values:
            lines.extend(["None recorded.", ""])
            continue
        for value in values[:20]:
            lines.extend([f"* {_render_record(value)}", ""])
        if len(values) > 20:
            lines.extend(
                [
                    f"* {len(values) - 20} additional items are stored in the report record.",
                    "",
                ]
            )
    lines.append(MANAGED_END)
    body = "\n".join(lines)
    if len(body) <= MAX_BODY_LENGTH:
        return body
    return _truncate_managed_body(body, MAX_BODY_LENGTH)


def _agent_comment(agent_name: str, findings: list[dict[str, Any]]) -> str:
    marker = COMMENT_MARKER.format(_agent_key(agent_name))
    findings = _compact_findings(findings)
    encoded = _encode_record({"findings": findings})
    while len(encoded) > MAX_MACHINE_RECORD_LENGTH:
        findings = findings[:-1]
        encoded = _encode_record({"findings": findings})
    lines = [marker, MANAGED_START, f"<!-- night-shift:data:{encoded} -->"]
    lines.extend([f"## Findings from {_markdown_text(agent_name)}", ""])
    if not findings:
        lines.extend(["No findings recorded.", ""])
    for item in findings[:40]:
        repository = str(item.get("repository", "")).strip()
        prefix = f"**{_markdown_text(repository)}:** " if repository else ""
        lines.append(f"* {prefix}{_markdown_text(item.get('finding', ''))}")
        for url in item.get("evidence_urls", []):
            safe_url = _safe_url(url)
            if safe_url:
                lines.append(f"  * Evidence: <{safe_url}>")
        lines.append("")
    if len(findings) > 40:
        lines.extend(
            [
                f"* {len(findings) - 40} additional findings are stored in the comment record.",
                "",
            ]
        )
    lines.append(MANAGED_END)
    body = "\n".join(lines)
    if len(body) <= MAX_BODY_LENGTH:
        return body
    return _truncate_managed_body(body, MAX_BODY_LENGTH)


def _replace_managed(original: str, managed_body: str) -> str:
    managed_markers = set(
        re.findall(r"<!-- night-shift:(?:daily|agent|data):[^>]+ -->", managed_body)
    )
    start = original.find(MANAGED_START)
    end = original.find(MANAGED_END, start + len(MANAGED_START)) if start >= 0 else -1
    if start >= 0 and end >= 0:
        end += len(MANAGED_END)
        prefix = original[:start]
        suffix = original[end:]
    else:
        prefix = original.rstrip()
        suffix = ""
    for marker in managed_markers:
        prefix = prefix.replace(marker, "")
        suffix = suffix.replace(marker, "")
    combined = f"{prefix}{managed_body}{suffix}".strip()
    if len(combined) <= MAX_BODY_LENGTH:
        return combined
    return _truncate_managed_body(combined, MAX_BODY_LENGTH)


def _comment_findings(body: str) -> list[dict[str, Any]]:
    match = DATA_MARKER.search(body)
    if not match:
        return []
    record = _decode_record(match.group(1))
    findings = record.get("findings", []) if record else []
    return findings if isinstance(findings, list) else []


def _daily_record(body: str) -> dict[str, Any]:
    match = DATA_MARKER.search(body)
    if not match:
        return {}
    record = _decode_record(match.group(1))
    return record if record and isinstance(record.get("report"), dict) else {}


def _unique_findings(findings: list[dict[str, Any]]) -> list[dict[str, Any]]:
    unique: dict[str, dict[str, Any]] = {}
    for finding in findings:
        if not isinstance(finding, dict):
            continue
        key = json.dumps(
            finding, sort_keys=True, ensure_ascii=True, separators=(",", ":")
        )
        unique.setdefault(key, finding)
    return [unique[key] for key in sorted(unique)]


def _render_record(value: Any) -> str:
    if not isinstance(value, dict):
        return _markdown_text(value)
    fields = (
        "repository",
        "category",
        "signature",
        "workflow",
        "job",
        "finding",
        "status",
    )
    summary_parts = []
    for field in fields:
        if value.get(field) in (None, ""):
            continue
        label = field.replace("_", " ").title()
        summary_parts.append(f"**{label}:** {_markdown_text(value[field])}")
    summary = " · ".join(summary_parts)
    links: list[str] = []
    for key in ("run_url", "job_url", "url", "issue_url", "pr_url"):
        safe_url = _safe_url(value.get(key))
        if safe_url:
            links.append(f"[{key.replace('_', ' ')}](<{safe_url}>)")
    for key in ("evidence", "evidence_urls"):
        evidence = value.get(key, [])
        if isinstance(evidence, list):
            links.extend(
                f"[evidence](<{url}>)" for item in evidence if (url := _safe_url(item))
            )
    repositories = value.get("repositories", [])
    if isinstance(repositories, list) and repositories:
        summary_parts.append(
            "**Repositories:** "
            + ", ".join(_markdown_text(item) for item in repositories)
        )
    issue_urls = value.get("issue_urls", [])
    if isinstance(issue_urls, list):
        links.extend(
            f"[related daily issue](<{url}>)"
            for item in issue_urls
            if (url := _safe_url(item))
        )
    summary = " · ".join(summary_parts)
    if summary and links:
        return f"{summary} ({', '.join(links)})"
    if summary:
        return summary
    return _markdown_text(json.dumps(value, sort_keys=True, ensure_ascii=True))


def _markdown_text(value: Any) -> str:
    text = str(value if value is not None else "")
    text = text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    text = text.replace("@", "@\u200b")
    text = text.replace("|", "\\|").replace("`", "&#96;")
    return " ".join(text.split())


def _safe_url(value: Any) -> str:
    if not isinstance(value, str):
        return ""
    parsed = urlparse(value)
    if parsed.scheme not in {"http", "https"} or not parsed.netloc:
        return ""
    if any(character in value for character in "<>\n\r"):
        return ""
    return value


def _agent_key(agent_name: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "-", agent_name.lower()).strip("-") or "agent"
    digest = hashlib.sha256(agent_name.encode("utf-8")).hexdigest()[:8]
    return f"{slug[:48]}-{digest}"


def _encode_record(record: dict[str, Any]) -> str:
    raw = json.dumps(record, sort_keys=True, ensure_ascii=True, separators=(",", ":"))
    return base64.urlsafe_b64encode(raw.encode("utf-8")).decode("ascii")


def _compact_report(report: dict[str, Any]) -> dict[str, Any]:
    failure_fields = (
        "repository",
        "visibility",
        "default_branch",
        "base_sha",
        "run_id",
        "run_attempt",
        "run_url",
        "workflow_id",
        "workflow",
        "job",
        "job_url",
        "category",
        "signature",
        "evidence",
    )
    trend_fields = ("signature", "category", "repositories", "issue_urls")
    repair_fields = (
        "candidate_id",
        "scope",
        "repository",
        "workflow_id",
        "workflow",
        "category",
        "signature",
        "base_sha",
        "status",
        "url",
        "pr_url",
        "pr_number",
        "target_ci_url",
    )
    compact: dict[str, Any] = {
        "repositories_checked": _short_value(report.get("repositories_checked", 0)),
        "private_failures": _short_value(report.get("private_failures", 0)),
        "failures": _compact_items(report.get("failures", []), failure_fields, 80),
        "errors": _compact_items(report.get("errors", []), None, 20),
        "trends": _compact_items(report.get("trends", []), trend_fields, 50),
        "repairs": _compact_items(report.get("repairs", []), repair_fields, 50),
    }
    return compact


def _compact_items(
    values: Any, fields: tuple[str, ...] | None, limit: int
) -> list[Any]:
    if not isinstance(values, list):
        return []
    compact: list[Any] = []
    for value in values[:limit]:
        if not isinstance(value, dict):
            compact.append(_short_value(value))
            continue
        selected = (
            value
            if fields is None
            else {key: value[key] for key in fields if key in value}
        )
        item = {key: _short_value(item_value) for key, item_value in selected.items()}
        for key in ("repositories", "issue_urls"):
            if isinstance(item.get(key), list):
                item[key] = [_short_value(entry) for entry in item[key][:20]]
        compact.append(item)
    return compact


def _short_value(value: Any) -> Any:
    if isinstance(value, str):
        return value[:500]
    if isinstance(value, list):
        return [_short_value(item) for item in value[:20]]
    if isinstance(value, dict):
        return {
            str(key)[:100]: _short_value(item) for key, item in list(value.items())[:20]
        }
    if value is None or isinstance(value, (int, float, bool)):
        return value
    return str(value)[:500]


def _trim_report(report: dict[str, Any]) -> None:
    """Reduce lower-priority history fields before repair and trend metadata."""
    for key in ("errors", "failures", "trends", "repairs"):
        values = report.get(key, [])
        if values:
            values.pop()
            return


def _compact_findings(findings: list[dict[str, Any]]) -> list[dict[str, Any]]:
    compact: list[dict[str, Any]] = []
    for finding in findings:
        if not isinstance(finding, dict):
            continue
        item = {
            "repository": str(finding.get("repository", ""))[:300],
            "finding": str(finding.get("finding", ""))[:1000],
            "evidence_urls": [
                url
                for value in finding.get("evidence_urls", [])[:10]
                if (url := _safe_url(value))
            ]
            if isinstance(finding.get("evidence_urls", []), list)
            else [],
        }
        compact.append(item)
    return compact


def _truncate_managed_body(body: str, limit: int) -> str:
    start = body.find(MANAGED_START)
    end = body.find(MANAGED_END, start + len(MANAGED_START)) if start >= 0 else -1
    if start < 0 or end < 0:
        return body[:limit]
    end += len(MANAGED_END)
    prefix = body[:start]
    managed_head = body[start : start + len(MANAGED_START)]
    managed_tail = body[end:]
    truncation = "\n\n… managed content truncated …\n"
    budget = (
        limit
        - len(prefix)
        - len(managed_head)
        - len(managed_tail)
        - len(truncation)
        - len(MANAGED_END)
    )
    if budget < 0:
        prefix = prefix[: max(0, limit // 4)]
        managed_tail = ""
        budget = (
            limit - len(prefix) - len(managed_head) - len(truncation) - len(MANAGED_END)
        )
    return (
        f"{prefix}{managed_head}{body[start + len(MANAGED_START) : end - len(MANAGED_END)][: max(0, budget)]}"
        f"{truncation}{MANAGED_END}{managed_tail}"
    )


def _repair_key(repair: dict[str, Any]) -> tuple[str, ...]:
    candidate = str(repair.get("candidate_id", "")).strip()
    repository = str(repair.get("repository", "")).strip()
    if candidate:
        return candidate, repository
    return (
        repository,
        str(repair.get("workflow", "")).strip(),
        str(repair.get("category", "")).strip(),
        _normalized_signature(repair.get("signature")),
    )


def _is_successful_repair(repair: dict[str, Any]) -> bool:
    status = str(repair.get("status", "")).casefold().replace("-", "_")
    has_pr = bool(repair.get("pr_url") or repair.get("url") or repair.get("pr_number"))
    failed_statuses = {
        "failed",
        "partial_failure",
        "error",
        "blocked",
        "stale_base",
        "verification_failed",
    }
    return has_pr and status not in failed_statuses


def _preserve_successful_repairs(
    report: dict[str, Any],
    previous_report: Any,
) -> dict[str, Any]:
    new_report = dict(report)
    current = new_report.get("repairs", [])
    previous = (
        previous_report.get("repairs", []) if isinstance(previous_report, dict) else []
    )
    if not isinstance(current, list) or not isinstance(previous, list):
        return new_report
    current = [dict(item) for item in current if isinstance(item, dict)]
    positions = {_repair_key(item): index for index, item in enumerate(current)}
    for old in previous:
        if not isinstance(old, dict) or not _is_successful_repair(old):
            continue
        key = _repair_key(old)
        index = positions.get(key)
        if index is None:
            positions[key] = len(current)
            current.append(dict(old))
        elif not _is_successful_repair(current[index]):
            current[index] = {**current[index], **old}
    new_report["repairs"] = current
    return new_report


def _decode_record(encoded: str) -> dict[str, Any] | None:
    try:
        value = json.loads(base64.urlsafe_b64decode(encoded.encode("ascii")))
    except (ValueError, UnicodeError, json.JSONDecodeError):
        return None
    return value if isinstance(value, dict) else None


def _parse_window(window: Any) -> date:
    if not isinstance(window, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", window):
        raise ValueError("window must be an ISO UTC date in YYYY-MM-DD format")
    try:
        return date.fromisoformat(window)
    except ValueError as exc:
        raise ValueError("window must be a valid ISO UTC date") from exc


def _normalized_signature(value: Any) -> str:
    if not isinstance(value, str):
        return ""
    return " ".join(value.casefold().split())


def _dig(value: Any, *keys: str) -> Any:
    for key in keys:
        if not isinstance(value, dict):
            return None
        value = value.get(key)
    return value

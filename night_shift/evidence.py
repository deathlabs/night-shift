"""Collect bounded, sanitized excerpts from GitHub Actions artifacts and logs."""

from __future__ import annotations

import io
import re
import zipfile
import zlib
from typing import Any

from .github import GitHub, GitHubError

# Constants.
MAX_REQUESTS = 40
MAX_ARTIFACT_REQUESTS = 24
MAX_LOG_REQUESTS = 16
MAX_TOTAL_BYTES = 8 * 1024 * 1024
MAX_REQUESTS_PER_RUN = 8
MAX_ITEM_BYTES = 1024 * 1024
MAX_TEXT_CHARS = 8 * 1024
MAX_ARCHIVE_MEMBERS = 40
MAX_ARCHIVE_TEXT_BYTES = 2 * 1024 * 1024
MAX_COMPRESSION_RATIO = 1000
MAX_RECORDS = 100
MAX_ARTIFACT_RECORDS = 32
MAX_LOG_RESERVATION_PER_RUN = 3
SAFE_STEP_NAME = re.compile(r"^[A-Za-z0-9 ._:/@+-]{1,120}$")
ANSI_ESCAPE = re.compile(r"\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07]*(?:\x07|\x1b\\))")
SECRET_PATTERNS = (
    (
        re.compile(
            r"""(?ix)
            (\b(?:authorization|set-cookie|cookie)\b["']?[ \t]*:[ \t]*)
            (?:"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|[^\r\n]+)
            """
        ),
        r"\1[REDACTED]",
    ),
    (
        re.compile(
            r"(?i)(\b(?:gh[pousr]_[A-Za-z0-9_]{8,}|github_pat_[A-Za-z0-9_]{8,}|sk-[A-Za-z0-9_-]{20,}|AKIA[A-Z0-9]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[A-Za-z0-9_-]{30,})\b)"
        ),
        "[REDACTED]",
    ),
    (
        re.compile(
            r"""(?ix)
            (\b(?:[a-z0-9]+[_-])*(?:token|password|passwd|secret|api[_-]?key)
            \b["']?[ \t]*[:=][ \t]*)
            (?:"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|[^\s,;}\]]+)
            """
        ),
        r"\1[REDACTED]",
    ),
    (
        re.compile(
            r"(?i)\b((?:https?|postgres(?:ql)?|mysql|redis)://)[^/\s:@]+:[^/\s@]+@"
        ),
        r"\1[REDACTED]@",
    ),
    (
        re.compile(
            r"(?is)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|\Z)"
        ),
        "[REDACTED PRIVATE KEY]",
    ),
)
DIAGNOSTIC_TERMS = (
    "error",
    "failed",
    "failure",
    "fatal",
    "warning",
    "exception",
    "traceback",
    "assert",
    "panic",
    "unexpected",
    "invalid",
    "not found",
    "timed out",
)


class EvidenceCollector:
    """Collect safe, bounded diagnostic evidence with a reusable global budget."""

    def __init__(self) -> None:
        self._requests = 0
        self._artifact_requests = 0
        self._log_requests = 0
        self._bytes = 0
        self._run_requests: dict[tuple[str, int, int], int] = {}

    def collect(
        self, client: GitHub, repository: str, failures: list[dict]
    ) -> list[dict]:
        """Collect artifact excerpts and failed-job log excerpts."""
        owner, separator, name = repository.partition("/")
        if not separator or not owner or not name or "/" in name:
            return []
        prefix = f"/repos/{owner}/{name}"
        run_groups: dict[tuple[int, int], list[dict]] = {}
        for failure in failures:
            run_id = _positive_int(failure.get("run_id"))
            attempt = _positive_int(failure.get("run_attempt")) or 1
            if failure.get("repository") != repository or run_id is None:
                continue
            run_groups.setdefault((run_id, attempt), []).append(failure)

        artifact_records: list[dict] = []
        log_records: list[dict] = []
        for (run_id, attempt), run_failures in run_groups.items():
            artifact_records.extend(
                self._collect_artifacts(
                    client,
                    prefix,
                    repository,
                    run_id,
                    attempt,
                    run_failures,
                )
            )
            for failure in run_failures:
                job_id = _positive_int(failure.get("job_id"))
                if job_id is None:
                    continue
                log_records.append(
                    self._collect_log(
                        client, prefix, repository, run_id, attempt, job_id, failure
                    )
                )
        available_artifact_slots = max(0, MAX_RECORDS - len(log_records))
        return artifact_records[:available_artifact_slots] + log_records[:MAX_RECORDS]

    def _collect_artifacts(
        self,
        client: GitHub,
        prefix: str,
        repository: str,
        run_id: int,
        attempt: int,
        failures: list[dict],
    ) -> list[dict]:
        run_url = f"https://github.com/{repository}/actions/runs/{run_id}"
        if attempt > 1:
            return [
                _record(
                    repository,
                    run_id,
                    attempt,
                    "artifact",
                    run_url,
                    "run artifacts",
                    "unavailable",
                )
            ]
        run_key = (repository, run_id, attempt)
        log_reserve = min(
            len(
                {
                    item.get("job_id")
                    for item in failures
                    if _positive_int(item.get("job_id")) is not None
                }
            ),
            MAX_LOG_RESERVATION_PER_RUN,
        )
        if not self._can_request(run_key, kind="artifact", reserve=log_reserve):
            return [
                _record(
                    repository,
                    run_id,
                    attempt,
                    "artifact",
                    run_url,
                    "run artifacts",
                    "budget_exhausted",
                )
            ]
        self._consume_request(run_key, kind="artifact")
        try:
            response = client.request(
                "GET",
                f"{prefix}/actions/runs/{run_id}/artifacts",
                query={"per_page": 100},
            )
        except GitHubError:
            return [
                _record(
                    repository,
                    run_id,
                    attempt,
                    "artifact",
                    run_url,
                    "run artifacts",
                    "unavailable",
                )
            ]
        artifacts = response.get("artifacts") if isinstance(response, dict) else None
        if not isinstance(artifacts, list):
            return [
                _record(
                    repository,
                    run_id,
                    attempt,
                    "artifact",
                    run_url,
                    "run artifacts",
                    "unavailable",
                )
            ]
        records: list[dict] = []
        ranked_artifacts = sorted(
            (item for item in artifacts if isinstance(item, dict)),
            key=lambda item: _artifact_rank(item, failures),
            reverse=True,
        )
        omitted_artifacts = len(ranked_artifacts) > MAX_ARTIFACT_RECORDS
        artifact_record_limit = MAX_ARTIFACT_RECORDS - int(omitted_artifacts)
        for artifact in ranked_artifacts:
            if len(records) >= artifact_record_limit:
                break
            artifact_id = _positive_int(artifact.get("id"))
            if artifact_id is None:
                continue
            label = _safe_label(artifact.get("name")) or "artifact"
            source_url = f"{run_url}/artifacts/{artifact_id}"
            common = (repository, run_id, attempt, "artifact", source_url, label)
            if artifact.get("expired") is True:
                records.append(_record(*common, "expired"))
                continue
            size = artifact.get("size_in_bytes")
            if (
                isinstance(size, bool)
                or not isinstance(size, int)
                or size < 0
                or size > MAX_ITEM_BYTES
            ):
                records.append(_record(*common, "oversized"))
                continue
            if size == 0:
                records.append(_record(*common, "unreadable"))
                continue
            if size > self._remaining_bytes() or not self._can_request(
                run_key, kind="artifact", reserve=log_reserve
            ):
                records.append(_record(*common, "budget_exhausted"))
                continue
            self._consume_request(run_key, kind="artifact")
            try:
                data = client.download(
                    f"{prefix}/actions/artifacts/{artifact_id}/zip",
                    max_bytes=min(MAX_ITEM_BYTES, self._remaining_bytes()),
                )
            except GitHubError as error:
                status = "oversized" if "size limit" in str(error) else "unavailable"
                records.append(_record(*common, status))
                continue
            self._bytes += len(data)
            try:
                excerpts = _artifact_texts(data)
            except (UnicodeDecodeError, ValueError, zipfile.BadZipFile):
                records.append(_record(*common, "unreadable"))
                continue
            text = redact_diagnostics("\n".join(excerpts)).strip()
            if not text:
                records.append(_record(*common, "unreadable"))
                continue
            status = "truncated" if len(text) > MAX_TEXT_CHARS else "included"
            records.append(
                _record(*common, status, text=_bounded_excerpt(text, MAX_TEXT_CHARS))
            )
        if omitted_artifacts:
            records.append(
                _record(
                    repository,
                    run_id,
                    attempt,
                    "artifact",
                    run_url,
                    "additional artifacts omitted",
                    "budget_exhausted",
                )
            )
        return records

    def _collect_log(
        self,
        client: GitHub,
        prefix: str,
        repository: str,
        run_id: int,
        attempt: int,
        job_id: int,
        failure: dict,
    ) -> dict:
        run_url = f"https://github.com/{repository}/actions/runs/{run_id}"
        source_url = f"{run_url}/job/{job_id}"
        common = (repository, run_id, attempt, "job_log", source_url, f"job {job_id}")
        run_key = (repository, run_id, attempt)
        if not self._can_request(run_key, kind="log"):
            return _record(*common, "budget_exhausted", job_id=job_id)
        self._consume_request(run_key, kind="log")
        try:
            data = client.download(
                f"{prefix}/actions/jobs/{job_id}/logs",
                max_bytes=min(MAX_ITEM_BYTES, self._remaining_bytes()),
            )
        except GitHubError as error:
            status = "oversized" if "size limit" in str(error) else "unavailable"
            return _record(*common, status, job_id=job_id)
        self._bytes += len(data)
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError:
            return _record(*common, "unreadable", job_id=job_id)
        text = ANSI_ESCAPE.sub("", text)
        if _contains_binary_controls(text):
            return _record(*common, "unreadable", job_id=job_id)
        text = redact_diagnostics(text)
        excerpt = _log_excerpt(text, failure.get("failed_steps"))
        if not excerpt:
            return _record(*common, "unreadable", job_id=job_id)
        status = "truncated" if len(excerpt) > MAX_TEXT_CHARS else "included"
        return _record(
            *common,
            status,
            job_id=job_id,
            text=_bounded_excerpt(excerpt, MAX_TEXT_CHARS),
        )

    def _can_request(
        self,
        run_key: tuple[str, int, int],
        *,
        kind: str,
        reserve: int = 0,
    ) -> bool:
        category_budget = (
            self._artifact_requests if kind == "artifact" else self._log_requests
        )
        category_limit = (
            MAX_ARTIFACT_REQUESTS if kind == "artifact" else MAX_LOG_REQUESTS
        )
        return (
            category_budget < category_limit
            and self._requests + reserve < MAX_REQUESTS
            and self._run_requests.get(run_key, 0) + reserve < MAX_REQUESTS_PER_RUN
            and self._bytes < MAX_TOTAL_BYTES
        )

    def _consume_request(self, run_key: tuple[str, int, int], *, kind: str) -> None:
        self._requests += 1
        if kind == "artifact":
            self._artifact_requests += 1
        else:
            self._log_requests += 1
        self._run_requests[run_key] = self._run_requests.get(run_key, 0) + 1

    def _remaining_bytes(self) -> int:
        return MAX_TOTAL_BYTES - self._bytes


def _artifact_texts(data: bytes) -> list[str]:
    """Read strict UTF-8 text from a raw payload or safe ZIP members."""
    if not data.startswith(b"PK\x03\x04"):
        text = ANSI_ESCAPE.sub("", data.decode("utf-8"))
        if _contains_binary_controls(text):
            raise ValueError("payload contains binary control bytes")
        return [text]
    texts: list[str] = []
    total_size = 0
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        members = archive.infolist()
        if len(members) > MAX_ARCHIVE_MEMBERS:
            raise ValueError("archive contains too many members")
        for member in members:
            if member.is_dir() or member.flag_bits & 0x1:
                continue
            if member.file_size > MAX_ITEM_BYTES:
                continue
            if member.compress_size == 0 and member.file_size:
                continue
            if (
                member.compress_size
                and member.file_size / member.compress_size > MAX_COMPRESSION_RATIO
            ):
                continue
            if total_size + member.file_size > MAX_ARCHIVE_TEXT_BYTES:
                break
            try:
                payload = archive.read(member)
                text = ANSI_ESCAPE.sub("", payload.decode("utf-8"))
            except (
                UnicodeDecodeError,
                RuntimeError,
                NotImplementedError,
                zipfile.BadZipFile,
                zlib.error,
            ):
                continue
            if _contains_binary_controls(text):
                continue
            total_size += len(payload)
            texts.append(text)
    return texts


def _log_excerpt(text: str, failed_steps: Any) -> str:
    step_names = []
    if isinstance(failed_steps, list):
        step_names = [
            name.strip()
            for name in failed_steps
            if isinstance(name, str) and SAFE_STEP_NAME.fullmatch(name)
        ]
    lines = text.splitlines()
    selected: list[str] = []
    active_step = False
    for line in lines:
        lowered = line.casefold()
        if any(name.casefold() in lowered for name in step_names):
            active_step = True
            selected.append(line)
            continue
        if re.search(r"(?i)(##\[group\]|##\[endgroup\]|starting:|complete job)", line):
            active_step = False
        if active_step or any(term in lowered for term in DIAGNOSTIC_TERMS):
            selected.append(line)
    excerpt = "\n".join(selected[-120:])
    return excerpt if excerpt else "\n".join(lines[-40:])


def redact_diagnostics(value: str) -> str:
    """Redact credentials and remove terminal escape and control characters."""
    cleaned = ANSI_ESCAPE.sub("", value)
    cleaned = "".join(char for char in cleaned if char in "\n\r\t" or ord(char) >= 32)
    for pattern, replacement in SECRET_PATTERNS:
        cleaned = pattern.sub(replacement, cleaned)
    return cleaned


def _contains_binary_controls(value: str) -> bool:
    return any(ord(char) < 32 and char not in "\n\r\t" for char in value)


def _bounded_excerpt(value: str, limit: int) -> str:
    if len(value) <= limit:
        return value
    marker = "\n...[middle omitted]...\n"
    side_size = (limit - len(marker)) // 2
    return value[:side_size] + marker + value[-side_size:]


def _artifact_rank(artifact: dict, failures: list[dict]) -> int:
    metadata = " ".join(
        str(failure.get(key, ""))
        for failure in failures
        for key in ("job", "workflow", "category")
    )
    metadata += " " + " ".join(
        step
        for failure in failures
        if isinstance(failure.get("failed_steps"), list)
        for step in failure["failed_steps"]
        if isinstance(step, str)
    )
    terms = set(re.findall(r"[a-z0-9]{3,}", metadata.casefold()))
    artifact_terms = set(
        re.findall(r"[a-z0-9]{3,}", str(artifact.get("name", "")).casefold())
    )
    return len(terms & artifact_terms)


def _safe_label(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    label = re.sub(r"[^A-Za-z0-9 ._+-]", "?", redact_diagnostics(value).strip())[:100]
    return label or None


def _positive_int(value: Any) -> int | None:
    if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
        return None
    return value


def _record(
    repository: str,
    run_id: int,
    attempt: int,
    kind: str,
    source_url: str,
    label: str,
    status: str,
    *,
    job_id: int | None = None,
    text: str | None = None,
) -> dict:
    record = {
        "repository": repository,
        "run_id": run_id,
        "run_attempt": attempt,
        "kind": kind,
        "source_url": source_url,
        "label": label,
        "status": status,
    }
    if job_id is not None:
        record["job_id"] = job_id
    if text is not None:
        record["text"] = text
    return record

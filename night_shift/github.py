"""Read-only GitHub REST API access and GitHub App authentication."""

from __future__ import annotations

import base64
import json
import os
import re
import subprocess
import tempfile
import time
from collections.abc import Iterator, Mapping
from pathlib import Path
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urljoin, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

# Constants.
API_URL = "https://api.github.com"
API_VERSION = "2022-11-28"
USER_AGENT = "night-shift"


class GitHubError(RuntimeError):
    """A GitHub API error with its HTTP status when one is available."""

    def __init__(self, message: str, status: int | None = None):
        super().__init__(message)
        self.status = status


class _SafeRedirectHandler(HTTPRedirectHandler):
    """Keep API redirects on GitHub and permit only HTTPS artifact redirects."""

    def __init__(self, *, allow_artifact_hosts: bool = False):
        super().__init__()
        self._allow_artifact_hosts = allow_artifact_hosts

    def redirect_request(self, request, response, code, message, headers, new_url):
        parsed = urlsplit(new_url)
        allowed_host = parsed.netloc == "api.github.com" or self._allow_artifact_hosts
        if parsed.scheme != "https" or not allowed_host:
            raise HTTPError(
                new_url, code, "Refusing an unsafe GitHub redirect", headers, None
            )
        return super().redirect_request(
            request, response, code, message, headers, new_url
        )


def _open(request: Request, *, timeout: int, allow_artifact_hosts: bool = False):
    opener = build_opener(
        _SafeRedirectHandler(allow_artifact_hosts=allow_artifact_hosts)
    )
    return opener.open(request, timeout=timeout)


class GitHub:
    """Make authenticated requests to GitHub's REST API."""

    def __init__(self, token: str):
        if not token:
            raise ValueError("GitHub token is required")
        self._token = token

    def request(
        self,
        method: str,
        path: str,
        data: Mapping[str, Any] | None = None,
        *,
        query: Mapping[str, Any] | None = None,
    ) -> Any:
        """Request a JSON API resource and return its decoded response."""
        result, _ = self._request(method, path, data, query=query)
        return result

    def paginate(
        self,
        path: str,
        *,
        query: Mapping[str, Any] | None = None,
        key: str | None = None,
    ) -> Iterator[Any]:
        """Yield items from a paginated list or an object containing a list."""
        next_url = self._url(path, query)
        while next_url:
            payload, headers = self._request_url("GET", next_url)
            if isinstance(payload, list):
                items = payload
            elif (
                isinstance(payload, dict) and key and isinstance(payload.get(key), list)
            ):
                items = payload[key]
            else:
                raise GitHubError("GitHub returned an unexpected pagination response")
            yield from items
            next_url = self._next_link(headers.get("Link", ""), next_url)

    def download(self, path: str, *, max_bytes: int) -> bytes:
        """Download a bounded artifact through a GitHub API redirect."""
        url = self._url(path)
        request = Request(
            url,
            headers={
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": API_VERSION,
                "User-Agent": USER_AGENT,
            },
        )
        request.add_unredirected_header("Authorization", f"Bearer {self._token}")
        try:
            with _open(request, timeout=30, allow_artifact_hosts=True) as response:
                if urlsplit(response.geturl()).scheme != "https":
                    raise GitHubError(
                        "GitHub artifact download used an insecure redirect"
                    )
                raw = response.read(max_bytes + 1)
        except (HTTPError, URLError, TimeoutError, OSError) as exc:
            status = exc.code if isinstance(exc, HTTPError) else None
            raise GitHubError(
                "GitHub artifact download failed"
                if status is None
                else f"GitHub artifact download returned HTTP {status}",
                status,
            ) from None
        if len(raw) > max_bytes:
            raise GitHubError("GitHub artifact exceeds the configured size limit")
        return raw

    def revoke(self) -> None:
        """Revoke this installation token before its normal expiration."""
        self.request("DELETE", "/installation/token")

    def _request(
        self,
        method: str,
        path: str,
        data: Mapping[str, Any] | None = None,
        *,
        query: Mapping[str, Any] | None = None,
    ) -> tuple[Any, Mapping[str, str]]:
        return self._request_url(method, self._url(path, query), data)

    def _request_url(
        self,
        method: str,
        url: str,
        data: Mapping[str, Any] | None = None,
    ) -> tuple[Any, Mapping[str, str]]:
        headers = {
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": API_VERSION,
            "User-Agent": USER_AGENT,
        }
        body = json.dumps(data).encode("utf-8") if data is not None else None
        if body is not None:
            headers["Content-Type"] = "application/json"
        request = Request(url, data=body, headers=headers, method=method.upper())
        request.add_unredirected_header("Authorization", f"Bearer {self._token}")
        try:
            with _open(request, timeout=30) as response:
                if urlsplit(response.geturl()).netloc != "api.github.com":
                    raise GitHubError("GitHub API redirected to an untrusted host")
                raw = response.read()
                response_headers = dict(response.headers.items())
        except HTTPError as exc:
            raise GitHubError(
                f"GitHub API returned HTTP {exc.code}", exc.code
            ) from None
        except (URLError, TimeoutError, OSError) as exc:
            raise GitHubError(
                f"GitHub API request failed ({type(exc).__name__})"
            ) from None

        if not raw:
            return None, response_headers
        try:
            return json.loads(raw), response_headers
        except (json.JSONDecodeError, UnicodeDecodeError):
            raise GitHubError("GitHub API returned a non-JSON response") from None

    @staticmethod
    def _url(path: str, query: Mapping[str, Any] | None = None) -> str:
        if path.startswith("https://"):
            url = path
        else:
            url = urljoin(f"{API_URL}/", path.lstrip("/"))
        parsed = urlsplit(url)
        if parsed.scheme != "https" or parsed.netloc != "api.github.com":
            raise GitHubError("Refusing to request an untrusted GitHub API URL")
        if not query:
            return url
        values: list[tuple[str, str]] = []
        for name, value in query.items():
            if value is None:
                continue
            if isinstance(value, (list, tuple)):
                values.extend((name, str(item)) for item in value)
            else:
                values.append((name, str(value)))
        suffix = urlencode(values)
        return f"{url}{'&' if parsed.query else '?'}{suffix}"

    @staticmethod
    def _next_link(link_header: str, current_url: str) -> str | None:
        for link in link_header.split(","):
            match = re.match(r'\s*<([^>]+)>\s*;\s*rel="?([^";]+)', link)
            if match and match.group(2) == "next":
                return GitHub._url(urljoin(current_url, match.group(1)))
        return None


def installation_token(
    app_id: str | int,
    private_key: str,
    owner: str,
    *,
    repositories: list[str] | None = None,
    permissions: Mapping[str, str] | None = None,
) -> str:
    """Create an installation token scoped to one organization's installation."""
    try:
        jwt = _app_jwt(str(app_id), private_key)
    except (GitHubError, ValueError) as exc:
        raise GitHubError(
            f"GitHub App credential validation failed. {exc}. "
            "Check the numeric App ID and complete PEM private key."
        ) from exc
    app_client = GitHub(jwt)
    try:
        installation = app_client.request("GET", f"/orgs/{owner}/installation")
    except GitHubError as exc:
        raise GitHubError(
            f"GitHub App installation lookup failed. {exc}. "
            "Check the App ID, matching private key, and organization installation.",
            exc.status,
        ) from exc
    if not isinstance(installation, dict) or not installation.get("id"):
        raise GitHubError(
            "GitHub App installation lookup returned no installation ID. "
            "Check that the app is installed on the organization."
        )

    payload: dict[str, Any] = {}
    if repositories is not None:
        payload["repositories"] = repositories
    if permissions is not None:
        payload["permissions"] = dict(permissions)
    try:
        response = app_client.request(
            "POST", f"/app/installations/{installation['id']}/access_tokens", payload
        )
    except GitHubError as exc:
        raise GitHubError(
            f"GitHub App installation token creation failed. {exc}. "
            "Check the installation's approved permissions and repository access.",
            exc.status,
        ) from exc
    if (
        not isinstance(response, dict)
        or not isinstance(response.get("token"), str)
        or not response["token"]
    ):
        raise GitHubError("GitHub App installation token creation returned no token.")
    return response["token"]


def _app_jwt(app_id: str, private_key: str) -> str:
    if not app_id.isdigit():
        raise ValueError("GitHub App ID must be an integer")
    now = int(time.time())
    header = _base64url(
        json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode()
    )
    claims = _base64url(
        json.dumps(
            {"iat": now - 60, "exp": now + 540, "iss": app_id},
            separators=(",", ":"),
        ).encode()
    )
    message = f"{header}.{claims}".encode("ascii")
    key_path: str | None = None
    try:
        if "-----BEGIN" in private_key:
            with tempfile.NamedTemporaryFile(
                "w", encoding="utf-8", delete=False
            ) as key_file:
                key_file.write(private_key)
                key_path = key_file.name
        else:
            candidate = Path(private_key)
            if not candidate.is_file():
                raise ValueError(
                    "GitHub App private key must be a PEM value or file path"
                )
            key_path = str(candidate)
        result = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", key_path],
            input=message,
            capture_output=True,
            check=True,
            timeout=15,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        raise GitHubError(
            f"Could not sign GitHub App JWT ({type(exc).__name__})"
        ) from None
    finally:
        if key_path and "-----BEGIN" in private_key:
            try:
                os.unlink(key_path)
            except OSError:
                pass
    return f"{message.decode('ascii')}.{_base64url(result.stdout)}"


def _base64url(value: bytes) -> str:
    return base64.urlsafe_b64encode(value).rstrip(b"=").decode("ascii")

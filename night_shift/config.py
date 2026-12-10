"""Load trusted Night Shift configuration."""

# Standard library imports.
import json
import re
from dataclasses import dataclass
from pathlib import Path

REPOSITORY = re.compile(r"[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+\Z")
SHA = re.compile(r"[a-f0-9]{40}\Z")
DRAFT_CATEGORIES = {"lint", "format"}


@dataclass(frozen=True)
class Config:
    """Settings controlled by the Night Shift repository."""

    organizations: list[str]
    exclusions: list[str]
    include_private_details: bool
    assets: dict[str, str]
    pilot: dict[str, dict]


def load_config(path: Path) -> Config:
    """Read the configuration and reject incomplete pilot entries."""
    value = json.loads(path.read_text(encoding="utf-8"))
    organizations = value["organizations"]
    if (
        not isinstance(organizations, list)
        or not organizations
        or any(
            not isinstance(name, str) or not re.fullmatch(r"[a-zA-Z0-9-]+", name)
            for name in organizations
        )
    ):
        raise ValueError("organizations must list GitHub organization names")
    owners = list(dict.fromkeys(name.lower() for name in organizations))

    exclusions = value.get("exclude_repositories", [])
    if not isinstance(exclusions, list) or any(
        not isinstance(name, str) or not REPOSITORY.fullmatch(name)
        for name in exclusions
    ):
        raise ValueError("exclude_repositories must list owner/repository names")
    private = value.get("include_private_details", False)
    if not isinstance(private, bool):
        raise ValueError("include_private_details must be true or false")
    assets = value["assets"]
    if (
        not isinstance(assets, dict)
        or set(assets) != {"agents", "skills"}
        or any(
            not isinstance(ref, str) or not SHA.fullmatch(ref)
            for ref in assets.values()
        )
    ):
        raise ValueError(
            "assets must pin agents and skills to complete Git commit SHAs"
        )

    pilot = value.get("pilot", {})
    if not isinstance(pilot, dict):
        raise ValueError("pilot must map repository names to repair policies")
    policies = {}
    for name, policy in pilot.items():
        if not REPOSITORY.fullmatch(name) or name.split("/")[0].lower() not in owners:
            raise ValueError(
                f"Pilot repository {name} is outside configured organizations"
            )
        if not isinstance(policy, dict):
            raise ValueError(f"Invalid policy for {name}")
        paths = policy.get("paths")
        checks = policy.get("checks")
        categories = policy.get("categories", ["lint", "format"])
        group = policy.get("reuse_group", "")
        if (
            not isinstance(paths, list)
            or not paths
            or any(not isinstance(item, str) or not item for item in paths)
        ):
            raise ValueError(f"Specify allowed paths for {name}")
        if (
            not isinstance(checks, list)
            or not checks
            or any(
                not isinstance(check, list)
                or not check
                or any(not isinstance(arg, str) or not arg for arg in check)
                for check in checks
            )
        ):
            raise ValueError(
                f"Specify verification commands as argument lists for {name}"
            )
        if (
            not isinstance(categories, list)
            or not categories
            or any(
                not isinstance(category, str) or category not in DRAFT_CATEGORIES
                for category in categories
            )
        ):
            raise ValueError(f"Pilot categories for {name} must be lint or format")
        if not isinstance(group, str) or len(group) > 80:
            raise ValueError(f"Invalid reuse_group for {name}")
        policies[name.lower()] = {
            "paths": paths,
            "checks": checks,
            "categories": categories,
            "reuse_group": group,
        }
    return Config(
        owners, [name.lower() for name in exclusions], private, assets, policies
    )

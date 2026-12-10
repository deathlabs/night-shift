"""Run the Night Shift workflow steps."""

# Standard library imports.
import argparse
from pathlib import Path

# Local imports.
from night_shift import pipeline
from night_shift.codex import repair_prompt, stage_assets, triage_prompt
from night_shift.config import load_config


def main() -> None:
    """Dispatch to the selected Night Shift step."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=Path("night-shift.json"))
    commands = parser.add_subparsers(dest="command", required=True)

    collect = commands.add_parser("collect")
    collect.add_argument("report", type=Path)
    collect.add_argument("mode", choices=("report", "draft", "dry-run"))
    collect.add_argument("--triage-evidence", type=Path)

    assets = commands.add_parser("assets")
    assets.add_argument("codex_home", type=Path)
    assets.add_argument("skills_directory", type=Path)

    triage = commands.add_parser("triage")
    triage.add_argument("report", type=Path)
    triage.add_argument("prompt", type=Path)
    triage.add_argument("--triage-evidence", type=Path)

    for name in ("checkout", "proposal", "capture", "verify"):
        target = commands.add_parser(name)
        target.add_argument("report", type=Path)
        target.add_argument("target")
        target.add_argument("checkout", type=Path)
        if name == "proposal":
            target.add_argument("prompt", type=Path)
        if name == "verify":
            target.add_argument("patches", type=Path)
        if name in {"capture", "verify"}:
            target.add_argument("output", type=Path)

    publish = commands.add_parser("publish")
    publish.add_argument("report", type=Path)
    publish.add_argument("verified", type=Path)
    publish.add_argument("output", type=Path)

    finish = commands.add_parser("finish")
    finish.add_argument("report", type=Path)
    finish.add_argument("findings", type=Path)
    finish.add_argument("verified", type=Path)
    finish.add_argument("published", type=Path)

    args = parser.parse_args()
    match args.command:
        case "collect":
            pipeline.collect(
                load_config(args.config),
                args.report,
                args.mode,
                triage_evidence=args.triage_evidence,
            )
        case "assets":
            stage_assets(
                load_config(args.config).assets, args.codex_home, args.skills_directory
            )
        case "triage":
            report = pipeline.read_json(args.report / "report.json")
            args.prompt.parent.mkdir(parents=True, exist_ok=True)
            args.prompt.write_text(
                triage_prompt(report, evidence_path=args.triage_evidence),
                encoding="utf-8",
            )
        case "publish":
            report = pipeline.read_json(args.report / "report.json")
            if report["mode"] != "draft":
                raise ValueError("Publishing requires draft mode")
            targets = pipeline.read_json(args.report / "targets.json")
            pipeline.publish_verified(targets, args.verified, args.output)
        case "finish":
            pipeline.finish(args.report, args.findings, args.verified, args.published)
        case _:
            target = pipeline.read_json(args.report / "targets.json")[args.target]
            match args.command:
                case "checkout":
                    pipeline.checkout_target(target, args.checkout)
                case "proposal":
                    cached = pipeline.matching_patch(target, args.report, args.checkout)
                    pipeline.output("needs_codex", str(cached is None).lower())
                    args.prompt.parent.mkdir(parents=True, exist_ok=True)
                    (args.prompt.parent / "patch" / f"patch-{args.target}").mkdir(
                        parents=True, exist_ok=True
                    )
                    args.prompt.write_text(repair_prompt(target), encoding="utf-8")
                case "capture":
                    pipeline.capture_patch(
                        target, args.report, args.checkout, args.output
                    )
                case "verify":
                    pipeline.verify_target(
                        target, args.checkout, args.patches, args.output
                    )


if __name__ == "__main__":
    main()

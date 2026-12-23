#!/usr/bin/env python3
"""Summarize tools, agents, skills, and token usage for a Codex session or directory.

Tool calls made inside `exec` are counted from the JavaScript source, not from
execution. Loops and branches can make these counts differ from what ran.
A helper run through `eval(load(...))` that cannot be resolved is "<indirect>".
Agents named by a parent but never read have null tokens, skills, and tools.
"""

# Standard library imports.
import json
import re
import shlex
from argparse import ArgumentParser
from collections import Counter, defaultdict
from collections.abc import Iterator
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from typing import Any, TypedDict

READ_COMMAND = re.compile(r"\b(?:cat|sed|head|tail|less|bat|Get-Content)\b")
SKILL_PATH = re.compile(r"([\w.-]+|\*)/SKILL\.md\b")
SKILL_BRACES = re.compile(r"\{([\w.-]+(?:,[\w.-]+)+)\}/SKILL\.md\b")
# Skip comments and quoted text, including shell commands and patch contents.
EXEC_CALL = re.compile(
    r"""//[^\n]*|/\*[\s\S]*?\*/|(["'`])(?:\\[\s\S]|(?!\1)[^\\])*\1"""
    r"""|\btools\s*(?:\.\s*(?P<direct>[\w$]+)|"""
    r"""\[\s*["'`](?P<indexed>[\w$]+)["'`]\s*\])\s*\(""",
)
CMD_PROPERTY = re.compile(
    r"""\s*\{(?:[^{}"'`]|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')*?"""
    r"""["']?\bcmd["']?\s*:\s*(["'`])((?:\\[\s\S]|(?!\1)[^\\])*)\1""",
)


STRING = r"""(?:"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'|`(?:\\[\s\S]|[^`\\])*`)"""
# Comments and strings are matched first so that their contents are skipped.
HELPER_CALL = re.compile(
    rf"""//[^\n]*|/\*[\s\S]*?\*/|{STRING}"""
    rf"""|\bstore\s*\(\s*(?P<store_key>{STRING})\s*,\s*(?P<body>{STRING})"""
    rf"""|\beval\s*\(\s*load\s*\(\s*(?P<load_key>{STRING})\s*\)\s*\)"""
    rf"""(?:\s*\(\s*(?P<argument>{STRING})?)?"""
)


def unquote(literal: str) -> str:
    """Decode the common escapes in a JavaScript string literal."""
    return re.sub(
        r"\\([nrt\\'`\"$])",
        lambda m: {"n": "\n", "r": "\r", "t": "\t"}.get(m[1], m[1]),
        literal[1:-1],
    )


def direct_tools(source: str) -> Iterator[tuple[int, str, str | None]]:
    """Find tool calls written in the source, with their positions."""
    for match in EXEC_CALL.finditer(source):
        name = match["direct"] or match["indexed"]
        if not name:
            continue
        command = None
        if name == "exec_command":
            prop = CMD_PROPERTY.match(source, match.end())
            if prop and source[prop.end() :].lstrip().startswith((",", "}")):
                command = unquote(prop[1] + prop[2] + prop[1])
        yield match.start(), name, command


def helper_command(helper: str, argument: str | None) -> str | None:
    """Apply a literal argument to a stored helper that passes it to cmd."""
    parameter = re.match(r"\s*(?:async\s*)?\(?\s*([\w$]+)", helper)
    if argument is None or parameter is None:
        return None
    name = re.escape(parameter[1])
    shorthand = parameter[1] == "cmd" and re.search(r"\{\s*cmd\s*[,}]", helper)
    if not shorthand and not re.search(rf"\bcmd\s*:[^,}}]*\b{name}\b", helper):
        return None
    prefix = "cd\n" if re.search(r"""\bcmd\s*:\s*["'`]cd\s""", helper) else ""
    return prefix + unquote(argument)


def exec_tools(
    source: str, helpers: dict[str, str] | None = None
) -> Iterator[tuple[str, str | None]]:
    """Read tool calls, including stored helpers, without executing session code."""
    helpers = {} if helpers is None else helpers
    calls = list(direct_tools(source))
    for match in HELPER_CALL.finditer(source):
        if match["store_key"]:
            helpers[unquote(match["store_key"])] = unquote(match["body"])
        elif match["load_key"]:
            helper = helpers.get(unquote(match["load_key"]), "")
            found = list(direct_tools(helper))
            for _, name, command in found:
                if name == "exec_command" and command is None:
                    command = helper_command(helper, match["argument"])
                calls.append((match.start(), name, command))
            if not found:
                calls.append((match.start(), "<indirect>", None))
    for _, name, command in sorted(calls, key=lambda call: call[0]):
        yield name, command


def command_names(command: str) -> Iterator[str]:
    """Extract command names from simple shell lists and pipelines."""
    lexer = shlex.shlex(
        command.replace("\\\n", ""), posix=True, punctuation_chars=";&|()\n<>"
    )
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    lexer.commenters = ""
    start = True
    try:
        for token in lexer:
            if token.startswith("#"):
                for rest in lexer:
                    if "\n" in rest:
                        break
                start = True
            elif token == "<<":
                # A here-document contains input data, not shell commands.
                delimiter = next(lexer)
                for line in lexer.instream:
                    if line.rstrip("\r\n").lstrip("\t") == delimiter:
                        break
                start = True
            elif re.fullmatch(r"[;&|()\n]+", token):
                start = True
            elif start and not re.match(r"^[A-Za-z_]\w*=", token):
                if token in {
                    "if",
                    "then",
                    "elif",
                    "else",
                    "fi",
                    "do",
                    "done",
                    "while",
                    "until",
                    "!",
                    "{",
                    "}",
                }:
                    continue
                if token and token not in {"for", "case", "esac"}:
                    yield Path(token).name
                start = False
    except (ValueError, StopIteration):
        # Truncated shell input can end inside a quote or here-document.
        return


def records(path: Path) -> Iterator[dict[str, Any]]:
    with path.open(encoding="utf-8") as file:
        for number, line in enumerate(file, 1):
            if not line.strip():
                continue
            try:
                record = json.loads(line)
            except json.JSONDecodeError as error:
                raise ValueError(
                    f"Invalid JSON on line {number}: {error.msg}"
                ) from error
            if not isinstance(record, dict) or not isinstance(
                record.get("payload"), dict
            ):
                raise TypeError(f"Expected a Codex session record on line {number}")
            yield record


def skill_reads(command: str) -> Iterator[str]:
    command = SKILL_BRACES.sub(
        lambda m: " ".join(f"{name}/SKILL.md" for name in m[1].split(",")), command
    )
    for part in re.split(r"&&|[;|\n]|\\n", command):
        reader = READ_COMMAND.search(part)
        if reader:
            for name in SKILL_PATH.findall(part, reader.end()):
                yield "<glob>" if name == "*" else name


TOKEN_FIELDS = (
    "input_tokens",
    "cached_input_tokens",
    "output_tokens",
    "reasoning_output_tokens",
)


TokenCounts = dict[str, Counter[tuple[str, str]]]


def token_counts() -> TokenCounts:
    return {field: Counter() for field in TOKEN_FIELDS}


def format_tokens(
    counts: TokenCounts,
) -> dict[str, dict[str, dict[str, dict[str, int]]]]:
    inputs: dict[str, dict[str, dict[str, int]]] = {}
    outputs: dict[str, dict[str, dict[str, int]]] = {}
    for key, total in counts["input_tokens"].items():
        model, effort = key
        cached = counts["cached_input_tokens"][key]
        reasoning = counts["reasoning_output_tokens"][key]
        inputs.setdefault(model, {})[effort] = {
            "cached": cached,
            "uncached": total - cached,
        }
        outputs.setdefault(model, {})[effort] = {
            "reasoning": reasoning,
            "non_reasoning": counts["output_tokens"][key] - reasoning,
        }
    return {"input": inputs, "output": outputs}


def agent_identity(metadata: dict[str, Any], linked: dict[str, Any]) -> dict[str, Any]:
    source = metadata.get("source")
    subagent = source.get("subagent") if isinstance(source, dict) else None
    spawn = subagent.get("thread_spawn", {}) if isinstance(subagent, dict) else {}
    parent = (
        metadata.get("parent_thread_id")
        or spawn.get("parent_thread_id")
        or linked.get("parent_agent_id")
    )
    role = metadata.get("agent_role") or spawn.get("agent_role")
    if not role and isinstance(subagent, dict) and subagent.get("other") == "guardian":
        role = "guardian"
    if not role:
        role = linked.get("role")
    path = metadata.get("agent_path") or spawn.get("agent_path")
    if metadata and not parent and subagent is None and not path:
        path = "/root"
    task = linked.get("task_name")
    if not task and path and path != "/root":
        task = path.rsplit("/", 1)[-1]
    return {
        "started_at": metadata.get("timestamp"),
        "ended_at": None,
        "parent_agent_id": parent,
        "agent_id": metadata.get("id") or metadata.get("session_id"),
        "agent_path": path,
        "role": role,
        "task_name": task,
        "nickname": metadata.get("agent_nickname") or spawn.get("agent_nickname"),
    }


class ModelActivity(TypedDict):
    skills_read: Counter[str]
    tools_called: Counter[str]


class AgentActivity(TypedDict):
    by_model: dict[str, ModelActivity]
    invocations: list[list[str]]


def agent_activity() -> AgentActivity:
    return {
        "by_model": {},
        "invocations": [],
    }


def invocation_commands(command: str | None) -> list[str]:
    if command is None:
        return ["<unresolved>"]
    if not command.strip():
        return []
    return list(command_names(command)) or ["<unresolved>"]


def ascending_counts(counts: Counter[str]) -> dict[str, int]:
    return dict(sorted(counts.items(), key=lambda pair: pair[1]))


def collect_session(
    path: Path,
    activities: defaultdict[str, AgentActivity],
    totals: defaultdict[str, TokenCounts],
    seen: set[tuple] | None,
    identities: dict[str, dict[str, Any]],
    helpers: defaultdict[str, dict[str, str]],
    response_ids: set[str],
) -> None:
    spawn_calls: dict[str, dict[str, Any]] = {}
    turn = None
    thread = active = str(path)
    root_thread = thread
    has_metadata = False
    first_timestamp = None
    ended_at = None
    model = effort = "unknown"
    snapshots = defaultdict(token_counts)
    # (thread, model, turn, usage) for each response; effort is resolved afterward.
    responses: list[tuple[str, str, str | None, dict[str, int]]] = []
    recorded: set[str] = set()
    efforts: dict[str, str] = {}
    previous: dict[str, int] = {}

    for record in records(path):
        first_timestamp = first_timestamp or record.get("timestamp")
        payload = record["payload"]
        kind = payload.get("type")
        if record["type"] == "session_meta" and not has_metadata:
            # Later metadata may belong to a parent in replayed history.
            thread = active = (
                payload.get("id") or payload.get("session_id") or str(path)
            )
            identity = agent_identity(payload, identities.get(thread, {}))
            identity["started_at"] = identity["started_at"] or first_timestamp
            identities[thread] = identity
            root_thread = (
                payload.get("session_id") or identity["parent_agent_id"] or thread
            )
            activities.setdefault(thread, agent_activity())
            has_metadata = True
        if record["type"] == "event_msg" and kind == "item_completed":
            # The completion links a spawn request to its child thread.
            item = payload.get("item") or {}
            child = item.get("agent_thread_id")
            if child and item.get("id") in spawn_calls:
                details = spawn_calls[item["id"]]
                identities.setdefault(child, agent_identity({"id": child}, details))
                activities.setdefault(child, agent_activity())
            continue
        if record["type"] == "event_msg" and kind == "task_started":
            effort = "unknown"
            # Forked files can replay root turns before the subagent starts.
            attribution = payload.get("turn_attribution") or {}
            turn = attribution.get("turn_id") or payload.get("turn_id")
            root = attribution.get("root_turn_id") or payload.get("root_turn_id")
            active = root_thread if turn and turn == root else thread
            if active != thread:
                identities.setdefault(active, agent_identity({"id": active}, {}))
            else:
                # A new turn reopens an otherwise completed session.
                ended_at = None
            continue
        if record["type"] == "event_msg" and kind in {"task_complete", "turn_aborted"}:
            if active == thread:
                ended_at = record.get("timestamp")
            continue
        if record["type"] in {"session_meta", "turn_context", "token_usage_record"}:
            model = payload.get("model") or model
            if record["type"] == "turn_context":
                effort = payload.get("effort") or "unknown"
                if payload.get("turn_id"):
                    efforts[payload["turn_id"]] = effort
            if record["type"] == "token_usage_record" and payload.get("usage"):
                owner = payload.get("thread_id") or active
                recorded.add(owner)
                response_id = payload.get("response_id")
                if response_id:
                    if response_id in response_ids:
                        continue
                    response_ids.add(response_id)
                responses.append(
                    (owner, model, payload.get("turn_id"), payload["usage"])
                )
            continue
        if record["type"] == "event_msg" and kind == "token_count":
            snapshot = (payload.get("info") or {}).get("total_token_usage")
            if snapshot:
                # Replayed snapshots still establish the baseline for local turns.
                if seen is not None and turn:
                    key_id = (
                        "snapshot",
                        turn,
                        *(snapshot.get(field, 0) for field in TOKEN_FIELDS),
                    )
                    if key_id in seen:
                        previous = snapshot
                        continue
                    seen.add(key_id)
                # Attribute only the change since the preceding cumulative snapshot.
                counts = snapshots[active]
                for field in TOKEN_FIELDS:
                    current = snapshot.get(field, 0)
                    prior = previous.get(field, 0)
                    counts[field][model, effort] += (
                        current - prior if current >= prior else current
                    )
                previous = snapshot
            continue
        if record.get("type") != "response_item":
            continue
        if kind not in {
            "function_call",
            "custom_tool_call",
            "web_search_call",
            "image_generation_call",
            "local_shell_call",
        }:
            continue
        if seen is not None:
            call_id = payload.get("call_id") or payload.get("id")
            if call_id:
                key_id = ("call", call_id)
                if key_id in seen:
                    continue
                seen.add(key_id)
        activity = activities[active]
        counts_by_model = activity["by_model"]
        if model not in counts_by_model:
            counts_by_model[model] = {"skills_read": Counter(), "tools_called": Counter()}
        skills = counts_by_model[model]["skills_read"]
        tools = counts_by_model[model]["tools_called"]
        invocations = activity["invocations"]
        if kind in {"web_search_call", "image_generation_call", "local_shell_call"}:
            tools[kind.removesuffix("_call")] += 1
            if kind == "local_shell_call":
                skills.update(skill_reads(" ".join(payload["action"]["command"])))
            continue
        name = payload["name"]
        if name == "exec":
            source = payload.get("input", "")
            for tool, command in exec_tools(source, helpers[active]):
                tools[tool] += 1
                if tool == "exec_command":
                    invocations.append(
                        ["javascript"]
                        if command is None
                        else invocation_commands(command)
                    )
            skills.update(skill_reads(source))
            continue

        tools[name] += 1
        if name in {
            "spawn_agent",
            "exec_command",
            "shell_command",
            "shell",
            "read_file",
        }:
            args = payload.get("arguments") or "{}"
            if isinstance(args, str):
                args = json.loads(args)
            if name == "spawn_agent":
                if payload.get("call_id"):
                    spawn_calls[payload["call_id"]] = {
                        "parent_agent_id": active,
                        "role": args.get("agent_type"),
                        "task_name": args.get("task_name"),
                    }
            elif name == "read_file":
                skills.update(
                    SKILL_PATH.findall(args.get("path") or args.get("file_path", ""))
                )
            else:
                command = args.get("cmd", args.get("command"))
                if isinstance(command, list):
                    command = " ".join(command)
                if name == "exec_command":
                    invocations.append(invocation_commands(command))
                skills.update(skill_reads(command or ""))

    if not has_metadata:
        identities[thread] = agent_identity({}, {})
        identities[thread]["started_at"] = first_timestamp
    identities[thread]["ended_at"] = ended_at

    # Per-response records name their thread and are preferred. Cumulative
    # snapshots are only used for threads that have no records in this file.
    tokens = defaultdict(token_counts)
    for name, usage in snapshots.items():
        if name not in recorded:
            tokens[name] = usage
    for owner, used_model, turn_id, usage in responses:
        key = used_model, efforts.get(turn_id, "unknown")
        for field in TOKEN_FIELDS:
            tokens[owner][field][key] += usage.get(field, 0)
    for name, usage in tokens.items():
        identities.setdefault(name, agent_identity({"id": name}, {}))
        activities.setdefault(name, agent_activity())
        for field, counts in usage.items():
            totals[name][field].update(counts)


def format_agents(
    identities: dict[str, dict[str, Any]],
    activities: dict[str, AgentActivity],
    tokens: defaultdict[str, TokenCounts],
) -> list[dict[str, object]]:
    agents = []
    for name, activity in activities.items():
        has_tokens = name in tokens  # Check before tokens[name] creates it.
        skills: Counter[str] = Counter()
        tools: Counter[str] = Counter()
        by_model = {}
        for model, counts in activity["by_model"].items():
            skills.update(counts["skills_read"])
            tools.update(counts["tools_called"])
            by_model[model] = {
                "reads": counts["skills_read"].total(),
                "calls": counts["tools_called"].total(),
            }
        agent = {
            **identities[name],
            "tokens": format_tokens(tokens[name]),
            "activity_by_model": by_model,
            "skills_read": ascending_counts(skills),
            "tools_called": {
                tool: activity["invocations"] if tool == "exec_command" else count
                for tool, count in ascending_counts(tools).items()
            },
        }
        if (
            agent["started_at"] is None
            and not has_tokens
            and not tools
            and not skills
        ):
            agent.update(tokens=None, skills_read=None, tools_called=None)
        agents.append(agent)
    return agents


def conversation_files(directory: Path) -> dict[str, list[Path]]:
    """Resolve parent chains and visit each parent before its inherited history."""
    parents: dict[str, str] = {}
    sessions: dict[Path, str] = {}
    root_ids: dict[str, str] = {}
    for file in sorted(directory.rglob("*.jsonl")):
        if not file.is_file():
            continue
        try:
            metadata = next(
                (
                    row["payload"]
                    for row in records(file)
                    if row["type"] == "session_meta"
                ),
                {},
            )
        except (ValueError, TypeError) as error:
            raise ValueError(f"{file}: {error}") from error
        session = metadata.get("session_id")
        thread = metadata.get("id") or session or str(file.relative_to(directory))
        sessions[file] = thread
        if session and session != thread:
            root_ids[thread] = session
        source = metadata.get("source")
        subagent = source.get("subagent") if isinstance(source, dict) else None
        spawn = subagent.get("thread_spawn", {}) if isinstance(subagent, dict) else {}
        parent = metadata.get("parent_thread_id") or spawn.get("parent_thread_id")
        if parent and parent != thread:
            parents[thread] = parent
        elif session and session != thread:
            parents[thread] = session

    if not sessions:
        raise ValueError("No JSONL files found")

    groups = defaultdict(list)
    for file, thread in sessions.items():
        recorded_root = root_ids.get(thread)
        visited = set()
        while thread in parents:
            if thread in visited:
                raise ValueError(f"Circular parent thread references in {file}")
            visited.add(thread)
            thread = parents[thread]
        # A date directory may omit an intermediate parent.
        groups[recorded_root or thread].append((len(visited), file))
    return {
        root: [file for _, file in sorted(members)] for root, members in groups.items()
    }


def summarize_conversation(files: list[Path]) -> list[dict[str, object]]:
    seen: set[tuple] | None = set() if len(files) > 1 else None
    activities = defaultdict(agent_activity)
    tokens = defaultdict(token_counts)
    identities: dict[str, dict[str, Any]] = {}
    helpers: defaultdict[str, dict[str, str]] = defaultdict(dict)
    response_ids: set[str] = set()
    for file in files:
        try:
            collect_session(
                file, activities, tokens, seen, identities, helpers, response_ids
            )
        except (OSError, ValueError, KeyError, TypeError) as error:
            raise ValueError(f"{file}: {error}") from error
    return format_agents(identities, activities, tokens)


def summarize(path: Path) -> list[dict[str, object]]:
    if not path.is_dir():
        return summarize_conversation([path])
    conversations = []
    groups = conversation_files(path)
    # Conversations are independent. Files within one stay in a single process,
    # in order, because they share deduplication state.
    with ProcessPoolExecutor() as pool:
        results = list(pool.map(summarize_conversation, groups.values()))
    for root, agents in zip(groups, results):
        starts = [a["started_at"] for a in agents if isinstance(a["started_at"], str)]
        ends = [a["ended_at"] for a in agents if isinstance(a["ended_at"], str)]
        unfinished = any(a["started_at"] and not a["ended_at"] for a in agents)
        conversations.append(
            {
                "started_at": min(starts, default=None),
                "ended_at": None if unfinished else max(ends, default=None),
                "conversation_id": root,
                "agents": agents,
            }
        )
    return conversations


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument(
        "session",
        type=Path,
        help="Codex JSONL file or directory to scan recursively and group by conversation",
    )
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        metavar="FILE",
        help="Write compact JSON to FILE instead of printing to stdout",
    )
    args = parser.parse_args()
    try:
        stats = summarize(args.session.expanduser())
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.error(f"Cannot parse {args.session}: {error}")
    if args.output is None:
        print(json.dumps(stats, indent=2))
        return

    output = args.output.expanduser()
    try:
        if output.exists() and output.samefile(args.session.expanduser()):
            parser.error("The output file must differ from the input file")
        with output.open("w", encoding="utf-8") as file:
            json.dump(stats, file, separators=(",", ":"))
    except OSError as error:
        parser.error(f"Cannot write {output}: {error}")


if __name__ == "__main__":
    main()

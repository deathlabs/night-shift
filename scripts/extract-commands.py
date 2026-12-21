#!/usr/bin/env python3
"""Extract literal tool names without evaluating JavaScript or running shell input."""

import json
import re
import shlex
import sys

NAME = re.compile(r"[a-zA-Z0-9_][a-zA-Z0-9_.+-]*")
ASSIGNMENT = re.compile(r"[a-zA-Z_][a-zA-Z0-9_]*=")
SHELL_TOOLS = {"exec_command", "shell", "shell_command"}
SHELLS = {"sh", "bash", "dash", "zsh", "ksh"}
# Consume quoted text and comments before looking for tool calls.
STRING = r"""'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|`(?:\\.|[^`\\])*`"""
JS_TOKEN = re.compile(
    rf"""{STRING}|//[^\n]*|/\*.*?\*/|(?<![\w.])tools\.(\w+)\s*\(\s*""",
    re.DOTALL | re.ASCII,
)
PROPERTY = re.compile(
    rf"""(?<![\w$])(?:['"]?(?:cmd|command)['"]?)\s*:\s*({STRING})|{STRING}|//[^\n]*|/\*.*?\*/|[{{}}]""",
    re.DOTALL,
)
SHELL_TOKEN = re.compile(
    rf"""({STRING}|\\.|[0-9]*[<>]&[0-9-])|(?<!\S)\#[^\n]*|[;&|()\n]+""", re.DOTALL
)
HEREDOC = re.compile(r"""(?<!<)<<-?\s*(['"]?)([\w.-]+)\1""")


def without_bodies(source: str) -> str:
    """Skip here-document data, including the remainder of an incomplete document."""
    lines = []
    delimiters = []
    for line in source.splitlines(keepends=True):
        if delimiters:
            if line.strip() == delimiters[0]:
                delimiters.pop(0)
            continue
        lines.append(line)
        delimiters.extend(match[2] for match in HEREDOC.finditer(line))
    return "".join(lines)


def executable(words: list[str], depth: int) -> list[str]:
    """Unwrap common command prefixes and shell -c programs."""
    wrapped = False
    for index, word in enumerate(words):
        if ASSIGNMENT.match(word) or word in {
            "!",
            "if",
            "then",
            "else",
            "elif",
            "while",
            "do",
            "until",
            "{",
        }:
            continue
        if wrapped and word.startswith("-"):
            continue
        name = word.rsplit("/", 1)[-1]
        if name in {"sudo", "env", "command", "nohup", "time", "builtin", "exec"}:
            wrapped = True
            continue
        if name in SHELLS and depth < 8:
            for pos in range(index + 1, len(words) - 1):
                if not words[pos].startswith("-"):
                    break
                if "c" in words[pos]:
                    return shell_names(words[pos + 1], depth + 1) or [name]
        if name in {"fi", "done", "for", "case", "esac", "in", "function"}:
            return []
        return [name] if NAME.fullmatch(name) else []
    return []


def shell_names(command: str, depth: int = 0) -> list[str]:
    names = []
    source = without_bodies(command)
    start = 0
    for token in SHELL_TOKEN.finditer(source + "\n"):
        if token[1]:
            continue
        try:
            words = shlex.split(source[start : token.start()])
        except ValueError:
            break
        names.extend(executable(words, depth))
        start = token.end()
    return names


def literal_command(source: str, start: int) -> str | None:
    """Find a literal command in the options object, ignoring other strings."""
    if not source.startswith("{", start):
        return None
    for part in PROPERTY.finditer(source, start + 1):
        if part[0] in {"{", "}"}:
            break
        if part[1]:
            return part[1][1:-1]
    return None


def wrapped_names(source: str) -> list[str]:
    names = []
    for token in JS_TOKEN.finditer(source):
        tool = token[1]
        if not tool:
            continue
        literal = literal_command(source, token.end()) if tool in SHELL_TOOLS else None
        if not literal:
            names.append(tool)
            continue
        command = re.sub(
            r"""\\([nrt'"\\`])""",
            lambda m: {"n": "\n", "r": "\r", "t": "\t"}.get(m[1], m[1]),
            literal,
        )
        names.extend(shell_names(command) or [tool])
    return names


def call_names(payload: dict) -> list[str]:
    name = payload.get("name")
    if payload.get("type") == "custom_tool_call" and name == "exec":
        return wrapped_names(str(payload.get("input", "")))
    if not isinstance(name, str) or name not in SHELL_TOOLS:
        return []
    args = payload.get("arguments", payload.get("input"))
    if isinstance(args, str):
        try:
            args = json.loads(args)
        except ValueError:
            return []
    if not isinstance(args, dict):
        return []
    command = args.get("cmd", args.get("command"))
    if isinstance(command, list) and all(isinstance(word, str) for word in command):
        return executable(command, 0)
    return shell_names(command) if isinstance(command, str) else []


def main() -> None:
    result = {}
    records = (json.loads(line) for line in sys.stdin if line.strip())
    for index, record in enumerate(records):
        if not isinstance(record, dict) or record.get("type") != "response_item":
            continue
        payload = record.get("payload")
        if isinstance(payload, dict) and (names := call_names(payload)):
            result[index] = names
    json.dump(result, sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
import json
import subprocess
import sys
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/extract-commands.py"


def extract(**payload):
    record = {"type": "response_item", "payload": payload}
    result = subprocess.run(
        [sys.executable, str(SCRIPT)],
        input="\n" + json.dumps(record) + '\n{"type":"response_item","payload":null}',
        text=True,
        capture_output=True,
        check=True,
    )
    return json.loads(result.stdout)


def wrapped(source):
    return extract(type="custom_tool_call", name="exec", input=source)


def direct(command):
    return extract(
        type="function_call",
        name="exec_command",
        arguments=json.dumps({"cmd": command}),
    )


class ExtractCommandsTest(unittest.TestCase):
    def test_pipeline(self):
        self.assertEqual(
            direct("gh issue list|python -V && git status"),
            {"0": ["gh", "python", "git"]},
        )

    def test_wrapped_calls(self):
        source = """await tools.exec_command({workdir: '/tmp', cmd: 'gh issue list'});
                    await tools.mcp__github__search({query: 'secret'})"""
        self.assertEqual(wrapped(source), {"0": ["gh", "mcp__github__search"]})

    def test_multiple_calls_templates_and_comments(self):
        source = """// tools.fake({})
                    await tools.exec_command({"cmd": `gh issue list; python -V`});
                    tools.exec_command({cmd: 'git status'})"""
        self.assertEqual(wrapped(source), {"0": ["gh", "python", "git"]})

    def test_nested_shell_wrapper_and_heredoc(self):
        command = "FOO=bar bash -lc 'gh issue list && python -V'\ncat <<EOF\nmake secret-tool-run\nEOF\ngit status"
        self.assertEqual(direct(command), {"0": ["gh", "python", "cat", "git"]})

    def test_unresolved_wrapper_and_quoted_arguments(self):
        source = """tools.exec_command({cmd: variable}); tools.exec_command({cmd: "echo 'tools.fake(); python -V'"})"""
        self.assertEqual(wrapped(source), {"0": ["exec_command", "echo"]})

    def test_shell_array(self):
        self.assertEqual(
            extract(
                type="function_call",
                name="shell",
                arguments={
                    "command": [
                        "/bin/sh",
                        "-c",
                        "env DEBUG=1 /usr/bin/python3 -c 'print(2)'",
                    ]
                },
            ),
            {"0": ["python3"]},
        )


if __name__ == "__main__":
    unittest.main()

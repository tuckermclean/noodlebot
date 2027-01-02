#!/usr/bin/env python3
"""Codex adapter for the role guard: a per-session command hook.

  python3 -I codex.py [--role ROLE]

One hook input JSON object on stdin. The role is `--role` when it names tester,
implementer, reviewer or orchestrator, else NOODLEBOT_ROLE when it names tester,
implementer or reviewer; with no role the call is allowed. A guarded role maps
tool_name `Bash` to the guard's shell check on tool_input.command and tool_name
`apply_patch` to the guard's write check on the paths its patch text names (the
Add, Update and Delete File lines, and both the current file and the destination
of a Move to line). Any other tool_name is allowed.

Malformed input for a guarded role exits 2 with the reason on stderr: stdin that
is not JSON, an input that is not an object or has no string tool_name, a mapped
tool whose tool_input is not an object with a string command, and an apply_patch
patch that names no path. So does a guard block or an internal error. Exit 0 allows. The repository
root is the input's workspace_cwd when it is a non-empty string, else its cwd,
else the working directory.
"""
import argparse
import json
import os
import re
import sys

sys.dont_write_bytecode = True

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402

GUARD_ROLES = ("tester", "implementer", "reviewer", "orchestrator")
ENV_ROLES = ("tester", "implementer", "reviewer")   # NOODLEBOT_ROLE may not name the orchestrator
PATCH_FILE = re.compile(r"\*\*\* (?:Add|Update|Delete) File: (.+?)\s*$")
PATCH_MOVE = re.compile(r"\*\*\* Move to: (.+?)\s*$")


class Malformed(Exception):
    pass


def patch_paths(text):
    """The file paths a patch names; a move gives both its current file and its destination."""
    paths, cur = [], None
    for line in text.splitlines():
        m = PATCH_FILE.match(line)
        if m:
            cur = m.group(1)
            paths.append(cur)
            continue
        m = PATCH_MOVE.match(line)
        if m:
            if cur is not None:
                paths.append(cur)
            cur = m.group(1)
            paths.append(cur)
    return paths


def hook_input(stream):
    try:
        data = json.load(stream)
    except Exception as e:
        raise Malformed(f"stdin is not JSON ({type(e).__name__})")
    if not isinstance(data, dict):
        raise Malformed("the hook input is not a JSON object")
    return data


def command_of(data, tool):
    tin = data.get("tool_input")
    if not isinstance(tin, dict) or not isinstance(tin.get("command"), str):
        raise Malformed(f"{tool} tool_input has no string command")
    return tin["command"]


def root_of(data):
    for key in ("workspace_cwd", "cwd"):
        v = data.get(key)
        if isinstance(v, str) and v:
            return v
    return os.getcwd()


def main(argv=None):
    ap = argparse.ArgumentParser(prog="codex.py", description="Codex adapter for the role guard.")
    ap.add_argument("--role", help="tester, implementer, reviewer or orchestrator")
    a = ap.parse_args(argv)
    role = a.role if a.role in GUARD_ROLES else None
    if a.role is None and os.environ.get("NOODLEBOT_ROLE") in ENV_ROLES:
        role = os.environ["NOODLEBOT_ROLE"]
    if role is None:
        return 0
    try:
        data = hook_input(sys.stdin)
        tool = data.get("tool_name")
        if not isinstance(tool, str):
            raise Malformed("the hook input has no string tool_name")
        if tool == "Bash":
            reason = guard.check(role, "shell", root_of(data), command=command_of(data, tool))
        elif tool == "apply_patch":
            paths = patch_paths(command_of(data, tool))
            if not paths:
                raise Malformed("the patch names no file path")
            reason = guard.check(role, "write", root_of(data), paths)
        else:
            return 0
    except Malformed as e:
        print(f"noodlebot role guard: malformed hook input: {e}", file=sys.stderr)
        return 2
    except Exception as e:  # fail closed: a guarded call blocks when the checker cannot decide
        print(f"noodlebot role guard: internal error: {e!r}", file=sys.stderr)
        return 2
    if reason is not None:
        print(f"noodlebot role guard: {reason}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())

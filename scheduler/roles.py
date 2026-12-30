#!/usr/bin/env python3
"""The in-session role request command (S33): roles.py start, wait, ladder and note. A node session runs it as
NOODLEBOT_ROLES (python3 -I on this file), with NOODLEBOT_STATE, its unit's state folder. Each request is roles/<n>/
in that folder: request.json and prompt.md (written by start), status (the loop's: running, or waiting: <reason>) and
result.json (the loop's, once the role session has ended).

  roles.py start --role ROLE --rung K --agent NAME [--as GUARD] --prompt-file FILE
                                  claims the lowest unused <n> of roles/ by mkdir and writes roles/<n>/prompt.md (a
                                  copy of FILE), then roles/<n>/request.json with its request and unit identity, each by a
                                  temporary file renamed over its name; prints <n>, exit 0. Optional --label, --node, --pr,
                                  --slice, --attempt, --review and --reviewed-work bind the orchestrator's judgment. ROLE is tester,
                                  implementer, slice_reviewer, final_reviewer or difficult; K is a whole number from 1.
                                  The guard role is tester for tester, implementer for implementer, reviewer for
                                  slice_reviewer and final_reviewer, and for difficult the --as value, which it requires
                                  (tester, implementer or reviewer). An --as given for any other role must be that
                                  role's guard role.
  roles.py wait --id N [--timeout S]
                                  the result of request N when roles/<n>/result.json exists: its JSON on one line,
                                  exit 0. Else it polls every NOODLEBOT_ROLES_POLL seconds (default 1; a fraction is
                                  fine) until the result appears or S seconds have passed (default 300, at most 540; 0
                                  is one look). Then it prints the line of roles/<n>/status ("running" or
                                  "waiting: <reason>"; "waiting: not served yet" when there is none) and exits 3.
                                  A failed result carries a "reason" (S36: "role violation: <reason>" when the role
                                  session broke its rule, with an empty report); wait prints it as the result has it.
  roles.py ladder --role ROLE
                                  prints the number of rungs of ROLE's ladder in NOODLEBOT_STATE/models.json, the
                                  session's copy of a version 2 policy; exit 0.
  roles.py note --id N --path out/node/<ID>/<name> [--append | --read]
                                  stages exact stdin bytes for publication at handoff. --append starts with the
                                  staged or pre-role bytes. --read prints those bytes without changing the note.

A refusal exits 2 with a line on stderr and changes nothing: a bad argument, an unknown role or rung, a prompt file
that cannot be read, NOODLEBOT_STATE unset, empty or not a folder, an unknown request id, or a policy copy that cannot
be read or has no ladder for the role. A file operation that fails exits 1, also with a line on stderr. Standard
library only.
"""
import argparse
import json
import math
import os
import subprocess
import sys
import time

ROLE_GUARD = {"tester": "tester", "implementer": "implementer", "slice_reviewer": "reviewer",
              "final_reviewer": "reviewer"}   # the guard role of each policy role; difficult takes it from --as
ROLES = tuple(ROLE_GUARD) + ("difficult",)
GUARDS = ("tester", "implementer", "reviewer")
WAIT_DEFAULT = 300   # seconds
WAIT_MAX = 540       # seconds: a larger --timeout is clamped to this
POLL_DEFAULT = 1.0   # seconds between two looks at a request's result
NOT_SERVED = "waiting: not served yet"


class Refused(Exception):
    """A refusal (exit 2): nothing is changed, and the message goes to stderr."""


class Failed(Exception):
    """A failure that is not a refusal (exit 1): the message goes to stderr."""


def whole(s, low, what):
    if not (s.isascii() and s.isdigit()) or int(s) < low:
        raise argparse.ArgumentTypeError(what)
    return int(s)


def rung_arg(s):
    return whole(s, 1, "the rung is a whole number from 1")


def id_arg(s):
    return whole(s, 1, "the id is a whole number from 1")


def seconds_arg(s):
    try:
        v = float(s)
    except ValueError:
        v = math.nan
    if not (math.isfinite(v) and v >= 0):
        raise argparse.ArgumentTypeError("the timeout is a number of seconds, 0 or more")
    return v


def parser():
    ap = argparse.ArgumentParser(prog="roles.py", allow_abbrev=False)
    sub = ap.add_subparsers(dest="command", required=True)
    s = sub.add_parser("start", allow_abbrev=False, help="request a role session; prints the request's id")
    s.add_argument("--role", required=True, choices=ROLES)
    s.add_argument("--rung", required=True, type=rung_arg, help="the rung, from 1")
    s.add_argument("--agent", required=True, help="the role agent to run")
    s.add_argument("--as", dest="as_role", choices=GUARDS, help="the guard role (difficult requires it)")
    s.add_argument("--prompt-file", required=True, help="the prompt, copied into the request")
    s.add_argument("--label", help="the orchestrator's durable label for this dispatch")
    s.add_argument("--node", help="the node this dispatch reviews or changes")
    s.add_argument("--pr", type=lambda s: whole(s, 1, "the PR number is a whole number from 1"),
                   help="the PR this dispatch reviews or changes")
    s.add_argument("--slice", type=lambda s: whole(s, 1, "the slice is a whole number from 1"), help="the slice")
    s.add_argument("--attempt", type=lambda s: whole(s, 1, "the attempt is a whole number from 1"), help="the logical attempt")
    s.add_argument("--review", choices=("slice", "fresh", "resolution"), help="the review being recorded")
    s.add_argument("--reviewed-work", help="the commit, merge or other work under review")
    w = sub.add_parser("wait", allow_abbrev=False, help="the result of a request, or its status")
    w.add_argument("--id", required=True, type=id_arg, help="the request's id, as start printed it")
    w.add_argument("--timeout", type=seconds_arg, default=WAIT_DEFAULT,
                   help="seconds to wait (default 300, at most 540)")
    ld = sub.add_parser("ladder", allow_abbrev=False, help="the number of rungs of a role's ladder")
    ld.add_argument("--role", required=True, choices=ROLES)
    nt = sub.add_parser("note", allow_abbrev=False, help="write or append an orchestrator note during a role request")
    nt.add_argument("--id", required=True, type=id_arg, help="the request's id, as start printed it")
    nt.add_argument("--path", required=True, help="the node evidence path under out/node/<ID>/")
    mode = nt.add_mutually_exclusive_group()
    mode.add_argument("--append", action="store_true", help="append stdin to the note")
    mode.add_argument("--read", action="store_true", help="read the staged note or its pre-role baseline")
    return ap


def state_folder():
    """NOODLEBOT_STATE, the unit's state folder, which must be a folder: roles.py reads the state from nowhere else."""
    state = os.environ.get("NOODLEBOT_STATE", "")
    if not state:
        raise Refused("NOODLEBOT_STATE is not set (it is the unit's state folder)")
    if not os.path.isdir(state):
        raise Refused("NOODLEBOT_STATE is not a folder: %s" % state)
    return state


def guard_of(a):
    """The guard role of a start: the role's own, or the --as value for difficult. An --as for another role must be
    the role's own guard role."""
    if a.role == "difficult":
        if a.as_role is None:
            raise Refused("difficult needs --as tester, --as implementer or --as reviewer (the agent's guard role)")
        return a.as_role
    own = ROLE_GUARD[a.role]
    if a.as_role is not None and a.as_role != own:
        raise Refused("--as %s: the guard role of %s is %s" % (a.as_role, a.role, own))
    return own


def read_prompt(path):
    """The bytes of the prompt file, which must be readable: a folder or a missing file is refused."""
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError as e:
        raise Refused("the prompt file cannot be read: %s (%s)" % (path, e.strerror or e))


def claim(roles):
    """(n, folder): the lowest n whose folder roles/<n> this call makes by mkdir, so two starts never share one."""
    try:
        os.makedirs(roles, exist_ok=True)
        n = 1
        while True:
            folder = os.path.join(roles, str(n))
            try:
                os.mkdir(folder)
                return n, folder
            except FileExistsError:
                n += 1
    except OSError as e:
        raise Failed("cannot claim a request in %s: %s" % (roles, e.strerror or e))


def unlink(path):
    try:
        os.unlink(path)
    except OSError:
        pass


def write_by_rename(path, data):
    """PATH becomes DATA: a temporary file beside it is written and renamed over it, so a reader sees the old file
    or the new one, never part of the new."""
    tmp = "%s.%d.tmp" % (path, os.getpid())
    try:
        with open(tmp, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except OSError:
        unlink(tmp)
        raise


def unclaim(folder):
    """Removes a request folder that start made and could not finish: its files, then the folder."""
    try:
        for name in os.listdir(folder):
            unlink(os.path.join(folder, name))
        os.rmdir(folder)
    except OSError:
        pass


def start(a):
    state = state_folder()
    guard = guard_of(a)
    if not a.agent.strip():
        raise Refused("--agent is the name of the role agent to run")
    prompt = read_prompt(a.prompt_file)
    n, folder = claim(os.path.join(state, "roles"))
    try:
        write_by_rename(os.path.join(folder, "prompt.md"), prompt)
        request = {"id": n, "request_id": n, "role": a.role, "logical_role": a.as_role if a.role == "difficult" else a.role,
                   "rung": a.rung, "agent": a.agent, "guard": guard}
        request.update(request_identity(state, a))
        write_by_rename(os.path.join(folder, "request.json"), (json.dumps(request) + "\n").encode("utf-8"))
    except OSError as e:
        unclaim(folder)
        raise Failed("cannot write request %d in %s: %s" % (n, folder, e.strerror or e))
    print(n)
    return 0


def parent_session(state):
    """The current unit session's last start id, or None when its backend has no readable start yet."""
    try:
        p = subprocess.run([sys.executable, "-I", os.path.join(os.path.dirname(__file__), "harness.py"),
                            "events", "--no-write", state], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                           timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    if p.returncode != 0:
        return None
    session = None
    for line in p.stdout.decode("utf-8", "replace").splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if isinstance(row, dict) and row.get("type") == "start" and isinstance(row.get("session"), str) and row["session"]:
            session = row["session"]
    return session


def unit_identity(state):
    """The unit kind/key named by the state folder, without using a repository-specific path."""
    parts = os.path.abspath(state).split(os.sep)
    for kind in ("node", "pr", "issue", "adopt"):
        if kind in parts:
            i = len(parts) - 1 - parts[::-1].index(kind)
            if i + 1 < len(parts):
                return kind, parts[i + 1]
    return None, None


def request_identity(state, a):
    """Identity captured before role request files are later reused for sideways starts."""
    kind, key = unit_identity(state)
    out = {"repo": os.environ.get("NOODLEBOT_FORGE_REPO") or None,
           "unit_kind": kind, "unit_key": key, "parent_session": parent_session(state)}
    for name in ("node", "pr", "slice", "attempt", "review", "label", "reviewed_work"):
        value = getattr(a, "reviewed_work" if name == "reviewed_work" else name, None)
        if value is not None:
            out[name] = value
    if "node" not in out and kind == "node":
        out["node"] = key
    if "pr" not in out and kind == "pr" and key and key.isdigit():
        out["pr"] = int(key)
    return out


def request_folder(state, n):
    """roles/<n> of the state folder, which must hold a request (its request.json)."""
    folder = os.path.join(state, "roles", str(n))
    if not os.path.isfile(os.path.join(folder, "request.json")):
        raise Refused("no request %d in %s" % (n, state))
    return folder


def read_result(folder):
    """The result's JSON on one line, or None while roles/<n>/result.json does not exist."""
    path = os.path.join(folder, "result.json")
    try:
        with open(path, "rb") as f:
            data = f.read()
    except FileNotFoundError:
        return None
    try:
        return json.dumps(json.loads(data.decode("utf-8")))
    except (UnicodeDecodeError, ValueError, RecursionError):
        raise Failed("the result is not JSON: %s" % path)


def status_line(folder):
    """The first line of roles/<n>/status, or NOT_SERVED while there is none (missing or empty)."""
    try:
        with open(os.path.join(folder, "status"), "rb") as f:
            line = f.read().decode("utf-8", "replace").split("\n", 1)[0].strip()
    except OSError:
        line = ""
    return line or NOT_SERVED


def poll_seconds():
    """NOODLEBOT_ROLES_POLL seconds when it is a positive number, else POLL_DEFAULT."""
    try:
        v = float(os.environ.get("NOODLEBOT_ROLES_POLL", ""))
    except ValueError:
        return POLL_DEFAULT
    return v if math.isfinite(v) and v > 0 else POLL_DEFAULT


def wait(a):
    folder = request_folder(state_folder(), a.id)
    timeout = min(a.timeout, WAIT_MAX)
    poll = poll_seconds()
    deadline = time.monotonic() + timeout
    while True:
        result = read_result(folder)
        if result is not None:
            print(result)
            return 0
        left = deadline - time.monotonic()
        if left <= 0:
            print(status_line(folder))
            return 3
        time.sleep(min(poll, left))


def ladder(a):
    path = os.path.join(state_folder(), "models.json")
    try:
        with open(path, "rb") as f:
            policy = json.loads(f.read().decode("utf-8"))
    except OSError as e:
        raise Refused("the policy copy cannot be read: %s (%s)" % (path, e.strerror or e))
    except (UnicodeDecodeError, ValueError, RecursionError):
        raise Refused("the policy copy is not JSON: %s" % path)
    if not (isinstance(policy, dict) and type(policy.get("version")) is int and policy["version"] == 2):
        raise Refused("the policy copy is not a version 2 policy: %s" % path)
    entry = policy.get(a.role)
    rungs = entry.get("ladder") if isinstance(entry, dict) else None
    if not isinstance(rungs, list) or not rungs:
        raise Refused("the policy copy has no ladder for %s" % a.role)
    print(len(rungs))
    return 0


def note(a):
    folder = request_folder(state_folder(), a.id)
    cmd = [sys.executable, "-I", os.path.join(os.path.dirname(__file__), "role_check.py"),
           "note", "--worktree", os.getcwd(), "--dir", folder, "--path", a.path]
    if a.append:
        cmd.append("--append")
    if a.read:
        cmd.append("--read")
    try:
        return subprocess.run(cmd).returncode
    except OSError as e:
        raise Failed("cannot run the note command: %s" % (e.strerror or e))


def main(argv):
    sys.stdout.reconfigure(errors="backslashreplace")
    a = parser().parse_args(argv)
    try:
        return {"start": start, "wait": wait, "ladder": ladder, "note": note}[a.command](a)
    except Refused as e:
        sys.stderr.write("roles.py: %s\n" % e)
        return 2
    except Failed as e:
        sys.stderr.write("roles.py: %s\n" % e)
        return 1
    except OSError as e:
        sys.stderr.write("roles.py: %s\n" % (e.strerror or e))
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

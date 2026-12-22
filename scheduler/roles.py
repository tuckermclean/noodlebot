#!/usr/bin/env python3
"""The in-session role request command (S33): roles.py start, wait, ladder and note. A node session runs it as
NOODLEBOT_ROLES (python3 -I on this file), with NOODLEBOT_STATE, its unit's state folder. Each request is roles/<n>/
in that folder: request.json and prompt.md (written by start), status (the loop's: running, or waiting: <reason>) and
result.json (the loop's, once the role session has ended).

  roles.py start --role ROLE --rung K --agent NAME [--as GUARD] --prompt-file FILE
                                  claims the lowest unused <n> of roles/ by mkdir and writes roles/<n>/prompt.md (a
                                  copy of FILE), then roles/<n>/request.json (id, role, rung, agent, guard), each by a
                                  temporary file renamed over its name; prints <n>, exit 0. ROLE is tester,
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
  roles.py note --id N --path out/node/<ID>/<name> [--append]
                                  reads stdin as exact note bytes, keeps a trusted request-state copy and publishes
                                  the note at the worktree path; --append uses the last trusted copy when present.

A refusal exits 2 with a line on stderr and changes nothing: a bad argument, an unknown role or rung, a prompt file
that cannot be read, NOODLEBOT_STATE unset, empty or not a folder, an unknown request id, or a policy copy that cannot
be read or has no ladder for the role. A file operation that fails exits 1, also with a line on stderr. Standard
library only.
"""
import argparse
import fcntl
import json
import math
import os
import stat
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
    w = sub.add_parser("wait", allow_abbrev=False, help="the result of a request, or its status")
    w.add_argument("--id", required=True, type=id_arg, help="the request's id, as start printed it")
    w.add_argument("--timeout", type=seconds_arg, default=WAIT_DEFAULT,
                   help="seconds to wait (default 300, at most 540)")
    ld = sub.add_parser("ladder", allow_abbrev=False, help="the number of rungs of a role's ladder")
    ld.add_argument("--role", required=True, choices=ROLES)
    nt = sub.add_parser("note", allow_abbrev=False, help="write or append an orchestrator note during a role request")
    nt.add_argument("--id", required=True, type=id_arg, help="the request's id, as start printed it")
    nt.add_argument("--path", required=True, help="the node evidence path under out/node/<ID>/")
    nt.add_argument("--append", action="store_true", help="append stdin to the note")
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
        request = {"id": n, "role": a.role, "rung": a.rung, "agent": a.agent, "guard": guard}
        write_by_rename(os.path.join(folder, "request.json"), (json.dumps(request) + "\n").encode("utf-8"))
    except OSError as e:
        unclaim(folder)
        raise Failed("cannot write request %d in %s: %s" % (n, folder, e.strerror or e))
    print(n)
    return 0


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


def note_parts(path):
    """A node evidence path, relative to the current worktree, with no path traversal or git metadata."""
    parts = path.split("/")
    if (path.startswith("/") or "\\" in path or "\0" in path or len(parts) < 4 or
            parts[:2] != ["out", "node"] or
            any(x in ("", ".", "..", ".git") or x.endswith(".tmp") for x in parts)):
        raise Refused("--path must be a relative out/node/<ID>/<name> path")
    return parts


def open_root(root, create=False):
    """Open a directory without following a link at its final component."""
    if create:
        try:
            os.mkdir(root, 0o700)
        except FileExistsError:
            pass
    try:
        return os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except OSError as e:
        raise Failed("unsafe note directory %s: %s" % (root, e.strerror or e))


def open_parent(root, parts, create=False):
    """Open the leaf's parent by directory fd, never following a symlink in the path."""
    fd = open_root(root, create=create)
    try:
        for part in parts[:-1]:
            try:
                child = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            except FileNotFoundError:
                if not create:
                    os.close(fd)
                    return None, parts[-1]
                try:
                    os.mkdir(part, 0o755, dir_fd=fd)
                except FileExistsError:
                    pass
                child = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            os.close(fd)
            fd = child
        return fd, parts[-1]
    except OSError as e:
        os.close(fd)
        raise Failed("unsafe note path: %s" % (e.strerror or e))


def read_relative(root, parts, with_signature=False):
    """Read a regular file by path without following symlinks; missing paths return None."""
    if not os.path.lexists(root):
        return None
    parent, leaf = open_parent(root, parts)
    if parent is None:
        return None
    try:
        try:
            fd = os.open(leaf, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=parent)
        except FileNotFoundError:
            return None
        try:
            if not stat.S_ISREG(os.fstat(fd).st_mode):
                raise Failed("unsafe note destination: %s" % "/".join(parts))
            with os.fdopen(fd, "rb") as stream:
                fd = -1
                data = stream.read()
                st = os.fstat(stream.fileno())
                signature = [st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns,
                             stat.S_IMODE(st.st_mode)]
                return (data, signature) if with_signature else data
        finally:
            if fd >= 0:
                os.close(fd)
    except OSError as e:
        raise Failed("cannot read note destination %s: %s" % ("/".join(parts), e.strerror or e))
    finally:
        os.close(parent)


def write_relative(root, parts, data, mode):
    """Atomically write bytes below root, with directory fds preventing symlink traversal."""
    parent, leaf = open_parent(root, parts, create=True)
    tmp = None
    try:
        try:
            existing = os.stat(leaf, dir_fd=parent, follow_symlinks=False)
        except FileNotFoundError:
            existing = None
        if existing is not None and not stat.S_ISREG(existing.st_mode):
            raise Failed("unsafe note destination: %s" % "/".join(parts))
        for attempt in range(20):
            candidate = ".%s.%d.%d.%d.tmp" % (leaf, os.getpid(), time.time_ns(), attempt)
            try:
                fd = os.open(candidate, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode, dir_fd=parent)
                tmp = candidate
                break
            except FileExistsError:
                continue
        else:
            raise Failed("cannot allocate a temporary note file for %s" % "/".join(parts))
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp, leaf, src_dir_fd=parent, dst_dir_fd=parent)
        tmp = None
        st = os.stat(leaf, dir_fd=parent, follow_symlinks=False)
        signature = [st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns, stat.S_IMODE(st.st_mode)]
        os.fsync(parent)
        return signature
    except OSError as e:
        raise Failed("cannot write note %s: %s" % ("/".join(parts), e.strerror or e))
    finally:
        if tmp is not None:
            try:
                os.unlink(tmp, dir_fd=parent)
            except OSError:
                pass
        os.close(parent)


def note(a):
    state = state_folder()
    folder = request_folder(state, a.id)
    parts = note_parts(a.path)
    try:
        data = sys.stdin.buffer.read()
    except OSError as e:
        raise Failed("cannot read note bytes from stdin: %s" % (e.strerror or e))
    lock_path = os.path.join(folder, "orchestrator-notes.lock")
    try:
        lock = os.open(lock_path, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        with os.fdopen(lock, "wb") as stream:
            fcntl.flock(stream, fcntl.LOCK_EX)
            root = os.path.join(folder, "orchestrator-notes")
            saved = read_relative(root, ["index.json"])
            try:
                index = json.loads(saved.decode("utf-8")) if saved is not None else {}
            except (UnicodeDecodeError, ValueError) as e:
                raise Failed("cannot read orchestrator note index: %s" % e)
            if not isinstance(index, dict):
                raise Failed("orchestrator note index is not an object")
            key = "/".join(parts)
            previous = read_relative(root, parts)
            previous_signature = index.get(key)
            publish = previous is None
            if previous is not None:
                try:
                    current, current_signature = read_relative(os.getcwd(), parts, with_signature=True)
                    publish = current == previous and current_signature == previous_signature
                except Failed:
                    publish = False
            if a.append:
                if previous is None:
                    previous = read_relative(os.getcwd(), parts) or b""
                data = previous + data
            write_relative(root, parts, data, 0o600)
            if publish:
                index[key] = write_relative(os.getcwd(), parts, data, 0o666)
            else:
                index[key] = previous_signature if (isinstance(previous_signature, list) and len(previous_signature) == 6 and
                                                     all(type(v) is int for v in previous_signature)) else [0, 0, 0, 0, 0, 0]
            write_relative(root, ["index.json"], (json.dumps(index, sort_keys=True) + "\n").encode("utf-8"), 0o600)
    except OSError as e:
        raise Failed("cannot lock orchestrator notes for request %d: %s" % (a.id, e.strerror or e))
    return 0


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

"""The Codex backend of scheduler/harness.py (S25): `codex exec` in the session's worktree, its JSON lines translated into
S08's normalised event log events.jsonl. The contract of a backend is in scheduler/testdata/harness/fake.py (its header);
the operations, the argv and the events are described in scheduler/harnesses/README.md (the Codex column).

The module imports no other backend. Its recorder works as the Claude Code backend's does: the raw stream goes to stdout
(session.jsonl) as it arrives, events.jsonl is written live under events.lock with events.pos recording the raw size it
covers, and a rebuild from the raw log is byte-identical to the live file.
"""
import datetime
import fcntl
import json
import math
import os
import re
import select
import shutil
import stat
import subprocess
import sys
import time
import _thread

NAME = "codex"
CAPS = ["resume", "usage"]
# S36: the guard roles a role session may run under Codex, one per line in codex-roles (next to this file; S42's recorded
# real Codex runs prove the blocks, and the shipped file names tester, implementer and reviewer; a missing file names none).
# PLUGIN is the plugin a resume reads a role agent from: a resume
# is given no plugin dir, so it uses the plugin next to this scheduler, as claude_code.py's resume does.
ROLE_GUARDS = ("tester", "implementer", "reviewer")
CODEX_ROLES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "codex-roles")
PLUGIN = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "plugin"))
# S25 Changes 2: the provider variables this backend removes from its child (a session never falls back to a metered API
# key); run-session.sh's forge variables are dropped too.
PROVIDER_VARS = ("OPENAI_API_KEY", "CODEX_API_KEY")
FORGE_VARS = ("GH_TOKEN", "GITHUB_TOKEN", "NOODLEBOT_FORGE_TOKEN_SCRIPT")
# S42: the guard hook a session registers through the argv. The kind of a state folder <state>/<repo>/<kind>/<id> is its
# parent's name: node and pr sessions run the orchestrator's guard, triage and adoption register the hook without a role (the
# hook then allows, and their permissions are unchanged), and every role session (a folder with request.json: <unit>/roles/<n>,
# or the unit test's <state>/<repo>/review/<id>) registers its request's guard role. A guarded session (node, pr, and every
# role session) fails closed when the hook cannot be registered: it never runs unguarded. Any other kind is unknown and
# registers nothing, so the S25/S36 tests' arbitrary state folders keep the argv they had.
HOOK_KINDS = {"node": ("orchestrator", True), "pr": ("orchestrator", True), "issue": (None, False), "adopt": (None, False)}
ROLE_KINDS = ("review", "roles")
HOOK_MATCHER = "Bash|apply_patch"
# S33 Changes 2/S42: the variables a role session's environment loses (the same ones claude_code.py's ROLE_DROPPED names).
ROLE_DROPPED = ("NOODLEBOT_FORGE", "NOODLEBOT_FORGE_REPO", "NOODLEBOT_FORGE_TOKEN_SCRIPT", "GH_TOKEN", "GITHUB_TOKEN",
                "NOODLEBOT_ROLES", "NOODLEBOT_MODELS", "NOODLEBOT_MODEL_ROLE")
# S25 Changes 8: the model policy's efforts as Codex takes them (its levels at the fixtures' version; max is xhigh, and
# minimal is never chosen). An effort outside this table is not passed.
EFFORT = {"low": "low", "medium": "medium", "high": "high", "xhigh": "xhigh", "max": "xhigh"}
# The item kinds that are tool uses (their started and completed items); an agent message is text.
TOOL_KINDS = ("command_execution", "file_change", "mcp_tool_call", "web_search")
LIMIT_RE = re.compile(r"usage limit|rate limit|limit reached|hit your limit", re.I)
# S25 D3: the reset of a usage limit, "try again at <when>." (the full date, or the time on the same local date).
TRY_RE = re.compile(r"try again at ([^.]*)\.", re.I)
WHEN_DATE_RE = re.compile(r"(?P<mon>[A-Za-z]{3}) (?P<day>\d{1,2})(?:st|nd|rd|th), (?P<year>\d{4}) "
                          r"(?P<hour>\d{1,2}):(?P<min>\d{2}) (?P<ampm>[AP]M)", re.I)
WHEN_TIME_RE = re.compile(r"(?P<hour>\d{1,2}):(?P<min>\d{2}) (?P<ampm>[AP]M)", re.I)
# A UUIDv7 thread id: its first 48 bits are Unix milliseconds.
UUID7_RE = re.compile(r"([0-9a-fA-F]{8})-([0-9a-fA-F]{4})-7[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}")
MONTHS = {m: i for i, m in enumerate(
    ("jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"), 1)}
SKILL_EXCLUDE = "/.agents/skills/noodlebot-*"


# --- the operations of the contract ----------------------------------------------------------------------------------

def _codex_roles():
    """The guard roles codex-roles names (S36), in ROLE_GUARDS' order: one role per line; blank lines and other words name
    nothing, and a missing or unreadable file names none."""
    try:
        with open(CODEX_ROLES, encoding="utf-8") as f:
            named = {line.strip() for line in f}
    except (OSError, ValueError):
        return []
    return [r for r in ROLE_GUARDS if r in named]


def capabilities():
    """resume and usage, and role_sessions with role_session:<role> for each guard role codex-roles names (S36)."""
    roles = _codex_roles()
    return list(CAPS) + (["role_sessions"] + ["role_session:%s" % r for r in roles] if roles else [])


# S42-AC-4: role dispatch under Codex turns on only with the guard hooks available (the backend's plugin carries the adapter,
# and the installed codex reports the hooks feature enabled) and the owner's routed roles (a version 2 policy and a catalog).
# The feature probe runs once per process; every failure is False, so a Codex without hooks or the routed policy keeps S25
# D1's answer (no role agents). The admission itself is capacity.py's lacks_roles and the router's "roles" need.
_HOOKS = []   # the probe's answer, once per process: [True] or [False]


def _hooks_available():
    """S42-AC-4: True when this plugin carries the guard adapter and `codex features list` reports the hooks feature
    enabled: a line whose whitespace-split first word is hooks, with no word removed, and whose last word is true. Probed
    once per process; any exception, a non-zero exit or no such line is False (fail closed)."""
    if _HOOKS:
        return _HOOKS[0]
    ok = False
    if _adapter(PLUGIN) is not None:
        import subprocess
        try:
            p = subprocess.run(["codex", "features", "list"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, timeout=20)
            if p.returncode == 0:
                for line in p.stdout.decode("utf-8", "replace").splitlines():
                    words = line.split()
                    if words and words[0] == "hooks" and "removed" not in words and words[-1] == "true":
                        ok = True
                        break
        except (OSError, subprocess.SubprocessError):
            ok = False
    _HOOKS.append(ok)
    return ok


def _routed_roles():
    """S42-AC-4: True when role dispatch goes by role request under a valid version 2 policy and a catalog: the owner's
    models.json parses as a JSON object whose "version" is the integer 2 (models.py's version_2) and catalog.json parses as
    a JSON object. The configuration folder is the environment's HOME, else the user's; any read or parse error is False."""
    conf = os.path.join(os.environ.get("HOME") or os.path.expanduser("~"), ".config", "noodlebot")
    try:
        with open(os.path.join(conf, "models.json"), encoding="utf-8") as f:
            policy = json.load(f)
        with open(os.path.join(conf, "catalog.json"), encoding="utf-8") as f:
            catalog = json.load(f)
    except (OSError, ValueError, RecursionError):
        return False
    return (isinstance(policy, dict) and type(policy.get("version")) is int and policy["version"] == 2
            and isinstance(catalog, dict))


def roles_capable():
    """S42-AC-4: role dispatch is on only when the guard hooks are available and the owner's version 2 policy and catalog
    route roles; otherwise False (S25 D1: a node build's skill dispatches the role agents)."""
    return _hooks_available() and _routed_roles()


def small_capable():
    """No small-model start: the pickup is off under Codex (S09)."""
    return False


def skill_command(skill, args, shipped=False):
    """$node B03: Codex names a skill with a dollar sign, shipped or not (_skill_links names the folders so)."""
    return "$%s %s" % (skill, args)


def matches(cmdline, unit):
    """cmdline: /proc/<pid>/cmdline with NULs turned into spaces. Only the scheduler's own run-session.sh line matches."""
    return re.search(r"run-session\.sh .* %s( |$)" % re.escape(unit), cmdline) is not None


def match_pattern(unit):
    """matches() as an extended regex for grep -E, the unit written into it."""
    return r"run-session\.sh .* %s( |$)" % re.escape(unit)


def _profile_refusal():
    """The reason SCHED_PROFILE (unset or empty means codex) is refused by this backend, or None."""
    name = os.environ.get("SCHED_PROFILE") or NAME
    if name == NAME:
        return None
    return ("codex: SCHED_PROFILE names the profile %s; the codex harness runs only the codex profile (SCHED_PROFILE unset "
            "or codex)" % name)


def profile():
    """codex; None after the reason is written to stderr (harness.py then exits 2, and run-session.sh refuses the start)."""
    msg = _profile_refusal()
    if msg:
        sys.stderr.write(msg + "\n")
        sys.stderr.flush()
        return None
    return NAME


def profile_refused():
    """Whether SCHED_PROFILE names another profile (S25 AC-5): preflight() then gives that message first, and harness.py's
    preflight exits 2 for it, where any other failure exits 1."""
    return _profile_refusal() is not None


def preflight():
    """None when `codex login status` reports a ChatGPT login, else the message. Codex's own output is never copied into the
    message: an API-key login prints its key."""
    import subprocess
    msg = _profile_refusal()
    if msg:
        return msg
    try:
        p = subprocess.run(["codex", "login", "status"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, env=_env(), timeout=30)
    except (OSError, subprocess.SubprocessError) as e:
        return "codex: cannot run codex login status (%s)" % type(e).__name__
    if "Logged in using ChatGPT" in p.stdout.decode("utf-8", "replace"):
        return None
    return "codex: no ChatGPT login (codex login status reports none; log in with codex login, not with an API key)"


def log_stat(state_dir):
    """{"path", "size", "mtime"} of the raw log session.jsonl (size and mtime None when it does not exist)."""
    path = _paths(state_dir)[0]
    try:
        st = os.stat(path)
        return {"path": path, "size": st.st_size, "mtime": st.st_mtime}
    except OSError:
        return {"path": path, "size": None, "mtime": None}


# --- the translation of one raw line into events (S25 D2, D3) ---------------------------------------------------------

def _thread_time(sid):
    """The time a UUIDv7 thread id encodes, in whole seconds; None for any other id."""
    m = UUID7_RE.fullmatch(sid) if isinstance(sid, str) else None
    return int(m.group(1) + m.group(2), 16) // 1000 if m else None


def _at_or_after(ref, hour, minute):
    """The first instant at or after ref (epoch seconds) whose local wall time is hour:minute; None when none is near."""
    day = datetime.date.fromtimestamp(ref)
    for n in range(3):
        t = int(time.mktime(datetime.datetime.combine(day + datetime.timedelta(days=n),
                                                      datetime.time(hour, minute)).timetuple()))
        lt = time.localtime(t)
        if t >= ref and (lt.tm_hour, lt.tm_min) == (hour, minute):
            return t
    return None


def _clock(hour, ampm):
    """The 24-hour hour of a 12-hour clock hour with AM or PM; None when the hour is out of range."""
    if not 1 <= hour <= 12:
        return None
    return hour % 12 + (12 if ampm.upper() == "PM" else 0)


def _reset(message, ref):
    """The reset epoch seconds of a usage-limit message, None when it gives none or it is unreadable. A full local date and
    time is that time; a time alone is the first at or after ref (the later of the thread's time and the last rejection's
    reset)."""
    try:
        m = TRY_RE.search(message)
        when = m.group(1).strip() if m else ""
        d = WHEN_DATE_RE.fullmatch(when)
        if d:
            month = MONTHS.get(d.group("mon").lower())
            hour = _clock(int(d.group("hour")), d.group("ampm"))
            minute = int(d.group("min"))
            if month is None or hour is None or minute > 59:
                return None
            return int(time.mktime(datetime.datetime(int(d.group("year")), month, int(d.group("day")), hour,
                                                     minute).timetuple()))
        t = WHEN_TIME_RE.fullmatch(when)
        if t and ref is not None:
            hour, minute = _clock(int(t.group("hour")), t.group("ampm")), int(t.group("min"))
            if hour is None or minute > 59:
                return None
            return _at_or_after(ref, hour, minute)
    except (OverflowError, OSError, ValueError):
        return None
    return None


def _result(subtype, text, limit):
    return {"t": None, "type": "result", "subtype": subtype, "text": text, "cost": None, "turns": None, "limit": limit}


def _tool_full(itype, item):
    """The uncut text of a tool item: the first line of its command, of its first change's path, <server>.<tool>, or of its
    query; None when it has none."""
    if itype == "command_execution":
        v = item.get("command")
    elif itype == "file_change":
        changes = item.get("changes")
        first = changes[0] if isinstance(changes, list) and changes else None
        v = first.get("path") if isinstance(first, dict) else None
    elif itype == "mcp_tool_call":
        v = ".".join(x for x in (item.get("server"), item.get("tool")) if isinstance(x, str) and x)
    else:
        v = item.get("query")
    lines = v.splitlines() if isinstance(v, str) else []
    return lines[0] if lines else None


def _item(kind, item):
    """The events of a started or completed item, None when it gives none. Stateless: a completed tool item gives its
    tool_result whether or not its start was seen."""
    itype = item.get("type")
    if itype in TOOL_KINDS:
        if kind == "item.started":
            full = _tool_full(itype, item)
            return [{"t": None, "type": "tool", "id": item.get("id"), "name": itype,
                     "text": None if full is None else full[:200], "text_full": full,
                     "label": "" if full is None else full[:100], "subagent": False, "background": False,
                     "delay": None, "desc": None}]
        return [{"t": None, "type": "tool_result", "id": item.get("id"), "subagent": False, "bg_id": None}]
    if kind == "item.completed" and itype == "agent_message":
        txt = item.get("text")
        txt = " ".join(txt.split())[:400] if isinstance(txt, str) else ""
        if txt:
            return [{"t": None, "type": "text", "text": txt, "subagent": False}]
    return None


class _Reader:
    """Translates the raw lines of one log, in order. A line's events depend on the lines before it: the thread a limit's
    reset is counted from (the last thread.started's id) and the reset of the last rejection. A resumed recorder starts
    from those two, recovered from events.jsonl (prior), so the live and the rebuilt events agree."""

    def __init__(self, profile, prior=None):
        self.profile = profile
        self.thread, self.reset = prior or (None, None)
        self.answer = None

    def feed(self, raw):
        """The events of one raw line (bytes). A line whose events cannot be made for any reason is one garbled event."""
        try:
            return self._translate(raw.decode("utf-8", "replace"))
        except Exception:   # RecursionError and the like: never lose the lines after this one
            return [{"t": None, "type": "garbled"}] if raw.strip() else []

    def text(self, raw):
        """The events.jsonl text of one raw line: one ASCII-escaped JSON object per event."""
        return "".join(json.dumps(e) + "\n" for e in self.feed(raw))

    def _translate(self, line):
        if not line.strip():
            return []
        try:
            d = json.loads(line)
        except ValueError:
            d = None
        if not isinstance(d, dict):
            return [{"t": None, "type": "garbled"}]
        kind = d.get("type")
        if kind == "thread.started" and isinstance(d.get("thread_id"), str) and d["thread_id"]:
            sid = d["thread_id"]
            self.thread = _thread_time(sid)
            self.answer = None
            return [{"t": None, "type": "start", "session": sid, "profile": self.profile}]
        if kind == "turn.started":
            self.answer = None
            return [{"t": None, "type": "other"}]
        if kind == "turn.completed":
            answer, self.answer = self.answer, None
            return [_result("success", answer, False)]
        if kind == "turn.failed":
            self.answer = None
            err = d.get("error")
            return self._failure(err.get("message") if isinstance(err, dict) else None)
        if kind == "error":
            self.answer = None
            return self._failure(d.get("message"))
        item = d.get("item")
        if (kind == "item.completed" and isinstance(item, dict) and item.get("type") == "agent_message"
                and item.get("phase") == "final_answer"):
            self.answer = item.get("text") if isinstance(item.get("text"), str) else None
        out = _item(kind, item) if kind in ("item.started", "item.completed") and isinstance(item, dict) else None
        return out or [{"t": None, "type": "other"}]

    def _failure(self, message):
        """turn.failed and error: a usage limit gives a rejected usage reading (its reset) and then the result; any other
        message gives the result alone."""
        msg = message if isinstance(message, str) and message.strip() else None
        limit = msg is not None and LIMIT_RE.search(msg) is not None
        out = []
        if limit:
            known = [x for x in (self.thread, self.reset) if x is not None]
            self.reset = _reset(msg, max(known) if known else None)
            out.append({"t": None, "type": "usage", "status": "rejected", "has_status": True, "info_bad": False,
                        "reset": self.reset, "window": None, "utilization": None, "windows": {}})
        out.append(_result("error", msg, limit))
        return out


# --- the event log -----------------------------------------------------------------------------------------------------

def _paths(state_dir):
    return (os.path.join(state_dir, "session.jsonl"), os.path.join(state_dir, "events.jsonl"),
            os.path.join(state_dir, "events.pos"))


def _say(what, e):
    """A failure on stderr: only the exception's type, never the text of an event."""
    try:
        sys.stderr.write("harness: %s: %s\n" % (what, type(e).__name__))
        sys.stderr.flush()
    except Exception:
        pass


def _replace(path, text):
    tmp = "%s.%d.%d.tmp" % (path, os.getpid(), _thread.get_ident())   # readers and the recorder never share one
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, path)
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass


def _write_pos(path, n):
    _replace(path, "%d\n" % n)


def _lock(state_dir, block):
    """The lock the recorder holds for as long as it writes events.jsonl (a rebuild takes it too). None when it is not to be
    had without waiting (block false)."""
    fd = os.open(os.path.join(state_dir, "events.lock"), os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | (0 if block else fcntl.LOCK_NB))
    except OSError:
        os.close(fd)
        return None
    return fd


def _profile_of(state_dir):
    """The state dir's profile (run-session.sh writes it before the harness starts); codex when there is none."""
    try:
        with open(os.path.join(state_dir, "profile"), encoding="utf-8") as f:
            name = f.read().strip()
    except OSError:
        name = ""
    return name or NAME


def _read_events(ev):
    try:
        with open(ev, encoding="utf-8", errors="replace") as f:
            out = []
            for line in f:
                try:
                    out.append(json.loads(line))
                except ValueError:
                    pass
            return out
    except OSError:
        return []


def _prior(state_dir):
    """(the thread time, the last rejection's reset) that events.jsonl holds: the references a resumed log's lines use."""
    thread, reset = None, None
    for e in _read_events(_paths(state_dir)[1]):
        if not isinstance(e, dict):
            continue
        if e.get("type") == "start":
            thread = _thread_time(e.get("session"))
        elif e.get("type") == "usage" and e.get("status") == "rejected":
            reset = e.get("reset")
    return thread, reset


def _read_starts(path):
    """The raw byte offsets still in the log. A damaged record does not invalidate the other attempts."""
    starts = []
    try:
        with open(path, "rb") as f:
            for line in f:
                field = line.strip()
                try:
                    if not line.endswith(b"\n") or not field.isdigit():
                        raise ValueError
                    start = int(field)
                except ValueError as e:
                    _say("attempt offset ignored", e)
                    continue
                # A fresh start truncates the raw log, discarding the old boundaries.
                while starts and starts[-1] >= start:
                    starts.pop()
                starts.append(start)
    except FileNotFoundError:
        pass
    except OSError as e:
        _say("attempt offsets not read", e)
    return starts


def _attempt_starts(state_dir):
    """Use the scheduler's record until Codex has to keep its own."""
    return _read_starts(os.path.join(state_dir, "codex.pos")) or _read_starts(os.path.join(state_dir, "profiles.pos"))


def _record_attempt(state_dir, base):
    """Under events.lock, preserve boundaries missing from profiles.pos (in particular, foreground resumes).
    Use the raw size before any cut-line repair, as run-session.sh does. Never change its profile records."""
    if base is None:
        return
    try:
        if not os.path.samefile(_paths(state_dir)[0], sys.stdout.fileno()):
            return
        starts = _attempt_starts(state_dir)
        if (starts[-1] if starts else 0) == base:
            return
        starts = [n for n in starts if n < base] + [base]
        _replace(os.path.join(state_dir, "codex.pos"), "".join("%d\n" % n for n in starts))
    except (OSError, ValueError) as e:
        _say("attempt offset not recorded", e)


def _replay(state_dir, limit=None):
    """Yield the raw byte position and events after each line, resetting the answer at each attempt start."""
    reader = _Reader(_profile_of(state_dir))
    with open(_paths(state_dir)[0], "rb") as f:
        # A lock-free reader must not follow a resume that starts after it reads the offsets.
        if limit is None:
            limit = os.fstat(f.fileno()).st_size
        starts, size = set(_attempt_starts(state_dir)), 0
        for line in f:
            if size >= limit:
                break
            # A resume may add a newline after the old log's cut line, one byte after the recorded offset.
            if size in starts or size - 1 in starts:
                reader.answer = None
            size += len(line)
            yield size, reader.feed(line)


def _build(state_dir, limit=None):
    """events.jsonl from the raw log (its first limit bytes when given), and events.pos."""
    _, ev, pos = _paths(state_dir)
    parts, size = [], 0
    for size, events in _replay(state_dir, limit):
        parts.extend(json.dumps(e) + "\n" for e in events)
    _replace(ev, "".join(parts))
    _write_pos(pos, size)


def rebuild(state_dir):
    """events.jsonl from session.jsonl. False when a recorder is writing it."""
    fd = _lock(state_dir, False)
    if fd is None:
        return False
    try:
        _build(state_dir)
    finally:
        os.close(fd)
    return True


def _translate_file(state_dir):
    """The events of the raw log, translated in memory (no file written, no lock taken); None without a raw log."""
    try:
        return [e for _, events in _replay(state_dir) for e in events]
    except OSError:
        return None


def events(state_dir, write=True):
    """The events of the session. write=False (the readers that must not write): translated in memory, no file made.
    Otherwise events.jsonl is rebuilt from the raw log when it is missing or behind it."""
    raw, ev, pos = _paths(state_dir)
    if not write:
        out = _translate_file(state_dir)
        return _read_events(ev) if out is None else json.loads(json.dumps(out))
    try:
        rsize = os.path.getsize(raw)
    except OSError:
        return _read_events(ev)
    try:
        with open(pos) as f:
            covered = int(f.read().strip())
    except (OSError, ValueError):
        covered = -1
    if not os.path.exists(ev) or covered != rsize:
        try:
            rebuild(state_dir)
        except Exception as e:   # never a traceback for the readers: they get the events file as it is
            _say("events.jsonl not rebuilt", e)
    return _read_events(ev)


# --- recording -------------------------------------------------------------------------------------------------------

def _out_base():
    """The size of stdout when it is a regular file (the raw log, appended to), else None."""
    try:
        st = os.fstat(sys.stdout.fileno())
        return st.st_size if stat.S_ISREG(st.st_mode) else None
    except (OSError, ValueError):
        return None


def _end_cut_line(state_dir, base):
    """Before appending to a raw log whose last line was cut (no newline at its end), write the newline first, so that the
    first line appended is a line of its own, live and rebuilt alike. Returns the raw log's size after it."""
    if not base:
        return base
    raw = _paths(state_dir)[0]
    try:
        out, st = sys.stdout.fileno(), os.fstat(sys.stdout.fileno())
        with open(raw, "rb") as f:
            if (os.fstat(f.fileno()).st_dev, os.fstat(f.fileno()).st_ino) != (st.st_dev, st.st_ino):
                return base   # stdout is not this state dir's raw log
            f.seek(base - 1)
            if f.read(1) in (b"\n", b""):
                return base
        sys.stdout.flush()
        os.write(out, b"\n")
        return base + 1
    except (OSError, ValueError) as e:
        _say("raw log not checked for a cut last line", e)
        return base


def _open_events(state_dir, fresh):
    """Before the agent's first line: take the lock and make events.jsonl and events.pos exist and agree with the raw log (a
    fresh start on an empty log: both empty; never deleted, so no reader sees them missing and rebuilds under the recorder).
    Returns (lock fd, events.jsonl open for append, raw size after cut-line repair)."""
    _, ev, pos = _paths(state_dir)
    fd = _lock(state_dir, True)
    base = _out_base()
    _record_attempt(state_dir, base)
    base = _end_cut_line(state_dir, base)
    if fresh and not base:
        _replace(ev, "")
        _write_pos(pos, 0)
    elif base is not None:   # appending to a log that has a history: events.jsonl must cover exactly that
        try:
            with open(pos) as f:
                covered = int(f.read().strip())
        except (OSError, ValueError):
            covered = -1
        if covered != base or not os.path.exists(ev):
            _build(state_dir, base)
    return fd, open(ev, "a", encoding="utf-8"), base


def _record_stream(src, evf, pos, base, out, reader):
    """Pass the raw lines of src to out and append their events to evf, live. The raw line goes first (the log is the
    truth), then its events, then the position of the raw log that events.jsonl covers. A failure in the events leaves the
    position behind, so that a rebuild makes them whole, and does not stop the stream."""
    done, ok, raw_ok = base, True, True
    for line in src:
        if raw_ok:
            try:
                out.write(line)
                out.flush()
            except (OSError, ValueError):
                raw_ok = False   # the log cannot be written: keep reading, so that the agent is not sent EPIPE
        if done is not None:
            done += len(line)
        if not (ok and raw_ok):
            continue
        try:
            evf.write(reader.text(line))
            evf.flush()
            if done is not None:
                _write_pos(pos, done)
        except Exception as e:
            ok = False
            _say("events.jsonl not written", e)
    try:
        evf.close()
    except OSError:
        pass


def _alive(pid):
    try:
        with open("/proc/%d/stat" % pid) as f:
            return f.read().rsplit(")", 1)[1].split()[0] not in ("Z", "X")
    except (OSError, IndexError):
        return False


def record(state_dir, fresh, pidfile=None):
    """The recorder of run-session.sh's pipeline: stdin is the agent's raw stream, stdout the raw log. It ignores SIGTERM
    (stop_idle signals every child of run-session.sh; the agent stops, this finishes at EOF, so events.jsonl is complete). A
    background task that kept the pipe open must not hold the session: once the agent (pid in pidfile) is gone and nothing
    has come on the stream for 5 s, it ends."""
    import signal, threading   # imported here: only the recorder and the runner need them (start-up cost of the readers)
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    fd, evf, base = _open_events(state_dir, fresh)
    reader = _Reader(_profile_of(state_dir), _prior(state_dir) if base else None)
    r, w = os.pipe()
    src = os.fdopen(r, "rb")
    last = [time.monotonic()]

    def copy():
        try:
            with os.fdopen(w, "wb") as dst:
                while True:
                    chunk = os.read(0, 65536)
                    if not chunk:
                        break
                    last[0] = time.monotonic()
                    dst.write(chunk)
                    dst.flush()
        except OSError:
            pass
    th = threading.Thread(target=copy, daemon=True)
    th.start()
    finish = threading.Thread(target=_record_stream,
                              args=(src, evf, _paths(state_dir)[2], base, sys.stdout.buffer, reader), daemon=True)
    finish.start()
    while finish.is_alive():
        finish.join(0.5)
        pid = None
        if pidfile:
            try:
                with open(pidfile) as f:
                    pid = int(f.read().strip())
            except (OSError, ValueError):
                pid = None
        if pid is not None and not _alive(pid) and th.is_alive() and time.monotonic() - last[0] >= 5:
            finish.join(1)   # what the copy already passed on
            break
    os.close(fd)
    return 0


def _run(worktree, state_dir, argv, env, fresh):
    """Runs codex in the worktree with its raw stream recorded as record() does; returns its exit code."""
    import signal, subprocess, threading
    fd, evf, base = _open_events(state_dir, fresh)
    reader = _Reader(_profile_of(state_dir), _prior(state_dir) if base else None)
    try:
        proc = subprocess.Popen(argv, cwd=worktree, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
    except OSError as e:
        sys.stderr.write("harness.py: cannot run %s: %s\n" % (argv[0], e))
        sys.stderr.flush()
        evf.close()
        os.close(fd)
        return 127

    def fwd(signum, frame):
        try:
            proc.send_signal(signum)
        except OSError:
            pass
    old = signal.signal(signal.SIGTERM, fwd)
    th = threading.Thread(target=_record_stream,
                          args=(proc.stdout, evf, _paths(state_dir)[2], base, sys.stdout.buffer, reader), daemon=True)
    th.start()
    rc = proc.wait()
    th.join(5)   # a background task that kept the pipe open must not hold the session
    signal.signal(signal.SIGTERM, old)
    os.close(fd)
    return 128 - rc if rc < 0 else rc


# --- the command of a start and of a resume (S25 D4, D5) -------------------------------------------------------------

def _env(role=None):
    """This process's environment without the provider variables and the forge's. A role session (S42: role is its guard
    role) loses ROLE_DROPPED too and names the role as NOODLEBOT_ROLE, as claude_code.py's role session does. The Codex login
    is Codex's own file, which only the codex command reads; CODEX_HOME is kept as inherited."""
    drop = PROVIDER_VARS + FORGE_VARS + (ROLE_DROPPED if role else ())
    env = {k: v for k, v in os.environ.items() if k not in drop}
    if role:
        env["NOODLEBOT_ROLE"] = role
    return env


QUOTA_TIMEOUT = 3.0
QUOTA_LINE_LIMIT = 1024 * 1024


def _quota_response(proc, wanted, deadline, pending):
    """One bounded JSON-RPC response by id; never return or log the raw line on an error."""
    while time.monotonic() < deadline:
        end = pending.find(b"\n")
        if end >= 0:
            line, pending = pending[:end], pending[end + 1:]
            try:
                message = json.loads(line.decode("utf-8"), object_pairs_hook=_unique_object)
            except (UnicodeError, ValueError):
                return None, pending, "invalid-response"
            if isinstance(message, dict) and message.get("id") == wanted:
                if "error" in message or "result" not in message:
                    return None, pending, "remote-error"
                return message["result"], pending, None
            continue
        if len(pending) > QUOTA_LINE_LIMIT:
            return None, pending, "invalid-response"
        remaining = deadline - time.monotonic()
        try:
            ready, _, _ = select.select([proc.stdout], [], [], remaining)
        except (OSError, ValueError):
            return None, pending, "unavailable"
        if not ready:
            return None, pending, "timeout"
        try:
            part = os.read(proc.stdout.fileno(), 65536)
        except OSError:
            return None, pending, "unavailable"
        if not part:
            return None, pending, "unavailable"
        pending += part
    return None, pending, "timeout"


def _unique_object(pairs):
    """Parse protocol objects without accepting a duplicate key whose later value hides the first."""
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON object key")
        result[key] = value
    return result


def _quota_number(value):
    """A finite JSON number, excluding booleans and numeric strings."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    try:
        number = float(value)
    except (ValueError, OverflowError):
        return None
    return number if math.isfinite(number) else None


def _quota_window(value, duration, now):
    if not isinstance(value, dict) or _quota_number(value.get("windowDurationMins")) != duration:
        return None
    used = _quota_number(value.get("usedPercent"))
    reset = _quota_number(value.get("resetsAt"))
    if used is None or not 0 <= used <= 100 or reset is None or reset <= now:
        return None
    return {"resetsAt": int(reset) if reset.is_integer() else reset,
            "utilization": used / 100.0, "observed": now, "status": "allowed"}


def _quota_windows(result, now):
    """The usable normalized Codex subscription windows (T12-AC-1), or None when none is usable (no reading). Each window
    is read by its own duration: a five-hour or a seven-day window that is missing, ambiguous (two of its duration) or
    malformed is not reported, and the other one still is. A lone weekly window, as codex-cli 0.180.0 gives, is a reading."""
    if not isinstance(result, dict):
        return None
    if "rateLimitsByLimitId" in result:
        named = result.get("rateLimitsByLimitId")
        if named is None:
            snapshot = result.get("rateLimits")
            if not isinstance(snapshot, dict) or snapshot.get("limitId") != "codex":
                return None
        elif isinstance(named, dict):
            snapshot = named.get("codex")
        else:
            return None
    else:
        snapshot = result.get("rateLimits")
        if not isinstance(snapshot, dict) or snapshot.get("limitId") != "codex":
            return None
    if not isinstance(snapshot, dict) or (snapshot.get("limitId") not in (None, "codex")):
        return None
    five, weekly = [], []
    for value in (snapshot.get("primary"), snapshot.get("secondary")):
        if not isinstance(value, dict):
            continue
        duration = _quota_number(value.get("windowDurationMins"))
        if duration == 300:
            five.append(value)
        elif duration == 10080:
            weekly.append(value)
    out = {}
    for key, found, duration in (("five_hour", five, 300), ("seven_day", weekly, 10080)):
        window = _quota_window(found[0], duration, now) if len(found) == 1 else None
        if window is not None:
            out[key] = window
    return out or None


def quota_read(now):
    """Read the subscription quota without a model turn, retaining only normalized windows and no app-server output."""
    command = shutil.which("codex")
    if command is None:
        return None, "unavailable"
    proc = None
    pending = b""
    error = "unavailable"
    deadline = time.monotonic() + QUOTA_TIMEOUT
    try:
        proc = subprocess.Popen([command, "app-server", "--listen", "stdio://"], stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=_env(), bufsize=0)
        initialize = {"id": 1, "method": "initialize", "params": {
            "clientInfo": {"name": "noodlebot", "title": "noodlebot", "version": "1"}}}
        proc.stdin.write((json.dumps(initialize, separators=(",", ":")) + "\n").encode("utf-8"))
        result, pending, error = _quota_response(proc, 1, deadline, pending)
        if error is not None or not isinstance(result, dict):
            return None, error or "invalid-response"
        proc.stdin.write(b'{"method":"initialized","params":{}}\n')
        request = {"id": 2, "method": "account/rateLimits/read", "params": {}}
        proc.stdin.write((json.dumps(request, separators=(",", ":")) + "\n").encode("utf-8"))
        result, pending, error = _quota_response(proc, 2, deadline, pending)
        if error is not None:
            return None, error
        windows = _quota_windows(result, now)
        return (windows, None) if windows is not None else (None, "invalid-response")
    except (OSError, subprocess.SubprocessError):
        return None, error if error == "timeout" else "unavailable"
    finally:
        if proc is not None:
            try:
                proc.stdin.close()
            except OSError:
                pass
            if proc.poll() is None:
                try:
                    proc.wait(timeout=0.2)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    try:
                        proc.wait(timeout=0.5)
                    except subprocess.SubprocessError:
                        pass
            try:
                proc.stdout.close()
            except OSError:
                pass


def _text_file(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().rstrip("\n")
    except OSError:
        return ""


def _unattended(state_dir):
    return _text_file(os.path.join(state_dir, "unattended.md"))


# --- a role session (S33, S36 Change 2) ------------------------------------------------------------------------------

class RoleError(Exception):
    """A role session that cannot start under Codex: its request.json names no agent or no guard role, or its agent's
    definition cannot be read. The message names no text of the request."""


def _report(msg):
    """A refusal's reason on stderr; the caller returns the refusal (harness.py then exits 2)."""
    sys.stderr.write(msg + "\n")
    sys.stderr.flush()


def _role_request(state_dir):
    """(agent, guard role) of the state folder's request.json (S33: a role session's, written by roles.py), None when the
    folder has none. RoleError when the file is there but names no agent (a name, not empty, not dashed, not a path) or no
    guard role of ROLE_GUARDS."""
    if not state_dir or not os.path.exists(os.path.join(state_dir, "request.json")):
        return None
    try:
        with open(os.path.join(state_dir, "request.json"), encoding="utf-8") as f:
            req = json.load(f)
    except (OSError, ValueError, RecursionError):
        req = None
    agent, guard = (req.get("agent"), req.get("guard")) if isinstance(req, dict) else (None, None)
    if not isinstance(agent, str) or not agent or agent.startswith("-") or "/" in agent or guard not in ROLE_GUARDS:
        raise RoleError("codex: the session's request.json names no agent and no guard role")
    return agent, guard


def _agent_body(agent, worktree, plugin):
    """The text of a role agent's definition after its YAML frontmatter: the plugin's agents/<role>.md for noodlebot:<role>,
    else the repository's .claude/agents/<agent>.md in the worktree. RoleError when that file cannot be read, its
    frontmatter is not closed, or no text is left after it."""
    if agent.startswith("noodlebot:"):
        path = os.path.join(plugin, "agents", agent[len("noodlebot:"):] + ".md")
    else:
        path = os.path.join(worktree, ".claude", "agents", agent + ".md")
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().split("\n")
    except (OSError, ValueError):
        raise RoleError("codex: the role agent's definition cannot be read; the role session is not started")
    if lines[0].strip() == "---":
        ends = [i for i in range(1, len(lines)) if lines[i].strip() == "---"]
        if not ends:
            raise RoleError("codex: the role agent's definition cannot be read; the role session is not started")
        lines = lines[ends[0] + 1:]
    body = "\n".join(lines).strip("\n")
    if not body:
        raise RoleError("codex: the role agent's definition cannot be read; the role session is not started")
    return body


def _session_role(state_dir, worktree, plugin, sp):
    """(request, guard role, developer instructions) of a session: a role session's request.json, its guard role and its
    agent's definition, else (None, None, sp), the ordinary session's system prompt sp. RoleError when a role session cannot
    start."""
    req = _role_request(state_dir)
    if req is None:
        return None, None, sp
    return req, req[1], _agent_body(req[0], worktree, plugin)


# --- the guard hook (S42) ----------------------------------------------------------------------------------------------

def _kind(state_dir):
    """The session kind of a state folder <state>/<repo>/<kind>/<id>: its parent folder's name; "" when there is none."""
    return os.path.basename(os.path.dirname(os.path.abspath(state_dir))) if state_dir else ""


def _guard_hook(state_dir, request):
    """(guard role of the hook, strict) when the session registers the guard hook, None when it registers none: node and pr
    sessions run the orchestrator's guard, triage and adoption register the hook without a role (it allows), and a role
    session (request is not None) registers its guard role. strict says a missing adapter must refuse the session: node, pr,
    and every role session, review and roles alike; neither is best-effort."""
    kind = _kind(state_dir)
    if kind in HOOK_KINDS:
        return HOOK_KINDS[kind]
    if kind in ROLE_KINDS and request is not None:
        return request[1], True
    return None


def _adapter(plugin):
    """The guard hook's adapter under a plugin, made absolute and real; None when the plugin carries no hooks/codex.py."""
    try:
        path = os.path.join(os.path.realpath(plugin), "hooks", "codex.py")
    except (TypeError, ValueError):
        return None
    return path if os.path.isfile(path) else None


def _hook_config(adapter, role):
    """The PreToolUse hook as one TOML inline-table value (json.dumps strings are TOML basic strings, as the developer
    instructions use): one matcher for Bash and apply_patch, one command handler that runs the adapter under python3 -I, with
    the session's guard role when it has one."""
    command = "python3 -I " + adapter + (" --role " + role if role else "")
    return "hooks.PreToolUse=[{matcher=%s, hooks=[{type=%s, command=%s}]}]" % (
        json.dumps(HOOK_MATCHER), json.dumps("command"), json.dumps(command))


def _hook(state_dir, plugin, request):
    """The (guard role, adapter path) the argv registers, or None when the session registers nothing. RoleError when a
    guarded session's plugin carries no adapter: it must not run."""
    reg = _guard_hook(state_dir, request)
    if reg is None:
        return None
    role, strict = reg
    adapter = _adapter(plugin)
    if adapter is None:
        if strict:
            raise RoleError("codex: the guard hook cannot be registered: the plugin carries no hooks/codex.py; the session "
                            "is not started")
        return None
    return role, adapter


def _git_common_dir(worktree):
    """The git common directory of the worktree; None when it is no git repository."""
    import subprocess
    try:
        p = subprocess.run(["git", "-C", worktree, "rev-parse", "--git-common-dir"], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return None
    out = p.stdout.decode("utf-8", "replace").strip()
    return os.path.abspath(os.path.join(worktree, out)) if p.returncode == 0 and out else None


def _git_own_dir(worktree):
    """The git directory of the worktree itself: <common dir>/worktrees/<name> in a linked worktree, the common directory in
    a clone; None when it is no git repository."""
    import subprocess
    try:
        p = subprocess.run(["git", "-C", worktree, "rev-parse", "--absolute-git-dir"], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return None
    out = p.stdout.decode("utf-8", "replace").strip()
    return os.path.abspath(os.path.join(worktree, out)) if p.returncode == 0 and out else None


def _git_dirs(worktree):
    """The git directories a writable root names: the common directory, and the worktree's own one when it differs. Codex
    0.175.0 makes `.git` paths read-only in writable roots, so a linked worktree's git directory is named too (S29). []
    when it is no git repository."""
    common = _git_common_dir(worktree)
    if not common:
        return []
    own = _git_own_dir(worktree)
    return [common] + ([own] if own and os.path.realpath(own) != os.path.realpath(common) else [])


def _options(worktree, state_dir, sp, model, effort, guard=None, hook=None):
    """The options of a start and of a resume, in D4's order (the non-global exec options come before `resume`). The system
    prompt is a TOML basic string (JSON's escapes, with DEL escaped too). A role session (S36: guard is its guard role) runs
    under its guard role's sandbox instead, and the network is off: the reviewer's is read-only with no writable root; the
    tester's and the implementer's is workspace-write over the git directories and the scratch folder <state>/tmp, with /tmp
    and $TMPDIR excluded. S42: hook (a _hook() result) adds the session's guard hook before the model and effort options:
    the hooks feature is enabled, the PreToolUse hook is one -c value, and the stored trust is bypassed (the deployment vets
    the adapter)."""
    if guard is None:
        argv = ["codex", "exec", "--json", "--sandbox", "workspace-write", "-c", 'approval_policy="never"',
                "-c", "sandbox_workspace_write.network_access=true"]
        roots = [state_dir] + _git_dirs(worktree)
    elif guard == "reviewer":
        argv = ["codex", "exec", "--json", "--sandbox", "read-only", "-c", 'approval_policy="never"',
                "-c", "sandbox_workspace_write.network_access=false"]
        roots = []
    else:
        argv = ["codex", "exec", "--json", "--sandbox", "workspace-write", "-c", 'approval_policy="never"',
                "-c", "sandbox_workspace_write.network_access=false",
                "-c", "sandbox_workspace_write.exclude_slash_tmp=true",
                "-c", "sandbox_workspace_write.exclude_tmpdir_env_var=true"]
        roots = _git_dirs(worktree) + [os.path.join(state_dir, "tmp")]
    for root in roots:
        argv += ["--add-dir", root]
    argv += ["-c", "developer_instructions=" + json.dumps(sp, ensure_ascii=False).replace("\x7f", "\\u007f")]
    if hook is not None:
        argv += ["--enable", "hooks", "-c", _hook_config(hook[1], hook[0]), "--dangerously-bypass-hook-trust"]
    if model:
        argv += ["--model", model]
    if EFFORT.get(effort):
        argv += ["-c", "model_reasoning_effort=" + EFFORT[effort]]
    return argv


def _exclude(worktree):
    """The skills' link pattern in the worktree's git exclude file, once; skipped when the worktree is no git repository."""
    import subprocess
    try:
        p = subprocess.run(["git", "-C", worktree, "rev-parse", "--git-path", "info/exclude"], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return
    path = p.stdout.decode("utf-8", "replace").strip()
    if p.returncode != 0 or not path:
        return
    path = os.path.join(worktree, path)
    try:
        try:
            with open(path, encoding="utf-8") as f:
                text = f.read()
        except FileNotFoundError:
            text = ""
        if SKILL_EXCLUDE not in text.splitlines():
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "a", encoding="utf-8") as f:
                f.write(("" if not text or text.endswith("\n") else "\n") + SKILL_EXCLUDE + "\n")
    except (OSError, UnicodeError) as e:
        _say("git exclude not updated", e)


def _tracked(worktree, rel):
    """Whether git tracks the path rel (relative to the worktree) in the worktree's index. A worktree that is no git
    repository, and a git that fails, count as untracked."""
    import subprocess
    try:
        p = subprocess.run(["git", "-C", worktree, "ls-files", "--error-unmatch", "--", rel], stdin=subprocess.DEVNULL,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return False
    return p.returncode == 0


def _skill_links(worktree, plugin):
    """Before a start: <worktree>/.agents/skills/noodlebot-<skill> links to each folder of the plugin's skills/ that holds a
    SKILL.md, which Codex discovers from the cwd up. An existing link is replaced; a tracked or non-link entry of that name
    is left alone; the links are excluded from git, so no tracked file changes."""
    try:
        names = sorted(os.listdir(os.path.join(plugin, "skills")))
    except OSError:
        return
    folder = os.path.join(worktree, ".agents", "skills")
    try:
        os.makedirs(folder, exist_ok=True)
        for n in names:
            src = os.path.join(plugin, "skills", n)
            if not os.path.isfile(os.path.join(src, "SKILL.md")):
                continue
            link = os.path.join(folder, "noodlebot-" + n)
            if _tracked(worktree, os.path.relpath(link, worktree)):
                continue
            if os.path.islink(link):
                os.unlink(link)
            elif os.path.lexists(link):
                continue
            os.symlink(os.path.realpath(src), link)
    except OSError as e:
        _say("skill links not made", e)
        return
    _exclude(worktree)


def command(op, worktree, state_dir, *args, model=None, effort=None):
    """What to run for start (prompt, system prompt file, plugin) or resume (session id, prompt): (argv, env, cwd), or
    (None, None, None) after the reason is written to stderr: the profile's, or a role session's that cannot start (harness.py
    then exits 2)."""
    if profile() is None:
        return None, None, None
    if op == "start":
        prompt, sp_file, plugin = args
        sp = _text_file(sp_file)
    else:
        sid, prompt = args
        plugin, sp = PLUGIN, _unattended(state_dir)
    try:
        req, guard, sp = _session_role(state_dir, worktree, plugin, sp)
        hook = _hook(state_dir, plugin, req)   # S42: before anything runs; a guarded session without the adapter refuses
    except RoleError as e:
        _report(str(e))
        return None, None, None
    if op == "start":
        if guard is None:   # a role session writes nothing into the worktree before its snapshot, so it gets no skill links
            _skill_links(worktree, plugin)
        argv = _options(worktree, state_dir, sp, model, effort, guard, hook) + [prompt]
    else:
        argv = _options(worktree, state_dir, sp, model, effort, guard, hook) + ["resume", sid, prompt]
    return argv, _env(guard), worktree


def start(worktree, state_dir, prompt, system_prompt, plugin, model=None, effort=None):
    """A start in the foreground: the raw stream on this process's stdout, events.jsonl written as it runs; the exit code."""
    if profile() is None:
        return 2
    try:
        req, guard, sp = _session_role(state_dir, worktree, plugin, system_prompt)
        hook = _hook(state_dir, plugin, req)
    except RoleError as e:
        _report(str(e))
        return 2
    if guard is None:
        _skill_links(worktree, plugin)
    return _run(worktree, state_dir, _options(worktree, state_dir, sp, model, effort, guard, hook) + [prompt],
                _env(guard), True)


def resume(worktree, state_dir, session_id, prompt, model=None, effort=None):
    """A resume of session_id, appending to the same raw log and events.jsonl; the exit code."""
    if profile() is None:
        return 2
    try:
        req, guard, sp = _session_role(state_dir, worktree, PLUGIN, _unattended(state_dir))
        hook = _hook(state_dir, PLUGIN, req)
    except RoleError as e:
        _report(str(e))
        return 2
    argv = _options(worktree, state_dir, sp, model, effort, guard, hook) + ["resume", session_id, prompt]
    return _run(worktree, state_dir, argv, _env(guard), False)

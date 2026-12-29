"""The Claude Code backend of scheduler/harness.py (S08).

Everything that is Claude Code's lives here: the `claude` command line and its settings, the credential, how a prompt
names a skill, how a session's process is recognised, and the translation of its stream-json output into the
normalised event log events.jsonl. The contract of a backend is in scheduler/testdata/harness/fake.py (its header);
the operations and events are documented in scheduler/harnesses/README.md.
"""
import _thread
import datetime
import fcntl
import importlib.util
import json
import math
import os
import re
import stat
import sys
import time

NAME = "claude-code"
# S36: the three role_session:<role> capabilities are on. A role session's guard role is the one its request names, and its
# result is checked by role_check.py whatever the harness.
CAPS = ["usage", "resume", "bg-wait", "role_sessions", "role_session:tester", "role_session:implementer",
        "role_session:reviewer"]
SMALL_MODEL = "haiku"
LIMIT_RE = re.compile(r"usage limit|rate limit|limit reached|hit your limit", re.I)
CUTOFF_RE = re.compile(r"background tasks? still running.*after the last turn.*stopping them", re.I)
# S19: the provider failure of a failed call or connection (the provider_error event). The CLI's API error text names the HTTP
# status ("API Error: 401 ..."), or words for a kind no status names (a balance, a connection, a timeout). The exit code alone names
# a kind only for 124 (RC_TIMEOUT, a timeout event: _rc_event); session.stderr and the exit code are read per attempt (_AttemptStderr).
PERR_STATUS_RE = re.compile(r"API Error:\s*(\d{3})\b")
PERR_BALANCE_RE = re.compile(r"credit balance is too low", re.I)
PERR_AUTH_RE = re.compile(r"authentication_error|invalid x-api-key|invalid api key|not logged in", re.I)
PERR_NET_RE = re.compile(r"ECONNRESET|ECONNREFUSED|Unable to connect|socket hang up", re.I)
PERR_TIMEOUT_RE = re.compile(r"timed out", re.I)
PERR_RETRY_RE = re.compile(r"retry-after[\"']?\s*[:=]\s*[\"']?(\d+(?:\.\d+)?)", re.I)
# session.stderr is the session's own text, not the stream: only a line that names one of these counts there
PERR_STDERR_RE = re.compile(r"API Error|ECONNRESET|ECONNREFUSED|Unable to connect|socket hang up|credit balance|"
                            r"not logged in|invalid api key", re.I)
# S19-AC-11: timeout(1) exits 124 when its command timed out. No other exit code carries a provider status, so 124 alone (with
# nothing else in the attempt that names one) is a request timeout: the session.rc value is read by _rc_event.
RC_TIMEOUT = 124
# S18: every provider variable is removed from the child's environment before the selected profile's are set.
PROVIDER_VARS = ("CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CODE_SUBAGENT_MODEL", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN",
                 "ANTHROPIC_BASE_URL", "ANTHROPIC_MODEL", "ANTHROPIC_SMALL_FAST_MODEL", "ANTHROPIC_DEFAULT_HAIKU_MODEL",
                 "ANTHROPIC_DEFAULT_SONNET_MODEL", "ANTHROPIC_DEFAULT_OPUS_MODEL")
# The model names an agent definition may give that the profile maps to its aliases.
ALIASES = ("haiku", "sonnet", "opus", "inherit")
# S23: the owner's model policy. A session that run-session.sh started with NOODLEBOT_MODELS (its copy of the policy file, checked
# when it was copied) and NOODLEBOT_MODEL_ROLE (its role key) gets that role's tier and effort as --model and --effort, and no
# CLAUDE_CODE_SUBAGENT_MODEL: the Agent tool's own model parameter of each dispatch is what runs.
# S32: a session whose state folder has route.json (the router's pick) gets the route's model id and effort as --model and
# --effort instead of the role's pair: harness.py passes them as model and effort, and the policy copy's pair is not read then.
# The environment stays the profile's (S18's endpoint, credential and aliases). A resume on another route than the session
# started on is refused by harness.py before this module runs (route_refusal).
MODELS_PY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "models.py")
# S16-AC-3: what a read-only start may not use (its --disallowedTools patterns, one argument each): the edit tools, the git
# commands that change a ref or fetch, gh, curl, the credential folder and the forge scripts of any checkout. This deny
# list is the barrier between the review session and the token scripts (the spec's Risks); code the session runs is not
# bound by it.
READ_ONLY_DENY = ("Edit", "Write", "NotebookEdit", "MultiEdit",
                  "Bash(git commit:*)", "Bash(git push:*)", "Bash(git merge:*)", "Bash(git rebase:*)", "Bash(git reset:*)",
                  "Bash(git checkout:*)", "Bash(git switch:*)", "Bash(git branch:*)", "Bash(git tag:*)",
                  "Bash(git update-ref:*)", "Bash(git fetch:*)", "Bash(gh:*)", "Bash(curl:*)",
                  "Read(~/.config/noodlebot/**)", "Bash(*.config/noodlebot*)",
                  "Read(**/scheduler/forge-cli.sh)", "Read(**/scheduler/forge.py)",
                  "Read(//**/scheduler/forge-cli.sh)", "Read(//**/scheduler/forge.py)",
                  "Bash(*forge-cli.sh*)", "Bash(*forge.py*)")
# S33: a state folder with request.json (a role session's, roles/<n>/, written by roles.py) starts as the named agent: --agent
# <agent> in the argv, after the route's --model and --effort; NOODLEBOT_ROLE is its guard role in the environment (the plugin's
# hook holds the session to that role, S33-AC-4), and the environment loses ROLE_DROPPED (no forge variable, roles command or
# model policy). A folder without request.json is an ordinary session, as before.
ROLE_GUARDS = ("tester", "implementer", "reviewer")
ROLE_DROPPED = ("NOODLEBOT_FORGE", "NOODLEBOT_FORGE_REPO", "NOODLEBOT_FORGE_TOKEN_SCRIPT", "GH_TOKEN", "GITHUB_TOKEN",
                "NOODLEBOT_ROLES", "NOODLEBOT_MODELS", "NOODLEBOT_MODEL_ROLE")


class ProfileError(Exception):
    """An inference profile that cannot be used: unknown, unreadable, or without its credential."""


class PolicyError(Exception):
    """A session's model policy that cannot be used: its copy unreadable or invalid, or its role without a pair in it; or
    (S33) a request.json that names no agent and no guard role."""


def capabilities():
    return list(CAPS)


def roles_capable():
    """The repository's role agents: node builds dispatch them, and Claude Code runs them (S25 D1)."""
    return True


def skill_command(skill, args, shipped=False):
    """/noodlebot:node B03, or /node B03 for a repository that ships its own skill."""
    return ("/%s %s" if shipped else "/noodlebot:%s %s") % (skill, args)


def matches(cmdline, unit):
    """cmdline: /proc/<pid>/cmdline with NULs turned into spaces."""
    return re.search(r"run-session\.sh .* %s( |$)|claude -p /node %s( |$)" % (re.escape(unit), re.escape(unit)), cmdline) is not None


def match_pattern(unit):
    """matches() as an extended regex for grep -E, the unit written into it (the loop asks once with a placeholder)."""
    u = re.escape(unit)
    return r"run-session\.sh .* %s( |$)|claude -p /node %s( |$)" % (u, u)


def _oauth_path():
    return os.path.join(os.environ.get("HOME", ""), ".config", "noodlebot", "oauth-token")


def profile_name():
    """The selected profile: $SCHED_PROFILE, unset (or empty) meaning the built-in anthropic profile."""
    return os.environ.get("SCHED_PROFILE") or "anthropic"


def _profile_path(name):
    return os.path.join(os.environ.get("HOME", ""), ".config", "noodlebot", "profiles", name)


def _read_profile(name):
    """The KEY=value settings of profile <name>; never the built-in anthropic profile's file (its settings are implied)."""
    path = _profile_path(name)
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except OSError as e:
        raise ProfileError("profile %s: cannot read %s: %s" % (name, path, e.strerror or e))
    prof = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        k, sep, v = line.partition("=")
        if not sep:
            raise ProfileError("profile %s: %s is not a KEY=value line: %r" % (name, path, line))
        prof[k.strip()] = v.strip()
    return prof


def _auth(name, prof):
    """The profile's AUTH, checked: oauth, api-key or none."""
    auth = prof.get("AUTH", "")
    if auth not in ("oauth", "api-key", "none"):
        raise ProfileError("profile %s: AUTH must be oauth, api-key or none (got %r)" % (name, auth))
    return auth


def _credential_path(name, prof, auth):
    """The profile's credential file, or None for AUTH=none."""
    if auth == "oauth":
        return _oauth_path()
    if auth == "api-key":
        path = prof.get("TOKEN_FILE", "")
        if not path:
            raise ProfileError("profile %s: TOKEN_FILE is missing (AUTH=api-key)" % name)
        return path
    return None


def _read_credential(name, path):
    """The credential, read once per session start (as $(cat file): trailing newlines cut); only ever the child's."""
    if path is None:
        return None
    try:
        with open(path, encoding="utf-8") as f:
            return f.read().rstrip("\n")
    except OSError as e:
        raise ProfileError("profile %s: cannot read credential %s: %s" % (name, path, e.strerror or e))


def _settings(name):
    """The profile's settings; the built-in anthropic profile is today's OAuth token and no aliases."""
    if name == "anthropic":
        return {"AUTH": "oauth"}
    prof = _read_profile(name)
    _auth(name, prof)
    return prof


def profile():
    """The resolved profile name, or None after the reason is written to stderr (the shell scripts' operation)."""
    name = profile_name()
    try:
        _settings(name)
    except ProfileError as e:
        sys.stderr.write("%s\n" % e)
        sys.stderr.flush()
        return None
    return name


def credential_path(name):
    """The credential file of profile <name>, through the reader the session uses (S19: the loop holds a profile whose
    credential was refused until this file changes). The path only: the file is not read here. None for AUTH=none."""
    prof = _settings(name)
    return _credential_path(name, prof, _auth(name, prof))


def preflight():
    name = profile_name()
    if name == "anthropic":
        p = _oauth_path()
        if os.access(p, os.R_OK):
            return None
        return "profile %s: cannot read credential %s (claude setup-token)" % (name, p)
    try:
        prof = _settings(name)
        auth = _auth(name, prof)
        path = _credential_path(name, prof, auth)
        if path is not None and not os.access(path, os.R_OK):
            return "profile %s: cannot read credential %s" % (name, path)
        if auth in ("api-key", "none") and not prof.get("BASE_URL"):
            return "profile %s: BASE_URL is missing" % name
    except ProfileError as e:
        return str(e)
    return None


def _model_values(prof):
    """(MODEL, HAIKU, SONNET, OPUS, SUBAGENT): a missing tier falls back to MODEL, MODEL_SUBAGENT to MODEL_SONNET."""
    model = prof.get("MODEL", "")
    haiku = prof.get("MODEL_HAIKU") or model
    sonnet = prof.get("MODEL_SONNET") or model
    opus = prof.get("MODEL_OPUS") or model
    subagent = prof.get("MODEL_SUBAGENT") or sonnet
    return model, haiku, sonnet, opus, subagent


def _read_only_profile(name, prof):
    """S16-AC-3: a read-only start runs on the OAuth credential only, the Claude login the spec names; a profile with another
    credential (api-key, none) is refused with the reason."""
    auth = _auth(name, prof)
    if auth != "oauth":
        raise ProfileError("profile %s: a read-only start needs the oauth credential (AUTH=oauth), not AUTH=%s"
                           % (name, auth))


def _read_only_drop(k):
    """S16-AC-3: whether a read-only start's environment drops the variable k: the forge's (GH_TOKEN, NOODLEBOT_FORGE*), git's
    configuration (GIT_CONFIG*) and every name holding TOKEN, SECRET or PASSWORD, the OAuth credential too (the backend sets
    it again from the profile)."""
    u = k.upper()
    return (u == "GH_TOKEN" or u.startswith(("NOODLEBOT_FORGE", "GIT_CONFIG"))
            or any(w in u for w in ("TOKEN", "SECRET", "PASSWORD")))


def _environment(name, prof, read_only=False):
    """This process's environment with every provider variable removed, plus the selected profile's endpoint, credential
    and model aliases; the credential is read here, once, and lives only in the returned environment. read_only: and without
    the variables _read_only_drop names (S16-AC-3)."""
    auth = _auth(name, prof)
    if auth in ("api-key", "none") and not prof.get("BASE_URL"):
        raise ProfileError("profile %s: BASE_URL is missing" % name)
    credential = _read_credential(name, _credential_path(name, prof, auth))
    env = {k: v for k, v in os.environ.items() if k not in PROVIDER_VARS and not (read_only and _read_only_drop(k))}
    if auth == "oauth":
        env["CLAUDE_CODE_OAUTH_TOKEN"] = credential
    elif auth == "api-key":
        env["ANTHROPIC_AUTH_TOKEN"] = credential
    if prof.get("BASE_URL"):
        env["ANTHROPIC_BASE_URL"] = prof["BASE_URL"]
    model, haiku, sonnet, opus, subagent = _model_values(prof)
    if model:
        env["ANTHROPIC_MODEL"] = model
    if haiku:
        env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = haiku
        env["ANTHROPIC_SMALL_FAST_MODEL"] = haiku
    if sonnet:
        env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = sonnet
    if opus:
        env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = opus
    if subagent and not os.environ.get("NOODLEBOT_MODELS"):   # S23: no forced subagent model under the policy copy
        env["CLAUDE_CODE_SUBAGENT_MODEL"] = subagent
    return env


def _agent_models(worktree):
    """(the definition's file name, its frontmatter model) of each .claude/agents/*.md under the worktree."""
    folder = os.path.join(worktree, ".claude", "agents")
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        return []
    models = []
    for fn in names:
        if not fn.endswith(".md"):
            continue
        try:
            with open(os.path.join(folder, fn), encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            continue
        front = re.search(r"(?ms)^---[ \t]*\n(.*?)^---[ \t]*$", text)
        m = re.search(r"(?m)^model:[ \t]*(\S+)[ \t]*$", front.group(1) if front else "")
        if m:
            models.append((fn, m.group(1)))
    return models


def _check_models(worktree, name, prof):
    """The profile maps an agent definition's tier alias; a raw model id it does not name is refused (change 10). The
    built-in anthropic profile is today's: the definitions are the CLI's business, as before."""
    if name == "anthropic":
        return
    named = {v for v in _model_values(prof) if v}
    for fn, model in _agent_models(worktree):
        if model in ALIASES or model in named:
            continue
        raise ProfileError("profile %s: unknown model value %s (in .claude/agents/%s)" % (name, model, fn))


def _session_env(worktree, read_only=False):
    """The environment of one session start (ProfileError when the profile cannot be used), checked for the worktree's
    agent definitions. read_only: the read-only start's profile and environment (S16-AC-3)."""
    name = profile_name()
    prof = _settings(name)
    if read_only:
        _read_only_profile(name, prof)
    _check_models(worktree, name, prof)
    return _environment(name, prof, read_only)


def _policy_pair():
    """(tier, effort) of this session's role in its copy of the policy (S23), or None when NOODLEBOT_MODELS or
    NOODLEBOT_MODEL_ROLE is unset. models.py's rules read the copy; PolicyError when the copy or the role's pair cannot be
    used (the text of the copy is never printed: the start fails, it does not fall back to another model)."""
    path, role = os.environ.get("NOODLEBOT_MODELS"), os.environ.get("NOODLEBOT_MODEL_ROLE")
    if not path or not role:
        return None
    try:
        spec = importlib.util.spec_from_file_location("noodlebot_models", MODELS_PY)
        models = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(models)
        return models.role_pair(path, role)
    except Exception as e:
        raise PolicyError("model policy: no usable pair for role %s in the session's copy (%s)" % (role, type(e).__name__))


def _session_pair(model, effort):
    """(model id, effort) of the session's route (S32: harness.py passes both when the state folder has a route.json), else
    the pair of its role in the policy copy (_policy_pair, S23); None without either."""
    if model is not None:
        return (model, effort)
    return _policy_pair()


def _route_pair(state_dir):
    """(model id, effort) of the state folder's route.json (S32: the router's pick, which the loop writes for a routed start), or None
    when the folder has none. PolicyError when the file is there but names no model and effort (no text of it is printed)."""
    path = os.path.join(state_dir, "route.json")
    if not os.path.exists(path):
        return None
    try:
        with open(path, encoding="utf-8") as f:
            route = json.load(f)
    except (OSError, ValueError, RecursionError):
        route = None
    if not isinstance(route, dict) or not all(isinstance(route.get(k), str) and route.get(k) for k in ("model", "effort")):
        raise PolicyError("the session's route.json names no model and effort")
    return route["model"], route["effort"]


def _model_args(pair):
    """--model and --effort of a role's pair (exactly one of each); none without a pair (S18's argv)."""
    return [] if pair is None else ["--model", pair[0], "--effort", pair[1]]


def _role_request(state_dir):
    """(agent, guard role) of the state folder's request.json (S33: a role session's), or None when the folder has none.
    PolicyError when the file is there but names no agent (a name, not empty and not dashed) or no guard role of
    ROLE_GUARDS; no text of it is printed."""
    if not state_dir or not os.path.exists(os.path.join(state_dir, "request.json")):
        return None
    try:
        with open(os.path.join(state_dir, "request.json"), encoding="utf-8") as f:
            req = json.load(f)
    except (OSError, ValueError, RecursionError):
        req = None
    agent, guard = (req.get("agent"), req.get("guard")) if isinstance(req, dict) else (None, None)
    if not isinstance(agent, str) or not agent or agent.startswith("-") or guard not in ROLE_GUARDS:
        raise PolicyError("the session's request.json names no agent and no guard role")
    return agent, guard


def _agent_args(role):
    """--agent and the role session's agent (S33); none for an ordinary session."""
    return [] if role is None else ["--agent", role[0]]


def _role_env(env, role):
    """The environment of a role session, changed in place (S33): NOODLEBOT_ROLE is its guard role and the variables of
    ROLE_DROPPED are gone. None (an ordinary session) changes nothing. Returns env."""
    if role is not None:
        for k in ROLE_DROPPED:
            env.pop(k, None)
        env["NOODLEBOT_ROLE"] = role[1]
    return env


def _event_profile(state_dir):
    """The profile the live recorder's start events belong to: the profile file run-session.sh writes before the harness
    starts, else this process's resolved profile (this process is the attempt, not a reader of another log)."""
    try:
        with open(os.path.join(state_dir, "profile"), encoding="utf-8") as f:
            name = f.read().strip()
    except OSError:
        name = ""
    return name or profile_name()


def _attempt_profiles(state_dir):
    """The unit's profiles record in attempt order: (profile, the raw log's size at that attempt's start) of each
    "<time> <profile>" line that run-session.sh appends before a harness start (S18-AC-4), paired with the companion
    profiles.pos line. A record without a matching position (an older state dir, a cut write) gives None positions and
    the read pairs by record order; a missing record is no attempts."""
    names = []
    try:
        with open(os.path.join(state_dir, "profiles"), encoding="utf-8", errors="replace") as f:
            for line in f:
                fields = line.split()
                if len(fields) >= 2:
                    names.append(fields[1])
    except OSError:
        return []
    positions = []
    try:
        with open(os.path.join(state_dir, "profiles.pos"), encoding="utf-8", errors="replace") as f:
            for line in f:
                fields = line.split()
                if len(fields) != 1 or not fields[0].isdigit():
                    raise ValueError(line)
                positions.append(int(fields[0]))
    except (OSError, ValueError):
        positions = []
    if len(positions) != len(names):
        positions = [None] * len(names)
    return list(zip(names, positions))


def _start_profile_source(state_dir):
    """A callable giving each start event of a rebuild or a reader its profile: the attempt whose recorded raw-log
    position is the latest at or before the start line's byte offset (profiles.pos pairs them by position, not by
    order: an attempt that fails before its first init writes no start line, and a fresh start truncates the raw log
    back to the same size as an earlier attempt), S18-AC-4, S18-AC-10. A record without positions pairs by order, then
    the state dir's profile file, else anthropic; the caller's SCHED_PROFILE never re-tags a log."""
    attempts = _attempt_profiles(state_dir)
    positioned = bool(attempts) and all(pos is not None for _, pos in attempts)
    seen = [0]

    def record_profile():
        try:
            with open(os.path.join(state_dir, "profile"), encoding="utf-8") as f:
                name = f.read().strip()
        except OSError:
            name = ""
        return name or "anthropic"

    def source(offset=None):
        if positioned and offset is not None:
            name = None
            for n, pos in attempts:
                if pos <= offset:
                    name = n   # the latest attempt at or before the line (a tie goes to the later attempt)
            return name if name is not None else record_profile()
        i = seen[0]
        seen[0] = i + 1
        if i < len(attempts):
            return attempts[i][0]
        return record_profile()
    return source


# --- the translation of one raw line into events ------------------------------------------------------------------

def _first(v, n):
    lines = v.splitlines()
    return lines[0][:n] if lines else ""


def _tool_text(inp):
    """(the first line of input.description, else command, else path, else file_path, uncut) or None."""
    for k in ("description", "command", "path", "file_path"):
        v = inp.get(k)
        if isinstance(v, str) and v.strip():
            lines = v.splitlines()
            return lines[0] if lines else None
    return None


def _label(inp):
    for k in ("description", "command", "file_path", "skill"):
        if inp.get(k):
            return _first(str(inp[k]), 100)
    return ""


def _bg_id(content):
    if isinstance(content, list):
        content = " ".join(str(x.get("text", "")) for x in content if isinstance(x, dict))
    if not isinstance(content, str):
        return None
    m = re.search(r"\bID: ([\w.-]*[\w-])", content) or re.search(r"agentId: ([\w.-]*[\w-])", content)
    return m.group(1) if m else None


def _num(v):
    """A finite number (not a bool) that fits a float; an integer too large for one is not."""
    if not isinstance(v, (int, float)) or isinstance(v, bool):
        return False
    try:
        return math.isfinite(v)
    except OverflowError:
        return False


def _provider_failure(text):
    """(kind, retry) of a failure's text, or None when no provider kind matches it (an unrecognized failure is an ordinary
    failed start, S19-AC-12). retry: the seconds of a retry-after in the text (a number), else None."""
    m = PERR_STATUS_RE.search(text)
    status = int(m.group(1)) if m else 0
    if status == 402 or PERR_BALANCE_RE.search(text):
        kind = "balance"
    elif status in (401, 403) or PERR_AUTH_RE.search(text):
        kind = "auth"
    elif status == 429:
        kind = "rate"
    elif 500 <= status <= 599:
        kind = "server"
    elif PERR_NET_RE.search(text):
        kind = "network"
    elif PERR_TIMEOUT_RE.search(text):
        kind = "timeout"
    else:
        return None
    m = PERR_RETRY_RE.search(text)
    retry = None
    if m and len(m.group(1)) <= 15:   # at most 15 digits: an int or a float that reads back as written
        retry = float(m.group(1)) if "." in m.group(1) else int(m.group(1))
    return kind, retry


def _perr(t, f):
    """The provider_error event of a failure f = (kind, retry) at the raw line's time t (None when it has none)."""
    return {"t": t, "type": "provider_error", "kind": f[0], "retry": f[1]}


def _api_failure(d):
    """The failure an assistant line (d: its parsed object) records, as _provider_failure gives it: the line is the CLI's
    API error (isApiErrorMessage, or an error field) and its text names a kind. None for any other line."""
    if d.get("type") != "assistant" or not (d.get("isApiErrorMessage") is True or isinstance(d.get("error"), str)):
        return None
    msg = d.get("message")
    blocks = msg.get("content") if isinstance(msg, dict) else None
    texts = [str(b.get("text") or "") for b in blocks if isinstance(b, dict) and b.get("type") == "text"] \
        if isinstance(blocks, list) else []
    return _provider_failure(" ".join(texts))


def _after_failure(prev):
    """True when the raw line before a result (bytes or str, or None) is an assistant line that records a failure with a
    kind: that line gives the failure's event, so the is_error result after it gives none (S19-AC-3: one event each)."""
    try:
        d = json.loads(prev) if prev else None
    except (ValueError, RecursionError):
        return False
    return isinstance(d, dict) and _api_failure(d) is not None


def translate(line, profile=None, offset=None, prev=None):
    """The events of one raw line (str), as dicts. Pure: the same line gives the same events live and rebuilt. profile
    (S18): the profile a start event carries, or a callable giving the next start event's (the read paths pass the raw
    line's byte offset, so that a start is paired with the attempt that wrote it, not by record order); None leaves it
    out (the callers that have none, as before). prev (S19): the raw line before this one (bytes or str, None for the
    first): an is_error result after a line that gives a provider failure gives no provider_error event of its own. A line
    that cannot be decoded or translated for any reason (nested too deeply to parse, say) is a "garbled" event."""
    try:
        return _translate(line, profile, offset, prev)
    except Exception:   # RecursionError, OverflowError, MemoryError ...: never lose the lines after this one
        return [{"t": None, "type": "garbled"}] if line.strip() else []


def _translate(line, profile=None, offset=None, prev=None):
    if not line.strip():
        return []
    try:
        d = json.loads(line)
    except ValueError:
        d = None
    if not isinstance(d, dict):
        return [{"t": None, "type": "garbled"}]
    t = d.get("timestamp") if isinstance(d.get("timestamp"), str) else None
    kind, out = d.get("type"), []
    sub = bool(d.get("parent_tool_use_id"))
    if kind == "system" and d.get("subtype") == "init" and d.get("session_id"):
        e = {"t": t, "type": "start", "session": d["session_id"]}
        p = profile(offset) if callable(profile) else profile
        if p:
            e["profile"] = p
        out.append(e)
    elif kind == "system" and d.get("subtype") == "task_notification" and (d.get("task_id") or d.get("tool_use_id")):
        out.append({"t": t, "type": "task_done", "ids": [x for x in (d.get("task_id"), d.get("tool_use_id")) if x]})
    elif kind == "rate_limit_event":
        ri = d.get("rate_limit_info")
        info = ri if isinstance(ri, dict) else {}
        wins = {}
        uw = info.get("unifiedWindows")
        if isinstance(uw, dict):
            for k, w in uw.items():
                if isinstance(w, dict):
                    wins[k] = {"status": w.get("status"), "has_status": "status" in w, "utilization": w.get("utilization"),
                               "reset": w.get("resetsAt")}
        # S57: a reading is dated by its timestamp, else by its written_at (the current format has only that)
        at = t or _str(d.get("written_at"))
        out.append({"t": at, "type": "usage", "status": info.get("status"), "has_status": "status" in info,
                    "info_bad": bool(ri) and not isinstance(ri, dict), "reset": info.get("resetsAt"),
                    "window": info.get("rateLimitType"), "utilization": info.get("utilization"), "windows": wins})
    elif kind in ("assistant", "user"):
        msg = d.get("message")
        blocks = msg.get("content") if isinstance(msg, dict) else None
        for b in blocks if isinstance(blocks, list) else []:
            if not isinstance(b, dict):
                continue
            bt = b.get("type")
            if bt == "text" and kind == "assistant":
                txt = " ".join(str(b.get("text") or "").split())[:400]
                if txt:
                    out.append({"t": t, "type": "text", "text": txt, "subagent": sub})
            elif bt == "tool_use" and kind == "assistant":
                inp = b.get("input") if isinstance(b.get("input"), dict) else {}
                name = b.get("name")
                ds = inp.get("delaySeconds")   # a bool counts as 0 or 1, as api.py reads it
                delay = int(ds) if name == "ScheduleWakeup" and isinstance(ds, bool) else \
                    ds if name == "ScheduleWakeup" and isinstance(ds, (int, float)) else None
                full = _tool_text(inp)
                e = {"t": t, "type": "tool", "id": b.get("id"), "name": name, "text": None if full is None else full[:200],
                     "text_full": full, "label": _label(inp),
                     "subagent": sub, "background": inp.get("run_in_background") is True and name in ("Bash", "Agent"),
                     "delay": delay, "desc": None}
                if name in ("Agent", "Task"):
                    e["desc"] = inp.get("description") or "a subagent"
                out.append(e)
            elif bt == "tool_result" and kind == "user":
                out.append({"t": t, "type": "tool_result", "id": b.get("tool_use_id"), "subagent": sub,
                            "bg_id": _bg_id(b.get("content"))})
        f = _api_failure(d)   # S19: the failed call's own line gives its event (the is_error result after it gives none)
        if f is not None:
            out.append(_perr(t, f))
    elif kind == "result":
        r, st = d.get("result"), d.get("subtype")
        cost, turns = d.get("total_cost_usd"), d.get("num_turns")
        cost_ok = _num(cost)
        turns_ok = isinstance(turns, int) and _num(turns) and turns >= 0
        text = r.strip() if isinstance(r, str) and r.strip() else None
        # T06-AC-11: the stream's cost is the authoritative one when it gives a finite number; a result without one has an
        # unknown basis, which the capacity record charges at SPEND_UNKNOWN_USD and never settles
        out.append({"t": t, "type": "result", "subtype": st, "text": text, "cost": cost if cost_ok else None,
                    "cost_basis": "reported" if cost_ok else "unknown", "turns": turns if turns_ok else None,
                    "limit": LIMIT_RE.search(str(r or "") + " " + str(st or "")) is not None})
        # S19: a failed call's closing result names its failure in the CLI's own words, which start with "API Error: ..." (a
        # result that mentions one mid-sentence is not a failure), unless the line before it is the failed call's line, which
        # has given the event already
        if d.get("is_error") is True and isinstance(r, str) and r.lstrip().startswith("API Error") \
                and not _after_failure(prev):
            f = _provider_failure(r)
            if f is not None:
                out.append(_perr(t, f))
    return out or [{"t": t, "type": "other"}]


# --- the event log -------------------------------------------------------------------------------------------------

def _dump(e):
    """One event line, ASCII-escaped: a lone surrogate (a string cut in the middle of a pair) can always be written."""
    return json.dumps(e) + "\n"


def _line_events(line, profile=None, offset=None, prev=None):
    """The events of one raw line (bytes), as translate() gives them for the decoded line. prev: the raw line before it."""
    return translate(line.decode("utf-8", "replace"), profile, offset, prev)


def _line_text(line, profile=None, offset=None, prev=None):
    """The events.jsonl text of one raw line (bytes): the same live and rebuilt; a line whose events cannot be made for
    any reason is one "garbled" event, and the lines after it carry on. offset: the line's byte offset in the raw log
    (a start event's attempt is the latest recorded attempt at or before it)."""
    try:
        return "".join(_dump(e) for e in _line_events(line, profile, offset, prev))
    except Exception:
        return _dump({"t": None, "type": "garbled"}) if line.strip() else ""


def _say(what, e):
    """A failure on stderr: only the exception's type, never the text of an event (session.stderr is read back)."""
    try:
        sys.stderr.write("harness: %s: %s\n" % (what, type(e).__name__))
        sys.stderr.flush()
    except Exception:
        pass


def _paths(state_dir):
    return (os.path.join(state_dir, "session.jsonl"), os.path.join(state_dir, "events.jsonl"),
            os.path.join(state_dir, "events.pos"), os.path.join(state_dir, "session.stderr"))


def _offsets(path):
    """The offsets a companion record holds (one number a line), or None when it is missing or a line is not a number."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            out = []
            for line in f:
                fields = line.split()
                if len(fields) != 1 or not re.fullmatch(r"[0-9]+", fields[0]):
                    return None
                out.append(int(fields[0]))
            return out
    except OSError:
        return None


def _owned(starts):
    """The bytes each attempt owns in a file, as (lo, hi): lo its start (the first attempt's from 0), hi the smallest later
    start (None: the end of the file). A fresh start truncates the files back to an earlier size, so an earlier start can lie
    beyond a later one, and then the earlier attempt owns nothing: its bytes are gone."""
    return [(0 if k == 0 else s, min(starts[k + 1:], default=None)) for k, s in enumerate(starts)]


def _attempt_spans(state_dir):
    """The attempts of the unit in order, as (raw-log lo, raw-log hi, session.stderr lo, session.stderr hi): the bytes each
    attempt owns (see _owned). The starts are profiles.pos and stderr.pos, one line per attempt each, that run-session.sh
    writes before each harness start. Missing, unreadable or misaligned records make the log one attempt owning both files,
    as before the reading was per attempt."""
    raw = _offsets(os.path.join(state_dir, "profiles.pos")) or []
    err = _offsets(os.path.join(state_dir, "stderr.pos"))
    if not raw or err is None or len(err) != len(raw):
        raw, err = [0], [0]
    return [r + e for r, e in zip(_owned(raw), _owned(err))]


def _stderr_tail(stderr_path, lo=0, hi=None):
    """The last 100 KB of session.stderr's bytes from lo up to hi (the end of the file when None), as text ('' when it cannot
    be read): the whole file's tail for the cutoff, one attempt's for its failure (S19)."""
    try:
        with open(stderr_path, "rb") as f:
            f.seek(0, 2)
            end = f.tell() if hi is None else min(hi, f.tell())
            start = max(lo, end - 100000)
            f.seek(start)
            return f.read(max(0, end - start)).decode("utf-8", "replace")
    except OSError:
        return ""


def _cut_off(stderr_path):
    return CUTOFF_RE.search(_stderr_tail(stderr_path).replace("\n", " ")) is not None


def _stderr_failure(text):
    """(kind, retry) of the last provider failure that a text of session.stderr names, or None (S19-AC-11). Only a line that
    names an API error, a connection error, a credit or a credential message counts: the file holds the session's own text."""
    found = None
    for line in text.splitlines():
        if PERR_STDERR_RE.search(line):
            found = _provider_failure(line) or found
    return found


def _stderr_event(types, err, lo=0, hi=None):
    """The provider_error event that an attempt's part of session.stderr (its bytes lo to hi) gives, or None. It is given when
    the attempt's stream gave neither a provider_error nor a result (types: the event types it gave) and its stderr names a
    failure."""
    if "provider_error" in types or "result" in types:
        return None
    f = _stderr_failure(_stderr_tail(err, lo, hi))
    return None if f is None else _perr(None, f)


def _rc_of(state_dir):
    """The exit code run-session.sh wrote to session.rc when the session ended (S19-AC-11), or None when there is none or it
    is no number. The live recorder finishes before that file is written, so the readers and the rebuild read it."""
    try:
        with open(os.path.join(state_dir, "session.rc"), encoding="utf-8", errors="replace") as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        return None


def _rc_event(types, rc, err, lo=0, hi=None):
    """The provider_error event that the exit code of the session's last run gives (S19-AC-11), or None. Only 124 gives one,
    and only when the attempt's stream gave neither a provider_error nor a result and its stderr names no failure: the request
    timed out, so the event is of kind timeout with no retry hint. Any other code names no kind, so it gives none."""
    if rc != RC_TIMEOUT or "provider_error" in types or "result" in types:
        return None
    if _stderr_failure(_stderr_tail(err, lo, hi)) is not None:
        return None
    return _perr(None, ("timeout", None))


class _AttemptStderr:
    """The provider_error events that session.stderr and the exit code give, one per attempt (S19-AC-11), each at the end of
    its attempt's lines: before the first line of the next attempt, or at the end of the log. The exit code (session.rc) is the
    last run's, so it belongs to the last attempt only. Feed it the raw lines in order: at(start) gives the events due before
    the line at that byte offset, note(events) records the line's own events, end() the rest. The live recorder does not use
    it: its finish rebuilds the log when an attempt's stderr names a failure, and the readers rebuild a 124 (events)."""

    def __init__(self, state_dir):
        self.err = _paths(state_dir)[3]
        self.spans = _attempt_spans(state_dir)
        self.rc = _rc_of(state_dir)
        self.k = 0
        self.types = set()

    def _close(self):
        _, _, lo, hi = self.spans[self.k]
        types, self.types = self.types, set()
        last = self.k == len(self.spans) - 1
        self.k += 1
        se = _stderr_event(types, self.err, lo, hi)
        if se is None and last:
            se = _rc_event(types, self.rc, self.err, lo, hi)
        return [] if se is None else [se]

    def at(self, start):
        out = []
        while self.k < len(self.spans) - 1 and start >= self.spans[self.k][1]:
            out += self._close()
        return out

    def note(self, events):
        self.types.update(e.get("type") for e in events)

    def end(self):
        out = []
        while self.k < len(self.spans):
            out += self._close()
        return out


def _tmp(path):
    return "%s.%d.%d.tmp" % (path, os.getpid(), _thread.get_ident())   # readers and the recorder never share one


def _replace(path, text):
    tmp = _tmp(path)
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
    """The lock the recorder holds for as long as it writes events.jsonl: a rebuild takes it too, so it never replaces
    the file under a live recorder. None when it is not to be had without waiting (block false)."""
    fd = os.open(os.path.join(state_dir, "events.lock"), os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | (0 if block else fcntl.LOCK_NB))
    except OSError:
        os.close(fd)
        return None
    return fd


def _build(state_dir, limit=None):
    raw, ev, pos, err = _paths(state_dir)
    profile = _start_profile_source(state_dir)
    part = None if limit is not None else _AttemptStderr(state_dir)   # a partial rebuild is the log's prefix only
    parts, size, prev = [], 0, None
    with open(raw, "rb") as f:
        for line in f:
            if limit is not None and size >= limit:
                break
            start = size
            size += len(line)
            if part is not None:
                parts.extend(_dump(e) for e in part.at(start))
            evs = _line_events(line, profile, start, prev)
            if part is not None:
                part.note(evs)
            parts.extend(_dump(e) for e in evs)
            prev = line
    if part is not None:
        parts.extend(_dump(e) for e in part.end())
    if _cut_off(err):
        parts.append(_dump({"t": None, "type": "cutoff"}))
    _replace(ev, "".join(parts))
    _write_pos(pos, size)


def rebuild(state_dir):
    """events.jsonl from session.jsonl (and session.stderr for the cutoff). False when a recorder is writing it."""
    fd = _lock(state_dir, False)
    if fd is None:
        return False
    try:
        _build(state_dir)
    finally:
        os.close(fd)
    return True


def _read_events(ev):
    try:
        with open(ev, encoding="utf-8", errors="replace") as f:
            out = []
            for l in f:
                try:
                    out.append(json.loads(l))
                except ValueError:
                    pass
            return out
    except OSError:
        return []


# What a raw line must hold to give an event of that type (a bytes pattern searched in the line): a reader that wants
# only those types does not parse the other lines (the usage readings of a week of logs are a few lines in thousands; a
# reading's attempt is the start line before it). The start marker tolerates the spacing a JSON writer may put around
# the colon, not only the CLI's compact spelling.
_MARKERS = {"usage": re.compile(rb"rate_limit_event"), "start": re.compile(rb'"subtype"\s*:\s*"init"')}


def _translate_file(state_dir, types=None):
    """The events of the raw log, translated in memory (no file is written, no lock taken); None without a raw log."""
    raw, _, _, err = _paths(state_dir)
    marks = [_MARKERS[t] for t in types] if types and all(t in _MARKERS for t in types) else None
    profile = _start_profile_source(state_dir)
    # then every line is read (marks is None), and the stream's events are all of them
    part = _AttemptStderr(state_dir) if types is None or "provider_error" in types else None
    out = []
    size = 0
    prev = None
    try:
        with open(raw, "rb") as f:
            for line in f:
                start = size
                size += len(line)
                if part is not None:
                    out.extend(part.at(start))
                if marks is None or any(m.search(line) for m in marks):
                    evs = _line_events(line, profile, start, prev)
                    if part is not None:
                        part.note(evs)
                    out.extend(evs)
                prev = line
    except OSError:
        return None
    if part is not None:
        out.extend(part.end())
    if (types is None or "cutoff" in types) and _cut_off(err):
        out.append({"t": None, "type": "cutoff"})
    return out


def events(state_dir, write=True, types=None):
    """The events of the session. write=False (the readers that must not write: the API, the report) translates the
    raw log in memory and creates no file; a state dir without a raw log gives the events file as it is. types: only
    events of these types."""
    raw, ev, pos, _ = _paths(state_dir)
    if not write:
        out = _translate_file(state_dir, types)
        out = _read_events(ev) if out is None else json.loads(json.dumps(out))
        return out if types is None else [e for e in out if e.get("type") in types]
    try:
        rsize = os.path.getsize(raw)
    except OSError:
        return _read_events(ev)
    try:
        with open(pos) as f:
            covered = int(f.read().strip())
    except (OSError, ValueError):
        covered = -1
    # behind the raw log, or a raw log that a new start truncated (covered > size): rebuild, unless a recorder is
    # writing the file (then it is being kept up to date, and the lines read so far are the truth). A session that ended
    # with exit code 124 is rebuilt too: its timeout event comes from session.rc, which the live recorder never sees (S19-AC-11).
    if not os.path.exists(ev) or covered != rsize or _rc_of(state_dir) == RC_TIMEOUT:
        try:
            rebuild(state_dir)
        except Exception as e:   # never a traceback for the readers: they get the events file as it is
            _say("events.jsonl not rebuilt", e)
    out = _read_events(ev)
    return out if types is None else [e for e in out if e.get("type") in types]


def _finish(state_dir):
    """After the session: the cutoff is the last event, once. When an attempt's part of session.stderr names a provider failure,
    the whole log is rebuilt: the live recorder writes no stderr event, and the rebuild (what a reader gets) places each
    attempt's at the end of its own lines, so the live file is that too."""
    _, ev, _, err = _paths(state_dir)
    if any(_stderr_failure(_stderr_tail(err, lo, hi)) is not None for _, _, lo, hi in _attempt_spans(state_dir)):
        try:
            _build(state_dir)
        except Exception as e:   # never a traceback out of the recorder's end (the readers' rule)
            _say("events.jsonl not rebuilt", e)
        return
    if not _cut_off(err):
        return
    try:
        with open(ev, encoding="utf-8") as f:
            lines = f.readlines()
    except OSError:
        lines = []
    keep = [l for l in lines if not re.match(r'\{"t": null, "type": "cutoff"\}$', l.strip())]
    new = keep + [_dump({"t": None, "type": "cutoff"})]
    if new != lines:
        _replace(ev, "".join(new))


# --- running claude --------------------------------------------------------------------------------------------------

def _out_base():
    """The size of stdout when it is a regular file (the raw log, appended to), else None."""
    try:
        st = os.fstat(sys.stdout.fileno())
        return st.st_size if stat.S_ISREG(st.st_mode) else None
    except (OSError, ValueError):
        return None


def _end_cut_line(state_dir, base):
    """Before appending to a raw log whose last line was cut (no newline at its end): write the newline first, so that
    the first line appended is a line of its own, live and rebuilt alike. Returns the raw log's size after it."""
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


def _open_events(state_dir, fresh, base):
    """Before the agent's first line: take the lock and make events.jsonl and events.pos exist and agree with the raw
    log (a fresh start on an empty log: both empty; never deleted, so no reader sees them missing and rebuilds under
    the recorder). Returns (lock fd, events.jsonl open for append)."""
    _, ev, pos, _ = _paths(state_dir)
    fd = _lock(state_dir, True)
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
    evf = open(ev, "a", encoding="utf-8")
    return fd, evf


def _record_stream(src, evf, pos, base, out, profile=None):
    """Pass the raw lines of src to out and append their events to evf, live. The raw line goes first (the log is the
    truth), then its events, then the position of the raw log that events.jsonl covers. A failure in the events leaves
    the position behind, so that a rebuild makes them whole, and does not stop the stream."""
    done, ok, raw_ok = base, True, True
    prev = None   # the raw line before this one (S19: see translate's prev)
    for line in src:
        before, prev = prev, line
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
            evf.write(_line_text(line, profile, None, before))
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
    """The recorder of run-session.sh's pipeline: stdin is the agent's raw stream, stdout the raw log. It ignores
    SIGTERM (stop_idle signals every child of run-session.sh; the agent stops, this finishes at EOF, so events.jsonl is
    complete). A background task that kept the pipe open must not hold the session: once the agent (pid in pidfile) is
    gone and nothing has come on the stream for 5 s, it ends."""
    import signal, threading   # imported here: only the recorder and the runner need them (start-up cost of the readers)
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    base = _end_cut_line(state_dir, _out_base())
    fd, evf = _open_events(state_dir, fresh, base)
    profile = _event_profile(state_dir)
    out = sys.stdout.buffer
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
    finish = threading.Thread(target=_record_stream, args=(src, evf, _paths(state_dir)[2], base, out, profile),
                              daemon=True)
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
    _finish(state_dir)
    os.close(fd)
    return 0


def command(op, worktree, state_dir, *args, model=None, effort=None, read_only=False):
    """What to run for start (prompt, system prompt file, plugin) or resume (session id, prompt): (argv, env, cwd), or
    (None, None, None) after the profile's reason is written to stderr (harness.py then exits 2). The credential is read
    here once and goes in the environment only. model and effort: the session's route (S32), when it has one. read_only: the
    read-only start's profile, environment and argv (S16-AC-3). A state folder with request.json is a role session (S33)."""
    try:
        env = _session_env(worktree, read_only)
    except ProfileError as e:
        sys.stderr.write("%s\n" % e)
        sys.stderr.flush()
        return None, None, None
    if not env.get("CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS"):
        env["CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS"] = "0"
    try:
        pair = _session_pair(model, effort)
        role = _role_request(state_dir)
    except PolicyError as e:
        sys.stderr.write("%s\n" % e)
        sys.stderr.flush()
        return None, None, None
    env = _role_env(env, role)   # S33: a role session's environment (none for an ordinary session)
    if op == "start":
        prompt, sp_file, plugin = args
        try:
            with open(sp_file) as f:
                sp = f.read().rstrip("\n")
        except OSError:
            sp = ""
        return _command(prompt, sp, plugin, pair=pair, read_only=read_only, role=role), env, worktree
    sid, prompt = args
    return _command(prompt, *_resume_context(state_dir), resume=sid, pair=pair, read_only=read_only, role=role), env, worktree


def _resume_context(state_dir):
    plugin = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "plugin"))
    try:
        with open(os.path.join(state_dir, "unattended.md")) as f:
            sp = f.read().rstrip("\n")
    except OSError:
        sp = ""
    return sp, plugin


def _run(worktree, state_dir, argv, fresh, cwd=None, unset=(), read_only=False, role=None):
    try:
        env = _session_env(worktree, read_only)
    except ProfileError as e:
        sys.stderr.write("%s\n" % e)
        sys.stderr.flush()
        return 2
    for k in unset:
        env.pop(k, None)
    _role_env(env, role)   # S33: a role session's environment
    if not env.get("CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS"):
        env["CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS"] = "0"
    base = _end_cut_line(state_dir, _out_base())
    fd, evf = _open_events(state_dir, fresh, base)
    profile = _event_profile(state_dir)
    import signal, subprocess, threading
    proc = subprocess.Popen(argv, cwd=cwd or worktree, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)

    def fwd(signum, frame):
        try:
            proc.send_signal(signum)
        except OSError:
            pass
    old = signal.signal(signal.SIGTERM, fwd)
    th = threading.Thread(target=_record_stream,
                          args=(proc.stdout, evf, _paths(state_dir)[2], base, sys.stdout.buffer, profile), daemon=True)
    th.start()
    rc = proc.wait()
    th.join(5)   # a background task that kept the pipe open must not hold the session
    signal.signal(signal.SIGTERM, old)
    _finish(state_dir)
    os.close(fd)
    return 128 - rc if rc < 0 else rc


def _deny_args(read_only):
    """S16-AC-3: a read-only start's deny flag, given once, then each pattern of READ_ONLY_DENY as an argument of its own (the
    flag takes a list); nothing for any other start."""
    return (["--disallowedTools"] + list(READ_ONLY_DENY)) if read_only else []


def _command(prompt, system_prompt, plugin, resume=None, pair=None, read_only=False, role=None):
    return (["claude", "-p", prompt] + (["--resume", resume] if resume else []) +
            ["--plugin-dir", plugin, "--permission-mode", "auto", "--permission-prompts", "none",
             "--output-format", "stream-json", "--verbose", "--append-system-prompt", system_prompt] + _model_args(pair) +
            _agent_args(role) + _deny_args(read_only))


def start(worktree, state_dir, prompt, system_prompt, plugin, model=None, effort=None, read_only=False):
    """read_only: the read-only start (S16-AC-3): the deny flag in the argv, a scrubbed environment, and an OAuth profile only
    (any other is refused by _run, exit 2, before claude runs)."""
    try:
        pair = _session_pair(model, effort)
        role = _role_request(state_dir)
    except PolicyError as e:
        sys.stderr.write("%s\n" % e)
        sys.stderr.flush()
        return 2
    return _run(worktree, state_dir, _command(prompt, system_prompt, plugin, pair=pair, read_only=read_only, role=role), True,
                read_only=read_only, role=role)


def resume(worktree, state_dir, session_id, prompt, model=None, effort=None):
    sp, plugin = _resume_context(state_dir)
    try:
        pair = _session_pair(model, effort)
        role = _role_request(state_dir)
    except PolicyError as e:
        sys.stderr.write("%s\n" % e)
        sys.stderr.flush()
        return 2
    return _run(worktree, state_dir, _command(prompt, sp, plugin, session_id, pair=pair, role=role), False, role=role)


def small_capable():
    return True


def small_start(state_dir, prompt):
    """S09's pickup run: the small model, no tool, one turn, no plugin, no permission mode, no system prompt added,
    no session saved (--no-session-persistence); in the state directory; otherwise as start() (credential, events.jsonl, raw stream on stdout).
    Writes <state-dir>/profile with the selected profile before the run, so the pickup's live and rebuilt start events
    carry it (S18-AC-16); with no profile it records anthropic."""
    name = profile_name()
    try:
        _settings(name)
        with open(os.path.join(state_dir, "profile"), "w", encoding="utf-8") as f:
            f.write(name + "\n")
    except ProfileError as e:
        sys.stderr.write("%s\n" % e)
        sys.stderr.flush()
        return 2
    except OSError as e:
        sys.stderr.write("profile %s: cannot record %s: %s\n" % (name, os.path.join(state_dir, "profile"), e.strerror or e))
        sys.stderr.flush()
        return 2
    try:   # S23: under the policy the pickup role's pair replaces the small model's --model haiku (and adds --effort); S32: a route.json does first
        pair = _route_pair(state_dir) or _policy_pair()
    except PolicyError as e:
        sys.stderr.write("%s\n" % e)
        sys.stderr.flush()
        return 2
    model = _model_args(pair) if pair is not None else ["--model", SMALL_MODEL]
    argv = ["claude", "-p", prompt] + model + ["--tools", "", "--max-turns", "1", "--strict-mcp-config",
            "--disable-slash-commands", "--no-session-persistence", "--output-format", "stream-json", "--verbose"]
    return _run(state_dir, state_dir, argv, True, unset=("ANTHROPIC_API_KEY", "GH_TOKEN", "GITHUB_TOKEN", "NOODLEBOT_FORGE_TOKEN_SCRIPT"))


# --- the subagent dispatches of a session (C02) -------------------------------------------------------------------------

DISPATCH_KEYS = ("id", "label", "agent", "model_asked", "effort_asked", "model", "models", "input_tokens", "output_tokens",
                 "cache_read_tokens", "cache_write_tokens", "cost_usd", "started", "ended", "wall_s")
DISPATCH_TOOLS = ("Agent", "Task")   # the tool uses that dispatch a subagent (Task: the older name of Agent)
# The list prices, in $ per million tokens, of the models named here, taken on PRICES_DATE. A cache write is priced by its
# lifetime (5 minutes or 1 hour). A model not here (Haiku) has no cost: its cost is unknown, not wrong.
PRICES_DATE = "2026-12-08"
PRICES = {
    "claude-opus-5-5": {"input": 4, "output": 20, "cache_read": 0.20, "cache_write_5m": 5, "cache_write_1h": 8},
    "claude-sonnet-5-5": {"input": 2, "output": 10, "cache_read": 0.10, "cache_write_5m": 2.5, "cache_write_1h": 4},
}


def _str(v):
    return v if isinstance(v, str) else None


def _ident(v):
    """v when it can be a part of a file name (letters, digits, _ and -), else None: a session or agent id names a file."""
    return v if isinstance(v, str) and re.fullmatch(r"[\w-]+", v) else None


def _count(v):
    """v when it is a token count (an int, not a bool, not negative), else None: the count is unknown."""
    return v if isinstance(v, int) and not isinstance(v, bool) and v >= 0 else None


def _sum(vals):
    """The sum of counts, None when one of them is unknown: an unknown count never sums to 0."""
    return None if any(v is None for v in vals) else sum(vals)


def _when(s):
    """The UTC datetime of an ISO 8601 string (a Z suffix allowed), None when it is not one."""
    if not isinstance(s, str):
        return None
    try:
        t = datetime.datetime.fromisoformat(s.replace("Z", "+00:00"))
    except (ValueError, OverflowError):
        return None
    return t if t.tzinfo is not None else t.replace(tzinfo=datetime.timezone.utc)


def _stamp(d):
    """(datetime, text) of a raw line: its timestamp, else its written_at (a task notification has only that); (None, None)
    when neither is a time."""
    for k in ("timestamp", "written_at"):
        t = _when(d.get(k))
        if t is not None:
            return t, d[k]
    return None, None


def _later(*pairs):
    """The (datetime, text) pair with the latest datetime of those given; (None, None) when none has one."""
    best = (None, None)
    for p in pairs:
        if p[0] is not None and (best[0] is None or p[0] > best[0]):
            best = p
    return best


def _blocks(d):
    """The content blocks (dicts) of a raw line's message, in order."""
    msg = d.get("message")
    content = msg.get("content") if isinstance(msg, dict) else None
    return [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []


def _objects(path):
    """The JSON objects of a file's lines, in order, one line at a time; a line that is no object (garbled, or cut short)
    is skipped. OSError when the file cannot be read."""
    with open(path, "rb") as f:
        for line in f:
            try:
                d = json.loads(line.decode("utf-8", "replace"))
            except (ValueError, RecursionError):
                continue
            if isinstance(d, dict):
                yield d


def price_cost(model, input, output, cache_read, write_5m, write_1h):
    """The list-price cost in dollars of one message's counts on model (PRICES, taken on PRICES_DATE); None when the table
    has no such model or one of the counts is unknown."""
    price = PRICES.get(model) if isinstance(model, str) else None
    counts = (input, output, cache_read, write_5m, write_1h)
    if price is None or any(_count(c) is None for c in counts):
        return None
    return (input * price["input"] + output * price["output"] + cache_read * price["cache_read"]
            + write_5m * price["cache_write_5m"] + write_1h * price["cache_write_1h"]) / 1e6


def _writes(usage, cc):
    """(5-minute, 1-hour) cache writes of a message whose cache_creation_input_tokens is cc: the split its usage gives when
    the split adds up to cc, (0, 0) when cc is 0 and there is no split, else (None, None)."""
    split = usage.get("cache_creation")
    split = split if isinstance(split, dict) else {}
    w5, w1 = _count(split.get("ephemeral_5m_input_tokens")), _count(split.get("ephemeral_1h_input_tokens"))
    if cc == 0 and not split:
        return 0, 0
    if cc is not None and w5 is not None and w1 is not None and w5 + w1 == cc:
        return w5, w1
    return None, None


def _message_counts(model, usage, exact):
    """One message's counts. The output count is kept only when the usage is the transcript's final one (exact): the raw
    log's usage is the one written when the message's first block was sent, so its output count is too low. rank is the
    output count a dispatch's model is chosen by (the raw log's, when that is all there is)."""
    u = usage if isinstance(usage, dict) else {}
    out, cc = _count(u.get("output_tokens")), _count(u.get("cache_creation_input_tokens"))
    w5, w1 = _writes(u, cc)
    return {"model": model if isinstance(model, str) else None, "input": _count(u.get("input_tokens")),
            "output": out if exact else None, "rank": out or 0, "cache_read": _count(u.get("cache_read_input_tokens")),
            "cache_write": cc, "w5": w5, "w1": w1}


def _totals(msgs):
    """The counts, cost, models and model of a dispatch from its distinct messages. A count or the cost is None when one
    message's is unknown. models: in order of first use. model: the one with the most output tokens (the first of equals),
    None when no message names one."""
    def total(key):
        return _sum([m[key] for m in msgs]) if msgs else None
    models = []
    for m in msgs:
        if m["model"] and m["model"] not in models:
            models.append(m["model"])
    model, best = None, None
    for name in models:
        rank = sum(m["rank"] for m in msgs if m["model"] == name)
        if best is None or rank > best:
            model, best = name, rank
    costs = [price_cost(m["model"], m["input"], m["output"], m["cache_read"], m["w5"], m["w1"]) for m in msgs]
    return {"input_tokens": total("input"), "output_tokens": total("output"), "cache_read_tokens": total("cache_read"),
            "cache_write_tokens": total("cache_write"), "cost_usd": None if not msgs or None in costs else sum(costs),
            "models": models, "model": model}


def _transcript(rec):
    """(messages, last time) of a dispatch's transcript: Claude Code's subagents folder under $CLAUDE_CONFIG_DIR (else
    ~/.claude), projects/<cwd with / and . written as ->/<session id>/subagents/agent-<agent id>.jsonl. messages maps each
    message id to the (model, usage) of the last entry that has it; last time is the latest entry's. None when the
    transcript is not there or cannot be read."""
    sess, agent = _ident(rec["session"]), _ident(rec["agent_id"])
    if not (sess and agent and isinstance(rec["cwd"], str)):
        return None
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
    path = os.path.join(base, "projects", re.sub(r"[/.]", "-", rec["cwd"]), sess, "subagents", "agent-%s.jsonl" % agent)
    msgs, last = {}, (None, None)
    try:
        for d in _objects(path):
            last = _later(last, _stamp(d))
            msg = d.get("message")
            if d.get("type") == "assistant" and isinstance(msg, dict) and _str(msg.get("id")):
                msgs[msg["id"]] = (msg.get("model"), msg.get("usage"))
    except (OSError, ValueError):
        return None
    return msgs, last


def _new_dispatch(tid, block, sess, cwd, start):
    inp = block.get("input") if isinstance(block.get("input"), dict) else {}
    return {"id": tid, "session": sess, "cwd": cwd, "label": _str(inp.get("description")),
            "agent": _str(inp.get("subagent_type")), "model_asked": _str(inp.get("model")),
            "effort_asked": _str(inp.get("effort")), "start": start, "agent_id": None, "notified": (None, None),
            "returned": (None, None), "last": (None, None), "raw": {}}


def _subagent_line(rec, d):
    """A line of a dispatch's subagent: its time may be the dispatch's last, and an assistant message keeps the (model,
    usage) of the last line that gives its id (the raw log repeats a message once per content block)."""
    rec["last"] = _later(rec["last"], _stamp(d))
    msg = d.get("message")
    if d.get("type") == "assistant" and isinstance(msg, dict) and _str(msg.get("id")):
        rec["raw"][msg["id"]] = (msg.get("model"), msg.get("usage"))


def _scan(path):
    """The dispatch records of a raw log, in order. A dispatch is an Agent or Task tool use of the main thread (no
    parent_tool_use_id) with its session id and cwd (the last init line before it). Its agent id is its task_started's
    task_id, else its tool_result's agentId. Its result is its task_notification, else its main-thread tool_result that is
    not async_launched. The lines whose parent is its id are its subagent's."""
    recs, by_id = [], {}
    sess = cwd = None
    for d in _objects(path):
        kind, parent = d.get("type"), d.get("parent_tool_use_id")
        if kind == "system" and d.get("subtype") == "init" and _str(d.get("session_id")):
            sess, cwd = d["session_id"], _str(d.get("cwd"))
        elif parent:
            rec = by_id.get(_str(parent))
            if rec is not None:
                _subagent_line(rec, d)
        elif kind == "assistant":
            for b in _blocks(d):
                tid = _str(b.get("id"))
                if b.get("type") == "tool_use" and b.get("name") in DISPATCH_TOOLS and tid and tid not in by_id:
                    by_id[tid] = _new_dispatch(tid, b, sess, cwd, _stamp(d))
                    recs.append(by_id[tid])
        elif kind == "system" and d.get("subtype") == "task_started":
            rec = by_id.get(_str(d.get("tool_use_id")))
            if rec is not None and rec["agent_id"] is None:
                rec["agent_id"] = _str(d.get("task_id"))
        elif kind == "system" and d.get("subtype") == "task_notification":
            rec = by_id.get(_str(d.get("tool_use_id")))
            if rec is not None:
                rec["notified"] = _stamp(d)
        elif kind == "user":
            tur = d.get("tool_use_result") if isinstance(d.get("tool_use_result"), dict) else {}
            for b in _blocks(d):
                rec = by_id.get(_str(b.get("tool_use_id"))) if b.get("type") == "tool_result" else None
                if rec is None:
                    continue
                if rec["agent_id"] is None:
                    rec["agent_id"] = _str(tur.get("agentId"))
                if tur.get("status") != "async_launched":
                    rec["returned"] = _stamp(d)
    return recs


def _dispatch_object(rec):
    """The dispatch's object (DISPATCH_KEYS). Its messages are its transcript's when the transcript has any (the final usage,
    so its output count is known), else the raw log's (its input and cache counts only). ended is the latest of its result,
    its last message's (the transcript's and the raw log's) and nothing when there is neither."""
    tr = _transcript(rec)
    if tr is not None and tr[0]:
        msgs = [_message_counts(m, u, True) for m, u in tr[0].values()]
    else:
        msgs = [_message_counts(m, u, False) for m, u in rec["raw"].values()]
    tot = _totals(msgs)
    result = rec["notified"] if rec["notified"][0] is not None else rec["returned"]
    end = _later(result, rec["last"], tr[1] if tr is not None else (None, None))
    start = rec["start"]
    wall = (end[0] - start[0]).total_seconds() if start[0] is not None and end[0] is not None else None
    return {"id": rec["id"], "label": rec["label"], "agent": rec["agent"], "model_asked": rec["model_asked"],
            "effort_asked": rec["effort_asked"], "model": tot["model"], "models": tot["models"],
            "input_tokens": tot["input_tokens"], "output_tokens": tot["output_tokens"],
            "cache_read_tokens": tot["cache_read_tokens"], "cache_write_tokens": tot["cache_write_tokens"],
            "cost_usd": tot["cost_usd"], "started": start[1], "ended": end[1], "wall_s": wall}


def dispatches(state_dir):
    """The subagent dispatches of the session whose raw log is in state_dir, in dispatch order: one object per dispatch with
    the keys DISPATCH_KEYS. [] when there is no raw log or it cannot be read."""
    try:
        recs = _scan(_paths(state_dir)[0])
    except OSError:
        return []
    return [_dispatch_object(rec) for rec in recs]


# --- S50: the target entry points (harnesses/claude_code_target.py reuses these helpers) ------------------------------

def _target_credential(credential):
    """(kind, value text) of a target provider's credential reference (kind, reference): env/file read here, once, into the
    child only; native/none give (kind, None). A missing env variable or unreadable file raises ProfileError naming the
    variable or path, never a value."""
    try:
        kind, ref = credential if isinstance(credential, (tuple, list)) and len(credential) == 2 else ("none", None)
    except TypeError:
        kind, ref = "none", None
    if kind == "env":
        value = os.environ.get(ref)
        if value is None:
            raise ProfileError("target credential: environment variable %s is not set" % ref)
        return kind, value
    if kind == "file":
        path = os.path.expanduser(ref)
        try:
            with open(path, encoding="utf-8") as f:
                return kind, f.read().rstrip("\n")
        except OSError as e:
            raise ProfileError("target credential: cannot read %s: %s" % (path, e.strerror or e))
    return kind, None


def target_argv(prompt, system_prompt, plugin, conversation_id=None, resume=None, model=None, effort=None, role=None):
    """S50: the argv of a target start (--session-id <conversation_id>) or resume (--resume <session_id>), with _command's
    flags, the target's exact --model and --effort, and a guard role's --agent."""
    argv = _command(prompt, system_prompt, plugin, resume=resume, pair=(model, effort), role=role)
    if not resume and conversation_id is not None:
        argv += ["--session-id", conversation_id]
    return argv


def target_env(api, endpoint, credential, model, role=None, headers=None, conversation_id=None):
    """S50: the child environment of a target start or resume: PROVIDER_VARS removed; the provider's credential (file/env)
    as CLAUDE_CODE_OAUTH_TOKEN for a native api or ANTHROPIC_AUTH_TOKEN for an endpoint; a non-native endpoint as
    ANTHROPIC_BASE_URL with the target's model in the alias variables; required headers through the native session header
    (nothing injected) or mapped as ANTHROPIC_CUSTOM_HEADERS lines; a role session's NOODLEBOT_ROLE and ROLE_DROPPED. An
    ANTHROPIC_CUSTOM_HEADERS inherited from this process is dropped: a target session sends only its target's headers."""
    env = {k: v for k, v in os.environ.items() if k not in PROVIDER_VARS and k != "ANTHROPIC_CUSTOM_HEADERS"}
    kind, value = _target_credential(credential)
    if kind in ("file", "env"):
        env["CLAUDE_CODE_OAUTH_TOKEN" if api == "native" else "ANTHROPIC_AUTH_TOKEN"] = value
    if api != "native" and endpoint:
        env["ANTHROPIC_BASE_URL"] = endpoint
        for k in ("ANTHROPIC_DEFAULT_HAIKU_MODEL", "ANTHROPIC_DEFAULT_SONNET_MODEL", "ANTHROPIC_DEFAULT_OPUS_MODEL",
                  "ANTHROPIC_SMALL_FAST_MODEL"):
            env[k] = model
    lines = []
    for h in headers or ():
        name, value, source = h
        if name.lower() == "x-claude-code-session-id" and source == "conversation_id":
            continue   # the CLI sends it itself with the conversation id
        lines.append("%s: %s" % (name, conversation_id if source == "conversation_id" else value))
    if lines:
        env["ANTHROPIC_CUSTOM_HEADERS"] = "\n".join(lines)
    if not env.get("CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS"):
        env["CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS"] = "0"
    return _role_env(env, role)

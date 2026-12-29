"""scheduler/harness.py: the one interface through which the scheduler reaches the agent harness (S08).

The backend is the selected inference profile's harness (S26). The profile is $SCHED_PROFILE, else codex when
SCHED_HARNESS=codex alone selects it (S25), else anthropic. The built-in codex profile's harness is codex, the built-in
anthropic profile's file is never read, and a profile file's HARNESS key names its harness (claude-code, codex or fake). A
profile without HARNESS takes $SCHED_HARNESS (unset or "claude-code": harnesses/claude_code.py; "codex": harnesses/codex.py;
"fake": the fake harness of testdata/harness/fake.py; any other name: a message on stderr and exit 2). A profile that names
the codex harness (the built-in codex, or a file with HARNESS=codex) takes none of the keys AUTH, BASE_URL, TOKEN_FILE,
MODEL and MODEL_SUBAGENT. A profile file that is not a regular file has no settings (a FIFO would block the read).
The start and check operations (preflight, profile, start, resume, small-start, exec-start, exec-resume) exit 2 for a profile
file that the selected harness cannot take: an unknown HARNESS, a built-in codex file with another HARNESS, or a codex file
with one of those keys. The message names the profile and the key or HARNESS, never a value. Every other operation (name,
capabilities, skill-command, match-pattern, matches, small, roles, record) resolves the harness without exiting: it ignores
the refused keys, and an unknown HARNESS falls back to $SCHED_HARNESS. The codex backend refuses every other profile name, so
for such a profile its checks read codex in this process (SCHED_PROFILE is restored after the call); the profile op still
prints the profile's own name. Each operation of a backend is re-exported here as a function and as a CLI subcommand (name
with "_" written "-"); the contract is in the header of fake.py and the operations are described in harnesses/README.md.
Before a start, a resume or a small start (the exec forms too), the PROVIDER_VARS of every backend are removed from this
process's environment (S25 D5): no child inherits one of them, and a backend sets its own.

The session's backend is recorded in its state folder (S25 D6): run-session.sh writes `harness.py name` to
<state-dir>/harness before a start, and before a resume whose folder records none (a resume keeps the file it has), and
small-start writes it before its run. The operations given a state folder (events, log-stat, resume, exec-resume) use the
backend that file names; with no such file, or a name that is no backend, that is claude-code. record uses the selected
backend for a start (as small-start does) and the folder's backend for a resume (append), the one its exec-resume ran.
The CLI resume is refused (exit 2, no command run) when the backend its folder's harness file names (state_backend, so a
name that is no backend is claude-code) is not the selected profile's backend (S26 Changes 4; a missing or empty file is
never refused): a conversation is never resumed under another harness. exec-resume keeps the folder's backend (S25 D6).
Codex (S26 Changes 8): with NOODLEBOT_MODELS and NOODLEBOT_MODEL_ROLE set, its start, resume and exec forms get the role's
effort and, as model, the profile's MODEL_<TIER> key for its tier (models.role_pair); a bad key or copy exits 2 before codex.
S32 (routed sessions): a state folder with route.json (the router's pick, which the loop writes for a start under a version 2
policy: name, pool, harness, model = the catalog's model id, tier, effort, rung) starts and resumes on that route. The backend
gets the route's model and effort as the keyword arguments model and effort, when it takes them: Claude Code runs with
--model <id> --effort <effort> in place of the S23 role pair, Codex with its --model and model_reasoning_effort, and the fake
harness logs them. A route.json with no model or effort exits 2 before anything runs. start copies route.json to
<state-dir>/route.start.json before the agent runs (written under a temporary name and renamed over the old file; a start
with no route.json removes an older copy). A resume, by the CLI op or by exec-resume (the form run-session.sh runs), whose
route.json differs from route.start.json in model, pool or effort, or has no readable route.json to compare with, writes one
line on stderr, runs no command and exits 2 (S19's fresh restart then runs). With no route.start.json, a resume takes
route.json's route when there is one, else the S23 argv.

  harness.py start <worktree> <state-dir> <prompt> <system-prompt-file> <plugin>
  harness.py start --read-only <worktree> <state-dir> <prompt> <system-prompt-file> <plugin>   (S16: read-only)
  harness.py resume <worktree> <state-dir> <session-id> <prompt>        (the state folder's backend; refused as above)
  harness.py exec-start|exec-resume <pidfile> <the arguments of start|resume>   (run-session.sh's pipeline, stage 1)
  harness.py exec-start <pidfile> --read-only <the arguments of start>   (S16: read-only, the exec form)
  harness.py record <state-dir> fresh|append [<pidfile>]                             (run-session.sh's pipeline, stage 2)
  harness.py small-start <state-dir> <prompt-file>     (S09: one small-model, no-tools, one-turn session; exit code = its)
  harness.py small                                     (exit 0 and the small model's name when the backend has it; 1: not)
  harness.py roles                                     (exit 0 when the backend dispatches role agents; 1: not)
  harness.py name                                      (the selected backend's NAME: claude-code, codex or fake)
  harness.py skill-command <skill> <args> [shipped]
  harness.py matches <unit> <cmdline>
  harness.py match-pattern <unit>                      (matches as a grep -E pattern; exit 1: the backend has none)
  harness.py preflight                                 (exit 2 when the selected profile cannot run, else 1)
  harness.py profile                                   (the resolved inference profile name, exit 2 when it cannot run)
  harness.py credential-path <profile>                 (S19: the claude-code reader's credential file of a profile: its path,
                                                       the file not read; exit 1 when none or unreadable)
  harness.py events [--no-write] <state-dir>           (the state folder's backend; --no-write: translate in memory, no file)
  harness.py capabilities
  harness.py log-stat <state-dir>                      (the state folder's backend: the raw log as one JSON object)
  harness.py dispatches <state-dir>                    (the state folder's backend: its subagent dispatches, one JSON line each)
"""
import importlib.util
import json
import os
import stat
import sys
import uuid

sys.dont_write_bytecode = True   # the backends loaded below leave no __pycache__ in a deployed checkout

HERE = os.path.dirname(os.path.abspath(__file__))
BACKENDS = {"claude-code": os.path.join(HERE, "harnesses", "claude_code.py"),
            "codex": os.path.join(HERE, "harnesses", "codex.py"),
            "fake": os.path.join(HERE, "testdata", "harness", "fake.py")}
MODELS_PY = os.path.join(HERE, "models.py")   # S26 Changes 8: a Codex session's role pair (models.role_pair), loaded by path


_LOADED = {}


def _load(name):
    """The backend called name, loaded and compiled once per process, not once per call."""
    if name not in _LOADED:
        spec = importlib.util.spec_from_file_location("harness_backend_" + name.replace("-", "_"), BACKENDS[name])
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        _LOADED[name] = mod
    return _LOADED[name]


def codex_quota(now):
    """Read Codex's subscription quota through the Codex backend and configured login context."""
    _scrub_env()
    return _load("codex").quota_read(now)


# --- S50: the target operations and their registry (harnesses/README.md, "Target operations") ---------------------------
TARGET_OPERATIONS = ("validate", "capabilities", "start", "resume", "events", "result", "handoff")
TARGET_ADAPTERS = {"claude-code": os.path.join(HERE, "harnesses", "claude_code_target.py"),
                   "codex": os.path.join(HERE, "harnesses", "codex_target.py")}
ROLE_CHECK_PY = os.path.join(HERE, "role_check.py")
_TARGET_LOADED = {}   # module path (real) -> the adapter module, loaded and compiled once per process


class TargetError(Exception):
    """A target operation refused. .kind is one of unknown_adapter, unsupported_operation, invalid, unavailable, guard,
    identity, result_check or usage. The message names kinds, names and keys, never a header value, credential or
    endpoint."""

    KINDS = ("unknown_adapter", "unsupported_operation", "invalid", "unavailable", "guard", "identity", "result_check",
             "usage")

    def __init__(self, kind, message):
        if kind not in self.KINDS:
            kind = "usage"
        self.kind = kind
        super().__init__(message)


def register_adapter(name, path):
    """Register the target adapter module at path under name. The registry dispatches adapters by name only."""
    if not isinstance(name, str) or not name or not isinstance(path, str) or not path:
        raise TargetError("invalid", "a target adapter needs a name and a module path")
    TARGET_ADAPTERS[name] = path


def _target_module(name):
    """The target adapter registered as name, loaded once per process and cached by its real module path."""
    if name not in TARGET_ADAPTERS:
        raise TargetError("unknown_adapter", "no target adapter is registered as %s" % name)
    path = os.path.realpath(TARGET_ADAPTERS[name])
    if path in _TARGET_LOADED:
        return _TARGET_LOADED[path]
    spec = importlib.util.spec_from_file_location("harness_target_" + name.replace("-", "_"), path)
    if spec is None or spec.loader is None:
        raise TargetError("unknown_adapter", "the target adapter %s cannot be loaded" % name)
    mod = importlib.util.module_from_spec(spec)
    try:
        spec.loader.exec_module(mod)
    except OSError:
        raise TargetError("unknown_adapter", "the target adapter %s cannot be loaded" % name)
    mod.TargetError = TargetError   # adapters raise TargetError without importing this module
    _TARGET_LOADED[path] = mod
    return mod


def target_operations(name):
    """{operation: available} for every operation of TARGET_OPERATIONS: an adapter module exports a function named as
    the operation; an absent (or non-callable) one is unavailable. An unknown name raises TargetError(unknown_adapter)."""
    mod = _target_module(name)
    return {op: callable(getattr(mod, op, None)) for op in TARGET_OPERATIONS}


def _target_call(name, op, *args):
    fn = getattr(_target_module(name), op, None)
    if not callable(fn):
        raise TargetError("unsupported_operation", "the target adapter %s has no %s operation" % (name, op))
    return fn(*args)


def _supplied_headers(target, provider):
    """(the native header names, lower-cased; whether the adapter maps headers): what the adapter's capabilities say it can
    supply. An adapter without a capabilities operation supplies none."""
    if not target_operations(target.harness)["capabilities"]:
        return set(), False
    headers = target_capabilities(target, provider)["headers"]
    return {n.lower() for n in headers["native"]}, headers["mapped"]


def target_validate(target, provider):
    """The adapter's validation of target and provider: {"status": "ok"|"unavailable"|"invalid", "reasons": [str]}. A required
    header that the adapter can neither send natively nor map makes the target unavailable, its reason naming the header only
    (S50-AC-4); the adapter's own reasons stay."""
    res = _target_call(target.harness, "validate", target, provider)
    if not provider.headers or not isinstance(res, dict) or res.get("status") == "invalid":
        return res
    native, mapped = _supplied_headers(target, provider)
    unsupplied = [h[0] for h in provider.headers if not mapped and h[0].lower() not in native]
    if not unsupplied:
        return res
    reasons = list(res.get("reasons") or []) + [
        "the target adapter %s cannot supply the required header %s" % (target.harness, h) for h in unsupplied]
    return {"status": "unavailable", "reasons": reasons}


def target_capabilities(target, provider):
    """The adapter's capabilities: kinds, roles, operations ({op: available}) and headers ({native: [names], mapped})."""
    caps = _target_call(target.harness, "capabilities", target, provider)
    headers = (caps or {}).get("headers") or {}
    return {"kinds": list((caps or {}).get("kinds") or []),
            "roles": list((caps or {}).get("roles") or []),
            "operations": target_operations(target.harness),
            "headers": {"native": list(headers.get("native") or []), "mapped": bool(headers.get("mapped"))}}


def _target_validated(target, provider):
    """TargetError of the validation status (invalid or unavailable) unless validate reports ok."""
    res = target_validate(target, provider)
    status = res.get("status") if isinstance(res, dict) else "invalid"
    if status != "ok":
        reasons = res.get("reasons") if isinstance(res, dict) else None
        msg = "; ".join(str(r) for r in reasons) if reasons else "the target is %s" % status
        raise TargetError(status if status in ("invalid", "unavailable") else "invalid", msg)
    return res


def _make_launch(request, guard_installed):
    target, provider = request["target"], request["provider"]
    return {"harness": target.harness,
            "provider": {"name": target.provider, "api": provider.api, "endpoint": provider.endpoint,
                         "subscription": provider.subscription},
            "model": target.model, "effort": target.effort, "pool": target.pool,
            "subscription": target.subscription, "conversation_id": str(uuid.uuid4()),
            "kind": request.get("kind"), "guard": request.get("guard"), "agent": request.get("agent"),
            "guard_installed": bool(guard_installed),
            "headers": [h[0] for h in (provider.headers or ())]}


def _write_launch(state_dir, launch):
    with open(os.path.join(state_dir, "launch.json"), "w", encoding="utf-8") as f:
        json.dump(launch, f, sort_keys=True)
        f.write("\n")


def _write_rc(state_dir, rc):
    try:
        with open(os.path.join(state_dir, "session.rc"), "w", encoding="utf-8") as f:
            f.write("%d\n" % rc)
    except OSError as e:
        sys.stderr.write("harness.py: cannot write %s: %s\n" % (os.path.join(state_dir, "session.rc"), e.strerror or e))


def _read_launch(state_dir):
    try:
        with open(os.path.join(state_dir, "launch.json"), encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError, RecursionError):
        raise TargetError("identity", "the session's launch.json is missing or unreadable")
    if not isinstance(doc, dict):
        raise TargetError("identity", "the session's launch.json is not an object")
    return doc


def _resolved_plugin(request):
    """The request with its plugin as one absolute real path, resolved here so that the folder the guard check reads is the
    folder the CLI loads (the CLI runs in the worktree). An empty plugin stays empty."""
    plugin = request.get("plugin")
    return dict(request, plugin=os.path.realpath(plugin)) if plugin else request


def _begin_attempt(state_dir):
    """Before the CLI of a start or resume runs: drop the earlier run's session.rc, so that an interrupted run leaves no
    exit code to hand off on, and record in target.pos the raw log's size, where this attempt's lines begin."""
    try:
        try:
            os.remove(os.path.join(state_dir, "session.rc"))
        except FileNotFoundError:
            pass
        try:
            base = os.path.getsize(os.path.join(state_dir, "session.jsonl"))
        except FileNotFoundError:
            base = 0
        with open(os.path.join(state_dir, "target.pos"), "w", encoding="utf-8") as f:
            f.write("%d\n" % base)
    except OSError as e:
        raise TargetError("usage", "the session's state folder cannot be prepared (%s)" % type(e).__name__) from None


def _end_attempt(name, state_dir, rc):
    """After the CLI: session.rc, then the adapter's optional finish(state_dir), which makes the live records what a
    replay gives. A failure there is logged and survived."""
    _write_rc(state_dir, rc)
    finish = getattr(_target_module(name), "finish", None)
    if callable(finish):
        try:
            finish(state_dir)
        except Exception as e:
            sys.stderr.write("harness.py: the session's events were not rebuilt: %s\n" % type(e).__name__)


def _target_guard_checked(request):
    """Guard installation verified for a guarded launch (kind node or pr, or a guard role); returns whether the launch
    is guarded. Failure raises TargetError(guard) before any CLI runs."""
    target = request["target"]
    caps = target_capabilities(target, request["provider"])
    kind, guard = request.get("kind"), request.get("guard")
    if kind not in caps["kinds"]:
        raise TargetError("invalid", "kind %s is not supported by the target adapter %s" % (kind, target.harness))
    if guard is not None and guard not in caps["roles"]:
        raise TargetError("invalid", "guard role %s is not supported by the target adapter %s" % (guard, target.harness))
    guarded = kind in ("node", "pr") or guard is not None
    if guarded and not request.get("plugin"):
        raise TargetError("guard", "a guarded launch names no plugin")
    if guarded:
        fn = getattr(_target_module(target.harness), "guard_install", None)
        if not callable(fn):
            raise TargetError("guard", "the target adapter %s cannot verify guard installation" % target.harness)
        try:
            fn(request)
        except TargetError:
            raise
        except Exception as e:
            raise TargetError("guard", "guard installation could not be verified (%s)" % type(e).__name__)
    if guard is not None:
        _role_snapshot(request)
    return guarded


def _role_snapshot(request):
    """The role session's snapshot into <state_dir>/snapshot before its CLI runs; failure raises TargetError(guard)."""
    snap = os.path.join(request["state_dir"], "snapshot")
    try:
        import subprocess
        p = subprocess.run([sys.executable, "-I", "-B", ROLE_CHECK_PY, "snapshot", "--worktree", request["worktree"],
                            "--dir", snap], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=300)
    except Exception as e:
        raise TargetError("guard", "the role snapshot could not run (%s)" % type(e).__name__)
    if p.returncode != 0:
        raise TargetError("guard", "the role snapshot failed")


def target_start(request):
    """Start a target session: validate, check kind and guard, verify guard installation and take a guard role's
    snapshot, write launch.json, run the adapter's CLI and write session.rc. Returns the CLI's exit code."""
    target = request["target"]
    ops = target_operations(target.harness)
    if not ops["start"]:
        raise TargetError("unsupported_operation", "the target adapter %s has no start operation" % target.harness)
    _target_validated(target, request["provider"])
    request = _resolved_plugin(request)
    guarded = _target_guard_checked(request)
    _begin_attempt(request["state_dir"])
    launch = _make_launch(request, guarded)
    _write_launch(request["state_dir"], launch)
    rc = _target_call(target.harness, "start", request, launch)
    rc = 0 if rc is None else int(rc)
    _end_attempt(target.harness, request["state_dir"], rc)
    return rc


def _target_identity_ok(launch, request):
    """Whether launch.json and the state folder's start event match the resume request's launch identity."""
    target, provider = request["target"], request["provider"]
    route = launch.get("provider")
    if not isinstance(route, dict):
        return False
    if launch.get("harness") != target.harness:
        return False
    for key in ("model", "effort", "pool", "subscription"):
        if launch.get(key) != getattr(target, key):
            return False
    for key in ("kind", "guard", "agent"):   # the guard pinned on start: dropping or changing it would lift it
        if launch.get(key) != request.get(key):
            return False
    if route.get("name") != target.provider or route.get("api") != provider.api \
            or route.get("endpoint") != provider.endpoint or route.get("subscription") != provider.subscription:
        return False
    if launch.get("conversation_id") is None or launch.get("conversation_id") != request.get("conversation_id"):
        return False
    if request.get("session_id") is None:
        return False
    return _start_session_id(request["state_dir"], target.harness) == request.get("session_id")


def _start_session_id(state_dir, name):
    """The session id of the state folder's own start event, or None when it has none."""
    try:
        events = _target_call(name, "events", state_dir)
    except Exception:
        return None
    for e in events if isinstance(events, list) else []:
        if isinstance(e, dict) and e.get("type") == "start":
            return e.get("session")
    return None


def target_resume(request):
    """Resume a target session: the same request with session_id and conversation_id. Refuses a changed launch identity
    with TargetError(identity) before any CLI runs; validates and repeats the guard checks; the conversation_id stays."""
    target = request["target"]
    ops = target_operations(target.harness)
    if not ops["resume"]:
        raise TargetError("unsupported_operation", "the target adapter %s has no resume operation" % target.harness)
    launch = _read_launch(request["state_dir"])
    if not _target_identity_ok(launch, request):
        raise TargetError("identity", "the resume request differs from the session's launch identity")
    _target_validated(target, request["provider"])
    request = _resolved_plugin(request)
    _target_guard_checked(request)
    _begin_attempt(request["state_dir"])
    rc = _target_call(target.harness, "resume", request, launch)
    rc = 0 if rc is None else int(rc)
    _end_attempt(target.harness, request["state_dir"], rc)
    return rc


def _launch_adapter(state_dir):
    launch = _read_launch(state_dir)
    name = launch.get("harness")
    if not isinstance(name, str) or name not in TARGET_ADAPTERS:
        raise TargetError("unknown_adapter", "launch.json names no registered target adapter")
    return name, launch


def target_events(state_dir):
    """The session's normalized events (S08 vocabulary) through the adapter its launch.json names."""
    name, _ = _launch_adapter(state_dir)
    return _target_call(name, "events", state_dir)


def target_result(state_dir):
    """The session's normalized result and token evidence through the adapter its launch.json names."""
    name, _ = _launch_adapter(state_dir)
    return _target_call(name, "result", state_dir)


def target_handoff(state_dir, worktree):
    """Check a guarded handoff: launch.json exists, a guarded launch has guard_installed true and session.rc, and a guard
    role's role_check.py check passes. Returns {"ok": True} or raises TargetError(guard | result_check). Evidence that is
    missing or unreadable fails closed as guard."""
    try:
        name, launch = _launch_adapter(state_dir)
    except TargetError as e:
        raise TargetError("guard", "the session's launch.json cannot be read: %s" % e) from None
    guarded = launch.get("kind") in ("node", "pr") or launch.get("guard") is not None
    if guarded:
        if launch.get("guard_installed") is not True:
            raise TargetError("guard", "the guarded session has no verified guard installation")
        rc = os.path.join(state_dir, "session.rc")
        try:
            with open(rc, encoding="utf-8") as f:
                f.read().strip()
        except OSError:
            raise TargetError("guard", "the guarded session has no session.rc")
    guard = launch.get("guard")
    if guard is not None:
        snap = os.path.join(state_dir, "snapshot")
        try:
            import subprocess
            p = subprocess.run([sys.executable, "-I", "-B", ROLE_CHECK_PY, "check", "--worktree", worktree,
                                "--dir", snap, "--role", guard], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, timeout=300)
        except Exception:
            raise TargetError("result_check", "the result check could not run")
        if p.returncode != 0:
            raise TargetError("result_check", "the result check failed")
    return _target_call(name, "handoff", state_dir, worktree)



# S26 Changes 2: the keys a profile that names the codex harness does not take (Codex's own login is its credential, and it
# has no endpoint, no single-model key and no subagent override). The built-in codex profile's file, optional, gives its
# tier keys only.
CODEX_KEYS_REFUSED = ("AUTH", "BASE_URL", "TOKEN_FILE", "MODEL", "MODEL_SUBAGENT")


def _refuse(msg):
    """The selected profile cannot run: the message on stderr and exit 2. It names the profile and a key or HARNESS, never
    a value."""
    sys.stderr.write("harness.py: %s\n" % msg)
    sys.exit(2)


def _default_harness():
    """SCHED_HARNESS, the harness of a profile that names none: unset or empty is claude-code; a name that is no backend
    exits 2."""
    name = os.environ.get("SCHED_HARNESS") or "claude-code"
    if name not in BACKENDS:
        sys.stderr.write("harness.py: unknown harness %r (SCHED_HARNESS: %s)\n" % (name, ", ".join(sorted(BACKENDS))))
        sys.exit(2)
    return name


def profile_name():
    """The selected inference profile's name (S18, S26): $SCHED_PROFILE; unset or empty, codex when SCHED_HARNESS=codex alone
    selects it (S25), else anthropic."""
    return os.environ.get("SCHED_PROFILE") or ("codex" if os.environ.get("SCHED_HARNESS") == "codex" else "anthropic")


def _profile_settings(name):
    """The KEY=value lines of the profile file $HOME/.config/noodlebot/profiles/<name>, read as claude_code.py reads them
    (blank and # lines skipped). A missing or unreadable file, and one that is not a regular file (open() on a FIFO waits
    for a writer), has no settings: that is no error of the selection, and the backend reports it as it always has. A line
    without = is skipped here (the backend reports it). No value is printed."""
    path = os.path.join(os.environ.get("HOME", ""), ".config", "noodlebot", "profiles", name)
    try:
        if not stat.S_ISREG(os.stat(path).st_mode):   # stat before open: a FIFO named as a profile must never block here
            return {}
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except (OSError, ValueError):
        return {}
    settings = {}
    for line in text.splitlines():
        line = line.strip()
        k, sep, v = line.partition("=")
        if sep and not line.startswith("#"):
            settings[k.strip()] = v.strip()
    return settings


def selection(check=False):
    """(profile, harness, names_codex) of the selected profile (S26 Changes 1, 2). The harness is codex for the built-in
    codex profile; else the HARNESS key of the profile's file when it names a backend; else SCHED_HARNESS. names_codex: the
    profile names the codex harness itself (the built-in codex, or a file with HARNESS=codex), and the codex backend's
    checks then read codex (_codex_profile). The built-in anthropic profile's file is never read.
    check: the start and check paths (see _refuse). A profile file the selected harness cannot take exits 2 then: an
    unknown HARNESS, another HARNESS under the built-in codex, and for codex the keys CODEX_KEYS_REFUSED. Without check (the
    read-only operations) the same file resolves a harness anyway: the refused keys are ignored, an unknown HARNESS falls
    back to SCHED_HARNESS, and the built-in codex profile is codex."""
    name = profile_name()
    if name == "anthropic":
        return name, _default_harness(), False
    settings = _profile_settings(name)
    named = settings.get("HARNESS", "")
    if name == "codex":
        if check and named not in ("", "codex"):
            _refuse("profile codex: HARNESS must be codex (the built-in codex profile runs under the codex harness)")
        named = "codex"
    elif not named:
        return name, _default_harness(), False
    if named not in BACKENDS:
        if check:
            _refuse("profile %s: HARNESS names no harness (the harnesses are %s)" % (name, ", ".join(sorted(BACKENDS))))
        return name, _default_harness(), False
    if named == "codex":
        if check:
            for key in CODEX_KEYS_REFUSED:
                if key in settings:
                    _refuse("profile %s: the codex harness takes no %s key" % (name, key))
        return name, named, True
    return name, named, False


def backend(check=False):
    """The selected profile's backend module (S26 Changes 1): the harness that selection(check) resolves."""
    return _load(selection(check=check)[1])


def _names_codex(be):
    """Whether the codex backend's checks read the codex profile name for be: be is the codex backend and the selected
    profile names codex (selection()'s names_codex). For a start or a check: a profile file it refuses exits 2 here, for
    every backend, so that a resume of a folder recorded under another harness is checked as well."""
    names = selection(check=True)[2]
    return be.NAME == "codex" and names


class _codex_profile:
    """`with _codex_profile(on) as saved:` while on, SCHED_PROFILE reads codex in this process, because the codex backend
    refuses every other profile name (S25 AC-5). It is restored on exit, and unset again when it was unset; saved is the
    value from before the block (None when unset). codex builds its child's environment inside start() and resume(), which
    the CLI ops reach in process, so that child keeps codex as its SCHED_PROFILE. The exec form (command) puts the caller's
    value back in the child's environment. A class, not contextlib: that import costs every harness.py call about 14 ms."""

    def __init__(self, on):
        self.on = on
        self.saved = None

    def __enter__(self):
        self.saved = os.environ.get("SCHED_PROFILE")
        if self.on:
            os.environ["SCHED_PROFILE"] = "codex"
        return self.saved

    def __exit__(self, *exc):
        if self.saved is None:
            os.environ.pop("SCHED_PROFILE", None)
        else:
            os.environ["SCHED_PROFILE"] = self.saved
        return False


def state_backend(state_dir):
    """The backend that ran the session of a state folder (S25 D6): the NAME in <state-dir>/harness. No such file, an
    unreadable one or a name that is no backend: claude-code (the one harness before S25, whose folders have no file)."""
    name = "claude-code"
    if state_dir:
        path = os.path.join(state_dir, "harness")
        try:
            if os.path.isfile(path):   # never open a FIFO: it would block
                with open(path) as f:
                    name = f.read().strip()
        except (OSError, ValueError):
            pass
    return _load(name if name in BACKENDS else "claude-code")


def _record_harness(state_dir, harness):
    """S25 D6: <state-dir>/harness gets the selected backend's NAME (harness) before the small-start run. A failure is said
    on stderr and survived (the run's own events then read through the same backend when the file is missing, as before)."""
    try:
        with open(os.path.join(state_dir, "harness"), "w") as f:
            f.write(harness + "\n")
    except OSError as e:
        sys.stderr.write("harness.py: cannot record the harness in %s: %s\n" % (state_dir, e.strerror or e))


def _scrub_env():
    """S25 D5: removes the PROVIDER_VARS of every backend from this process's environment, so that the child a backend
    builds from it inherits none of them (a backend sets its own, from its profile). A backend file missing from this
    copy of scheduler/ is skipped; a module without PROVIDER_VARS contributes nothing."""
    for name, path in BACKENDS.items():
        if os.path.exists(path):
            for var in getattr(_load(name), "PROVIDER_VARS", ()):
                os.environ.pop(var, None)


# S32: a route file names the session's model id, pool and effort. route.json is the pick for the session's current start (the
# loop writes it under a version 2 policy); route.start.json is a copy of it made when the conversation started.
def _route_key(path):
    """(model, pool, effort) of the route file at path, or None when it is missing or is no JSON object with a non-empty model
    and effort (the pool is read as it is: None when absent). No value is printed."""
    try:
        with open(path, encoding="utf-8") as f:
            route = json.load(f)
    except (OSError, ValueError):
        return None
    if not isinstance(route, dict) or not all(isinstance(route.get(k), str) and route.get(k) for k in ("model", "effort")):
        return None
    return route["model"], route.get("pool"), route["effort"]


def _takes_route(be):
    """Whether the backend takes a route's model and effort as keyword arguments (S32): its start, its resume and, when it has
    one, its command (the exec forms) name both."""
    for op in ("start", "resume", "command"):
        fn = getattr(be, op, None)
        if fn is not None:
            code = fn.__code__
            params = code.co_varnames[:code.co_argcount + code.co_kwonlyargcount]
            if "model" not in params or "effort" not in params:
                return False
    return True


def _route_kwargs(be, state_dir):
    """S32: {"model": <id>, "effort": <effort>} of the state folder's route.json, the keyword arguments of the session's start
    or resume. A route.json that names no model and effort, or a backend that takes no route, exits 2 (_refuse): a routed
    session runs on its route or not at all."""
    route = _route_key(os.path.join(state_dir, "route.json"))
    if route is None:
        _refuse("the session's route.json names no model and effort")
    if not _takes_route(be):
        _refuse("harness %s takes no route (its start, resume or command takes no model and effort)" % be.NAME)
    return {"model": route[0], "effort": route[2]}


def route_refusal(state_dir):
    """S32: the message when a resume must not run on this route: the route.json in the state folder differs from
    route.start.json (the route the conversation started on) in model, pool or effort. A route.start.json that cannot be
    read, or a route.json that is missing or unreadable, differs from it. None when the resume may run: no route.start.json
    (a conversation with no recorded route), or the same route. The message names no value."""
    if not state_dir or not os.path.exists(os.path.join(state_dir, "route.start.json")):
        return None
    recorded = _route_key(os.path.join(state_dir, "route.start.json"))
    if recorded is not None and recorded == _route_key(os.path.join(state_dir, "route.json")):
        return None
    return ("harness.py: resume refused: the session's route differs from the route it started on (model, pool or effort); "
            "no command was run")


def _copy_route(state_dir):
    """S32: <state-dir>/route.start.json becomes a copy of route.json, written under a temporary name and renamed over the old
    file. With no route.json the old copy is removed: the conversation that starts now has the route it starts on, and none when
    it has none. A failure is said on stderr and survived."""
    if not state_dir:
        return
    src, dst = os.path.join(state_dir, "route.json"), os.path.join(state_dir, "route.start.json")
    try:
        if not os.path.exists(src):
            if os.path.lexists(dst):
                os.remove(dst)
            return
        with open(src, "rb") as f:
            data = f.read()
        tmp = "%s.%d.tmp" % (dst, os.getpid())
        try:
            with open(tmp, "wb") as f:
                f.write(data)
            os.replace(tmp, dst)
        finally:
            try:
                os.unlink(tmp)
            except OSError:
                pass
    except OSError as e:
        sys.stderr.write("harness.py: cannot record the route in %s: %s\n" % (state_dir, e.strerror or e))


def _session_kwargs(be, state_dir=None):
    """S26 Changes 8: the keyword arguments that give a Codex session its role's model and effort; {} for any other case.
    S32: a state folder with a route.json gives the route's model and effort instead, for any backend (_route_kwargs).
    With the codex backend and both NOODLEBOT_MODELS (the session's policy copy) and NOODLEBOT_MODEL_ROLE set, the role's
    pair comes from models.role_pair, and the model is the selected profile's MODEL_<TIER> key. The profile's name and file
    are read here, before _codex_profile names codex. A missing or empty key, a copy that cannot be used, a role without a
    pair, and a key that holds a tier alias or a claude- id, exit 2 through _refuse: the message names the kind of problem,
    never a value, and codex does not run. A profile that is not a codex one maps no GPT model, so its file is not read; a
    codex backend that refuses the profile name is left to refuse it."""
    if state_dir and os.path.exists(os.path.join(state_dir, "route.json")):
        return _route_kwargs(be, state_dir)
    if be.NAME != "codex":
        return {}
    path, role = os.environ.get("NOODLEBOT_MODELS"), os.environ.get("NOODLEBOT_MODEL_ROLE")
    if not path or not role:
        return {}
    on = _names_codex(be)
    if not on and os.environ.get("SCHED_PROFILE"):
        return {}
    prof = profile_name()
    try:
        spec = importlib.util.spec_from_file_location("noodlebot_models", MODELS_PY)
        models = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(models)
        tier, effort = models.role_pair(path, role)
    except Exception as e:
        _refuse("model policy: no usable pair for role %s in the session's copy (%s)" % (role, type(e).__name__))
    key = models.TIER_KEY[tier]
    model = (_profile_settings(prof) if on else {}).get(key, "")
    if not model:
        _refuse("profile %s maps no model for tier %s (%s is missing or empty)" % (prof, tier, key))
    if model in models.TIERS or model.startswith("claude-"):
        _refuse("profile %s: %s names no GPT model (a tier alias or a claude- id)" % (prof, key))
    return {"model": model, "effort": effort}


def name(check=False):
    """The selected backend's NAME; check: the start's selection (a refused profile file exits 2), see selection()."""
    return backend(check=check).NAME


def capabilities():
    return backend().capabilities()


def skill_command(skill, args, shipped=False):
    return backend().skill_command(skill, args, shipped)


def matches(cmdline, unit):
    return backend().matches(cmdline, unit)


def match_pattern(unit):
    """matches() as an extended regex (grep -E) with the unit in it, or None when the backend has none (the callers
    then ask matches() each time)."""
    be = backend()
    return be.match_pattern(unit) if hasattr(be, "match_pattern") else None


def preflight():
    be = backend(check=True)
    with _codex_profile(_names_codex(be)):
        return be.preflight()


def preflight_refused():
    """Whether the backend refuses the selected profile (S25 AC-5): preflight then exits 2, and 1 for any other failure.
    A backend without profile_refused() refuses none."""
    be = backend(check=True)
    if not hasattr(be, "profile_refused"):
        return False
    with _codex_profile(_names_codex(be)):
        return bool(be.profile_refused())


def profile():
    """The selected inference profile's name (S18, S26), or None after the reason is written to stderr: the backend refused
    the profile, or its file check failed (selection(check=True) exits 2 itself for a file that cannot be selected). A
    backend without the operation has no check of its own."""
    name, harness, names_codex = selection(check=True)
    be = _load(harness)
    if hasattr(be, "profile"):
        with _codex_profile(names_codex):
            if be.profile() is None:
                return None
    return name


def _has_read_only_start(be):
    """Whether the backend's start takes read_only (S16-AC-3): codex and the fake harness have none. Read from the code of
    start, as events() reads its parameters."""
    code = be.start.__code__
    return "read_only" in code.co_varnames[:code.co_argcount + code.co_kwonlyargcount]


def _read_only_reason(name):
    """S17: why inference profile NAME cannot run a read-only start, or None when it can. Resolved and validated as a
    start does, without blocking: the built-in anthropic profile runs the default harness (SCHED_HARNESS or claude-code),
    the built-in codex profile codex; a named profile's file must be a regular file (stat before any open, so a FIFO never
    blocks here) of KEY=value lines, and a HARNESS that names no backend is invalid, an empty one SCHED_HARNESS (the
    default harness). A backend without a read-only start (codex, fake) is incompatible; a claude-code profile's credential
    must be OAuth (AUTH=oauth; the built-in anthropic profile is oauth). The reason names no profile file value (SPEC
    principle 4)."""
    settings = {}
    if name == "anthropic":
        harness = _default_harness()
        settings = {"AUTH": "oauth"}
    elif name == "codex":
        harness = "codex"
    else:
        path = os.path.join(os.environ.get("HOME", ""), ".config", "noodlebot", "profiles", name)
        try:
            if not stat.S_ISREG(os.stat(path).st_mode):   # stat before open: a FIFO named as a profile must never block here
                return "profile file cannot be used"
            with open(path, encoding="utf-8") as f:
                text = f.read()
        except (OSError, ValueError):
            return "profile file cannot be used"
        for line in text.splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            k, sep, v = line.partition("=")
            if not sep:
                return "profile file cannot be used"
            settings[k.strip()] = v.strip()
        named = settings.get("HARNESS", "")
        if named:
            if named not in BACKENDS:
                return "HARNESS names no harness"
            harness = named
        else:
            harness = _default_harness()
    be = _load(harness)
    if not _has_read_only_start(be):
        return "harness %s has no read-only start" % be.NAME
    try:
        cc = _load("claude-code")
        auth = cc._auth(name, settings)
    except Exception:
        auth = None
    if auth != "oauth":
        return "read-only start needs the oauth credential (AUTH=oauth)"
    return None


def _refuse_read_only(be):
    """A read-only start on a backend without one: one line on stderr and exit 2, nothing started."""
    sys.stderr.write("harness.py: the %s harness has no read-only start (--read-only)\n" % be.NAME)
    return 2


def _read_only_arg(a):
    """(True, the arguments after it) when a begins with --read-only, the first argument of start and of its exec form."""
    return (True, a[1:]) if a[:1] == ["--read-only"] else (False, a)


def start(worktree, state_dir, prompt, system_prompt, plugin, read_only=False):
    _scrub_env()
    be = backend(check=True)
    if read_only and not _has_read_only_start(be):
        return _refuse_read_only(be)
    kw = _session_kwargs(be, state_dir)   # S26 Changes 8, before _codex_profile names codex for the profile's name and file
    if read_only:
        kw["read_only"] = True
    _copy_route(state_dir)   # S32: the conversation that starts now is on this start's route (none when it has none)
    with _codex_profile(_names_codex(be)):
        return be.start(worktree, state_dir, prompt, system_prompt, plugin, **kw)


def resume(worktree, state_dir, session_id, prompt):
    """The state folder's backend resumes (S25 D6). The CLI op refuses a folder that records another harness
    (resume_refusal); the exec form that run-session.sh runs does not. A resume on a route other than the conversation's runs
    no command and exits 2 (S32, route_refusal), in both forms."""
    msg = route_refusal(state_dir)
    if msg:
        sys.stderr.write(msg + "\n")
        return 2
    _scrub_env()
    be = state_backend(state_dir)
    kw = _session_kwargs(be, state_dir)   # S26 Changes 8, as start() does; S32: the route's model and effort
    with _codex_profile(_names_codex(be)):
        return be.resume(worktree, state_dir, session_id, prompt, **kw)


def resume_refusal(state_dir):
    """S26 Changes 4 and F2: the message when a resume of this state folder must not run: the backend its harness file names
    (state_backend, so a name that is no backend is claude-code) is not the selected profile's backend. None when it may
    run: no such file, an empty one (as before S26), or the same harness. A refused profile exits 2 (a start's selection)."""
    if not state_dir:
        return None
    try:
        with open(os.path.join(state_dir, "harness")) as f:
            recorded = f.read().strip()
    except (OSError, ValueError):
        return None
    if not recorded:
        return None
    recorded_name = state_backend(state_dir).NAME
    selected = name(check=True)
    if recorded_name == selected:
        return None
    shown = recorded if recorded in BACKENDS else "a harness that is no backend, read as %s" % recorded_name
    return ("harness.py: resume refused: the state folder records %s, and the selected profile runs %s (a conversation "
            "is never resumed under another harness)" % (shown, selected))


def small_start(state_dir, prompt):
    """One small-model, no-tools, one-turn session in the foreground (S09's pickup run): the raw stream on stdout, events
    in <state-dir>/events.jsonl as start() writes them; returns the exit code. Not a capability of capabilities().
    <state-dir>/harness gets the backend's name first (S25 D6); a refused profile file exits 2 before anything is written."""
    _scrub_env()
    be = backend(check=True)
    _record_harness(state_dir, be.NAME)
    return be.small_start(state_dir, prompt)


def small_capable():
    be = backend()
    return bool(be.small_capable()) if hasattr(be, "small_capable") else hasattr(be, "small_start")


def small_model():
    be = backend()
    return getattr(be, "SMALL_MODEL", None) or getattr(be, "NAME", "small")


def roles_capable():
    """Whether the backend's sessions may dispatch the repository's role agents (S25 D1). A backend without
    roles_capable() has them. Not a line of capabilities(): the S08 tests pin those lists."""
    be = backend()
    return bool(be.roles_capable()) if hasattr(be, "roles_capable") else True


def credential_path(name):
    """S19: the credential file of profile <name> through the claude-code reader, whatever the selected backend (the loop
    asks it with SCHED_HARNESS=claude-code, as its profile check does): the path, None for AUTH=none. The reader's
    ProfileError propagates."""
    return _load("claude-code").credential_path(name)


def events(state_dir, write=True, types=None):
    """The normalised events of the session, through the backend of its state folder (state_backend). write=False: for
    the readers that must not write into the state directory (a backend without the argument writes its events file as
    it always does). types: only the events of these types (a backend that takes the argument may skip the raw lines
    that cannot hold one; without it they are filtered here)."""
    be = state_backend(state_dir)
    code = be.events.__code__   # its parameter names (inspect.signature costs ~20 ms of import at every call)
    params = code.co_varnames[:code.co_argcount + code.co_kwonlyargcount]
    kw = {}
    if not write and "write" in params:
        kw["write"] = False
    if types is not None and "types" in params:
        kw["types"] = set(types)
    out = be.events(state_dir, **kw)
    if types is not None:
        out = [e for e in out if e.get("type") in types]
    return out


def log_stat(state_dir):
    """{"path", "size", "mtime"} of the session's raw log (size and mtime None when it does not exist): for the readers
    that show its size and age. A backend without log_stat has the raw log at <state-dir>/session.jsonl. The backend is the
    state folder's (state_backend)."""
    be = state_backend(state_dir)
    if hasattr(be, "log_stat"):
        return be.log_stat(state_dir)
    path = os.path.join(state_dir, "session.jsonl")
    try:
        st = os.stat(path)
        return {"path": path, "size": st.st_size, "mtime": st.st_mtime}
    except OSError:
        return {"path": path, "size": None, "mtime": None}


def dispatches(state_dir):
    """The subagent dispatches of the session of a state folder, through its backend (C02): a list of objects with the
    keys the backend gives them. A backend without the operation has none; a folder without a raw log has none."""
    be = state_backend(state_dir)
    return be.dispatches(state_dir) if hasattr(be, "dispatches") else []


def _usage():
    sys.stderr.write(__doc__.split("\n\n", 1)[1] if "\n\n" in (__doc__ or "") else "usage: harness.py <operation> ...\n")
    return 2


def main(argv):
    if not argv:
        return _usage()
    op, a = argv[0], argv[1:]
    if op == "start" and len(a) in (5, 6):
        read_only, a = _read_only_arg(a)   # S16-AC-3: --read-only first
        if len(a) == 5:
            try:
                with open(a[3]) as f:
                    system_prompt = f.read().rstrip("\n")
            except OSError:
                system_prompt = ""   # as $(cat missing-file) was: an empty system prompt
            return int(start(a[0], a[1], a[2], system_prompt, a[4], read_only=read_only))
    if op in ("exec-start", "exec-resume") and len(a) >= 2:
        # run-session.sh runs the session as `exec-X ... | record ...`, so that the agent CLI is a direct child of the
        # script: a backend with command() gets exec'd (this process becomes the agent), another one runs in-process
        pidfile, a = a[0], a[1:]
        if op == "exec-resume":   # the state folder's backend (S25 D6): a = worktree, state dir, session id, prompt
            be = state_backend(a[1] if len(a) > 1 else "")
        else:
            be = backend(check=True)
        real = op[5:]
        read_only, a = _read_only_arg(a) if real == "start" else (False, a)   # S16-AC-3: --read-only first
        if read_only and not _has_read_only_start(be):
            return _refuse_read_only(be)
        if not hasattr(be, "command"):
            if real == "resume" and len(a) == 4:   # the folder's backend resumes here (its refusals are resume()'s)
                return int(resume(*a))
            return main([real] + (["--read-only"] if read_only else []) + a)
        state = a[1] if len(a) > 1 else ""   # the state folder (S32: its route); a malformed call reaches the backend as before
        if real == "resume":   # S32: a resume on another route than the conversation's runs no command
            msg = route_refusal(state)
            if msg:
                sys.stderr.write(msg + "\n")
                return 2
        sdir = os.path.abspath(state) if real == "start" and state else ""   # S32: named before the chdir below
        _scrub_env()
        on = _names_codex(be)
        kw = _session_kwargs(be, state)   # S26 Changes 8 (S32: the route first): the session's model and effort, before codex
        if read_only:
            kw["read_only"] = True   # S16-AC-3
        with _codex_profile(on) as saved:
            argv, env, cwd = be.command(real, *a, **kw)
        if on and env is not None:   # the child keeps the caller's SCHED_PROFILE, not the codex name command() saw
            if saved is None:
                env.pop("SCHED_PROFILE", None)
            else:
                env["SCHED_PROFILE"] = saved
        if argv is None:   # the profile refused the session: its reason is already on stderr
            return 2
        try:
            with open(pidfile, "w") as f:
                f.write("%d\n" % os.getpid())
            os.chdir(cwd)
            fd = os.open(os.devnull, os.O_RDONLY)
            os.dup2(fd, 0)
            if sdir:
                _copy_route(sdir)   # S32: the conversation starts on its route, as the agent replaces this process
            os.execvpe(argv[0], argv, env)
        except OSError as e:
            sys.stderr.write("harness.py: cannot run %s: %s\n" % (argv[0], e))
            return 127
    if op == "record" and len(a) in (2, 3):
        # a resume's stream is recorded by the backend its folder records, the one its exec-resume ran (S25 D6); a start's by
        # the selected one, which run-session.sh has just recorded in the folder
        be = state_backend(a[0]) if a[1] == "append" else backend()
        if not hasattr(be, "record"):
            for chunk in iter(lambda: os.read(0, 65536), b""):
                os.write(1, chunk)   # the backend writes its own events
            return 0
        return be.record(a[0], a[1] == "fresh", a[2] if len(a) == 3 else None)
    if op == "resume" and len(a) == 4:
        msg = resume_refusal(a[1])
        if msg:
            sys.stderr.write(msg + "\n")
            return 2
        return int(resume(*a))
    if op == "skill-command" and len(a) in (2, 3):
        print(skill_command(a[0], a[1], len(a) == 3 and a[2] not in ("", "0", "no")))
        return 0
    if op == "matches" and len(a) == 2:
        return 0 if matches(a[1], a[0]) else 1
    if op == "match-pattern" and len(a) == 1:
        pat = match_pattern(a[0])
        if pat is None:
            return 1
        print(pat)
        return 0
    if op == "preflight" and not a:
        msg = preflight()
        if msg:
            sys.stderr.write(msg + "\n")
            return 2 if preflight_refused() else 1
        return 0
    if op == "profile" and not a:
        name = profile()
        if name is None:
            return 2
        print(name)
        return 0
    if op == "events" and len(a) == 2 and a[0] == "--no-write":
        for e in events(a[1], write=False):
            sys.stdout.write(json.dumps(e) + "\n")   # ASCII-escaped, as events.jsonl: a lone surrogate prints too
        return 0
    if op == "events" and len(a) == 1:
        events(a[0])
        try:
            with open(os.path.join(a[0], "events.jsonl"), "rb") as f:
                sys.stdout.buffer.write(f.read())
        except OSError:
            pass
        sys.stdout.flush()
        return 0
    if op == "small-start" and len(a) == 2:
        try:
            with open(a[1]) as f:
                prompt = f.read()
        except OSError as e:
            sys.stderr.write("harness.py: cannot read %s: %s\n" % (a[1], e))
            return 2
        return int(small_start(a[0], prompt))
    if op == "small" and not a:
        if not small_capable():
            return 1
        print(small_model())
        return 0
    if op == "roles" and not a:
        return 0 if roles_capable() else 1
    if op == "name" and not a:
        print(backend().NAME)
        return 0
    if op == "credential-path" and len(a) == 1:
        try:
            path = credential_path(a[0])
        except Exception as e:   # the reader's reason: it names the profile file, never a credential's text
            sys.stderr.write("%s\n" % e)
            return 1
        if path is None:
            return 1
        print(path)
        return 0
    if op == "log-stat" and len(a) == 1:
        print(json.dumps(log_stat(a[0])))
        return 0
    if op == "dispatches" and len(a) == 1:
        for d in dispatches(a[0]):
            sys.stdout.write(json.dumps(d) + "\n")   # ASCII-escaped, one object per line
        sys.stdout.flush()
        return 0
    if op == "capabilities" and not a:
        for c in capabilities():
            print(c)
        return 0
    return _usage()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

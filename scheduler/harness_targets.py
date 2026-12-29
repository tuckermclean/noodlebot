"""scheduler/harness_targets.py: the target operations of harness.py (S50; harnesses/README.md, "Target operations").

harness.py names them through a module __getattr__ and loads this module on the first of those names, once per process, so
that an old operation (harness.py is compiled on every run) compiles none of it. The registry dispatches by adapter name
only: TARGET_ADAPTERS holds the built-in adapters (claude-code, codex) and register_adapter adds one. An adapter is a module
loaded by path, as the backends are; it exports a function per operation of TARGET_OPERATIONS, and an absent one is
unavailable. The registry gives each adapter its TargetError.
"""
import importlib.util
import json
import os
import sys
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))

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

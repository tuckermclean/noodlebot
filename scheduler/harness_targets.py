"""scheduler/harness_targets.py: the target operations of harness.py (S50; harnesses/README.md, "Target operations").

harness.py names them through a module __getattr__ and loads this module on the first of those names, once per process, so
that an old operation (harness.py is compiled on every run) compiles none of it. The registry dispatches by adapter name
only: TARGET_ADAPTERS holds the built-in adapters (claude-code, codex) and register_adapter adds one. An adapter is a module
loaded by path, as the backends are; it exports a function per operation of TARGET_OPERATIONS, and an absent one is
unavailable. The registry gives each adapter its TargetError.
"""
import importlib.util
import json
import math
import os
import sys
import uuid
from decimal import Decimal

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
            "headers": [h[0] for h in (provider.headers or ())], **_billing_fields(request)}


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
    exit code to hand off on, and record in target.pos the raw log's size, where this attempt's lines begin. Returns that
    offset."""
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
    return base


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
    launch = _make_launch(request, guarded)
    base = _begin_attempt(request["state_dir"])
    _write_launch(request["state_dir"], launch)
    rc = _run_attempt(target.harness, "start", request, launch, base)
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
    base = _begin_attempt(request["state_dir"])
    rc = _run_attempt(target.harness, "resume", request, launch, base)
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
    """The session's normalized result and token evidence through the adapter its launch.json names, with the billing record
    of its current attempt (None without target.attempts)."""
    name, _ = _launch_adapter(state_dir)
    res = _target_call(name, "result", state_dir)
    records = target_billing(state_dir)
    res["billing"] = records[-1] if records else None
    return res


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


# --- C06: the billing records of a target session (harnesses/README.md, "Billing") ----------------------------------------
BUCKETS = ("input", "output", "cache_read", "cache_write")
RATE_KEYS = {"input": "input_usd_per_mtok", "output": "output_usd_per_mtok", "cache_read": "cache_read_usd_per_mtok",
             "cache_write": "cache_write_usd_per_mtok"}
REPLACED = "the session log was replaced after this attempt began"


def _billing_fields(request):
    """launch.json's billing snapshot: the target's billing ("subscription", or its rate card as a plain dict), the request's
    target_name (a non-empty string, or None) and unknown_usd (the pool's unknown charge; default 1.0). A bad value is
    TargetError(invalid), raised before any file is written."""
    billing = request["target"].billing
    name = request.get("target_name")
    if name is not None and (not isinstance(name, str) or not name):
        raise TargetError("invalid", "the target name is not a name")
    unknown = request.get("unknown_usd")
    unknown = 1.0 if unknown is None else unknown
    if type(unknown) not in (int, float) or not math.isfinite(unknown) or unknown < 0:
        raise TargetError("invalid", "the unknown charge is not a non-negative number")
    return {"billing": billing if billing == "subscription" else dict(billing), "target_name": name,
            "unknown_usd": float(unknown)}


def _attempts_bytes(state_dir):
    """target.attempts as raw bytes (b"" without the file); TargetError(usage) when it cannot be read."""
    try:
        with open(os.path.join(state_dir, "target.attempts"), "rb") as f:
            return f.read()
    except FileNotFoundError:
        return b""
    except OSError:
        raise TargetError("usage", "the session's target.attempts cannot be read") from None


def _attempt_docs(data):
    """The records of target.attempts (dicts, in order). A line that is no complete record is skipped: a record is written
    before its CLI runs, so a cut-short one means that no CLI ran."""
    out = []
    for raw in data.split(b"\n"):
        try:
            d = json.loads(raw.decode("utf-8"))
        except (ValueError, RecursionError):
            continue
        if isinstance(d, dict) and isinstance(d.get("attempt"), str) and type(d.get("offset")) is int and d["offset"] >= 0:
            out.append(d)
    return out


def _record_attempt(state_dir, launch, base):
    """Append the attempt's record to target.attempts before its CLI runs: its id ("<conversation_id>:<n>", n counting the
    conversation's attempts from 1), the raw log offset where it begins (base) and launch.json's billing snapshot. The file
    is never truncated."""
    data = _attempts_bytes(state_dir)
    conversation = str(launch.get("conversation_id"))
    n = 1 + sum(1 for d in _attempt_docs(data) if d["attempt"].startswith(conversation + ":"))
    doc = {"attempt": "%s:%d" % (conversation, n), "offset": base, "billing": launch.get("billing"),
           "target_name": launch.get("target_name"), "pool": launch.get("pool"),
           "subscription": launch.get("subscription"), "unknown_usd": launch.get("unknown_usd")}
    lead = "\n" if data and not data.endswith(b"\n") else ""   # ends a record that an earlier write cut short
    try:
        with open(os.path.join(state_dir, "target.attempts"), "a", encoding="utf-8") as f:
            f.write(lead + json.dumps(doc, sort_keys=True) + "\n")
    except OSError as e:
        raise TargetError("usage", "the session's target.attempts cannot be written (%s)" % type(e).__name__) from None


def _run_attempt(name, op, request, launch, base):
    """The adapter's start or resume, with the attempt's record appended as its CLI is about to run: an adapter calls
    request["cli_begin"]() then (both built-in adapters do, at the start of their run). An adapter that does not is recorded
    when its call returns. A refusal before the CLI (TargetError) leaves no record; any other failure records the attempt,
    since its CLI may have run."""
    state_dir = request["state_dir"]
    done = []

    def begin():
        if not done:
            _record_attempt(state_dir, launch, base)
            done.append(True)
    try:
        rc = _target_call(name, op, dict(request, cli_begin=begin), launch)
    except TargetError:
        raise
    except BaseException:
        begin()
        raise
    begin()
    return rc


def _dec(v):
    """A non-negative finite JSON number as a Decimal of its own text (a float's binary tail is no part of its price)."""
    return Decimal(repr(v)) if type(v) in (int, float) and math.isfinite(v) and v >= 0 else None


def _money(d):
    """A Decimal as a plain decimal string: no exponent, trailing zeros stripped ("0.0105", "0")."""
    return format(d.normalize(), "f")


def _priced(rates, tokens):
    """(usd, reason): the tokens priced at the rate card (USD per million tokens) as a decimal string, or (None, reason) when
    the spend is unknown. A bucket with a rate needs its count; a bucket without one is not priced, but its count must be
    absent or zero."""
    total = Decimal(0)
    for k in BUCKETS:
        n, rate = tokens[k], rates.get(RATE_KEYS[k])
        if rate is None:
            if n:
                return None, "%s tokens have no rate in the rate card" % k
            continue
        r = _dec(rate)
        if r is None:
            return None, "the rate card's %s is not a non-negative number" % RATE_KEYS[k]
        if n is None:
            return None, "the result gives no %s count" % k
        total += n * r
    return _money(total / 1000000), None


def _usage_of(name, state_dir, start, end):
    """(evidence, reason): the adapter's usage(state_dir, start, end) for the attempt's byte range, or (None, reason) when the
    adapter exports none or its evidence cannot be read. The spend is then unknown; the failure is survived. The reason is
    also the evidence's own "reason", when the adapter says that it does not account for all of the work."""
    fn = getattr(_target_module(name), "usage", None)
    if not callable(fn):
        return None, "the target adapter %s has no usage evidence" % name
    try:
        ev = fn(state_dir, start, end)
    except Exception:
        ev = None
    if not isinstance(ev, dict) or not isinstance(ev.get("tokens"), dict):
        return None, "the attempt's usage evidence cannot be read"
    return ev, ev.get("reason")


def _replaced(attempts, size):
    """How many leading attempts sit in a replaced log. A record whose offset is past the log's end, or below the offset of
    the record before it, shows that the log was replaced: the attempts before that record are unknown."""
    bad = 0
    for j, d in enumerate(attempts):
        if d["offset"] > size:
            bad = max(bad, j + 1)
        elif j and d["offset"] < attempts[j - 1]["offset"]:
            bad = max(bad, j)
    return bad


def _log_size(state_dir):
    try:
        return os.path.getsize(os.path.join(state_dir, "session.jsonl"))
    except OSError:
        return 0


def _target_label(name, launch):
    """The target a billing record or a dispatch's billing names: the target_name (a non-empty string), else
    "<provider>/<model> <effort>" from launch.json."""
    if isinstance(name, str) and name:
        return name
    route = launch.get("provider") if isinstance(launch.get("provider"), dict) else {}
    return "%s/%s %s" % (route.get("name"), launch.get("model"), launch.get("effort"))


def target_label(launch):
    """The target of a target session, from its launch.json (the name the report and the dispatches give)."""
    return _target_label(launch.get("target_name"), launch)


def _billing_record(d, launch, ev, why):
    """One attempt's billing record, from its target.attempts record d, its usage evidence ev (None: unknown, for the reason
    why)."""
    billing = d.get("billing")
    tokens, ended, provider_usd = {k: None for k in BUCKETS}, False, None
    if ev is not None:
        tokens = {k: ev["tokens"].get(k) for k in BUCKETS}
        ended, provider_usd = bool(ev.get("ended")), ev.get("provider_usd")
    unknown = d.get("unknown_usd")
    if not (type(unknown) in (int, float) and math.isfinite(unknown)):
        unknown = 1.0
    rec = {"attempt": d["attempt"], "target": _target_label(d.get("target_name"), launch),
           "pool": d.get("pool"), "subscription": d.get("subscription"),
           "tokens": tokens, "provider_usd": provider_usd, "unknown_usd": float(unknown), "ended": ended}
    if billing == "subscription":
        return dict(rec, billing="subscription", basis="subscription", usd=None, reason=None, rates=None)
    rates = dict(billing) if isinstance(billing, dict) else None
    usd, reason = None, why
    if rates is None:
        reason = "the launch has no billing snapshot"
    elif why is None:
        usd, reason = _priced(rates, tokens) if ended else (None, "the attempt has no result line")
    return dict(rec, billing="metered", basis="target-priced" if usd is not None else "unknown", usd=usd, reason=reason,
                rates=rates)


def target_billing(state_dir):
    """The billing records of a target session, one per line of target.attempts, in order (harnesses/README.md, "Billing").
    A pure function of the raw log and the snapshots: it writes nothing, and calling it again gives equal records."""
    attempts = _attempt_docs(_attempts_bytes(state_dir))
    if not attempts:
        return []
    name, launch = _launch_adapter(state_dir)
    bad = _replaced(attempts, _log_size(state_dir))
    out = []
    for i, d in enumerate(attempts):
        if i < bad:
            ev, why = None, REPLACED
        else:
            end = attempts[i + 1]["offset"] if i + 1 < len(attempts) else None
            ev, why = _usage_of(name, state_dir, d["offset"], end)
        out.append(_billing_record(d, launch, ev, why))
    return out


def _list_usd(v):
    """A dispatch's list-price cost (a finite non-negative number, as the backend gives it) as a plain decimal string,
    rounded to twelve places (a float's binary tail is no part of the price); None for anything else."""
    if type(v) not in (int, float) or not math.isfinite(v) or v < 0:
        return None
    return _money(Decimal(repr(round(v, 12))))


def _only_model(models, model):
    """Whether every model a dispatch ran is the target's: its models list (a backend that gives none is taken on its
    dominant model alone). A dispatch that also ran another model cannot be priced at one rate: its spend is unknown."""
    return models is None or (isinstance(models, list) and all(m == model for m in models))


def target_dispatches(launch, objs):
    """C06-AC-3: the dispatches of a target session (objs: the backend's objects; launch: its launch.json, which has a
    billing key), each with its billing object (harnesses/README.md, "Billing"). A subscription charges nothing: cost_usd
    None, basis "subscription". Metered: a dispatch that ran only the target's model costs the target's rates on its own
    counts (basis "target-priced", the same pricing as a billing record); another model, or counts the rates cannot price,
    is unknown with a reason and cost_usd None. provider_usd keeps the list-price cost the backend gave, as a plain decimal
    string."""
    billing, model = launch.get("billing"), launch.get("model")
    rates = dict(billing) if isinstance(billing, dict) else None
    name = target_label(launch)
    out = []
    for d in objs:
        usd, reason = None, None
        if billing == "subscription":
            basis = "subscription"
        else:
            if rates is None:
                reason = "the launch has no billing snapshot"
            elif not isinstance(model, str) or d.get("model") != model:
                reason = "the dispatch ran %s, not the target's model %s" % (d.get("model") or "no model", model)
            elif not _only_model(d.get("models"), model):
                reason = "the dispatch also ran models other than the target's %s" % model
            else:
                usd, reason = _priced(rates, {"input": d.get("input_tokens"), "output": d.get("output_tokens"),
                                              "cache_read": d.get("cache_read_tokens"),
                                              "cache_write": d.get("cache_write_tokens")})
            basis = "target-priced" if usd is not None else "unknown"
        out.append(dict(d, cost_usd=None if usd is None else float(usd),
                        billing={"target": name, "basis": basis, "reason": reason, "rates": rates,
                                 "provider_usd": _list_usd(d.get("cost_usd"))}))
    return out

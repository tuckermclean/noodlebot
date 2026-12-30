"""S50: the target adapter of scheduler/harness.py for the claude-code harness.

An adapter module exports a function per target operation it supports, named as in harness.TARGET_OPERATIONS; an
operation whose function is absent is unavailable. This module reuses harnesses/claude_code.py's command and environment
helpers; the old backend entry points are unchanged. The module names no adapter, so it works under any registered name.
"""
import importlib.util
import json
import math
import os
import sys
from decimal import Decimal

# (endpoint, model, effort) tuples verified for a non-native endpoint; empty as shipped. Tests and callers add entries.
VERIFIED_ENDPOINTS = set()

SUPPORTED_APIS = ("native", "anthropic-messages")
EFFORTS = ("low", "medium", "high", "xhigh", "max")
KINDS = ("node", "pr", "issue", "adopt", "review", "roles")
ROLES = ("tester", "implementer", "reviewer")
NATIVE_HEADER = "x-claude-code-session-id"
TOKEN_BUCKETS = ("input", "output", "cache_read", "cache_write")
MODEL_KEYS = {"input": "inputTokens", "output": "outputTokens", "cache_read": "cacheReadInputTokens",
              "cache_write": "cacheCreationInputTokens"}   # a modelUsage object's keys
USAGE_KEYS = {"input": "input_tokens", "output": "output_tokens", "cache_read": "cache_read_input_tokens",
              "cache_write": "cache_creation_input_tokens"}   # a result line's usage keys
_BACKEND = []


def _backend():
    if not _BACKEND:
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "claude_code.py")
        spec = importlib.util.spec_from_file_location("harness_claude_code_target_backend", path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        _BACKEND.append(mod)
    return _BACKEND[0]


def validate(target, provider):
    """Exact model and effort for the target's provider api; a non-native endpoint is unavailable until its
    (endpoint, model, effort) tuple is in VERIFIED_ENDPOINTS."""
    reasons = []
    invalid = False
    if provider.api not in SUPPORTED_APIS:
        reasons.append("api %s is not supported" % provider.api)
        invalid = True
    if target.effort not in EFFORTS:
        reasons.append("effort %s is not supported" % target.effort)
        invalid = True
    if provider.api == "native":
        if not target.model.startswith("claude-"):
            reasons.append("model %s is not a native claude-code model" % target.model)
            invalid = True
    elif provider.api in SUPPORTED_APIS:
        if (provider.endpoint, target.model, target.effort) not in VERIFIED_ENDPOINTS:
            reasons.append("endpoint support is not verified for model %s at effort %s" % (target.model, target.effort))
    if invalid:
        return {"status": "invalid", "reasons": reasons}
    if reasons:
        return {"status": "unavailable", "reasons": reasons}
    return {"status": "ok", "reasons": []}


def capabilities(target, provider):
    return {"kinds": list(KINDS), "roles": list(ROLES), "headers": {"native": [NATIVE_HEADER], "mapped": True}}


def _role(request):
    guard = request.get("guard")
    if not guard:
        return None
    return (request.get("agent") or guard, guard)


def target_argv(prompt, system_prompt, plugin, conversation_id=None, resume=None, model=None, effort=None, role=None):
    """S50: the argv of a target start (--session-id <conversation_id>) or resume (--resume <session_id>), with _command's
    flags, the target's exact --model and --effort, and a guard role's --agent."""
    argv = _backend()._command(prompt, system_prompt, plugin, resume=resume, pair=(model, effort), role=role)
    if not resume and conversation_id is not None:
        argv += ["--session-id", conversation_id]
    return argv


def _argv_env(request, launch, resume=False):
    bc = _backend()
    target, provider = request["target"], request["provider"]
    role = _role(request)
    sid = request.get("session_id") if resume else None
    argv = target_argv(request["prompt"], request.get("system_prompt") or "", request.get("plugin") or "",
                       conversation_id=None if resume else launch["conversation_id"], resume=sid,
                       model=target.model, effort=target.effort, role=role)
    try:
        env = bc.target_env(provider.api, provider.endpoint, provider.credential, target.model, role=role,
                            headers=provider.headers, conversation_id=launch["conversation_id"])
    except bc.ProfileError:   # its message names the credential's path, which TargetError must not
        raise TargetError("unavailable", "the provider credential is not available") from None
    return argv, env


def _run(request, argv, env, fresh):
    """Runs claude in the request's worktree with its raw stream recorded as the backend records a session: the stream on
    this process's stdout, events.jsonl written as it runs with the profile source a rebuild uses. SIGTERM reaches the CLI,
    which then ends. Returns its exit code."""
    import signal, subprocess, threading
    bc = _backend()
    state_dir = request["state_dir"]
    begin = request.get("cli_begin")   # the registry's attempt record (C06), appended before the CLI runs
    if callable(begin):
        begin()
    base = bc._end_cut_line(state_dir, bc._out_base())
    fd, evf = bc._open_events(state_dir, fresh, base)
    proc, pending = [None], []

    def fwd(signum, frame):
        if proc[0] is None:   # arrived before Popen returned: deliver it once the child exists
            pending.append(signum)
            return
        try:
            proc[0].send_signal(signum)
        except OSError:
            pass
    old = signal.signal(signal.SIGTERM, fwd)
    try:
        try:
            proc[0] = subprocess.Popen(argv, cwd=request["worktree"], env=env, stdin=subprocess.DEVNULL,
                                       stdout=subprocess.PIPE)
        except OSError as e:
            sys.stderr.write("harness.py: cannot run %s: %s\n" % (argv[0], e.strerror or e))
            sys.stderr.flush()
            evf.close()
            return 127
        for signum in pending:
            fwd(signum, None)
        del pending[:]
        th = threading.Thread(target=bc._record_stream,
                              args=(proc[0].stdout, evf, bc._paths(state_dir)[2], base, sys.stdout.buffer,
                                    bc._event_profile(state_dir)), daemon=True)
        th.start()
        rc = proc[0].wait()
        th.join(5)   # a background task that kept the pipe open must not hold the session
        return 128 - rc if rc < 0 else rc
    finally:
        signal.signal(signal.SIGTERM, old)
        os.close(fd)


def start(request, launch):
    argv, env = _argv_env(request, launch)
    return _run(request, argv, env, True)


def resume(request, launch):
    argv, env = _argv_env(request, launch, resume=True)
    return _run(request, argv, env, False)


def events(state_dir):
    """The session's events, translated in memory from its raw log (session.jsonl) by the backend's reader, the reader the
    live recorder of start and resume writes with. No file is written."""
    return _backend().events(state_dir, write=False)


def _attempt_base(state_dir):
    """The raw log offset where the current attempt begins: target.pos's, 0 without one."""
    try:
        with open(os.path.join(state_dir, "target.pos"), encoding="utf-8") as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        return 0


def _attempt_lines(state_dir):
    """The raw lines of the current attempt (bytes): session.jsonl from the offset the registry wrote to target.pos (the
    whole log without one)."""
    try:
        with open(os.path.join(state_dir, "session.jsonl"), "rb") as f:
            f.seek(_attempt_base(state_dir))
            return f.readlines()
    except OSError:
        return []


def _log(state_dir):
    """The raw log's bytes (b"" without one)."""
    try:
        with open(os.path.join(state_dir, "session.jsonl"), "rb") as f:
            return f.read()
    except OSError:
        return b""


def _results(blob):
    """The result lines of a raw log blob, in order, as (parsed object, reported cost as a Decimal or None). The cost is the
    backend's reading of the line (its translation's cost, the stream's own total when it is a finite number)."""
    bc = _backend()
    out = []
    for raw in blob.split(b"\n"):
        try:
            text = raw.decode("utf-8")
            d = json.loads(text)
        except (ValueError, RecursionError):
            continue
        if not (isinstance(d, dict) and d.get("type") == "result"):
            continue
        try:
            ev = next((e for e in bc.translate(text) if e.get("type") == "result"), {})
        except (ValueError, RecursionError):
            ev = {}
        out.append((d, _usd(ev.get("cost"))))
    return out


def _count(v):
    """A token count: a non-negative int (a bool is none), else None."""
    return v if type(v) is int and v >= 0 else None


def _has_models(d):
    return isinstance(d.get("modelUsage"), dict) and bool(d["modelUsage"])


def _model_sums(models):
    """The four buckets summed over a modelUsage object's models; a bucket that a model lacks or misreports is None."""
    out = dict.fromkeys(TOKEN_BUCKETS, 0)
    for m in models.values():
        for k in TOKEN_BUCKETS:
            n = _count(m.get(MODEL_KEYS[k])) if isinstance(m, dict) else None
            out[k] = None if out[k] is None or n is None else out[k] + n
    return out


def _usage_sums(results):
    """The four buckets summed over result lines' own usage (each covers its own turn cycle); a missing count is None."""
    out = dict.fromkeys(TOKEN_BUCKETS, 0)
    for d in results:
        u = d.get("usage") if isinstance(d.get("usage"), dict) else {}
        for k in TOKEN_BUCKETS:
            n = _count(u.get(USAGE_KEYS[k]))
            out[k] = None if out[k] is None or n is None else out[k] + n
    return out


def _distinct(results):
    """The result lines once each: by uuid, else by the identical line."""
    seen, out = set(), []
    for d in results:
        key = ("uuid", d["uuid"]) if isinstance(d.get("uuid"), str) else ("line", json.dumps(d, sort_keys=True))
        if key not in seen:
            seen.add(key)
            out.append(d)
    return out


def _tokens(results, prior):
    """The attempt's four buckets, from its range's result lines and those before it. With modelUsage, which is cumulative
    for the conversation: the range's last total minus the last total before the attempt, and the range's own total when a
    bucket went negative (the counter restarted). Without modelUsage: the usage of the range's distinct result lines."""
    if not results:
        return dict.fromkeys(TOKEN_BUCKETS)
    cumulative = [d for d in results if _has_models(d)]
    if not cumulative:
        return _usage_sums(_distinct(results))
    now = _model_sums(cumulative[-1]["modelUsage"])
    before = [d for d in prior if _has_models(d)]
    base = _model_sums(before[-1]["modelUsage"]) if before else dict.fromkeys(TOKEN_BUCKETS, 0)
    diff = {k: None if now[k] is None or base[k] is None else now[k] - base[k] for k in TOKEN_BUCKETS}
    return now if any(v is not None and v < 0 for v in diff.values()) else diff


def _untrusted(blob):
    """Why the range's last result line does not account for all of its work, or None (also without a result line): an
    assistant or system init line follows it (a turn that was killed or cut), or it has no modelUsage while an earlier
    result line of the range has one."""
    models = after = False
    last = None
    for raw in blob.split(b"\n"):
        try:
            d = json.loads(raw.decode("utf-8"))
        except (ValueError, RecursionError):
            continue
        kind = d.get("type") if isinstance(d, dict) else None
        if kind == "result":
            models = models or _has_models(d)
            last, after = d, False
        elif kind == "assistant" or (kind == "system" and d.get("subtype") == "init"):
            after = True
    if last is None:
        return None
    if after:
        return "work follows the attempt's last result line (a turn that was cut)"
    if models and not _has_models(last):
        return "the attempt's last result line has no modelUsage, though an earlier one has"
    return None


def _money(d):
    """A Decimal as a plain decimal string: no exponent, trailing zeros stripped ("0.5", "0")."""
    return format(d.normalize(), "f")


def _usd(v):
    """A reported cost as a Decimal of its own text (a float's binary tail is no part of it), or None when it is no finite
    non-negative number."""
    return Decimal(repr(v)) if type(v) in (int, float) and math.isfinite(v) and v >= 0 else None


def _cost(results, prior):
    """provider_usd: the range's last reported cost minus the last one before the attempt (the range's own cost when that
    went negative), as a plain decimal string; None when the range reports none."""
    now = [c for _, c in results if c is not None]
    if not now:
        return None
    before = [c for _, c in prior if c is not None]
    diff = now[-1] - (before[-1] if before else 0)
    return _money(now[-1] if diff < 0 else diff)


def _same_conversation(prior, results):
    """The earlier (result, cost) pairs of the conversation that the range's last result line belongs to, by its session_id.
    Another conversation's totals in the same log are subtracted from nothing; a line with no session_id is of no known
    conversation, so nothing is subtracted for it."""
    sid = results[-1][0].get("session_id") if results else None
    if not isinstance(sid, str) or not sid:
        return []
    return [(d, c) for d, c in prior if d.get("session_id") == sid]


def usage(state_dir, start, end):
    """The token and provider cost evidence of the raw log from byte start to end (None: to the end). Not a target operation:
    harness_targets.target_billing reads it for each attempt. {"tokens": {input, output, cache_read, cache_write} (int or
    None), "provider_usd": str or None, "ended": bool (a result line is in the range), "reason": str or None (why the
    evidence does not account for all of the attempt's work, so that its spend is unknown)}. The totals are minus the
    earlier results of the same conversation only (_same_conversation)."""
    data = _log(state_dir)
    results = _results(data[start:end])
    prior = _same_conversation(_results(data[:start]), results)
    return {"tokens": _tokens([d for d, _ in results], [d for d, _ in prior]), "provider_usd": _cost(results, prior),
            "ended": bool(results), "reason": _untrusted(data[start:end])}


def finish(state_dir):
    """After session.rc is written: events.jsonl rebuilt from the raw log with the backend's replay, so that the live file
    holds what a replay gives (the events of session.stderr and of the exit code, and the profile tags)."""
    if os.path.exists(os.path.join(state_dir, "session.jsonl")):
        _backend().rebuild(state_dir)


def result(state_dir):
    """The session's normalized result and token evidence of the current attempt: its text and outcome from its result line,
    its tokens from usage(). An attempt that wrote no result line and ended (session.rc) is a cutoff, with no text or tokens
    of an earlier one."""
    bc = _backend()
    evs = events(state_dir)
    start_event = next((e for e in evs if e.get("type") == "start"), {})
    rc = _exit_code(state_dir)
    out = {"outcome": "unknown", "text": None, "exit_code": rc, "session_id": start_event.get("session"),
           "identity": _identity(state_dir),
           "tokens": {"input": None, "output": None, "cache_read": None, "cache_write": None},
           "missing": ["input", "output", "cache_read", "cache_write"]}
    tokens = usage(state_dir, _attempt_base(state_dir), None)["tokens"]
    out["tokens"], out["missing"] = tokens, [k for k in TOKEN_BUCKETS if tokens[k] is None]
    last = None
    for line in _attempt_lines(state_dir):
        try:
            d = json.loads(line.decode("utf-8", "replace"))
            res = next((e for e in bc.translate(line.decode("utf-8", "replace")) if e.get("type") == "result"), None)
        except (ValueError, RecursionError):
            continue
        if res is not None:
            last = (d, res)
    if last is None:
        if rc is not None:
            out["outcome"] = "cutoff"
        return out
    d, res = last
    out["text"] = res.get("text")
    failed = d.get("is_error") is True
    if res.get("limit") and (failed or rc not in (0, None)):   # an answer may mention a rate limit
        out["outcome"] = "limit"
    elif failed:
        out["outcome"] = "error"
    elif res.get("subtype"):
        out["outcome"] = "success" if res["subtype"] == "success" else "error"
    return out


def _exit_code(state_dir):
    try:
        with open(os.path.join(state_dir, "session.rc"), encoding="utf-8") as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        return None


def _identity(state_dir):
    try:
        with open(os.path.join(state_dir, "launch.json"), encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError, RecursionError):
        return {}
    route = doc.get("provider") if isinstance(doc.get("provider"), dict) else {}
    return {"harness": doc.get("harness"), "provider": route.get("name"), "model": doc.get("model"),
            "effort": doc.get("effort"), "pool": doc.get("pool"), "subscription": doc.get("subscription"),
            "conversation_id": doc.get("conversation_id")}


def handoff(state_dir, worktree):
    """The registry performs the handoff checks; an adapter that has no extra check of its own returns ok."""
    return {"ok": True}


def guard_install(request):
    """The guard installation check: <plugin>/hooks/claude_code.py exists and <plugin>/hooks/hooks.json parses and has
    a PreToolUse command naming claude_code.py. Failure raises TargetError(guard) (injected by the registry)."""
    plugin = os.path.realpath(request.get("plugin") or "")
    hooks = os.path.join(plugin, "hooks")
    if not os.path.isfile(os.path.join(hooks, "claude_code.py")):
        raise TargetError("guard", "the plugin carries no hooks/claude_code.py")
    try:
        with open(os.path.join(hooks, "hooks.json"), encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError, RecursionError):
        raise TargetError("guard", "the plugin's hooks.json cannot be read")
    entries = doc.get("hooks", {}).get("PreToolUse") if isinstance(doc, dict) and isinstance(doc.get("hooks"), dict) else None
    for entry in entries if isinstance(entries, list) else []:
        for hook in entry.get("hooks", []) if isinstance(entry, dict) and isinstance(entry.get("hooks"), list) else []:
            command = hook.get("command") if isinstance(hook, dict) else None
            if isinstance(command, str) and "claude_code.py" in command:
                return True
    raise TargetError("guard", "the plugin's hooks.json has no PreToolUse command naming claude_code.py")

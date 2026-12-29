"""S50: the target adapter of scheduler/harness.py for the claude-code harness.

An adapter module exports a function per target operation it supports, named as in harness.TARGET_OPERATIONS; an
operation whose function is absent is unavailable. This module reuses harnesses/claude_code.py's command and environment
helpers; the old backend entry points are unchanged. The module names no adapter, so it works under any registered name.
"""
import importlib.util
import json
import os
import sys

# (endpoint, model, effort) tuples verified for a non-native endpoint; empty as shipped. Tests and callers add entries.
VERIFIED_ENDPOINTS = set()

SUPPORTED_APIS = ("native", "anthropic-messages")
EFFORTS = ("low", "medium", "high", "xhigh", "max")
KINDS = ("node", "pr", "issue", "adopt", "review", "roles")
ROLES = ("tester", "implementer", "reviewer")
NATIVE_HEADER = "x-claude-code-session-id"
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


def _attempt_lines(state_dir):
    """The raw lines of the current attempt (bytes): session.jsonl from the offset the registry wrote to target.pos (the
    whole log without one)."""
    try:
        with open(os.path.join(state_dir, "target.pos"), encoding="utf-8") as f:
            base = int(f.read().strip())
    except (OSError, ValueError):
        base = 0
    try:
        with open(os.path.join(state_dir, "session.jsonl"), "rb") as f:
            f.seek(base)
            return f.readlines()
    except OSError:
        return []


def finish(state_dir):
    """After session.rc is written: events.jsonl rebuilt from the raw log with the backend's replay, so that the live file
    holds what a replay gives (the events of session.stderr and of the exit code, and the profile tags)."""
    if os.path.exists(os.path.join(state_dir, "session.jsonl")):
        _backend().rebuild(state_dir)


def result(state_dir):
    """The session's normalized result and token evidence, from the current attempt's result line alone: an attempt that
    wrote none and ended (session.rc) is a cutoff, with no text or tokens of an earlier one."""
    bc = _backend()
    evs = events(state_dir)
    start_event = next((e for e in evs if e.get("type") == "start"), {})
    rc = _exit_code(state_dir)
    out = {"outcome": "unknown", "text": None, "exit_code": rc, "session_id": start_event.get("session"),
           "identity": _identity(state_dir),
           "tokens": {"input": None, "output": None, "cache_read": None, "cache_write": None},
           "missing": ["input", "output", "cache_read", "cache_write"]}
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
    usage = d.get("usage")
    if isinstance(usage, dict):
        tokens = {"input": usage.get("input_tokens"), "output": usage.get("output_tokens"),
                  "cache_read": usage.get("cache_read_input_tokens"), "cache_write": usage.get("cache_creation_input_tokens")}
        out["tokens"] = tokens
        out["missing"] = [k for k in ("input", "output", "cache_read", "cache_write") if tokens[k] is None]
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

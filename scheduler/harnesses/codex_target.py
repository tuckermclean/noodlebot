"""S50: the target adapter of scheduler/harness.py for the codex harness.

An adapter module exports a function per target operation it supports, named as in harness.TARGET_OPERATIONS; an
operation whose function is absent is unavailable. This module reuses harnesses/codex.py's option, hook and environment
helpers; the old backend entry points are unchanged. The module names no adapter, so it works under any registered name.
"""
import importlib.util
import json
import os
import sys

# (endpoint, model, effort) tuples verified for a non-native endpoint; empty as shipped. Tests and callers add entries.
VERIFIED_ENDPOINTS = set()

SUPPORTED_APIS = ("native", "openai-responses")
EFFORTS = ("low", "medium", "high", "xhigh")
KINDS = ("node", "pr", "issue", "adopt", "review", "roles")
_BACKEND = []
_ENV_KEY = "OPENAI_API_KEY"
_BUCKETS = ("input", "output", "cache_read", "cache_write")


def _backend():
    if not _BACKEND:
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "codex.py")
        spec = importlib.util.spec_from_file_location("harness_codex_target_backend", path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        _BACKEND.append(mod)
    return _BACKEND[0]


def validate(target, provider):
    """Exact model and effort for the target's provider api; codex refuses max (never mapped to xhigh), and a non-native
    endpoint is unavailable until its (endpoint, model, effort) tuple is in VERIFIED_ENDPOINTS."""
    reasons = []
    invalid = False
    if provider.api not in SUPPORTED_APIS:
        reasons.append("api %s is not supported" % provider.api)
        invalid = True
    if target.effort not in EFFORTS:
        if target.effort == "max":
            reasons.append("effort max is not supported (never mapped to xhigh)")
        else:
            reasons.append("effort %s is not supported" % target.effort)
        invalid = True
    if provider.api == "openai-responses" and target.effort in EFFORTS:
        if (provider.endpoint, target.model, target.effort) not in VERIFIED_ENDPOINTS:
            reasons.append("endpoint support is not verified for model %s at effort %s" % (target.model, target.effort))
    if not invalid:
        for h in provider.headers or ():
            if provider.api == "native" or not provider.endpoint:
                reasons.append("header %s is not supported for api %s" % (h[0], provider.api))
    if invalid:
        return {"status": "invalid", "reasons": reasons}
    if reasons:
        return {"status": "unavailable", "reasons": reasons}
    return {"status": "ok", "reasons": []}


def capabilities(target, provider):
    """Only an openai-responses endpoint maps headers (env_http_headers); a native api maps none, and sends none itself."""
    mapped = provider.api == "openai-responses" and bool(provider.endpoint)
    return {"kinds": list(KINDS), "roles": list(_backend()._codex_roles()),
            "headers": {"native": [], "mapped": mapped}}


def _hook_for(request):
    """The guard hook the argv registers: a guard role's own (whatever the session's kind), else the orchestrator's for a
    node or pr session; none for issue and adopt sessions, whose hook allows everything and is not strict."""
    bc = _backend()
    kind, guard = request.get("kind"), request.get("guard")
    plugin = request.get("plugin") or bc.PLUGIN
    if guard:
        role, strict = guard, True
    elif kind in ("node", "pr"):
        role, strict = "orchestrator", True
    elif kind in ("issue", "adopt"):
        role, strict = None, False
    else:
        return None
    adapter = bc._adapter(plugin)
    if adapter is None:
        if strict:
            raise TargetError("guard", "the plugin carries no hooks/codex.py")
        return None
    return role, adapter


def _credential(credential):
    try:
        kind, ref = credential if isinstance(credential, (tuple, list)) and len(credential) == 2 else ("none", None)
    except TypeError:
        kind, ref = "none", None
    if kind == "env":
        value = os.environ.get(ref)
        if value is None:
            raise TargetError("unavailable", "the provider credential is not available")
        return kind, value
    if kind == "file":
        try:
            with open(os.path.expanduser(ref), encoding="utf-8") as f:
                return kind, f.read().rstrip("\n")
        except OSError:
            raise TargetError("unavailable", "the provider credential is not available")
    return kind, None


def _header_env(provider, launch):
    pairs, env = [], {}
    for i, h in enumerate(provider.headers or (), 1):
        name, value, source = h
        var = "NOODLEBOT_HEADER_%d" % i
        env[var] = launch.get("conversation_id") if source == "conversation_id" else value
        pairs.append((name, var))
    return pairs, env


def _env_keyed(provider):
    """Whether the provider's credential is read into OPENAI_API_KEY (an env or file reference): only then codex takes its key
    from the environment, so a native or none credential names no env_key."""
    cred = provider.credential
    return isinstance(cred, (tuple, list)) and len(cred) == 2 and cred[0] in ("env", "file")


def _provider_options(provider, launch):
    opts = ["-c", 'model_provider="noodlebot"',
            "-c", 'model_providers.noodlebot.name="noodlebot"',
            "-c", "model_providers.noodlebot.base_url=" + json.dumps(provider.endpoint),
            "-c", 'model_providers.noodlebot.wire_api="responses"']
    if _env_keyed(provider):
        opts += ["-c", "model_providers.noodlebot.env_key=" + json.dumps(_ENV_KEY)]
    pairs, _ = _header_env(provider, launch)
    if pairs:
        table = "{" + ", ".join("%s=%s" % (json.dumps(n), json.dumps(v)) for n, v in pairs) + "}"
        opts += ["-c", "model_providers.noodlebot.env_http_headers=" + table]
    return opts


def _instructions(request):
    """The developer instructions: a guard role's agent definition, loaded as codex.py's _session_role loads it (the plugin's
    agents/<role>.md for noodlebot:<role>). A bare agent named as its guard role, with no .claude/agents file of that name in
    the worktree, is the plugin's too. Else the request's system prompt. TargetError(guard) when the role's definition cannot
    be read: the role session does not start."""
    bc = _backend()
    guard = request.get("guard")
    if guard is None:
        return request.get("system_prompt") or ""
    agent = request.get("agent") or guard
    if not isinstance(agent, str) or agent.startswith("-") or "/" in agent:
        raise TargetError("guard", "the role session names no usable agent")
    worktree = request["worktree"]
    if agent == guard and not os.path.isfile(os.path.join(worktree, ".claude", "agents", agent + ".md")):
        agent = "noodlebot:" + guard
    try:
        return bc._agent_body(agent, worktree, request.get("plugin") or bc.PLUGIN)
    except bc.RoleError:
        raise TargetError("guard", "the role agent's definition cannot be read; the role session is not started") from None


def _argv(request, launch, resume=False):
    bc = _backend()
    target, provider = request["target"], request["provider"]
    argv = bc._options(request["worktree"], request["state_dir"], _instructions(request),
                       target.model, target.effort, guard=request.get("guard"), hook=_hook_for(request))
    if provider.api == "openai-responses" and provider.endpoint:
        argv += _provider_options(provider, launch)
    if resume:
        argv += ["resume", request["session_id"], request["prompt"]]
    else:
        argv += [request["prompt"]]
    return argv


def _env(request, launch):
    bc = _backend()
    env = bc._env(request.get("guard"))
    for k in [k for k in env if k.startswith("NOODLEBOT_HEADER_")]:   # no inherited header value from this process
        del env[k]
    provider = request["provider"]
    if provider.api == "openai-responses" and provider.endpoint:
        _, value = _credential(provider.credential)
        if value is not None:
            env[_ENV_KEY] = value
        _, headers = _header_env(provider, launch)
        env.update(headers)
    return env


def _run(request, argv, env, fresh):
    """Runs codex in the request's worktree with its raw stream recorded as the backend records a session (the raw stream on
    stdout, events.jsonl live); SIGTERM reaches codex. The handler is installed before Popen: a TERM that arrives in the
    gap is forwarded once the child exists."""
    import signal, subprocess, threading
    bc = _backend()
    worktree, state_dir = request["worktree"], request["state_dir"]
    begin = request.get("cli_begin")   # the registry's attempt record (C06), appended before the CLI runs
    if callable(begin):
        begin()
    fd, evf, base = bc._open_events(state_dir, fresh)
    reader = bc._Reader(bc._profile_of(state_dir), bc._prior(state_dir) if base else None)
    proc, pending = [None], []

    def fwd(signum, frame):
        if proc[0] is None:
            pending.append(signum)
            return
        try:
            proc[0].send_signal(signum)
        except OSError:
            pass
    old = signal.signal(signal.SIGTERM, fwd)
    try:
        try:
            proc[0] = subprocess.Popen(argv, cwd=worktree, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
        except OSError as e:
            sys.stderr.write("harness.py: cannot run %s: %s\n" % (argv[0], e))
            sys.stderr.flush()
            evf.close()
            return 127
        for signum in pending:
            fwd(signum, None)
        del pending[:]
        th = threading.Thread(target=bc._record_stream,
                              args=(proc[0].stdout, evf, bc._paths(state_dir)[2], base, sys.stdout.buffer, reader),
                              daemon=True)
        th.start()
        rc = proc[0].wait()
        th.join(5)   # a background task that kept the pipe open must not hold the session
        return 128 - rc if rc < 0 else rc
    finally:
        signal.signal(signal.SIGTERM, old)
        os.close(fd)


def start(request, launch):
    """The codex run of a start, recorded as the backend records a session (the raw stream on stdout, events.jsonl live);
    SIGTERM reaches codex. A role session writes nothing into its worktree, so it gets no skill links."""
    bc = _backend()
    argv = _argv(request, launch)
    if request.get("guard") is None:
        bc._skill_links(request["worktree"], request.get("plugin") or bc.PLUGIN)
    return _run(request, argv, _env(request, launch), True)


def resume(request, launch):
    return _run(request, _argv(request, launch, resume=True), _env(request, launch), False)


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


def _count(v):
    """A token count: a non-negative int (a bool is none), else None."""
    return v if type(v) is int and v >= 0 else None


RESULT_TYPES = ("turn.completed", "turn.failed", "error")   # the raw lines that the reader turns into a result event


def _log(state_dir):
    """The raw log's bytes (b"" without one)."""
    try:
        with open(os.path.join(state_dir, "session.jsonl"), "rb") as f:
            return f.read()
    except OSError:
        return b""


def _buckets(u):
    """A turn.completed usage object as the four buckets. Without cache_write_input_tokens, input is input_tokens less
    cached_input_tokens (more cached input than input is ambiguous: input and cache_read None) and cache_write is None. With
    it, cache_write is that count and input excludes it too: more cached and written input than input is ambiguous (input,
    cache_read and cache_write None); a value that is no count makes cache_write and input None; without a cached count
    the input cannot be split, so it is None."""
    inp, cached = _count(u.get("input_tokens")), _count(u.get("cached_input_tokens"))
    out = _count(u.get("output_tokens"))
    if "cache_write_input_tokens" not in u:
        if inp is not None and cached is not None:
            if cached > inp:
                inp, cached = None, None
            else:
                inp -= cached
        return {"input": inp, "output": out, "cache_read": cached, "cache_write": None}
    written = _count(u["cache_write_input_tokens"])
    if written is None:
        return {"input": None, "output": out, "cache_read": cached, "cache_write": None}
    if inp is None or cached is None:
        return {"input": None, "output": out, "cache_read": cached, "cache_write": written}
    if cached + written > inp:
        return {"input": None, "output": out, "cache_read": None, "cache_write": None}
    return {"input": inp - cached - written, "output": out, "cache_read": cached, "cache_write": written}


def _scan(blob, thread):
    """The turn.completed lines of a raw log blob that carry a usage object, as (thread, buckets) in order, and whether the
    blob has a result line (RESULT_TYPES). A line's thread is the id of the last thread.started before it; the blob starts
    in `thread`, the one before it (None: none). Returns the thread the blob ends in too."""
    turns, ended = [], False
    for line in blob.split(b"\n"):
        try:
            d = json.loads(line.decode("utf-8"))
        except (ValueError, RecursionError):
            continue
        if not isinstance(d, dict):
            continue
        kind = d.get("type")
        ended = ended or kind in RESULT_TYPES
        if kind == "thread.started" and isinstance(d.get("thread_id"), str) and d["thread_id"]:
            thread = d["thread_id"]
        elif kind == "turn.completed" and isinstance(d.get("usage"), dict):
            turns.append((thread, _buckets(d["usage"])))
    return turns, ended, thread


def _since(now, base):
    """An attempt's buckets: its own last total minus the last total of its thread before it (base; None without one). A
    bucket that went negative means the counter restarted, so the range's own total is used in every bucket."""
    if base is None:
        return now
    diff = {k: None if now[k] is None or base[k] is None else now[k] - base[k] for k in _BUCKETS}
    return now if any(v is not None and v < 0 for v in diff.values()) else diff


def usage(state_dir, start, end):
    """The token evidence of the raw log from byte start to end (None: to the end). Not a target operation: it is read for
    each attempt by target_billing. codex's usage is cumulative for its thread, across resumes: the range's last turn.completed
    usage, normalized by _buckets, minus the last turn.completed usage of the same thread before start (_since). A turn's
    thread is the last thread.started before it, which may precede the range. codex reports no provider cost. ended: a
    result line is in the range."""
    data = _log(state_dir)
    prior, _, thread = _scan(data[:start], None)
    turns, ended, _ = _scan(data[start:end], thread)
    tokens = {k: None for k in _BUCKETS}
    if turns:
        last_thread, now = turns[-1]
        base = next((b for t, b in reversed(prior) if last_thread is not None and t == last_thread), None)
        tokens = _since(now, base)
    return {"tokens": tokens, "provider_usd": None, "ended": ended}


def finish(state_dir):
    """After session.rc is written: events.jsonl rebuilt from the raw log with the backend's replay, so that the live file
    holds what a replay gives (the events of session.stderr and of the exit code, and the profile tags)."""
    if os.path.exists(os.path.join(state_dir, "session.jsonl")):
        _backend().rebuild(state_dir)


def result(state_dir):
    """The session's normalized result and token evidence of the current attempt: its text and outcome from its result event,
    its tokens from usage(). An attempt with no result event that ended (session.rc) is a cutoff, with no text or tokens of
    an earlier one."""
    bc = _backend()
    evs = events(state_dir)
    start_event = next((e for e in evs if e.get("type") == "start"), {})
    rc = _exit_code(state_dir)
    out = {"outcome": "unknown", "text": None, "exit_code": rc, "session_id": start_event.get("session"),
           "identity": _identity(state_dir),
           "tokens": {k: None for k in _BUCKETS}, "missing": list(_BUCKETS)}
    tokens = usage(state_dir, _attempt_base(state_dir), None)["tokens"]
    out["tokens"], out["missing"] = tokens, [k for k in _BUCKETS if tokens[k] is None]
    reader = bc._Reader(bc._profile_of(state_dir))
    res = None
    for line in _attempt_lines(state_dir):
        res = next((e for e in reader.feed(line) if e.get("type") == "result"), res)
    if res is None:
        if rc is not None:
            out["outcome"] = "cutoff"
    else:
        out["text"] = res.get("text")
        if res.get("limit") and (res.get("subtype") != "success" or rc not in (0, None)):
            out["outcome"] = "limit"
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


def _hooks_available_for(plugin):
    bc = _backend()
    if bc._adapter(plugin) is None:
        return False
    import subprocess
    try:
        p = subprocess.run(["codex", "features", "list"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, timeout=20)
        if p.returncode != 0:
            return False
        for line in p.stdout.decode("utf-8", "replace").splitlines():
            words = line.split()
            if words and words[0] == "hooks" and "removed" not in words and words[-1] == "true":
                return True
    except (OSError, subprocess.SubprocessError):
        return False
    return False


def guard_install(request):
    """The guard installation check: the plugin carries hooks/codex.py and `codex features list` reports hooks enabled
    for this plugin. Failure raises TargetError(guard) (injected by the registry)."""
    bc = _backend()
    plugin = request.get("plugin") or bc.PLUGIN
    if bc._adapter(plugin) is None:
        raise TargetError("guard", "the plugin carries no hooks/codex.py")
    if not _hooks_available_for(plugin):
        raise TargetError("guard", "the codex hooks feature is not available for this plugin")
    return True

#!/bin/sh
# S50 slice A: the target operations and registry of harness.py (S50-AC-1), and exact model and effort, validation and
# resume identity (S50-AC-2). Offline: fake claude and codex on PATH record their argv and environment and replay a
# canned stream.
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/log" "$tmp/state" "$tmp/wt" || exit 1
git -C "$tmp/wt" init -q || exit 1

for v in $(env | sed -n 's/^\(\(NOODLEBOT\|SCHED\|ANTHROPIC\|CLAUDE\|CODEX\)_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
export HOME="$tmp/home" PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/log" SENTINEL_GO_KEY=SENTINEL-go-secret TZ=UTC

cat >"$tmp/bin/claude" <<'SH'
#!/bin/sh
for a in claude "$@"; do printf '%s\0' "$a"; done >"$FAKE_LOG/argv"
env >"$FAKE_LOG/env"
echo claude >>"$FAKE_LOG/runs"
printf '%s\n' '{"type":"system","subtype":"init","session_id":"sess-s50","timestamp":"2026-12-01T00:00:00Z"}' \
	'{"type":"result","subtype":"success","result":"ok","is_error":false,"timestamp":"2026-12-01T00:00:01Z"}'
SH
cat >"$tmp/bin/codex" <<SH
#!/bin/sh
case "\${1:-} \${2:-}" in
"features list") echo "hooks stable true"; exit 0 ;;
exec\ *) ;;
*) echo "fake codex: unsupported: \$*" >&2; exit 2 ;;
esac
for a in codex "\$@"; do printf '%s\0' "\$a"; done >"\$FAKE_LOG/argv"
env >"\$FAKE_LOG/env"
echo codex >>"\$FAKE_LOG/runs"
cat '$here/testdata/harness/codex/normal.jsonl'
SH
chmod +x "$tmp/bin/claude" "$tmp/bin/codex" || exit 1

# The fakes must work by themselves, or no case below says anything.
claude -p x >"$tmp/probe" && grep -q sess-s50 "$tmp/probe" && codex exec x >"$tmp/probe" &&
	grep -q thread.started "$tmp/probe" && codex features list | grep -q '^hooks .*true$' ||
	{ echo "FAIL: S50 setup: the fake CLIs do not run"; exit 1; }
rm -f "$FAKE_LOG"/*

python3 -I -B - "$here" "$tmp" <<'PY'
import contextlib, dataclasses, gc, json, os, sys, traceback, uuid

here, tmp = sys.argv[1], sys.argv[2]
sys.path.insert(0, here)
import harness, targets

LOG = os.path.join(tmp, "log")
WT = os.path.join(tmp, "wt")
PLUGIN = os.path.realpath(os.path.join(here, "..", "plugin"))
SYNTH = os.path.join(here, "testdata", "harness", "target_synth.py")
OPS = ("validate", "capabilities", "start", "resume", "events", "result", "handoff")
CODEX_SID = "0197a1b2-c3d4-7e5f-8a6b-7c8d9e0f1a2b"
SNAP = targets.load(os.path.join(here, "testdata", "targets", "valid.json"))
fails = 0
count = 0


def check(name, fn):
    global fails
    try:
        fn()
        print("PASS: " + name, flush=True)
    except BaseException as e:
        fails += 1
        where = traceback.extract_tb(e.__traceback__)[-1]
        print("FAIL: %s\n    %s: %.300s (line %d)" % (name, type(e).__name__, e, where.lineno), flush=True)


def eq(got, want, what):
    assert got == want, "%s: got %r, expected %r" % (what, got, want)


def pair(name, from_provider=None, **changes):
    """(target, provider) of valid.json's target `name`, headers removed, with fields of the target changed."""
    target = dataclasses.replace(SNAP.targets[name], **changes)
    prov = SNAP.providers[SNAP.targets[name].provider] if from_provider is None else from_provider
    return target, dataclasses.replace(prov, headers=())


def claude(**changes):
    return pair("claude-opus", **{"effort": "high", **changes})


def codex(**changes):
    return pair("gpt-medium", **changes)


def synth():
    return pair("claude-opus", harness="synthetic", effort="high")


def endpoint_claude(url=None):
    target, prov = pair("go-a", model="claude-via-go")
    return target, prov if url is None else dataclasses.replace(prov, endpoint=url)


def endpoint_codex():
    target, prov = pair("meter-x")
    return target, dataclasses.replace(prov, credential=SNAP.providers["go-anthropic"].credential)


def verify(target, prov):
    """Add (endpoint, model, effort) to the VERIFIED_ENDPOINTS set of the registry and of every loaded adapter."""
    harness.target_validate(target, prov)   # loads the adapter
    paths = {os.path.realpath(harness.__file__)} | {os.path.realpath(p) for p in harness.TARGET_ADAPTERS.values()}
    sets = [m.VERIFIED_ENDPOINTS for m in gc.get_objects()
            if type(m) is type(os) and os.path.realpath(getattr(m, "__file__", None) or "/") in paths
            and hasattr(m, "VERIFIED_ENDPOINTS")]
    assert sets, "no loaded module has VERIFIED_ENDPOINTS"
    for s in sets:
        s.add((prov.endpoint, target.model, target.effort))


def request(tp, **extra):
    global count
    count += 1
    state = os.path.join(tmp, "state", str(count))
    os.makedirs(state)
    return dict({"target": tp[0], "provider": tp[1], "worktree": WT, "state_dir": state, "prompt": "PROMPT-S50",
                 "system_prompt": "SYSTEM-S50", "plugin": PLUGIN, "kind": "issue", "guard": None}, **extra)


@contextlib.contextmanager
def raw_stream(state):
    """stdout redirected to <state>/session.jsonl, as run-session.sh does."""
    sys.stdout.flush()
    saved = os.dup(1)
    fd = os.open(os.path.join(state, "session.jsonl"), os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
    os.dup2(fd, 1)
    try:
        yield
    finally:
        sys.stdout.flush()
        os.dup2(saved, 1)
        os.close(saved)
        os.close(fd)


def clear():
    for f in os.listdir(LOG):
        os.remove(os.path.join(LOG, f))


def ran():
    return os.path.exists(os.path.join(LOG, "runs"))


def argv():
    with open(os.path.join(LOG, "argv"), "rb") as f:
        return f.read().decode().split("\0")[:-1]


def env():
    with open(os.path.join(LOG, "env"), encoding="utf-8") as f:
        return dict(line.rstrip("\n").split("=", 1) for line in f if "=" in line)


def after(args, flag):
    values = [args[i + 1] for i, a in enumerate(args[:-1]) if a == flag]
    eq(len(values), 1, "number of %s in the argv" % flag)
    return values[0]


def start(req):
    clear()
    with raw_stream(req["state_dir"]):
        return harness.target_start(req)


def launch(state):
    with open(os.path.join(state, "launch.json"), encoding="utf-8") as f:
        return json.load(f)


def rc_file(state):
    with open(os.path.join(state, "session.rc"), encoding="utf-8") as f:
        return f.read().strip()


def refused(kind, fn):
    try:
        fn()
    except harness.TargetError as e:
        if kind is not None:
            eq(e.kind, kind, "TargetError.kind (%s)" % e)
        return e
    raise AssertionError("no TargetError%s" % (" (%s)" % kind if kind else ""))


def register(name="synthetic"):
    if name not in harness.TARGET_ADAPTERS:
        harness.register_adapter(name, SYNTH)


# --- S50-AC-1 -----------------------------------------------------------------------------------------------------------

def registry():
    eq(tuple(harness.TARGET_OPERATIONS), OPS, "TARGET_OPERATIONS")
    assert {"claude-code", "codex"} <= set(harness.TARGET_ADAPTERS), harness.TARGET_ADAPTERS
    eq(sorted(harness.BACKENDS), ["claude-code", "codex", "fake"], "BACKENDS")
    for name in ("claude-code", "codex"):
        eq(harness.target_operations(name), {op: True for op in OPS}, name)


def unknown():
    refused("unknown_adapter", lambda: harness.target_operations("nope"))
    clear()
    req = request(claude(harness="nope"))
    refused("unknown_adapter", lambda: harness.target_start(req))
    assert not ran(), "a CLI ran"


def synthetic_operations(name):
    register(name)
    ops = harness.target_operations(name)
    eq(sorted(ops), sorted(OPS), "operations listed")
    assert all(type(v) is bool for v in ops.values()), ops
    eq((ops["validate"], ops["capabilities"], ops["start"], ops["events"], ops["resume"]),
       (True, True, True, True, False), "validate, capabilities, start, events, resume")


def same_operations(tp, name):
    if name == "synthetic":
        register()
    target, prov = tp
    eq(harness.target_validate(target, prov)["status"], "ok", "validate")
    caps = harness.target_capabilities(target, prov)
    eq(sorted(caps), ["headers", "kinds", "operations", "roles"], "capabilities keys")
    eq(caps["operations"], harness.target_operations(name), "capabilities operations")
    assert "issue" in caps["kinds"] and set(caps["kinds"]) <= {"node", "pr", "issue", "adopt", "review", "roles"}, caps
    assert set(caps["roles"]) <= {"tester", "implementer", "reviewer"}, caps
    eq(sorted(caps["headers"]), ["mapped", "native"], "capabilities headers")
    assert type(caps["headers"]["mapped"]) is bool, caps["headers"]
    if name == "claude-code":
        eq(sorted(caps["roles"]), ["implementer", "reviewer", "tester"], "claude-code guard roles")
    req = request(tp)
    eq(start(req), 0, "exit code of start")
    eq(rc_file(req["state_dir"]), "0", "session.rc")
    eq(launch(req["state_dir"])["harness"], name, "launch.json harness")
    if name != "synthetic":
        eq(argv()[0], {"claude-code": "claude", "codex": "codex"}[name], "the CLI run")
    else:
        with open(os.path.join(req["state_dir"], "synth.json")) as f:
            eq(json.load(f)["conversation_id"], launch(req["state_dir"])["conversation_id"], "adapter's launch")


def unavailable_operation():
    register()
    req = request(synth())
    eq(start(req), 0, "start")
    req.update(session_id="synth-1", conversation_id=launch(req["state_dir"])["conversation_id"])
    refused("unsupported_operation", lambda: harness.target_resume(req))


check("S50-AC-1 the registry lists the operations and the built-in adapters support each", registry)
check("S50-AC-1 an unknown adapter is refused and runs nothing", unknown)
check("S50-AC-1 a registered adapter's missing operation is listed as unavailable",
      lambda: synthetic_operations("synthetic"))
check("S50-AC-1 the same adapter under another name has the same operations (no name branch)",
      lambda: synthetic_operations("another-name"))
for name, make in (("claude-code", claude), ("codex", codex), ("synthetic", synth)):
    check("S50-AC-1 %s through the same validate, capabilities and start" % name,
          lambda: same_operations(make(), name))
check("S50-AC-1 calling an unavailable operation raises unsupported_operation", unavailable_operation)


# --- S50-AC-2: validation -----------------------------------------------------------------------------------------------

def status(tp, want, word=None):
    got = harness.target_validate(*tp)
    eq(got["status"], want, "%s %s %s (%s)" % (tp[0].harness, tp[0].model, tp[0].effort, got.get("reasons")))
    if want == "ok":
        eq(list(got["reasons"]), [], "reasons")
    else:
        assert got["reasons"], "no reason"
    if word:
        assert word in " ".join(got["reasons"]), got["reasons"]


def validate_claude():
    for effort in ("low", "medium", "high", "xhigh", "max"):
        status(claude(effort=effort), "ok")
    status(claude(effort="ultra"), "invalid")
    status(claude(model="gpt-6"), "invalid")
    status(pair("claude-opus", from_provider=SNAP.providers["go-chat"], effort="high"), "invalid")
    status(pair("claude-opus", from_provider=SNAP.providers["meter"], effort="high"), "invalid")


def validate_codex():
    for effort in ("low", "medium", "high", "xhigh"):
        status(codex(effort=effort), "ok")
    status(codex(effort="max"), "invalid", "max")
    status(pair("go-c"), "invalid")   # openai-chat
    status(pair("go-c", from_provider=SNAP.providers["go-anthropic"]), "invalid")


def max_never_runs():
    for tp in (codex(effort="max"), pair("go-c")):
        clear()
        req = request(tp)
        refused("invalid", lambda: harness.target_start(req))
        assert not ran(), "a CLI ran"


def verified(make):
    target, prov = make()
    status((target, prov), "unavailable")
    clear()
    req = request((target, prov))
    refused("unavailable", lambda: harness.target_start(req))
    assert not ran(), "a CLI ran"
    verify(target, prov)
    status((target, prov), "ok")
    # the entry is for this effort and this model only
    status((dataclasses.replace(target, effort="low"), prov), "unavailable")
    status((dataclasses.replace(target, model=target.model + "-2"), prov), "unavailable")


def verified_max():
    target, prov = endpoint_codex()
    target = dataclasses.replace(target, effort="max")
    verify(target, prov)
    status((target, prov), "invalid", "max")


check("S50-AC-2 claude-code validates effort, native model and api", validate_claude)
check("S50-AC-2 codex refuses max and the apis it does not support", validate_codex)
check("S50-AC-2 an invalid combination starts no CLI", max_never_runs)
check("S50-AC-2 claude-code endpoint is unavailable until that model and effort are verified",
      lambda: verified(endpoint_claude))
check("S50-AC-2 codex endpoint is unavailable until that model and effort are verified",
      lambda: verified(endpoint_codex))
check("S50-AC-2 a verified codex endpoint does not make max valid", verified_max)


# --- S50-AC-2: what reaches the CLI -------------------------------------------------------------------------------------

def claude_argv(effort):
    req = request(claude(effort=effort))
    eq(start(req), 0, "start")
    args = argv()
    eq((after(args, "--model"), after(args, "--effort")), ("claude-opus-5", effort), "model and effort")
    conversation = launch(req["state_dir"])["conversation_id"]
    eq(after(args, "--session-id"), conversation, "--session-id")
    eq(after(args, "-p"), "PROMPT-S50", "prompt")


def codex_argv(effort):
    req = request(codex(effort=effort))
    eq(start(req), 0, "start")
    args = argv()
    eq(args[1], "exec", "codex subcommand")
    eq(after(args, "--model"), "gpt-6", "model")
    eq([a for a in args if a.startswith("model_reasoning_effort=")], ["model_reasoning_effort=" + effort], "effort")
    eq(args[-1], "PROMPT-S50", "prompt")


def endpoint_argv():
    tp = endpoint_claude()
    verify(*tp)
    req = request(tp)
    eq(start(req), 0, "start")
    eq((after(argv(), "--model"), after(argv(), "--effort")), ("claude-via-go", "high"), "model and effort")
    got = env()
    eq(got.get("ANTHROPIC_BASE_URL"), tp[1].endpoint, "ANTHROPIC_BASE_URL")
    for tier in ("HAIKU", "SONNET", "OPUS"):
        eq(got.get("ANTHROPIC_DEFAULT_%s_MODEL" % tier), "claude-via-go", tier)
    text = json.dumps(launch(req["state_dir"]))
    assert tp[1].endpoint in text and '"anthropic-messages"' in text, "launch.json lacks the route: " + text
    assert os.environ["SENTINEL_GO_KEY"] not in text, "the credential is in launch.json"


def pinned():
    for tp in (claude(provider="claude-route"), codex(provider="openai-route")):
        target, prov = tp
        req = request(tp)
        eq(start(req), 0, "start")
        doc = launch(req["state_dir"])
        eq([doc[k] for k in ("harness", "model", "effort", "pool", "subscription", "kind", "guard")],
           [target.harness, target.model, target.effort, target.pool, target.subscription, "issue", None], "launch.json")
        eq(uuid.UUID(doc["conversation_id"]).version, 4, "conversation_id version")
        assert json.dumps(target.provider) in json.dumps(doc), "no provider name in launch.json"


for effort in ("low", "max"):
    check("S50-AC-2 claude-code argv carries model and effort %s" % effort, lambda: claude_argv(effort))
for effort in ("medium", "xhigh"):
    check("S50-AC-2 codex argv carries model and effort %s" % effort, lambda: codex_argv(effort))
check("S50-AC-2 a verified claude endpoint gets the exact model and effort", endpoint_argv)
check("S50-AC-2 start pins the launch identity in launch.json", pinned)


# --- S50-AC-2: resume identity ------------------------------------------------------------------------------------------

def started(tp, sid):
    req = request(tp)
    eq(start(req), 0, "start")
    req.update(session_id=sid, conversation_id=launch(req["state_dir"])["conversation_id"], prompt="AGAIN-S50")
    return req


def resume(req):
    clear()
    with raw_stream(req["state_dir"]):
        return harness.target_resume(req)


def resume_same(tp, sid):
    req = started(tp, sid)
    eq(resume(req), 0, "resume")
    args = argv()
    if tp[0].harness == "codex":
        i = args.index("resume")
        eq(args[i + 1:], [sid, "AGAIN-S50"], "resume arguments")
        eq(after(args, "--model"), tp[0].model, "model")
        assert "model_reasoning_effort=" + tp[0].effort in args, args
    else:
        eq(after(args, "--resume"), sid, "--resume")
        eq((after(args, "--model"), after(args, "--effort")), (tp[0].model, tp[0].effort), "model and effort")
        assert "--session-id" not in args, "--session-id on a resume"
    eq(launch(req["state_dir"])["conversation_id"], req["conversation_id"], "conversation_id kept")


def differs(req, what, **changes):
    target = dataclasses.replace(req["target"], **changes.pop("target", {}))
    prov = dataclasses.replace(req["provider"], **changes.pop("provider", {}))
    other = dict(req, target=target, provider=prov, **changes)
    if prov.api != "native" and target.harness in ("claude-code", "codex"):
        verify(target, prov)   # so that only the identity differs
    clear()
    try:
        refused("identity", lambda: harness.target_resume(other))
    except AssertionError as e:
        raise AssertionError("changed %s: %s" % (what, e))
    assert not ran(), "changed %s: a CLI ran" % what


def identity_native():
    req = started(claude(), "sess-s50")
    differs(req, "harness", target={"harness": "codex"})
    differs(req, "provider name", target={"provider": "claude-2"})
    differs(req, "model", target={"model": "claude-sonnet-5"})
    differs(req, "effort", target={"effort": "medium"})
    differs(req, "pool", target={"pool": "other"})
    differs(req, "subscription", target={"subscription": "other"}, provider={"subscription": "other"})
    differs(req, "conversation_id", conversation_id=str(uuid.uuid4()))
    differs(req, "session_id", session_id="sess-other")


def identity_endpoint():
    tp = endpoint_claude()
    verify(*tp)
    req = started(tp, "sess-s50")
    differs(req, "endpoint", provider={"endpoint": "https://other.example.test/anthropic"})
    differs(req, "api", provider={"api": "native", "endpoint": None})


def identity_codex():
    req = started(codex(), CODEX_SID)
    differs(req, "model", target={"model": "gpt-7"})
    differs(req, "effort", target={"effort": "high"})
    differs(req, "session_id", session_id="0197a1b2-c3d4-7e5f-8a6b-000000000000")


def no_launch():
    for content in (None, "not json\n"):
        req = started(claude(), "sess-s50")
        path = os.path.join(req["state_dir"], "launch.json")
        os.remove(path)
        if content is not None:
            with open(path, "w") as f:
                f.write(content)
        clear()
        refused("identity", lambda: harness.target_resume(req))
        assert not ran(), "a CLI ran"


check("S50-AC-2 claude-code resumes the same identity", lambda: resume_same(claude(), "sess-s50"))
check("S50-AC-2 codex resumes the same identity", lambda: resume_same(codex(), CODEX_SID))
check("S50-AC-2 a changed native launch identity prevents resume", identity_native)
check("S50-AC-2 a changed endpoint or api prevents resume", identity_endpoint)
check("S50-AC-2 a changed codex launch identity prevents resume", identity_codex)
check("S50-AC-2 a missing or unreadable launch.json prevents resume", no_launch)


# --- slice A review: the pinned kind, guard and agent; a missing credential; api and verification on resume -------------

import subprocess

def committed_worktree():
    """A worktree with one commit, which the role snapshot of a guarded launch needs."""
    path = os.path.join(tmp, "wt-committed")
    if not os.path.isdir(path):
        subprocess.run(["git", "init", "-q", path], check=True)
        subprocess.run(["git", "-C", path, "-c", "user.name=t", "-c", "user.email=t@example.test", "commit", "-q",
                        "--allow-empty", "-m", "base"], check=True)
    return path


def guarded_resume(make, sid, first, changes):
    """Start with `first`, resume it unchanged (the control), then each change of `changes` is refused."""
    req = request(make(), worktree=committed_worktree(), **first)
    eq(start(req), 0, "start")
    req.update(session_id=sid, conversation_id=launch(req["state_dir"])["conversation_id"], prompt="AGAIN-S50")
    eq(resume(req), 0, "resume of the same identity")
    for what, change in changes:
        differs(req, what, **change)


GUARD_CHANGES = {
    "tester": [("guard dropped", {"guard": None, "agent": None}),
               ("guard changed", {"guard": "implementer", "agent": "implementer"}),
               ("agent", {"agent": "noodlebot-tester"})],
    "reviewer": [("guard dropped", {"guard": None, "agent": None}),
                 ("guard changed", {"guard": "tester", "agent": "tester"})],
}

for name, make, sid, role in (("claude-code", claude, "sess-s50", "tester"), ("codex", codex, CODEX_SID, "reviewer")):
    check("S50-AC-2 %s refuses a resume with the guard dropped or changed" % name,
          lambda: guarded_resume(make, sid, {"guard": role, "agent": role}, GUARD_CHANGES[role]))
    check("S50-AC-2 %s refuses a resume with the kind changed" % name,
          lambda: guarded_resume(make, sid, {"kind": "node"}, [("kind", {"kind": "issue"})]))


def missing_credential(make):
    for credential in (("file", os.path.join(tmp, "SENTINEL-absent.key")), ("env", "SENTINEL_ABSENT_KEY")):
        target, prov = make()
        verify(target, prov)
        clear()
        req = request((target, dataclasses.replace(prov, credential=credential)))
        text = str(refused("unavailable", lambda: start(req)))
        assert not ran(), "a CLI ran"
        for secret in (tmp, "SENTINEL-absent", os.environ["SENTINEL_GO_KEY"]):
            assert secret not in text, "the message shows a path or value: " + text


for name, make in (("claude-code", endpoint_claude), ("codex", endpoint_codex)):
    check("S50-AC-1 %s reports a missing credential as TargetError unavailable, without its path" % name,
          lambda: missing_credential(make))


def api_only(make, sid):
    tp = make()
    verify(*tp)
    req = started(tp, sid)
    differs(req, "api alone", provider={"api": "native"})


def no_longer_verified(make, sid):
    target, prov = make()
    verify(target, prov)
    req = started((target, prov), sid)
    for m in gc.get_objects():
        if type(m) is type(os) and hasattr(m, "VERIFIED_ENDPOINTS"):
            m.VERIFIED_ENDPOINTS.discard((prov.endpoint, target.model, target.effort))
    clear()
    refused("unavailable", lambda: harness.target_resume(req))
    assert not ran(), "a CLI ran"


for name, make, sid in (("claude-code", endpoint_claude, "sess-s50"), ("codex", endpoint_codex, CODEX_SID)):
    check("S50-AC-2 %s refuses a resume with only the api changed" % name, lambda: api_only(make, sid))
    check("S50-AC-2 %s refuses a resume whose endpoint is no longer verified" % name,
          lambda: no_longer_verified(make, sid))
def guard_only():
    for make, sid, role, other in ((claude, "sess-s50", "tester", "implementer"), (codex, CODEX_SID, "reviewer", "tester")):
        guarded_resume(make, sid, {"guard": role, "agent": role}, [("guard only", {"guard": other})])


check("S50-AC-2 a resume changing only the guard, with the same agent, is refused", guard_only)
sys.exit(1 if fails else 0)
PY

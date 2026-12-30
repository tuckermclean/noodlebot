#!/bin/sh
# S50 slice C (S50-AC-3): guard admission, live and replayed events and token evidence, and the handoff result check of the
# target operations of harness.py. Offline: fake claude and codex on PATH record their argv and replay a canned stream.
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/log" "$tmp/state" "$tmp/noplugin" "$tmp/nogit" || exit 1

for v in $(env | sed -n 's/^\(\(NOODLEBOT\|SCHED\|ANTHROPIC\|CLAUDE\|CODEX\|OPENAI\|FAKE\|GIT\)_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
export HOME="$tmp/home" PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/log" SENTINEL_GO_KEY=SENTINEL-go-secret TZ=UTC
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test

# Both fakes: record the argv, then print $FAKE_STREAM and exit $FAKE_RC; with $FAKE_WAIT, wait (at most 5 s) for a SIGTERM.
cat >"$tmp/bin/claude" <<'SH'
#!/bin/sh
if [ "${1:-} ${2:-}" = "features list" ]; then
	[ -n "${FAKE_NOHOOKS:-}" ] && { echo "hooks stable false"; exit 0; }
	echo "hooks stable true"
	exit 0
fi
for a in "$@"; do printf '%s\0' "$a"; done >"$FAKE_LOG/argv"
echo run >>"$FAKE_LOG/runs"
if [ -n "${FAKE_WAIT:-}" ]; then
	trap 'echo term >"$FAKE_LOG/term"; exit 143' TERM
	: >"$FAKE_LOG/ready"
	i=0
	while [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
	exit 0
fi
[ -n "${FAKE_ERR:-}" ] && printf '%s\n' "$FAKE_ERR" >&2
cat "$FAKE_STREAM"
exit "${FAKE_RC:-0}"
SH
cp "$tmp/bin/claude" "$tmp/bin/codex" && chmod +x "$tmp/bin/claude" "$tmp/bin/codex" || exit 1

printf '%s\n' probe >"$tmp/probe.in"
[ "$(FAKE_STREAM="$tmp/probe.in" claude -p x)" = probe ] && [ "$(FAKE_STREAM="$tmp/probe.in" codex exec x)" = probe ] &&
	codex features list | grep -q '^hooks .*true$' && FAKE_NOHOOKS=1 codex features list | grep -q '^hooks .*false$' ||
	{ echo "FAIL: S50-AC-3 setup: the fake CLIs do not run"; exit 1; }
rm -f "$FAKE_LOG"/*

python3 -I -B - "$here" "$tmp" <<'PY'
import contextlib, dataclasses, gc, json, os, signal, subprocess, sys, time, traceback

here, tmp = sys.argv[1], sys.argv[2]
sys.path.insert(0, here)
import harness, targets

LOG = os.environ["FAKE_LOG"]
PLUGIN = os.path.realpath(os.path.join(here, "..", "plugin"))
SYNTH = os.path.join(here, "testdata", "harness", "target_synth.py")
SNAP = targets.load(os.path.join(here, "testdata", "targets", "valid.json"))
CODEX_SID = "0197a1b2-c3d4-7e5f-8a6b-7c8d9e0f1a2b"
BUCKETS = ["input", "output", "cache_read", "cache_write"]
TS = "2026-12-01T00:00:0%dZ"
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


def pair(name, **changes):
    target = dataclasses.replace(SNAP.targets[name], **changes)
    return target, dataclasses.replace(SNAP.providers[SNAP.targets[name].provider], headers=())


def claude():
    return pair("claude-opus", effort="high")


def codex():
    return pair("gpt-medium")


BOTH = (("claude-code", claude), ("codex", codex))


def worktree():
    """A new worktree with one commit."""
    global count
    count += 1
    path = os.path.join(tmp, "wt%d" % count)
    subprocess.run(["git", "init", "-q", path], check=True)
    subprocess.run(["git", "-C", path, "commit", "-q", "--allow-empty", "-m", "base"], check=True)
    return path


def request(tp, **extra):
    global count
    count += 1
    state = os.path.join(tmp, "state", str(count))
    os.makedirs(state)
    req = {"target": tp[0], "provider": tp[1], "state_dir": state, "prompt": "PROMPT-S50", "system_prompt": "SYSTEM-S50",
           "plugin": PLUGIN, "kind": "issue", "guard": None}
    req.update(extra)
    req.setdefault("worktree", worktree())
    return req


def role(tp, guard, **extra):
    return request(tp, guard=guard, agent="noodlebot:" + guard, **extra)


@contextlib.contextmanager
def raw_stream(state):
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


def stream(lines):
    path = os.path.join(tmp, "stream.jsonl")
    with open(path, "w") as f:
        f.write("".join(json.dumps(x) + "\n" for x in lines))
    os.environ["FAKE_STREAM"] = path


def claude_lines(result=None, usage=None):
    out = [{"type": "system", "subtype": "init", "session_id": "sess-s50", "timestamp": TS % 0},
           {"type": "assistant", "timestamp": TS % 1, "message": {"content": [{"type": "text", "text": "working"}]}}]
    if result is not None:
        line = {"type": "result", "subtype": result[0], "result": result[1], "is_error": result[0] != "success",
                "timestamp": TS % 2}
        if usage is not None:
            line["usage"] = usage
        out.append(line)
    return out


def codex_lines(end=None, text=None, usage=None):
    out = [{"type": "thread.started", "thread_id": CODEX_SID}, {"type": "turn.started"}]
    if text is not None:
        out.append({"type": "item.completed", "item": {"id": "i0", "type": "agent_message", "phase": "final_answer",
                                                       "text": text}})
    if end == "completed":
        out.append(dict({"type": "turn.completed"}, **({} if usage is None else {"usage": usage})))
    elif end is not None:
        out.append({"type": "turn.failed", "error": {"message": end}})
    return out


def ran():
    return os.path.exists(os.path.join(LOG, "runs"))


def clear():
    for f in os.listdir(LOG):
        os.remove(os.path.join(LOG, f))


def argv():
    with open(os.path.join(LOG, "argv"), "rb") as f:
        return f.read().decode().split("\0")[:-1]


def start(req):
    clear()
    if not os.environ.get("FAKE_STREAM"):
        stream(claude_lines(("success", "ok")) if req["target"].harness == "claude-code" else codex_lines("completed"))
    with raw_stream(req["state_dir"]):
        return harness.target_start(req)


def refused(kinds, fn):
    try:
        fn()
    except harness.TargetError as e:
        if kinds:
            assert e.kind in kinds, "TargetError.kind: got %r (%s), expected %s" % (e.kind, e, "|".join(kinds))
        return e
    raise AssertionError("no TargetError (%s)" % "|".join(kinds or ("any",)))


def not_started(req, kinds=("guard",)):
    clear()
    stream([])
    refused(kinds, lambda: start(req))
    assert not ran(), "a CLI ran"


def verify(target, prov):
    harness.target_validate(target, prov)
    for m in gc.get_objects():
        if type(m) is type(os) and hasattr(m, "VERIFIED_ENDPOINTS"):
            m.VERIFIED_ENDPOINTS.add((prov.endpoint, target.model, target.effort))


@contextlib.contextmanager
def environ(**values):
    os.environ.update(values)
    try:
        yield
    finally:
        for k in values:
            os.environ.pop(k, None)


# --- guard admission ---------------------------------------------------------------------------------------------------

def guarded_requests(make, **extra):
    return [("kind node", request(make(), kind="node", **extra)), ("kind pr", request(make(), kind="pr", **extra)),
            ("role tester", role(make(), "tester", **extra))]


def no_hook_files(make):
    for what, req in guarded_requests(make, plugin=os.path.join(tmp, "noplugin")):
        not_started(req)


def no_hooks_feature():
    with environ(FAKE_NOHOOKS="1"):
        for what, req in guarded_requests(codex):
            not_started(req)


def snapshot_fails(make):
    not_started(role(make(), "reviewer", worktree=os.path.join(tmp, "nogit")))


def bad_kind(make, kind):
    for req in (request(make(), kind=kind), role(make(), "tester", kind=kind)):
        not_started(req, ())


for name, make in BOTH:
    check("S50-AC-3 %s: a plugin without the hook files refuses a guarded launch" % name, lambda: no_hook_files(make))
    check("S50-AC-3 %s: a failed role snapshot refuses the launch" % name, lambda: snapshot_fails(make))
    check("S50-AC-3 %s: kind None is refused and runs nothing" % name, lambda: bad_kind(make, None))
    check("S50-AC-3 %s: an unknown kind is refused and runs nothing" % name, lambda: bad_kind(make, "nope"))
check("S50-AC-3 codex: `features list` without hooks refuses a guarded launch", no_hooks_feature)


# --- codex effective restrictions --------------------------------------------------------------------------------------

def agent_body(guard):
    with open(os.path.join(PLUGIN, "agents", guard + ".md"), encoding="utf-8") as f:
        text = f.read()
    assert text.startswith("---\n"), "no frontmatter"
    return text.split("\n---\n", 1)[1].strip("\n")


def hooks_of(args):
    return [a for a in args if a.startswith("hooks.PreToolUse=")]


def instructions(args):
    values = [a for a in args if a.startswith("developer_instructions=")]
    eq(len(values), 1, "developer_instructions")
    return json.loads(values[0].split("=", 1)[1])


def role_keeps_its_hook(kind):
    eq(start(role(codex(), "tester", kind=kind)), 0, "start")
    hooks = hooks_of(argv())
    eq(len(hooks), 1, "hooks")
    assert "--role tester" in hooks[0] and "orchestrator" not in hooks[0], "hook: " + hooks[0]


def role_loads_agent():
    for guard in ("tester", "reviewer"):
        eq(start(role(codex(), guard)), 0, "start")
        got = instructions(argv())
        assert got == agent_body(guard), "%s: developer_instructions is not the agent's definition: %.60r" % (guard, got)


def node_is_orchestrator():
    eq(start(request(codex(), kind="node")), 0, "start")
    assert "--role orchestrator" in hooks_of(argv())[0], hooks_of(argv())
    eq(instructions(argv()), "SYSTEM-S50", "an ordinary session's system prompt")


def skill_links():
    req = request(codex(), kind="node")
    eq(start(req), 0, "start")
    link = os.path.join(req["worktree"], ".agents", "skills", "noodlebot-node")
    assert os.path.islink(link), "no skill link .agents/skills/noodlebot-node"
    eq(os.path.realpath(link), os.path.join(PLUGIN, "skills", "node"), "skill link")
    req = role(codex(), "tester")
    eq(start(req), 0, "start of a role")
    assert not os.path.exists(os.path.join(req["worktree"], ".agents")), "a role session wrote into its worktree"


for kind in ("node", "pr"):
    check("S50-AC-3 codex: a role launch of kind %s keeps the role's hook" % kind, lambda: role_keeps_its_hook(kind))
check("S50-AC-3 codex: a role launch loads the role agent's definition", role_loads_agent)
check("S50-AC-3 codex: a node session keeps the orchestrator's hook and prompt", node_is_orchestrator)
check("S50-AC-3 codex: a node session gets the skill links, a role session none", skill_links)


# --- events and result, live and replayed ------------------------------------------------------------------------------

def evidence(make, lines, rc, want):
    """Start on `lines`; the live events.jsonl and result equal the replay, and the result is `want`."""
    stream(lines)
    req = request(make())
    with environ(FAKE_RC=str(rc)):
        eq(start(req), rc, "exit code")
    state = req["state_dir"]
    live_result = harness.target_result(state)
    path = os.path.join(state, "events.jsonl")
    assert os.path.isfile(path), "the start wrote no live events.jsonl"
    with open(path, encoding="utf-8") as f:
        live = [json.loads(x) for x in f]
    for name in ("events.jsonl", "events.pos"):
        if os.path.exists(os.path.join(state, name)):
            os.remove(os.path.join(state, name))
    replay = harness.target_events(state)
    strip = lambda evs: [{k: v for k, v in e.items() if k != "profile"} for e in evs]
    eq(strip(live), strip(replay), "live events and replay")
    eq((replay[0]["type"], replay[0]["session"]), ("start", want["session_id"]), "first event")
    eq(harness.target_result(state), live_result, "live result and replay")
    with open(os.path.join(state, "launch.json")) as f:
        doc = json.load(f)
    target = req["target"]
    identity = {"harness": target.harness, "provider": target.provider, "model": target.model, "effort": target.effort,
                "pool": target.pool, "subscription": target.subscription, "conversation_id": doc["conversation_id"]}
    eq(live_result["identity"], identity, "identity")
    eq(live_result["exit_code"], rc, "exit_code")
    for key in ("outcome", "text", "session_id", "tokens"):
        if key in want:
            eq(live_result[key], want[key], key)
    eq(sorted(live_result["missing"]), sorted(k for k in BUCKETS if want["tokens"][k] is None), "missing")


def tokens(*values):
    return dict(zip(BUCKETS, values))


NONE = tokens(None, None, None, None)
CL_USAGE = {"input_tokens": 100, "output_tokens": 20, "cache_read_input_tokens": 30, "cache_creation_input_tokens": 4}
CX_USAGE = {"input_tokens": 100, "cached_input_tokens": 10, "output_tokens": 20}
LIMIT = "You've hit your usage limit."
CL = {"session_id": "sess-s50"}
CX = {"session_id": CODEX_SID}
CASES = (
    ("claude-code success with four buckets", claude, claude_lines(("success", "All done."), CL_USAGE), 0,
     dict(CL, outcome="success", text="All done.", tokens=tokens(100, 20, 30, 4))),
    ("claude-code error without usage", claude, claude_lines(("error_during_execution", "boom")), 1,
     dict(CL, outcome="error", text="boom", tokens=NONE)),
    ("claude-code limit", claude, claude_lines(("success", LIMIT)), 1,
     dict(CL, outcome="limit", text=LIMIT, tokens=NONE)),
    ("claude-code cutoff", claude, claude_lines(), 1, dict(CL, outcome="cutoff", text=None, tokens=NONE)),
    ("codex success with disjoint input", codex, codex_lines("completed", "All done.", CX_USAGE), 0,
     dict(CX, outcome="success", text="All done.", tokens=tokens(90, 20, 10, None))),
    ("codex without usage", codex, codex_lines("completed", "All done."), 0,
     dict(CX, outcome="success", text="All done.", tokens=NONE)),
    ("codex error", codex, codex_lines("boom"), 1, dict(CX, outcome="error", text="boom", tokens=NONE)),
    ("codex limit", codex, codex_lines(LIMIT), 1, dict(CX, outcome="limit", text=LIMIT, tokens=NONE)),
    ("codex cutoff", codex, codex_lines(), 1, dict(CX, outcome="cutoff", text=None, tokens=NONE)),
)
for what, make, lines, rc, want in CASES:
    check("S50-AC-3 %s: live and replayed events and result" % what, lambda: evidence(make, lines, rc, want))
os.environ.pop("FAKE_STREAM", None)


# --- handoff -----------------------------------------------------------------------------------------------------------

def done(req):
    os.environ.pop("FAKE_STREAM", None)
    eq(start(req), 0, "start")
    return req


def handoff(req):
    return harness.target_handoff(req["state_dir"], req["worktree"])


def passes(make):
    for req in (request(make()), role(make(), "reviewer"), request(make(), kind="node")):
        eq(handoff(done(req)), {"ok": True}, "handoff")


def reviewer_wrote(make):
    req = done(role(make(), "reviewer"))
    with open(os.path.join(req["worktree"], "written.py"), "w") as f:
        f.write("x = 1\n")
    refused(("result_check",), lambda: handoff(req))


def evidence_missing(make, name):
    req = done(role(make(), "reviewer"))
    os.remove(os.path.join(req["state_dir"], name))
    refused(("guard",), lambda: handoff(req))


def not_installed(make):
    req = done(request(make(), kind="node"))
    path = os.path.join(req["state_dir"], "launch.json")
    with open(path) as f:
        doc = json.load(f)
    doc["guard_installed"] = False
    with open(path, "w") as f:
        json.dump(doc, f)
    refused(("guard",), lambda: handoff(req))


def no_snapshot(make):
    req = done(role(make(), "reviewer"))
    os.rename(os.path.join(req["state_dir"], "snapshot"), os.path.join(req["state_dir"], "snapshot.gone"))
    refused(("guard", "result_check"), lambda: handoff(req))


for name, make in BOTH:
    check("S50-AC-3 %s: handoff passes unguarded and clean guarded sessions" % name, lambda: passes(make))
    check("S50-AC-3 %s: a reviewer that wrote a file fails the result check" % name, lambda: reviewer_wrote(make))
    check("S50-AC-3 %s: no launch.json, no handoff (guard)" % name, lambda: evidence_missing(make, "launch.json"))
    check("S50-AC-3 %s: no session.rc, no handoff (guard)" % name, lambda: evidence_missing(make, "session.rc"))
    check("S50-AC-3 %s: guard_installed false, no handoff" % name, lambda: not_installed(make))
    check("S50-AC-3 %s: a missing snapshot fails closed" % name, lambda: no_snapshot(make))


# --- SIGTERM -----------------------------------------------------------------------------------------------------------

CHILD = """
import dataclasses, sys
sys.path.insert(0, sys.argv[1])
import harness, targets
snap = targets.load(sys.argv[2])
target = dataclasses.replace(snap.targets[sys.argv[3]], effort=sys.argv[4])
prov = dataclasses.replace(snap.providers[target.provider], headers=())
sys.exit(harness.target_start({"target": target, "provider": prov, "worktree": sys.argv[5], "state_dir": sys.argv[6],
                               "prompt": "p", "system_prompt": "s", "plugin": sys.argv[7], "kind": "issue", "guard": None}))
"""


def sigterm(name, effort):
    clear()
    req = request(claude())
    with environ(FAKE_WAIT="1"):
        p = subprocess.Popen([sys.executable, "-I", "-B", "-c", CHILD, here,
                              os.path.join(here, "testdata", "targets", "valid.json"), name, effort, req["worktree"],
                              req["state_dir"], PLUGIN], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            end = time.time() + 5
            while not os.path.exists(os.path.join(LOG, "ready")):
                assert p.poll() is None and time.time() < end, "the CLI did not start (%r)" % p.poll()
                time.sleep(0.02)
            p.send_signal(signal.SIGTERM)
            rc = p.wait(8)
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
    end = time.time() + 1
    while not os.path.exists(os.path.join(LOG, "term")) and time.time() < end:
        time.sleep(0.02)
    assert os.path.exists(os.path.join(LOG, "term")), "the CLI child got no SIGTERM (harness exit %r)" % rc
    eq(rc, 143, "harness exit code")
    with open(os.path.join(req["state_dir"], "session.rc")) as f:
        eq(f.read().strip(), "143", "session.rc")


check("S50-AC-3 claude-code: a SIGTERM to the harness reaches the CLI", lambda: sigterm("claude-opus", "high"))
check("S50-AC-3 codex: a SIGTERM to the harness reaches the CLI", lambda: sigterm("gpt-medium", "medium"))


# --- codex credential and capabilities; held headers --------------------------------------------------------------------

def no_env_key():
    for credential in (SNAP.providers["openai"].credential, ("none", None)):
        target, prov = pair("meter-x")
        prov = dataclasses.replace(prov, credential=credential)
        verify(target, prov)
        eq(start(request((target, prov))), 0, "start")
        args = argv()
        assert any(a.startswith("model_providers.noodlebot.base_url=") for a in args), args
        assert not [a for a in args if "env_key" in a], "env_key set for credential kind %r" % (credential[0],)


def native_not_mapped():
    eq(harness.target_capabilities(*codex())["headers"]["mapped"], False, "mapped for a native api")
    eq(harness.target_capabilities(*pair("meter-x"))["headers"]["mapped"], True, "mapped for openai-responses")


# An adapter that supplies no header and does not look at them: the registry must hold the target.
MUTE = """
def validate(target, provider):
    return {"status": "ok", "reasons": []}


def capabilities(target, provider):
    return {"kinds": ["issue"], "roles": [], "headers": {"native": [], "mapped": False}}


def start(request, launch):
    open(request["state_dir"] + "/ran", "w").close()
    return 0
"""


def held(name, path):
    harness.register_adapter(name, path)
    target, prov = pair("claude-opus", harness=name, effort="high")
    prov = dataclasses.replace(prov, headers=(("x-tenant", "SENTINEL-header-value", "value"),))
    got = harness.target_validate(target, prov)
    eq(got["status"], "unavailable", "validate")
    text = " ".join(got["reasons"])
    assert "x-tenant" in text, "the reason does not name the header: %r" % got["reasons"]
    req = request((target, prov))
    error = str(refused(("unavailable",), lambda: harness.target_start(req)))
    assert "SENTINEL-header-value" not in text + error, "a header value is shown"
    eq(sorted(os.listdir(req["state_dir"])), [], "files of a held start")


mute = os.path.join(tmp, "target_mute.py")
with open(mute, "w") as f:
    f.write(MUTE)
check("S50-AC-3 codex: a native or none credential sets no env_key", no_env_key)
check("S50-AC-3 codex: a native api reports no mapped headers", native_not_mapped)
check("S50-AC-3 synthetic: a held target's reason names the header", lambda: held("synth-held", SYNTH))
check("S50-AC-3 the registry holds a header an adapter cannot supply", lambda: held("mute", mute))
# --- review findings on slice C ----------------------------------------------------------------------------------------

@contextlib.contextmanager
def raw_errors(state):
    """stderr into <state_dir>/session.stderr, as run-session.sh redirects it."""
    sys.stderr.flush()
    saved = os.dup(2)
    fd = os.open(os.path.join(state, "session.stderr"), os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
    os.dup2(fd, 2)
    try:
        yield
    finally:
        sys.stderr.flush()
        os.dup2(saved, 2)
        os.close(saved)
        os.close(fd)


def resume_request(req):
    with open(os.path.join(req["state_dir"], "launch.json")) as f:
        conversation = json.load(f)["conversation_id"]
    sid = next(e["session"] for e in harness.target_events(req["state_dir"]) if e["type"] == "start")
    return dict(req, session_id=sid, conversation_id=conversation)


def attempt(req, profile):
    """The records run-session.sh writes before each harness start."""
    state = req["state_dir"]
    raw, err = os.path.join(state, "session.jsonl"), os.path.join(state, "session.stderr")
    for name, text, mode in (("profile", profile, "w"), ("profiles", TS % 0 + " " + profile, "a"),
                             ("profiles.pos", str(os.path.getsize(raw) if os.path.exists(raw) else 0), "a"),
                             ("stderr.pos", str(os.path.getsize(err) if os.path.exists(err) else 0), "a")):
        with open(os.path.join(state, name), mode) as f:
            f.write(text + "\n")


def live_and_replay(state):
    """(the live events.jsonl, the events after events.jsonl and events.pos are deleted)."""
    with open(os.path.join(state, "events.jsonl"), encoding="utf-8") as f:
        live = [json.loads(x) for x in f]
    for name in ("events.jsonl", "events.pos"):
        if os.path.exists(os.path.join(state, name)):
            os.remove(os.path.join(state, name))
    return live, harness.target_events(state)


def killed_resume(make):
    claude_side = make is claude
    stream(claude_lines(("success", "All done."), CL_USAGE) if claude_side
           else codex_lines("completed", "All done.", CX_USAGE))
    req = request(make())
    eq(start(req), 0, "start")
    again = resume_request(req)
    stream(claude_lines() if claude_side else codex_lines())
    with environ(FAKE_RC="143"), raw_stream(req["state_dir"]):
        eq(harness.target_resume(again), 143, "resume exit code")
    got = harness.target_result(req["state_dir"])
    eq((got["outcome"], got["text"], got["exit_code"]), ("cutoff", None, 143), "(outcome, text, exit_code)")
    eq(got["tokens"], NONE, "tokens")
    eq(sorted(got["missing"]), sorted(BUCKETS), "missing")


def result_of(lines, rc):
    stream(lines)
    req = request(claude())
    with environ(FAKE_RC=str(rc)):
        eq(start(req), rc, "exit code")
    return harness.target_result(req["state_dir"])


def api_error():
    text = "API Error: 500 Internal server error"
    lines = claude_lines(("success", text))
    lines[-1]["is_error"] = True
    eq(result_of(lines, 0)["outcome"], "error", "outcome of is_error true")


def answer_mentions_limit():
    text = "I fixed the rate limit handling."
    got = result_of(claude_lines(("success", text)), 0)
    eq((got["outcome"], got["text"]), ("success", text), "(outcome, text)")


def same_after_exit(rc, stderr, want):
    """Live events.jsonl equals the replay for a stream with no result line, and both carry the event `want`."""
    stream(claude_lines())
    req = request(claude())
    attempt(req, "anthropic")
    with environ(FAKE_RC=str(rc), FAKE_ERR=stderr), raw_errors(req["state_dir"]):
        eq(start(req), rc, "exit code")
    live, replay = live_and_replay(req["state_dir"])
    assert any(all(e.get(k) == v for k, v in want.items()) for e in replay), "the replay has no %r: %r" % (want, replay)
    eq(live, replay, "live events and replay")


def resumed_starts(make):
    stream(claude_lines(("success", "ok")) if make is claude else codex_lines("completed"))
    req = request(make())
    attempt(req, "first")
    eq(start(req), 0, "start")
    again = resume_request(req)
    attempt(req, "second")
    with raw_stream(req["state_dir"]):
        eq(harness.target_resume(again), 0, "resume")
    live, replay = live_and_replay(req["state_dir"])
    starts = lambda evs: [e for e in evs if e["type"] == "start"]
    eq(len(starts(replay)), 2, "start events")
    eq(starts(live), starts(replay), "start events, live and replay")


def stale_rc(make):
    stream(claude_lines(("success", "ok")) if make is claude else codex_lines("completed"))
    req = request(make(), kind="node")
    eq(start(req), 0, "start")
    again = resume_request(req)
    clear()
    with environ(FAKE_WAIT="1"):
        pid = os.fork()
        if pid == 0:   # the harness of the resume, in a process group of its own so that all of it can be killed
            try:
                os.setsid()
                with raw_stream(req["state_dir"]):
                    harness.target_resume(again)
            finally:
                os._exit(0)
        try:
            end = time.time() + 5
            while not os.path.exists(os.path.join(LOG, "ready")):
                assert time.time() < end, "the resumed CLI did not start"
                time.sleep(0.02)
        finally:
            os.killpg(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
    refused(("guard",), lambda: handoff(req))


def unsafe_plugin(make, plugin, cwd):
    """A plugin path that is not absolute: refused as guard with no CLI run, or the CLI is given the absolute path that was
    checked (the one the harness's directory holds; the worktree holds none)."""
    req = request(make(), kind="node", plugin=plugin)
    stream(claude_lines(("success", "ok")) if make is claude else codex_lines("completed"))
    old = os.getcwd()
    os.chdir(cwd)
    try:
        clear()
        try:
            start(req)
        except harness.TargetError as e:
            eq(e.kind, "guard", "TargetError.kind")
            assert not ran(), "a CLI ran"
            return
    finally:
        os.chdir(old)
    args = argv()
    if make is claude:
        dirs = [args[i + 1] for i, a in enumerate(args) if a == "--plugin-dir"]
        eq(dirs, [PLUGIN], "--plugin-dir of a started CLI")
    else:
        hooks = hooks_of(args)
        assert len(hooks) == 1 and os.path.join(PLUGIN, "hooks", "codex.py") in hooks[0], "hook: %r" % hooks


for name, make in BOTH:
    check("S50-AC-3 %s: a resume killed with no result line is a cutoff with no earlier text or tokens" % name,
          lambda: killed_resume(make))
    check("S50-AC-3 %s: a resumed session's start events are the same live and replayed, profile too" % name,
          lambda: resumed_starts(make))
    check("S50-AC-3 %s: a killed resume leaves no session.rc to hand off on (guard)" % name, lambda: stale_rc(make))
    check("S50-AC-3 %s: a relative plugin is not loaded from another folder than the checked one" % name,
          lambda: unsafe_plugin(make, "plugin", os.path.dirname(PLUGIN)))
    check("S50-AC-3 %s: an empty plugin is not checked as the current directory" % name,
          lambda: unsafe_plugin(make, "", PLUGIN))
check("S50-AC-3 claude-code: a success result with is_error true is an error", api_error)
check("S50-AC-3 claude-code: a successful answer that mentions a rate limit is a success", answer_mentions_limit)
check("S50-AC-3 claude-code: a provider error on stderr is in the live events as in the replay",
      lambda: same_after_exit(1, "API Error: 500 Internal server error", {"type": "provider_error"}))
check("S50-AC-3 claude-code: a cutoff on stderr is in the live events as in the replay",
      lambda: same_after_exit(1, "2 background tasks still running after the last turn; stopping them", {"type": "cutoff"}))
check("S50-AC-3 claude-code: an exit 124 timeout is in the live events as in the replay",
      lambda: same_after_exit(124, "", {"type": "provider_error", "kind": "timeout"}))
sys.exit(1 if fails else 0)
PY

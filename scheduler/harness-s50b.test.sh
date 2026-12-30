#!/bin/sh
# S50 slice B (S50-AC-4): required provider headers through the target operations of harness.py. Offline: fake claude
# and codex on PATH record their argv and the request headers a provider would see from that argv and environment.
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/log" "$tmp/state" "$tmp/wt" || exit 1
git -C "$tmp/wt" init -q || exit 1

for v in $(env | sed -n 's/^\(\(NOODLEBOT\|SCHED\|ANTHROPIC\|CLAUDE\|CODEX\)_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
export HOME="$tmp/home" PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/log" SENTINEL_GO_KEY=SENTINEL-go-secret TZ=UTC

# claude: its own x-claude-code-session-id is the --session-id or --resume value; ANTHROPIC_CUSTOM_HEADERS lines are
# added to the request and replace a header of the same name.
cat >"$tmp/bin/claude" <<'SH'
#!/usr/bin/env -S python3 -I -B
import json, os, sys
args, log = sys.argv[1:], os.environ["FAKE_LOG"]
sid = next(args[i + 1] for i, a in enumerate(args) if a in ("--session-id", "--resume"))
seen = {"x-claude-code-session-id": sid}
for line in os.environ.get("ANTHROPIC_CUSTOM_HEADERS", "").splitlines():
    name, _, value = line.partition(":")
    seen[name.strip().lower()] = value.strip()
with open(os.path.join(log, "seen"), "w") as f:
    json.dump({"argv": args, "headers": seen}, f)
print(json.dumps({"type": "system", "subtype": "init", "session_id": sid, "timestamp": "2026-12-01T00:00:00Z"}))
print(json.dumps({"type": "result", "subtype": "success", "result": "ok", "is_error": False,
                  "timestamp": "2026-12-01T00:00:01Z"}))
SH
# codex: the headers of model_providers.noodlebot.env_http_headers, each value read from the named variable.
cat >"$tmp/bin/codex" <<'SH'
#!/usr/bin/env -S python3 -I -B
import json, os, re, sys
args, log = sys.argv[1:], os.environ["FAKE_LOG"]
if args[:2] == ["features", "list"]:
    sys.exit(print("hooks stable true"))
seen = {}
key = "model_providers.noodlebot.env_http_headers="
for a in args:
    if a.startswith(key):
        for name, var in re.findall(r'"([^"]+)"\s*=\s*"([^"]+)"', a[len(key):]):
            seen[name.lower()] = os.environ.get(var)
with open(os.path.join(log, "seen"), "w") as f:
    json.dump({"argv": args, "headers": seen}, f)
with open(os.environ["FAKE_FIXTURE"]) as f:
    sys.stdout.write(f.read())
SH
chmod +x "$tmp/bin/claude" "$tmp/bin/codex" || exit 1
export FAKE_FIXTURE="$here/testdata/harness/codex/normal.jsonl"

# The fakes must work by themselves, or no case below says anything.
ANTHROPIC_CUSTOM_HEADERS='x-a: 1' claude --session-id s >"$tmp/probe" && grep -q '"x-a": "1"' "$tmp/log/seen" &&
	V=2 codex exec -c 'model_providers.noodlebot.env_http_headers={"x-b"="V"}' >"$tmp/probe" &&
	grep -q '"x-b": "2"' "$tmp/log/seen" && grep -q thread.started "$tmp/probe" ||
	{ echo "FAIL: S50-AC-4 setup: the fake CLIs do not run"; exit 1; }

python3 -I -B - "$here" "$tmp" <<'PY'
import dataclasses, gc, json, os, sys, traceback

here, tmp = sys.argv[1], sys.argv[2]
sys.path.insert(0, here)
import harness, targets

WT = os.path.join(tmp, "wt")
SEEN = os.path.join(tmp, "log", "seen")
PLUGIN = os.path.realpath(os.path.join(here, "..", "plugin"))
SNAP = targets.load(os.path.join(here, "testdata", "targets", "valid.json"))
CODEX_SID = "0197a1b2-c3d4-7e5f-8a6b-7c8d9e0f1a2b"
CRED = SNAP.providers["go-anthropic"].credential
VALUE, SECRET = "SENTINEL-header-value", os.environ["SENTINEL_GO_KEY"]
TENANT, SESSION = ("x-tenant", VALUE, None), ("x-session-id", None, "conversation_id")
NATIVE = ("X-Claude-Code-Session-Id", None, "conversation_id")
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


def pair(name, headers, **provider):
    target = SNAP.targets[name]
    prov = dataclasses.replace(SNAP.providers[target.provider], headers=tuple(headers), **provider)
    return target, prov


def claude_native(headers):
    target, prov = pair("claude-opus", headers)
    return dataclasses.replace(target, effort="high"), prov


def claude_endpoint(headers):
    target, prov = pair("go-a", headers)
    return dataclasses.replace(target, model="claude-via-go"), prov


def codex_endpoint(headers):
    return pair("meter-x", headers, credential=CRED)


def verify(tp):
    """Add (endpoint, model, effort) to the VERIFIED_ENDPOINTS set of every loaded adapter."""
    harness.target_validate(*tp)   # loads the adapter
    for m in gc.get_objects():
        if type(m) is type(os) and hasattr(m, "VERIFIED_ENDPOINTS"):
            m.VERIFIED_ENDPOINTS.add((tp[1].endpoint, tp[0].model, tp[0].effort))


def request(tp):
    global count
    count += 1
    state = os.path.join(tmp, "state", str(count))
    os.makedirs(state)
    return {"target": tp[0], "provider": tp[1], "worktree": WT, "state_dir": state, "prompt": "PROMPT-S50",
            "system_prompt": "SYSTEM-S50", "plugin": PLUGIN, "kind": "issue", "guard": None}


def run(op, req):
    """Run target_start or target_resume with the raw stream in session.jsonl and stderr in <state_dir>/stderr; returns
    (what the fake saw, stderr). The TargetError of a refusal is raised."""
    if os.path.exists(SEEN):
        os.remove(SEEN)
    err = os.path.join(req["state_dir"], "stderr")
    saved = os.dup(1), os.dup(2)
    sys.stdout.flush()
    with open(os.path.join(req["state_dir"], "session.jsonl"), "a") as out, open(err, "a") as e:
        os.dup2(out.fileno(), 1)
        os.dup2(e.fileno(), 2)
        try:
            rc = op(req)
        finally:
            sys.stdout.flush()
            sys.stderr.flush()
            os.dup2(saved[0], 1)
            os.dup2(saved[1], 2)
            os.close(saved[0])
            os.close(saved[1])
    with open(err) as f:
        text = f.read()
    eq(rc, 0, "exit code (stderr: %s)" % text)
    with open(SEEN) as f:
        return json.load(f), text


def clean(what, text):
    for secret in (VALUE, SECRET):
        assert secret not in text, "%s shows a header value or credential: %s" % (what, text)


def conversation(tp, session_header):
    """Start then resume one conversation: the provider's session header is launch.json's conversation_id both times.
    Returns the id and what the fake saw."""
    if tp[1].api != "native":
        verify(tp)
    req = request(tp)
    first, err1 = run(harness.target_start, req)
    with open(os.path.join(req["state_dir"], "launch.json")) as f:
        launch = f.read()
    cid = json.loads(launch)["conversation_id"]
    req.update(session_id=CODEX_SID if tp[0].harness == "codex" else cid, conversation_id=cid, prompt="AGAIN-S50")
    second, err2 = run(harness.target_resume, req)
    eq(first["headers"].get(session_header), cid, "session header on start")
    eq(second["headers"].get(session_header), cid, "session header on resume")
    clean("launch.json", launch)
    clean("stderr", err1 + err2)
    return cid, first, second


def fresh_ids(make, session_header):
    one, two = conversation(make(), session_header)[0], conversation(make(), session_header)[0]
    assert one != two, "a fresh conversation kept the ID " + one


def native():
    cid, first, second = conversation(claude_native([NATIVE]), "x-claude-code-session-id")
    eq(first["argv"][first["argv"].index("--session-id") + 1], cid, "--session-id")
    eq(second["argv"][second["argv"].index("--resume") + 1], cid, "--resume")
    for seen in (first, second):
        eq(sorted(seen["headers"]), ["x-claude-code-session-id"], "headers (nothing injected)")


def mapped(make):
    cid, first, second = conversation(make([TENANT, SESSION]), "x-session-id")
    for seen in (first, second):
        eq(seen["headers"].get("x-tenant"), VALUE, "static header")
        if make is codex_endpoint:
            args = " ".join(seen["argv"])
            clean("codex argv", args)
            assert cid not in args, "the conversation header's value is in the codex argv"


def inherited(make, headers):
    """The launching process's own custom headers (another provider's) are not sent to this target's provider."""
    os.environ["ANTHROPIC_CUSTOM_HEADERS"] = "x-claude-code-session-id: SENTINEL-stale\nx-other: SENTINEL-stale"
    try:
        _, first, second = conversation(make(headers), "x-claude-code-session-id")
    finally:
        del os.environ["ANTHROPIC_CUSTOM_HEADERS"]
    for seen in (first, second):
        assert "x-other" not in seen["headers"], "an inherited header reached the provider"


def held(tp, header):
    got = harness.target_validate(*tp)
    eq(got["status"], "unavailable", "validate (%s)" % got["reasons"])
    reasons = " ".join(got["reasons"])
    assert header is None or header in reasons, "the reason does not name the header: " + reasons
    clean("reasons", reasons)
    if os.path.exists(SEEN):
        os.remove(SEEN)
    req = request(tp)
    try:
        run(harness.target_start, req)
    except harness.TargetError as e:
        eq(e.kind, "unavailable", "TargetError.kind")
        clean("TargetError", str(e))
    else:
        raise AssertionError("start was not held")
    assert not os.path.exists(SEEN), "a CLI ran"
    with open(os.path.join(req["state_dir"], "stderr")) as f:
        clean("stderr", f.read())


def held_synthetic():
    harness.register_adapter("synthetic", os.path.join(here, "testdata", "harness", "target_synth.py"))
    target, prov = claude_native([TENANT])
    held((dataclasses.replace(target, harness="synthetic"), prov), None)


check("S50-AC-4 native header: the provider sees the conversation id, stable on resume", native)
check("S50-AC-4 native header: a fresh conversation has a new ID",
      lambda: fresh_ids(lambda: claude_native([NATIVE]), "x-claude-code-session-id"))
for name, make in (("claude-code", claude_endpoint), ("codex", codex_endpoint)):
    check("S50-AC-4 %s mapped headers reach the provider on start and resume, redacted" % name, lambda: mapped(make))
    check("S50-AC-4 %s mapped header: a fresh conversation has a new ID" % name,
          lambda: fresh_ids(lambda: make([SESSION]), "x-session-id"))
check("S50-AC-4 native header: inherited custom headers do not replace the session ID or reach the provider",
      lambda: inherited(claude_native, [NATIVE]))
check("S50-AC-4 claude-code endpoint without headers: inherited custom headers do not reach the provider",
      lambda: inherited(claude_endpoint, []))
check("S50-AC-4 codex native api cannot supply a header: held, naming the header only",
      lambda: held(pair("gpt-medium", [TENANT]), "x-tenant"))
check("S50-AC-4 an adapter without header support holds a target that requires one", held_synthetic)
sys.exit(1 if fails else 0)
PY

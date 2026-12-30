#!/bin/sh
# C06 slice 1 (C06-AC-1's accounting and the C06-AC-2 price snapshot): the billing records of a target session
# (harness.target_billing) and its result. Offline: fake claude and codex on PATH replay a canned stream; every expected
# amount is computed by hand from the fixture's counts and the rate card (USD per million tokens).
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/state" || exit 1

for v in $(env | sed -n 's/^\(\(NOODLEBOT\|SCHED\|ANTHROPIC\|CLAUDE\|CODEX\|OPENAI\|FAKE\|GIT\)_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
export HOME="$tmp/home" PATH="$tmp/bin:$PATH" TZ=UTC
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test

# Both fakes: print $FAKE_STREAM and exit $FAKE_RC.
cat >"$tmp/bin/claude" <<'SH'
#!/bin/sh
if [ "${1:-} ${2:-}" = "features list" ]; then
	echo "hooks stable true"
	exit 0
fi
cat "$FAKE_STREAM"
exit "${FAKE_RC:-0}"
SH
cp "$tmp/bin/claude" "$tmp/bin/codex" && chmod +x "$tmp/bin/claude" "$tmp/bin/codex" || exit 1

printf '%s\n' probe >"$tmp/probe.in"
[ "$(FAKE_STREAM="$tmp/probe.in" claude -p x)" = probe ] && [ "$(FAKE_STREAM="$tmp/probe.in" codex exec x)" = probe ] ||
	{ echo "FAIL: C06-AC-1 setup: the fake CLIs do not run"; exit 1; }

python3 -I -B - "$here" "$tmp" <<'PY'
import contextlib, dataclasses, gc, json, os, subprocess, sys, traceback, types
from decimal import Decimal

here, tmp = sys.argv[1], sys.argv[2]
sys.path.insert(0, here)
import harness, targets

PLUGIN = os.path.realpath(os.path.join(here, "..", "plugin"))
SNAP = targets.load(os.path.join(here, "testdata", "targets", "valid.json"))
CODEX_SID = "0197a1b2-c3d4-7e5f-8a6b-7c8d9e0f1a2b"
BUCKETS = ["input", "output", "cache_read", "cache_write"]
KEYS = ["attempt", "target", "pool", "subscription", "billing", "basis", "usd", "reason", "tokens", "rates",
        "provider_usd", "unknown_usd", "ended"]
RATES = {"input_usd_per_mtok": 3, "output_usd_per_mtok": 15, "cache_read_usd_per_mtok": 0.3,
         "cache_write_usd_per_mtok": 3.75}
NO_CACHE_WRITE = {k: v for k, v in RATES.items() if k != "cache_write_usd_per_mtok"}
NO_CACHE = {"input_usd_per_mtok": 3, "output_usd_per_mtok": 15}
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


def worktree():
    global count
    count += 1
    path = os.path.join(tmp, "wt%d" % count)
    subprocess.run(["git", "init", "-q", path], check=True)
    subprocess.run(["git", "-C", path, "commit", "-q", "--allow-empty", "-m", "base"], check=True)
    return path


WT = worktree()


def request(tp, **extra):
    global count
    count += 1
    state = os.path.join(tmp, "state", str(count))
    os.makedirs(state)
    req = {"target": tp[0], "provider": tp[1], "state_dir": state, "prompt": "PROMPT-C06", "system_prompt": "SYSTEM-C06",
           "plugin": PLUGIN, "kind": "issue", "guard": None, "worktree": WT}
    req.update(extra)
    return req


def claude(rates=None):
    """claude-opus at effort high: the subscription target, or a metered one of pool meter with the rate card."""
    changes = {"effort": "high"}
    if rates is not None:
        changes.update(billing=types.MappingProxyType(dict(rates)), pool="meter", subscription=None)
    target = dataclasses.replace(SNAP.targets["claude-opus"], **changes)
    return target, dataclasses.replace(SNAP.providers[target.provider], headers=())


def codex(rates):
    target = dataclasses.replace(SNAP.targets["meter-x"], billing=types.MappingProxyType(dict(rates)))
    prov = dataclasses.replace(SNAP.providers["meter"], headers=(), credential=("none", None))
    harness.target_validate(target, prov)
    for m in gc.get_objects():
        if type(m) is type(os) and hasattr(m, "VERIFIED_ENDPOINTS"):
            m.VERIFIED_ENDPOINTS.add((prov.endpoint, target.model, target.effort))
    return target, prov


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


def run(req, lines, rc=0, resume=False):
    stream(lines)
    os.environ["FAKE_RC"] = str(rc)
    if resume:
        with open(os.path.join(req["state_dir"], "launch.json")) as f:
            conversation = json.load(f)["conversation_id"]
        sid = next(e["session"] for e in harness.target_events(req["state_dir"]) if e["type"] == "start")
        req = dict(req, session_id=sid, conversation_id=conversation)
    with raw_stream(req["state_dir"]):
        got = (harness.target_resume if resume else harness.target_start)(req)
    eq(got, rc, "exit code")
    return req


def usage(i, o, cr, cw):
    return {"input_tokens": i, "output_tokens": o, "cache_read_input_tokens": cr, "cache_creation_input_tokens": cw}


def model(i, o, cr, cw):
    return {"inputTokens": i, "outputTokens": o, "cacheReadInputTokens": cr, "cacheCreationInputTokens": cw}


def result_line(uuid, totals=None, cost=None, turn=(7, 7, 7, 7), failed=False):
    """A result line: `usage` is its own turn cycle only; modelUsage and total_cost_usd are cumulative."""
    out = {"type": "result", "subtype": "error_during_execution" if failed else "success", "result": "done",
           "is_error": failed, "uuid": uuid, "session_id": "sess-c06", "usage": usage(*turn)}
    if totals is not None:
        out["modelUsage"] = totals
    if cost is not None:
        out["total_cost_usd"] = cost
    return out


def claude_lines(*results):
    return [{"type": "system", "subtype": "init", "session_id": "sess-c06"},
            {"type": "assistant", "message": {"content": [{"type": "text", "text": "working"}]}}] + list(results)


def one(totals, cost=None, **kw):
    return claude_lines(result_line("r1", {"claude-opus-5": totals}, cost, **kw))


def codex_lines(*usages):
    return [{"type": "thread.started", "thread_id": CODEX_SID}, {"type": "turn.started"}] + [
        {"type": "turn.completed", "usage": {"input_tokens": i, "cached_input_tokens": c, "output_tokens": o}}
        for i, c, o in usages]


def launch_of(req):
    with open(os.path.join(req["state_dir"], "launch.json")) as f:
        return json.load(f)


def attempts_of(req):
    with open(os.path.join(req["state_dir"], "target.attempts")) as f:
        return [json.loads(x) for x in f]


def bill(req, n=1):
    got = harness.target_billing(req["state_dir"])
    eq(len(got), n, "records")
    for r in got:
        eq(sorted(r), sorted(KEYS), "record keys")
    return got


def toks(*values):
    return dict(zip(BUCKETS, values))


def priced(rec, usd, tokens):
    eq((rec["billing"], rec["basis"], rec["usd"], rec["reason"]), ("metered", "target-priced", usd, None),
       "(billing, basis, usd, reason)")
    eq(rec["tokens"], tokens, "tokens")


def unknown(rec, tokens=None):
    eq((rec["billing"], rec["basis"], rec["usd"]), ("metered", "unknown", None), "(billing, basis, usd)")
    assert isinstance(rec["reason"], str) and rec["reason"].strip(), "no reason: %r" % rec["reason"]
    if tokens is not None:
        eq(rec["tokens"], tokens, "tokens")
        assert all(type(rec["tokens"][k]) is type(tokens[k]) for k in BUCKETS), "token types: %r" % rec["tokens"]


def money(got, want, what):
    assert isinstance(got, str), "%s: not a decimal string: %r" % (what, got)
    eq(Decimal(got), Decimal(want), what)


# --- priced amounts ----------------------------------------------------------------------------------------------------

def ordinary_and_cached():
    # two models summed: input 1000+100, output 200+10, cache_read 3000, cache_write 400
    # 1100*3 + 210*15 + 3000*0.3 + 400*3.75 = 3300 + 3150 + 900 + 1500 = 8850 -> 0.00885
    lines = claude_lines(result_line("r1", {"claude-opus-5": model(1000, 200, 3000, 400),
                                            "claude-haiku-5": model(100, 10, 0, 0)}, 0.5))
    req = run(request(claude(RATES), target_name="meter-claude", unknown_usd=2.5), lines)
    rec = bill(req)[0]
    priced(rec, "0.00885", toks(1100, 210, 3000, 400))
    eq(rec["attempt"], launch_of(req)["conversation_id"] + ":1", "attempt")
    eq((rec["target"], rec["pool"], rec["subscription"]), ("meter-claude", "meter", None), "(target, pool, subscription)")
    eq(rec["rates"], RATES, "rates")
    money(rec["provider_usd"], "0.5", "provider_usd")
    eq((rec["unknown_usd"], rec["ended"]), (2.5, True), "(unknown_usd, ended)")
    got = harness.target_result(req["state_dir"])
    eq(got["tokens"], toks(1100, 210, 3000, 400), "result tokens")
    eq(got["missing"], [], "result missing")
    eq(got["billing"], rec, "result billing")


def repeated_results():
    # three result lines of one attempt, cumulative: the last total counts once
    # 1000*3 + 200*15 + 3000*0.3 + 400*3.75 = 8400 -> 0.0084
    full = {"claude-opus-5": model(1000, 200, 3000, 400)}
    lines = claude_lines(result_line("r1", {"claude-opus-5": model(600, 100, 1000, 400)}, 0.3),
                         result_line("r2", full, 0.5), result_line("r3", full, 0.5))
    req = run(request(claude(RATES)), lines)
    rec = bill(req)[0]
    priced(rec, "0.0084", toks(1000, 200, 3000, 400))
    money(rec["provider_usd"], "0.5", "provider_usd")


def repeated_without_model_usage():
    # no modelUsage: `usage` summed over the distinct result lines, r1 repeated: 150, 30, 100, 4
    # 150*3 + 30*15 + 100*0.3 + 4*3.75 = 450 + 450 + 30 + 15 = 945 -> 0.000945
    r1 = result_line("r1", turn=(100, 20, 30, 4), cost=0.1)
    lines = claude_lines(r1, r1, result_line("r2", turn=(50, 10, 70, 0), cost=0.2))
    req = run(request(claude(RATES)), lines)
    priced(bill(req)[0], "0.000945", toks(150, 30, 100, 4))
    money(bill(req)[0]["provider_usd"], "0.2", "provider_usd")


def two_attempts(second_totals, second_cost):
    req = run(request(claude(RATES)), one(model(1000, 200, 3000, 400), 0.5))
    run(req, claude_lines(result_line("r2", {"claude-opus-5": second_totals}, second_cost)), resume=True)
    return req


def resumed_cumulative():
    # attempt 2 totals include attempt 1: its own are 500, 100, 2000, 100
    # 500*3 + 100*15 + 2000*0.3 + 100*3.75 = 1500 + 1500 + 600 + 375 = 3975 -> 0.003975
    req = two_attempts(model(1500, 300, 5000, 500), 0.9)
    first, second = bill(req, 2)
    conversation = launch_of(req)["conversation_id"]
    eq([first["attempt"], second["attempt"]], [conversation + ":1", conversation + ":2"], "attempts")
    priced(first, "0.0084", toks(1000, 200, 3000, 400))
    priced(second, "0.003975", toks(500, 100, 2000, 100))
    money(second["provider_usd"], "0.4", "provider_usd of attempt 2")
    got = harness.target_result(req["state_dir"])
    eq(got["tokens"], toks(500, 100, 2000, 100), "result tokens of the current attempt")
    eq(got["billing"], second, "result billing")


def restarted_counter():
    # attempt 2 totals are below attempt 1's: the counter restarted, its own total is billed: 100*3 + 10*15 = 450
    first, second = bill(two_attempts(model(100, 10, 0, 0), 0.01), 2)
    priced(first, "0.0084", toks(1000, 200, 3000, 400))
    priced(second, "0.00045", toks(100, 10, 0, 0))


def partial_failed():
    # 2000*3 + 100*15 = 7500 -> 0.0075
    req = run(request(claude(RATES)), one(model(2000, 100, 0, 0), 0.02, failed=True), rc=1)
    rec = bill(req)[0]
    priced(rec, "0.0075", toks(2000, 100, 0, 0))
    eq(rec["ended"], True, "ended")


def idempotent():
    req = two_attempts(model(1500, 300, 5000, 500), 0.9)

    def files():
        out = {}
        for name in ("launch.json", "session.jsonl", "target.attempts", "target.pos", "session.rc"):
            with open(os.path.join(req["state_dir"], name), "rb") as f:
                out[name] = f.read()
        return out
    before = files()
    once = harness.target_billing(req["state_dir"])
    eq(len(once), 2, "records")
    eq(harness.target_billing(req["state_dir"]), once, "a second call")
    eq(files(), before, "the state folder's files after target_billing")


def replaced_log():
    req = two_attempts(model(1500, 300, 5000, 500), 0.9)
    open(os.path.join(req["state_dir"], "session.jsonl"), "w").close()
    for rec in bill(req, 2):
        unknown(rec)


# --- unknown, never zero -----------------------------------------------------------------------------------------------

def no_result():
    req = run(request(claude(RATES), unknown_usd=2.5), claude_lines(), rc=1)
    rec = bill(req)[0]
    unknown(rec, toks(None, None, None, None))
    eq((rec["ended"], rec["unknown_usd"], rec["provider_usd"]), (False, 2.5, None), "(ended, unknown_usd, provider_usd)")


def bad_count(totals, tokens):
    req = run(request(claude(RATES)), one(totals, 0.1))
    unknown(bill(req)[0], tokens)


def without(key):
    out = model(1000, 200, 3000, 400)
    del out[key]
    return out


def rate_and_counts(rates, totals, usd):
    req = run(request(claude(rates)), one(totals, 0.1))
    rec = bill(req)[0]
    if usd is None:
        unknown(rec)
    else:
        eq((rec["basis"], rec["usd"], rec["reason"]), ("target-priced", usd, None), "(basis, usd, reason)")


# --- subscription, snapshot, codex -------------------------------------------------------------------------------------

def subscription_basis():
    req = run(request(claude()), one(model(1000, 200, 3000, 400), 0.5))
    doc = launch_of(req)
    eq((doc.get("billing"), doc.get("target_name", "absent"), doc.get("unknown_usd")), ("subscription", None, 1.0),
       "launch (billing, target_name, unknown_usd)")
    rec = bill(req)[0]
    eq((rec["billing"], rec["basis"], rec["usd"], rec["rates"]), ("subscription", "subscription", None, None),
       "(billing, basis, usd, rates)")
    eq((rec["target"], rec["pool"], rec["subscription"]), ("claude/claude-opus-5 high", "claude", "claude"),
       "(target, pool, subscription)")
    eq(rec["tokens"], toks(1000, 200, 3000, 400), "tokens")
    eq(rec["unknown_usd"], 1.0, "unknown_usd")


def snapshot_kept():
    req = run(request(claude(RATES), target_name="meter-claude", unknown_usd=2.5), one(model(1000, 200, 3000, 400), 0.5))
    with open(os.path.join(req["state_dir"], "launch.json"), "rb") as f:
        before = f.read()
    doc = json.loads(before)
    eq((doc.get("billing"), doc.get("target_name"), doc.get("unknown_usd")), (RATES, "meter-claude", 2.5),
       "launch (billing, target_name, unknown_usd)")
    size = os.path.getsize(os.path.join(req["state_dir"], "session.jsonl"))
    edited = {k: v * 10 for k, v in RATES.items()}
    again = dict(req, target=claude(edited)[0], unknown_usd=9.0)
    run(again, claude_lines(result_line("r2", {"claude-opus-5": model(1500, 300, 5000, 500)}, 0.9)), resume=True)
    with open(os.path.join(req["state_dir"], "launch.json"), "rb") as f:
        eq(f.read(), before, "launch.json after the resume")
    lines = attempts_of(req)
    eq([(x["offset"], x["billing"], x["target_name"], x["pool"], x["subscription"], x["unknown_usd"]) for x in lines],
       [(0, RATES, "meter-claude", "meter", None, 2.5), (size, RATES, "meter-claude", "meter", None, 2.5)],
       "target.attempts")
    conversation = doc["conversation_id"]
    eq([x["attempt"] for x in lines], [conversation + ":1", conversation + ":2"], "attempt ids")
    first, second = bill(req, 2)
    priced(first, "0.0084", toks(1000, 200, 3000, 400))
    priced(second, "0.003975", toks(500, 100, 2000, 100))
    eq((second["rates"], second["unknown_usd"]), (RATES, 2.5), "(rates, unknown_usd)")
    # a later admission takes the edited rates: ten times 0.0084
    later = run(request(claude(edited)), one(model(1000, 200, 3000, 400), 0.5))
    priced(bill(later)[0], "0.084", toks(1000, 200, 3000, 400))


def codex_normalized():
    # the last turn.completed: input 1000 - 400 cached = 600; 600*3 + 50*15 + 400*0.3 = 2670 -> 0.00267
    req = run(request(codex(NO_CACHE_WRITE), target_name="meter-x"), codex_lines((10, 0, 1), (1000, 400, 50)))
    rec = bill(req)[0]
    priced(rec, "0.00267", toks(600, 50, 400, None))
    eq((rec["provider_usd"], rec["ended"]), (None, True), "(provider_usd, ended)")
    got = harness.target_result(req["state_dir"])
    eq((got["tokens"], got["missing"]), (toks(600, 50, 400, None), ["cache_write"]), "result (tokens, missing)")
    eq(got["billing"], rec, "result billing")


def codex_ambiguous():
    req = run(request(codex(NO_CACHE_WRITE)), codex_lines((100, 400, 50)))
    unknown(bill(req)[0], toks(None, 50, None, None))


def codex_write_rate():
    req = run(request(codex(RATES)), codex_lines((1000, 400, 50)))
    unknown(bill(req)[0], toks(600, 50, 400, None))


check("C06-AC-1 ordinary and cached input and output of two models are priced at the rate card", ordinary_and_cached)
check("C06-AC-1 several result lines with cumulative modelUsage are counted once", repeated_results)
check("C06-AC-1 without modelUsage a repeated result line is counted once", repeated_without_model_usage)
check("C06-AC-1 a resume's cumulative totals bill each attempt its own difference", resumed_cumulative)
check("C06-AC-1 a restarted counter bills the attempt's own total, never a negative one", restarted_counter)
check("C06-AC-1 a partial failed run with usage is priced", partial_failed)
check("C06-AC-1 target_billing twice gives equal records and writes nothing", idempotent)
check("C06-AC-1 a replaced log leaves the attempts unknown", replaced_log)
check("C06-AC-1 no result line: unknown with a reason, no count is 0", no_result)
check("C06-AC-1 a missing output count is unknown, not 0",
      lambda: bad_count(without("outputTokens"), toks(1000, None, 3000, 400)))
check("C06-AC-1 an ambiguous (non-integer) input count is unknown",
      lambda: bad_count(model("1000", 200, 3000, 400), toks(None, 200, 3000, 400)))
check("C06-AC-1 a missing cache count that has a rate is unknown",
      lambda: bad_count(without("cacheReadInputTokens"), toks(1000, 200, None, 400)))
check("C06-AC-1 a cache count without a rate is unknown",
      lambda: rate_and_counts(NO_CACHE_WRITE, model(1000, 200, 3000, 400), None))
# 1000*3 + 200*15 = 6000 -> 0.006
check("C06-AC-1 zero cache counts without a rate are priced",
      lambda: rate_and_counts(NO_CACHE, model(1000, 200, 0, 0), "0.006"))
check("C06-AC-1 an absent cache count without a rate is priced",
      lambda: rate_and_counts(NO_CACHE, {"inputTokens": 1000, "outputTokens": 200}, "0.006"))
check("C06-AC-1 a subscription target has the subscription basis and no amount", subscription_basis)
check("C06-AC-2 the launch's price snapshot holds after the rates are edited and the session resumed", snapshot_kept)
check("C06-AC-1 codex: cached input is split from input and priced apart", codex_normalized)
check("C06-AC-1 codex: more cached input than input is unknown", codex_ambiguous)
check("C06-AC-1 codex: an unreported cache write that has a rate is unknown", codex_write_rate)


# --- an unfinished turn, and when the attempt is recorded --------------------------------------------------------------

INIT = {"type": "system", "subtype": "init", "session_id": "sess-c06"}
ASSISTANT = {"type": "assistant", "message": {"content": [{"type": "text", "text": "more work"}]}}


def left_unknown(lines, rc=1):
    req = run(request(claude(RATES), unknown_usd=2.5), lines, rc=rc)
    rec = bill(req)[0]
    unknown(rec)
    eq((rec["ended"], rec["unknown_usd"]), (True, 2.5), "(ended, unknown_usd)")


def work_after_result(*tail):
    left_unknown(one(model(1000, 200, 3000, 400), 0.5) + list(tail))


def last_result_without_model_usage():
    left_unknown(claude_lines(result_line("r1", {"claude-opus-5": model(1000, 200, 3000, 400)}, 0.5),
                              result_line("r2", turn=(50, 10, 70, 0), cost=0.6)), rc=0)


def other_lines_after_result():
    tail = [{"type": "user", "message": {"content": [{"type": "tool_result", "content": "ok"}]}},
            {"type": "rate_limit_event", "rate_limit_info": {"status": "allowed"}},
            {"type": "system", "subtype": "task_notification", "session_id": "sess-c06"}]
    req = run(request(claude(RATES)), one(model(1000, 200, 3000, 400), 0.5) + tail)
    priced(bill(req)[0], "0.0084", toks(1000, 200, 3000, 400))


# A CLI that first copies the session's target.attempts as it is while the CLI runs, then answers as the fakes above do.
PEEK = os.path.join(tmp, "peek")
os.makedirs(PEEK)
for cli in ("claude", "codex"):
    with open(os.path.join(PEEK, cli), "w") as f:
        f.write('#!/bin/sh\nif [ "${1:-} ${2:-}" != "features list" ]; then\n'
                '\tcat "$FAKE_ATTEMPTS" >"$FAKE_SEEN" 2>/dev/null || : >"$FAKE_SEEN"\nfi\n'
                'exec "%s" "$@"\n' % os.path.join(tmp, "bin", cli))
    os.chmod(os.path.join(PEEK, cli), 0o755)


@contextlib.contextmanager
def peeking(state):
    saved = os.environ["PATH"]
    seen = os.path.join(state, "seen")
    os.environ.update(PATH=PEEK + os.pathsep + saved, FAKE_ATTEMPTS=os.path.join(state, "target.attempts"),
                      FAKE_SEEN=seen)
    try:
        yield seen
    finally:
        os.environ["PATH"] = saved
        del os.environ["FAKE_ATTEMPTS"], os.environ["FAKE_SEEN"]


def recorded_before_cli(target, lines):
    req = request(target)
    with peeking(req["state_dir"]) as seen:
        for n, resume in ((1, False), (2, True)):
            run(req, lines, resume=resume)
            with open(seen) as f:
                got = [json.loads(x)["attempt"] for x in f]
            conversation = launch_of(req)["conversation_id"]
            eq(got, ["%s:%d" % (conversation, i) for i in range(1, n + 1)], "target.attempts while the CLI runs")


def refused_not_recorded(target):
    tp = (target[0], dataclasses.replace(target[1], credential=("env", "C06_ABSENT_CREDENTIAL")))
    req = request(tp)
    with peeking(req["state_dir"]) as seen:
        try:
            run(req, [])
        except harness.TargetError:
            pass
        else:
            raise AssertionError("the start was not refused")
        assert not os.path.exists(seen), "the CLI ran"
    assert not os.path.exists(os.path.join(req["state_dir"], "target.attempts")), "the refused start left a record"


check("C06-AC-1 an assistant line after the last result (a cut turn) leaves spend unknown",
      lambda: work_after_result(ASSISTANT))
check("C06-AC-1 a new turn's init line after the last result leaves spend unknown", lambda: work_after_result(INIT))
check("C06-AC-1 a last result without modelUsage after one that has it leaves spend unknown",
      last_result_without_model_usage)
check("C06-AC-1 user, rate limit and task notification lines after the last result stay priced",
      other_lines_after_result)
check("C06-AC-1 claude-code: the attempt is recorded before the CLI runs",
      lambda: recorded_before_cli(claude(RATES), one(model(1000, 200, 3000, 400), 0.5)))
check("C06-AC-1 codex: the attempt is recorded before the CLI runs",
      lambda: recorded_before_cli(codex(NO_CACHE_WRITE), codex_lines((1000, 400, 50))))
check("C06-AC-1 claude-code: a start refused before the CLI leaves no attempt record",
      lambda: refused_not_recorded(claude(RATES)))
check("C06-AC-1 codex: a start refused before the CLI leaves no attempt record",
      lambda: refused_not_recorded(codex(NO_CACHE_WRITE)))

# --- a resume's cumulative codex totals, separate conversations in one log, codex cache writes ---------------------------

OTHER_SID = "0197ffff-0000-7000-8000-000000000002"


def codex_thread(*usages, thread=CODEX_SID):
    """usages: (input, cached, output) or (input, cached, output, cache_write) thread totals."""
    keys = ("input_tokens", "cached_input_tokens", "output_tokens", "cache_write_input_tokens")
    return [{"type": "thread.started", "thread_id": thread}, {"type": "turn.started"}] + [
        {"type": "turn.completed", "usage": dict(zip(keys, u))} for u in usages]


def codex_resumed(first_lines, second_lines, rates=NO_CACHE_WRITE):
    req = run(request(codex(rates)), first_lines)
    run(req, second_lines, resume=True)
    return req


def codex_resume_difference():
    # attempt 1: 600 input, 50 output, 400 cache_read: 600*3 + 50*15 + 400*0.3 = 2670 -> 0.00267
    # attempt 2: the thread totals 3000/1300/110 minus 1000/400/50 = 2000/900/60, so input 1100, output 60, cache_read 900:
    # 1100*3 + 60*15 + 900*0.3 = 3300 + 900 + 270 = 4470 -> 0.00447 (its earlier turn.completed counts once)
    req = codex_resumed(codex_thread((10, 0, 1), (1000, 400, 50)),
                        codex_thread((2000, 800, 80), (3000, 1300, 110)))
    first, second = bill(req, 2)
    priced(first, "0.00267", toks(600, 50, 400, None))
    priced(second, "0.00447", toks(1100, 60, 900, None))
    eq(second["provider_usd"], None, "provider_usd")
    got = harness.target_result(req["state_dir"])
    eq(got["tokens"], toks(1100, 60, 900, None), "result tokens of the current attempt")
    eq(got["billing"], second, "result billing")


def codex_restarted(totals, usd, tokens):
    first, second = bill(codex_resumed(codex_thread((1000, 400, 50)), codex_thread(totals)), 2)
    priced(first, "0.00267", toks(600, 50, 400, None))
    priced(second, usd, tokens)


def two_conversations(tp, first_lines, second_lines):
    """Two starts in one state folder, the raw log appended: the second conversation's record."""
    req = run(request(tp), first_lines)
    before = os.path.getsize(os.path.join(req["state_dir"], "session.jsonl"))
    run(req, second_lines)
    eq([x["offset"] for x in attempts_of(req)], [0, before], "attempt offsets")
    assert before > 0, "the first conversation left no log"
    return bill(req, 2)[1]


def claude_other_conversation():
    # 1500*3 + 300*15 + 5000*0.3 + 500*3.75 = 4500 + 4500 + 1500 + 1875 = 12375 -> 0.012375
    second = claude_lines(result_line("r2", {"claude-opus-5": model(1500, 300, 5000, 500)}, 0.9))
    for line in second:
        if "session_id" in line:
            line["session_id"] = "sess-c06-other"
    rec = two_conversations(claude(RATES), one(model(1000, 200, 3000, 400), 0.5), second)
    priced(rec, "0.012375", toks(1500, 300, 5000, 500))
    money(rec["provider_usd"], "0.9", "provider_usd")


def codex_other_conversation():
    # 1200*3 + 100*15 + 800*0.3 = 3600 + 1500 + 240 = 5340 -> 0.00534
    rec = two_conversations(codex(NO_CACHE_WRITE), codex_thread((1000, 400, 50)),
                            codex_thread((2000, 800, 100), thread=OTHER_SID))
    priced(rec, "0.00534", toks(1200, 100, 800, None))


def codex_cache_write():
    # input 1000 - 400 cached - 100 written = 500; 500*3 + 50*15 + 400*0.3 + 100*3.75 = 2745 -> 0.002745
    req = run(request(codex(RATES)), codex_thread((1000, 400, 50, 100)))
    priced(bill(req)[0], "0.002745", toks(500, 50, 400, 100))
    got = harness.target_result(req["state_dir"])
    eq((got["tokens"], got["missing"]), (toks(500, 50, 400, 100), []), "result (tokens, missing)")


def codex_cache_write_ambiguous():
    req = run(request(codex(RATES)), codex_thread((500, 400, 50, 200)))
    unknown(bill(req)[0], toks(None, 50, None, None))


def codex_cache_write_resumed():
    # thread totals 3000/1300/110/300 minus 1000/400/50/100: input 2000 - 900 - 200 = 900, output 60, read 900, write 200
    # 900*3 + 60*15 + 900*0.3 + 200*3.75 = 2700 + 900 + 270 + 750 = 4620 -> 0.00462
    req = codex_resumed(codex_thread((1000, 400, 50, 100)), codex_thread((3000, 1300, 110, 300)), rates=RATES)
    priced(bill(req, 2)[1], "0.00462", toks(900, 60, 900, 200))


check("C06-AC-1 codex: a resumed attempt is billed the thread totals' difference", codex_resume_difference)
# 100*3 + 5*15 = 375 -> 0.000375
check("C06-AC-1 codex: a restarted counter bills the attempt's own total",
      lambda: codex_restarted((100, 0, 5), "0.000375", toks(100, 5, 0, None)))
# only output went down: 2000*3 + 10*15 = 6150 -> 0.00615
check("C06-AC-1 codex: one negative bucket bills the attempt's own total in every bucket",
      lambda: codex_restarted((2000, 0, 10), "0.00615", toks(2000, 10, 0, None)))
check("C06-AC-1 claude-code: a fresh conversation in the same log subtracts nothing from the other one",
      claude_other_conversation)
check("C06-AC-1 codex: a fresh conversation in the same log subtracts nothing from the other one",
      codex_other_conversation)
check("C06-AC-1 codex: reported cache writes are their own bucket, priced apart from input", codex_cache_write)
check("C06-AC-1 codex: more cached and written input than input is unknown", codex_cache_write_ambiguous)
check("C06-AC-1 codex: a resumed attempt's cache writes are the totals' difference", codex_cache_write_resumed)

sys.exit(1 if fails else 0)
PY

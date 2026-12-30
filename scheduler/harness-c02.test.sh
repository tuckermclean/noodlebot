#!/bin/sh
# C02 dispatch-usage: `harness.py dispatches <state-dir>` (and harness.dispatches) with the Claude Code backend over the
# hand-written raw logs and subagent transcripts of testdata/harness/c02/, and with the fake harness; the list-price
# table against the numbers of a recorded `result` line (c02/result-line.json, numbers only). Covers C02-AC-1 to AC-6
# (the README line of AC-6 is a grep here, its wording is by review). Every missing piece is a FAIL line of its own and
# the file runs to its end whatever is missing. All scratch files are under $tmp.
#
# The fixtures (times 2026-12-09T15:..Z; the dispatch's own line is its start):
#   c02/main (session sess-main, cwd /work/c02.d, transcripts under c02/config/projects/-work-c02-d/sess-main/subagents/)
#     toolu_t1 tester, no override, foreground: 15:00:00, result 15:01:30 -> wall 90 s; claude-sonnet-5-5 over messages
#       msg_t1 (3 lines in the transcript) and msg_t2 (3): in 110, out 80, cache read 3000, cache write 200; cost 0.00182.
#       The raw log repeats each message per content block and has output_tokens far too low (8, 20).
#     toolu_i1 implementer 1, model "haiku" effort "max", background (task_started, async_launched result, task_notification
#       15:05:00): 15:02:00 -> wall 180 s; claude-haiku-5-5, not in the price table: in 12, out 300, cr 1100, cw 300, cost null.
#     toolu_i2 implementer 2, model "opus" effort "max", foreground, its lines interleaved with i1's: 15:03:30, result
#       15:05:00, the transcript's last message 15:05:05 -> ended 15:05:05, wall 95 s; messages on claude-sonnet-5-5 (out 10)
#       then claude-opus-5-5 (out 1000): model opus, models [sonnet, opus]; in 27, out 1010, cr 11100, cw 1000 (600 5m + 400
#       1h); cost 0.028578. The session's own model (init line) is claude-sonnet-5-5, not the one that ran.
#     toolu_r1 reviewer, no override: 15:06:00, result 15:06:20 -> wall 20 s; claude-opus-5-5: in 8, out 70, cr 900, cw 0
#       (recorded as 0); cost 0.001612.
#     the main thread's own messages (usage 1000/777/50000) are in the raw log and never counted.
#   c02/edge (session sess-edge, cwd /work/edge)
#     toolu_e1: a transcript whose second message has no output_tokens: in 30, out null, cr 300, cw 50, cost null; wall 30 s.
#     toolu_e2: a dispatch line only (no result, no message, no agent id): every count and the cost, model, ended and wall_s
#       null, models [].
#     toolu_e3: no transcript: the raw log's messages msg_f1, msg_f2 (each in two lines; a main-thread line between) give
#       in 8, cr 80, cw 4; out null, cost null; wall 40 s.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/harness/c02
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset SCHED_HARNESS SCHED_PROFILE FAKE_HARNESS_LOG FAKE_HARNESS_SCRIPT FAKE_HARNESS_RESUME_SCRIPT FAKE_HARNESS_RC \
	FAKE_HARNESS_RESUME_RC FAKE_HARNESS_CAPS FAKE_HARNESS_PREFLIGHT FAKE_HARNESS_SMALL FAKE_HARNESS_SMALL_SCRIPT \
	FAKE_HARNESS_SMALL_RC CLAUDE_CONFIG_DIR

ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; tail -n 3 "$tmp/ck.out" | sed 's/^/    /'; fi; }

# The checker: py <check> <output file>; each check names one criterion's claim and exits non-zero when it does not hold.
cat >"$tmp/chk.py" <<'PY'
import json
import sys

KEYS = {"id", "label", "agent", "model_asked", "effort_asked", "model", "models", "input_tokens", "output_tokens",
        "cache_read_tokens", "cache_write_tokens", "cost_usd", "started", "ended", "wall_s"}
COUNTS = ("input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens")
S, O, H = "claude-sonnet-5-5", "claude-opus-5-5", "claude-haiku-5-5"


def load(path):
    with open(path) as f:
        return [json.loads(l) for l in f if l.strip()]


def near(a, b):
    return isinstance(a, (int, float)) and not isinstance(a, bool) and abs(a - b) < 1e-9


def counts(d, i, o, cr, cw):
    got = tuple(d[k] for k in COUNTS)
    assert got == (i, o, cr, cw), "counts %r, want %r" % (got, (i, o, cr, cw))


def wall(d, s):
    assert near(d["wall_s"], s), "wall_s %r, want %r" % (d["wall_s"], s)


def at(d, k, prefix):
    assert isinstance(d[k], str) and d[k].startswith(prefix), "%s %r, want it to start %r" % (k, d[k], prefix)


def main(check, path):
    L = load(path)
    t1, i1, i2, r1 = (L + [None] * 4)[:4]
    if check == "four":
        assert len(L) == 4, "%d objects, want 4" % len(L)
    elif check == "order":
        got = [(d["id"], d["label"], d["agent"]) for d in L]
        want = [("toolu_t1", "C02 tester RED", "noodlebot-tester"),
                ("toolu_i1", "C02 implementer attempt 1", "noodlebot-implementer"),
                ("toolu_i2", "C02 implementer attempt 2", "noodlebot-implementer"),
                ("toolu_r1", "C02 reviewer", "noodlebot-reviewer")]
        assert got == want, "%r" % (got,)
    elif check == "keys":
        assert L, "no objects"
        for d in L:
            assert set(d) == KEYS, "keys %r" % (sorted(d),)
    elif check == "model":
        got = [d["model"] for d in L]
        assert got == [S, H, O, O], "%r" % (got,)
    elif check == "models":
        got = [d["models"] for d in L]
        assert got == [[S], [H], [S, O], [O]], "%r" % (got,)
    elif check == "t1-counts":
        counts(t1, 110, 80, 3000, 200)
    elif check == "i1-counts":
        counts(i1, 12, 300, 1100, 300)
    elif check == "i2-counts":
        counts(i2, 27, 1010, 11100, 1000)
    elif check == "r1-counts":
        counts(r1, 8, 70, 900, 0)
    elif check == "cost":
        assert near(t1["cost_usd"], 0.00182), t1["cost_usd"]
        assert near(i2["cost_usd"], 0.028578), i2["cost_usd"]
        assert near(r1["cost_usd"], 0.001612), r1["cost_usd"]
    elif check == "haiku-null-cost":
        assert i1["model"] == H and i1["cost_usd"] is None, "model %r cost %r" % (i1["model"], i1["cost_usd"])
    elif check == "asked":
        assert (t1["model_asked"], t1["effort_asked"]) == (None, None), (t1["model_asked"], t1["effort_asked"])
        assert (r1["model_asked"], r1["effort_asked"]) == (None, None), (r1["model_asked"], r1["effort_asked"])
        assert (i1["model_asked"], i1["effort_asked"]) == ("haiku", "max"), (i1["model_asked"], i1["effort_asked"])
    elif check == "override":
        assert i2["model_asked"] == "opus" and i2["effort_asked"] == "max", (i2["model_asked"], i2["effort_asked"])
        assert i2["model"] == O, i2["model"]
        assert i2["model"] != S   # the session's init model, the default that did not run
    elif check == "wall":
        for d, s in ((t1, 90), (i1, 180), (i2, 95), (r1, 20)):
            wall(d, s)
    elif check == "times":
        at(t1, "started", "2026-12-09T15:00:00")
        at(t1, "ended", "2026-12-09T15:01:30")
        at(i1, "ended", "2026-12-09T15:05:00")   # the task_notification's written_at
        at(i2, "started", "2026-12-09T15:03:30")
        at(i2, "ended", "2026-12-09T15:05:05")   # the transcript's last message is later than the result line
        at(r1, "ended", "2026-12-09T15:06:20")
    # the edge session: e1, e2, e3
    elif check == "edge-three":
        assert [d["id"] for d in L] == ["toolu_e1", "toolu_e2", "toolu_e3"], [d["id"] for d in L]
        for d in L:
            assert set(d) == KEYS, "keys %r" % (sorted(d),)
    elif check == "e1":
        d = L[0]
        counts(d, 30, None, 300, 50)
        assert d["cost_usd"] is None and d["model"] == S, (d["cost_usd"], d["model"])
        wall(d, 30)
    elif check == "e2":
        d = L[1]
        assert (d["label"], d["agent"]) == ("C02 pending", "noodlebot-reviewer"), (d["label"], d["agent"])
        counts(d, None, None, None, None)
        assert d["cost_usd"] is None and d["model"] is None and d["models"] == [], (d["cost_usd"], d["model"], d["models"])
        assert d["ended"] is None and d["wall_s"] is None, (d["ended"], d["wall_s"])
        at(d, "started", "2026-12-09T15:21:00")
    elif check == "e3":
        d = L[2]
        counts(d, 8, None, 80, 4)
        assert d["cost_usd"] is None and d["model"] == S, (d["cost_usd"], d["model"])
        wall(d, 40)
    elif check == "no-zero":
        assert len(L) == 3, "%d objects, want 3" % len(L)
        for d in L:
            for k in COUNTS + ("cost_usd",):
                assert d[k] != 0 or d[k] is None, "%s of %s is %r" % (k, d["id"], d[k])
    elif check == "fake-two":
        assert len(L) == 2, "%d objects, want 2" % len(L)
        for d in L:
            assert set(d) == KEYS, "keys %r" % (sorted(d),)
    elif check == "fake-values":
        a, b = L
        assert a == {"id": "fk1", "label": "fake tester", "agent": "noodlebot-tester", "model_asked": None,
                     "effort_asked": None, "model": "fake-model", "models": ["fake-model"], "input_tokens": 11,
                     "output_tokens": 22, "cache_read_tokens": 33, "cache_write_tokens": 44, "cost_usd": 0.5,
                     "started": "2026-12-09T15:00:00Z", "ended": "2026-12-09T15:00:09Z", "wall_s": 9}, a
        assert (b["id"], b["label"], b["agent"], b["model_asked"]) == ("fk2", "fake impl", "noodlebot-implementer", "opus"), b
        for k in KEYS - {"id", "label", "agent", "model_asked"}:
            assert b[k] is None, "missing key %s is %r, want null" % (k, b[k])
    else:
        raise SystemExit("unknown check " + check)


main(sys.argv[1], sys.argv[2])
PY
py() { python3 -I "$tmp/chk.py" "$1" "$2"; }

cfg=$fx/config
mkdir -p "$tmp/nolog" "$tmp/fakestate" "$tmp/wt"
# disp <out> <state dir>: the Claude Code backend's CLI, its stdout in <out>, its exit code in <out>.rc
disp() { CLAUDE_CONFIG_DIR=$cfg SCHED_HARNESS=claude-code python3 -I "$src/harness.py" dispatches "$2" >"$1" 2>"$1.err"; echo $? >"$1.rc"; }
disp "$tmp/main" "$fx/main"
disp "$tmp/edge" "$fx/edge"
disp "$tmp/empty" "$fx/empty"
disp "$tmp/nolog.out" "$tmp/nolog"
rc_zero() { [ "$(cat "$1.rc")" = 0 ]; }
no_output() { rc_zero "$1" && [ ! -s "$1" ]; }

# --- C02-AC-1: four objects in order, every key, label and agent, model; an empty and a missing log
ck "C02-AC-1 main log: exit 0" rc_zero "$tmp/main"
ck "C02-AC-1 main log: four objects" py four "$tmp/main"
ck "C02-AC-1 dispatch order, id, label and agent of each" py order "$tmp/main"
ck "C02-AC-1 every key of change 1, no other" py keys "$tmp/main"
ck "C02-AC-1 model: the model ID of each dispatch's messages" py model "$tmp/main"
ck "C02-AC-1 models: every model ID in order of first use" py models "$tmp/main"
ck "C02-AC-1 an empty log prints nothing and exits 0" no_output "$tmp/empty"
ck "C02-AC-1 a missing log prints nothing and exits 0" no_output "$tmp/nolog.out"

# --- C02-AC-2: the sums over distinct messages, not lines; main thread and other dispatches not counted
ck "C02-AC-2 tester: counts are the sums over distinct transcript messages" py t1-counts "$tmp/main"
ck "C02-AC-2 implementer 1: counts" py i1-counts "$tmp/main"
ck "C02-AC-2 implementer 2 (lines interleaved with another's): counts" py i2-counts "$tmp/main"
ck "C02-AC-2 reviewer: counts" py r1-counts "$tmp/main"
ck "C02-AC-2 no transcript: the raw log's messages once each, no main-thread line counted" py e3 "$tmp/edge"

# --- C02-AC-3: unknown counts are null, never 0
ck "C02-AC-3 a message without output_tokens: output and cost null, other counts summed" py e1 "$tmp/edge"
ck "C02-AC-3 a dispatch with no message: every count, cost, model null, models empty" py e2 "$tmp/edge"
ck "C02-AC-3 no count or cost of the edge fixture is 0" py no-zero "$tmp/edge"
ck "C02-AC-3 edge log: three objects with every key" py edge-three "$tmp/edge"

# --- C02-AC-4: the price table against a recorded result line; a model it lacks
cat >"$tmp/price.py" <<'PY'
import importlib.util
import json
import sys

spec = importlib.util.spec_from_file_location("claude_code_c02", sys.argv[1])
cc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cc)
if sys.argv[3] == "date":
    assert cc.PRICES_DATE == "2026-12-08", cc.PRICES_DATE
    sys.exit(0)
with open(sys.argv[2]) as f:
    usage = json.load(f)["modelUsage"]
model = sys.argv[3]
u = usage[model]
got = cc.price_cost(model, u["inputTokens"], u["outputTokens"], u["cacheReadInputTokens"],
                    u["cacheCreationEphemeral5mInputTokens"], u["cacheCreationEphemeral1hInputTokens"])
if model == "claude-haiku-5-5":
    assert got is None, "haiku is not in the table: price_cost gave %r" % (got,)
else:
    assert got is not None and abs(got - u["costUSD"]) <= 0.01 * u["costUSD"], "%r vs costUSD %r" % (got, u["costUSD"])
PY
price() { python3 -I "$tmp/price.py" "$src/harnesses/claude_code.py" "$fx/result-line.json" "$1"; }
ck "C02-AC-4 PRICES_DATE is 2026-12-08" price date
ck "C02-AC-4 opus: table cost within 1% of the result line's costUSD" price claude-opus-5-5
ck "C02-AC-4 sonnet: table cost within 1% of the result line's costUSD" price claude-sonnet-5-5
ck "C02-AC-4 haiku: not in the table, price_cost is None" price claude-haiku-5-5
ck "C02-AC-4 dispatch costs are the table's (tester, implementer 2 on two models, reviewer)" py cost "$tmp/main"
ck "C02-AC-4 a dispatch on a model the table lacks: cost null, token counts kept" py haiku-null-cost "$tmp/main"

# --- C02-AC-5: model asked, model that ran, times
ck "C02-AC-5 no override: model_asked null; an override: model_asked and effort_asked as set" py asked "$tmp/main"
ck "C02-AC-5 the override dispatch: model_asked opus, model the one its messages name, not the default" py override "$tmp/main"
ck "C02-AC-5 wall_s: 90, 180 (background: the task_notification), 95 (a later message), 20" py wall "$tmp/main"
ck "C02-AC-5 started and ended are the UTC times of the lines (ISO 8601)" py times "$tmp/main"
ck "C02-AC-5 no result and no message: ended and wall_s null" py e2 "$tmp/edge"

# --- C02-AC-6: the fake harness, harness.dispatches equal to the CLI, the README
cat >"$tmp/fake.script" <<'EOF'
{"type":"start","session":"s-fake","t":"2026-12-09T15:00:00.000Z"}
{"type":"dispatch","t":"2026-12-09T15:00:00.000Z","id":"fk1","label":"fake tester","agent":"noodlebot-tester","model_asked":null,"effort_asked":null,"model":"fake-model","models":["fake-model"],"input_tokens":11,"output_tokens":22,"cache_read_tokens":33,"cache_write_tokens":44,"cost_usd":0.5,"started":"2026-12-09T15:00:00Z","ended":"2026-12-09T15:00:09Z","wall_s":9}
{"type":"tool","t":null,"id":"toolu_f","name":"Bash","text":"ls","label":"ls","subagent":false,"background":false,"delay":null,"desc":null}
{"type":"dispatch","t":"2026-12-09T15:01:00.000Z","id":"fk2","label":"fake impl","agent":"noodlebot-implementer","model_asked":"opus"}
{"type":"result","t":null,"subtype":"success","text":"done","cost":0.1,"turns":1,"limit":false}
EOF
printf '%s\n' fake >"$tmp/fakestate/harness"   # run-session.sh records the backend name here
printf 'sys\n' >"$tmp/sys.md"
SCHED_HARNESS=fake FAKE_HARNESS_SCRIPT=$tmp/fake.script python3 -I "$src/harness.py" start "$tmp/wt" "$tmp/fakestate" p "$tmp/sys.md" "$tmp/wt" >"$tmp/fake.raw" 2>&1
SCHED_HARNESS=fake python3 -I "$src/harness.py" dispatches "$tmp/fakestate" >"$tmp/fake.out" 2>"$tmp/fake.out.err"; echo $? >"$tmp/fake.out.rc"
ck "C02-AC-6 fake: harness.py dispatches exits 0" rc_zero "$tmp/fake.out"
ck "C02-AC-6 fake: prints the two dispatches of the script, not the other events, with every key" py fake-two "$tmp/fake.out"
ck "C02-AC-6 fake: the script's values; keys the script omits are null" py fake-values "$tmp/fake.out"
# same <backend> <state dir> <CLI output> <number of objects>: harness.dispatches(state_dir) returns the CLI's list
same() {
	CLAUDE_CONFIG_DIR=$cfg SCHED_HARNESS=$1 python3 -I -c '
import json, sys
sys.path.insert(0, sys.argv[1])
import harness
got = harness.dispatches(sys.argv[2])
with open(sys.argv[3]) as f:
    want = [json.loads(l) for l in f if l.strip()]
assert len(want) == int(sys.argv[4]), "the CLI printed %d objects" % len(want)
assert got == want, "%r != %r" % (got, want)
' "$src" "$2" "$3" "$4"
}
ck "C02-AC-6 claude-code: harness.dispatches(dir) equals the CLI's list" same claude-code "$fx/main" "$tmp/main" 4
ck "C02-AC-6 claude-code, edge: harness.dispatches(dir) equals the CLI's list" same claude-code "$fx/edge" "$tmp/edge" 3
ck "C02-AC-6 fake: harness.dispatches(dir) equals the CLI's list" same fake "$tmp/fakestate" "$tmp/fake.out" 2
ck "C02-AC-6 the README names the dispatches operation" grep -q 'dispatches' "$src/harnesses/README.md"


# --- C06-AC-3: the target-priced counterparts of the cost assertions. The main log in a state folder whose launch.json has a
# `billing` key (a target session). The dispatch cost is the target's rates on the dispatch's counts when its model is the
# target's; the list price it replaces is kept as provider_usd. Without the key the folder is historical: as it was.
cat >"$tmp/chk6.py" <<'PY'
import json
import sys

RATES = {"input_usd_per_mtok": 3, "output_usd_per_mtok": 15, "cache_read_usd_per_mtok": 0.3,
         "cache_write_usd_per_mtok": 3.75}


def load(path):
    with open(path) as f:
        return [json.loads(l) for l in f if l.strip()]


def near(a, b):
    return isinstance(a, (int, float)) and not isinstance(a, bool) and abs(a - b) < 1e-9


def launch(folder, billing):
    doc = {"harness": "claude-code", "provider": {"name": "anthropic"}, "model": "claude-sonnet-5-5", "effort": "high",
           "pool": "p1", "subscription": "sub", "conversation_id": "c1"}
    if billing != "-":
        doc.update(billing=RATES if billing == "rates" else json.loads(billing), target_name="t1", unknown_usd=1.0)
    with open(folder + "/launch.json", "w") as f:
        json.dump(doc, f)


def main(check, path):
    L = load(path)
    assert len(L) == 4, "%d objects" % len(L)
    t1, i1, i2, r1 = L
    if check == "priced":
        assert near(t1["cost_usd"], 0.00318), "cost_usd %r, want the target's 0.00318" % t1["cost_usd"]
        b = t1["billing"]
        assert (b["target"], b["basis"], b["reason"], b["rates"]) == ("t1", "target-priced", None, RATES), b
        assert isinstance(b["provider_usd"], str) and near(float(b["provider_usd"]), 0.00182), b["provider_usd"]
    elif check == "other-model":
        for d in (i1, i2, r1):
            b = d["billing"]
            assert d["cost_usd"] is None and b["basis"] == "unknown" and b["reason"], (d["cost_usd"], b)
        assert i1["billing"]["provider_usd"] is None, i1["billing"]
        assert near(float(r1["billing"]["provider_usd"]), 0.001612), r1["billing"]
        assert (i1["input_tokens"], i1["output_tokens"]) == (12, 300), i1
    elif check == "no-rate":
        b = t1["billing"]
        assert t1["cost_usd"] is None and b["basis"] == "unknown" and b["reason"], (t1["cost_usd"], b)
    elif check == "subscription":
        for d in L:
            b = d["billing"]
            assert d["cost_usd"] is None and (b["target"], b["basis"]) == ("t1", "subscription"), (d["cost_usd"], b)
        assert near(float(t1["billing"]["provider_usd"]), 0.00182), t1["billing"]
    else:
        raise SystemExit("unknown check " + check)


if sys.argv[1] == "launch":
    launch(sys.argv[2], sys.argv[3])
else:
    main(*sys.argv[1:3])
PY
# tgt <name> <billing>: a state folder with the main log and that launch.json, its dispatches in $tmp/<name>.out
tgt() {
	mkdir -p "$tmp/$1"
	cp "$fx/main/session.jsonl" "$tmp/$1/session.jsonl"
	python3 -I -B "$tmp/chk6.py" launch "$tmp/$1" "$2"
	disp "$tmp/$1.out" "$tmp/$1"
}
py6() { python3 -I -B "$tmp/chk6.py" "$1" "$2"; }
tgt metered rates
tgt norate '{"input_usd_per_mtok": 3, "output_usd_per_mtok": 15, "cache_read_usd_per_mtok": 0.3}'
tgt subscr '"subscription"'
tgt hist -
ck "C06-AC-3 metered target: a dispatch on the target's model costs the target's rates, the list price kept apart" py6 priced "$tmp/metered.out"
ck "C06-AC-3 metered target: a dispatch on another model has unknown spend with a reason, its counts kept" py6 other-model "$tmp/metered.out"
ck "C06-AC-3 metered target: a counted bucket with no rate leaves the spend unknown" py6 no-rate "$tmp/norate.out"
ck "C06-AC-3 subscription target: no dollar cost, basis subscription" py6 subscription "$tmp/subscr.out"
ck "C06-AC-3 a launch.json without billing is historical: the dispatches are byte-identical" cmp "$tmp/main" "$tmp/hist.out"
[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }

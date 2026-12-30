#!/bin/sh
# C06-AC-3, the operator report: a target session (launch.json with a `billing` key) shows its target with its metered cost and
# basis, or the shared pool windows with their observation age (or unavailable); every other session is historical and its
# output is what it was. report.billing_text, cost_text, the session-end log line, the day summary, and status.sh, over
# hand-written state folders. Every missing behaviour is a FAIL line of its own; the file runs to its end.
#   sh scheduler/report-c06.test.sh   (make test)
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
pids=
cleanup() { for p in $pids; do kill "$p" 2>/dev/null; done; rm -rf "$tmp"; }
trap cleanup EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_HARNESS_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset MONTHLY_USD USAGE_7D_MARGIN CLAUDE_CONFIG_DIR GH_TOKEN
. "$src/testdata/lib/report-sessions.sh"
TZ=UTC; export TZ
ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; tail -n 3 "$tmp/ck.out" | cut -c1-300 | sed 's/^/    /'; fi; }

# mk.py <root> <now>: the state folders under <root>/state/proj/node/
#   A03 metered, one priced attempt (1000/200/10000/400 at 3/15/0.3/3.75 = $0.0105; the CLI's list price says $0.50)
#   A04 metered, the priced attempt and a second one with no result line    D05 metered, its one attempt with no result line
#   C04 subscription, billing.jsonl holds windows (62% read 2h ago, 40% read 10m ago); the ledger says 11%
#   C05 subscription, windows only in the ledger (pool p2)    C06 subscription, no observation at all (pool p3)
#   C07 subscription, the ledger's window has reset (p4)      C08 subscription, a window with no observed time (p5)
#   B01 historical: no launch.json ($0.50, 3 turns)
cat >"$tmp/mk.py" <<'PY'
import json, os, sys

root, now = sys.argv[1], int(sys.argv[2])
RATES = {"input_usd_per_mtok": 3, "output_usd_per_mtok": 15, "cache_read_usd_per_mtok": 0.3,
         "cache_write_usd_per_mtok": 3.75}
USE = {"inputTokens": 1000, "outputTokens": 200, "cacheReadInputTokens": 10000, "cacheCreationInputTokens": 400}
INIT = {"type": "system", "subtype": "init", "session_id": "s1", "cwd": "/w", "model": "claude-sonnet-5-5"}
RESULT = {"type": "result", "subtype": "success", "is_error": False, "result": "x", "session_id": "s1", "uuid": "u1",
          "total_cost_usd": 0.5, "num_turns": 3, "modelUsage": {"claude-sonnet-5-5": USE},
          "usage": {"input_tokens": 1000, "output_tokens": 200, "cache_read_input_tokens": 10000,
                    "cache_creation_input_tokens": 400}}


def put(path, docs):
    with open(path, "w") as f:
        f.write("".join(json.dumps(d) + "\n" for d in docs))


def session(name, billing=None, pool="p1", results=(True,)):
    d = os.path.join(root, "state", "proj", "node", name)
    os.makedirs(d)
    log, attempts = "", []
    for n, has_result in enumerate(results, 1):
        offset = len(log.encode())
        for doc in [INIT] + ([RESULT] if has_result else []):
            log += json.dumps(doc) + "\n"
        attempts.append({"attempt": "c-%s:%d" % (name, n), "offset": offset, "billing": billing, "target_name": "t1",
                         "pool": pool, "subscription": "sub", "unknown_usd": 1.0})
    with open(os.path.join(d, "session.jsonl"), "w") as f:
        f.write(log)
    if billing is not None:
        put(os.path.join(d, "launch.json"), [{"harness": "claude-code", "provider": {"name": "anthropic"},
            "model": "claude-sonnet-5-5", "effort": "high", "pool": pool, "subscription": "sub",
            "conversation_id": "c-" + name, "billing": billing, "target_name": "t1", "unknown_usd": 1.0}])
        put(os.path.join(d, "target.attempts"), attempts)
    return d


def win(u, age, resets=3600):
    w = {"utilization": u, "resetsAt": now + resets}
    if age is not None:
        w["observed"] = now - age
    return w


session("A03", RATES)
session("A04", RATES, results=(True, False))
session("D05", RATES, results=(False,))
c04 = session("C04", "subscription")
put(os.path.join(c04, "billing.jsonl"), [{"attempt": "c-C04:1", "billing": "subscription", "basis": "subscription",
    "pool": "p1", "time": now, "allowance_delta": "unavailable",
    "windows": {"five_hour": win(0.62, 7200), "seven_day": win(0.40, 600)}}])
session("C05", "subscription", pool="p2")
session("C06", "subscription", pool="p3")
session("C07", "subscription", pool="p4")
session("C08", "subscription", pool="p5")
session("B01")
put(os.path.join(root, "state", "capacities.json"), [{"profiles": {
    "p1": {"windows": {"five_hour": win(0.11, 60)}},
    "p2": {"windows": {"five_hour": win(0.33, 10800)}},
    "p4": {"windows": {"five_hour": win(0.77, 7200, resets=-60)}},
    "p5": {"windows": {"five_hour": win(0.55, None)}}}}])
PY
NOW=$(date +%s)
root=$tmp/root
python3 -I -B "$tmp/mk.py" "$root" "$NOW" || echo "setup of the state folders failed" >&2
state=$root/state/proj

# rep.py <check>: one claim on report.py's functions over the state folders
cat >"$tmp/rep.py" <<'PY'
import argparse, re, sys

sys.path.insert(0, sys.argv[1])
import report

state, now, check = sys.argv[2], int(sys.argv[3]), sys.argv[4]
node = lambda n: report.tdir(state, n)
text = lambda n: report.billing_text(node(n), now)


def has(s, *patterns):
    for p in patterns:
        assert re.search(p, s), "no %r in %r" % (p, s)


def lacks(s, *patterns):
    for p in patterns:
        assert not re.search(p, s), "%r in %r" % (p, s)


def day(*names):
    with open(state + "/status.log", "w") as f:
        for n in names:
            f.write("2026-02-01T10:00:00Z open=[] merged-prs=[]; session %s ended (rc 0)\n" % n)
    a = argparse.Namespace(state=state, site=None)
    return report.summary_lines(a, {}, "2026-02-01", "The day")[0]


if check == "metered":
    assert text("A03") == "target t1: $0.0105 target-priced", repr(text("A03"))
elif check == "partial":
    has(text("A04"), r"^target t1: \$0\.0105 target-priced, 1 attempt(\(s\))? unknown \([^)]+\)")
elif check == "unknown":
    has(text("D05"), r"^target t1: spend unknown \(.+\)")
    lacks(text("D05"), r"\$")
elif check == "observed":
    s = text("C04")
    has(s, r"^target t1: subscription; shared pool windows: ", r"five_hour[^;,]*62%[^;,]*\b2h ago",
        r"seven_day[^;,]*40%[^;,]*\b10m ago", r"; per-run allowance change unavailable$")
    lacks(s, r"11%", r"\$")
elif check == "from-ledger":
    has(text("C05"), r"^target t1: subscription; shared pool windows: five_hour[^;]*33%[^;]*\b3h ago")
elif check in ("none", "expired"):
    s = text("C06" if check == "none" else "C07")
    has(s, r"^target t1: subscription; .*shared pool windows unavailable")
    lacks(s, r"77%", r"\$")
elif check == "no-age":
    s = text("C08")
    has(s, r"^target t1: subscription; ", r"observation age unknown")
    lacks(s, r"\bago\b")
elif check == "historical-none":
    assert text("B01") is None, repr(text("B01"))
elif check == "cost-text":
    s = report.cost_text(node("A03"))
    has(s, r"target t1: \$0\.0105 target-priced", r"3 turns")
    lacks(s, r"\$0\.50")
elif check == "cost-text-sub":
    s = report.cost_text(node("C04"))
    has(s, r"target t1: subscription; ", r"3 turns")
    lacks(s, r"\$")
elif check == "cost-text-old":
    assert report.cost_text(node("B01")) == "$0.50, 3 turns", repr(report.cost_text(node("B01")))
elif check in ("end-target", "end-old"):
    posted = []
    report.comment = lambda a, issue, t: posted.append(t)
    name = "A03" if check == "end-target" else "B01"
    with open(state + "/status.log", "w") as f:
        f.write("2026-02-01T10:00:00Z open=[] merged-prs=[]; session %s ended (rc 0)\n" % name)
    report.post_events(argparse.Namespace(state=state, site=None), {"log_offset": 0}, 1)
    assert len(posted) == 1, posted
    if check == "end-target":
        has(posted[0], r"session A03 ended \(rc 0\).*target t1: \$0\.0105 target-priced", r"3 turns")
        lacks(posted[0], r"\$0\.50")
    else:
        assert posted[0] == "- `2026-02-01T10:00:00Z` session B01 ended (rc 0) (total $0.50, 3 turns)", repr(posted[0])
elif check == "day-mixed":
    s = day("A03", "B01", "C04", "D05")
    has(s, r"4 sessions ended \(A03, B01, C04, D05\), \$0\.50 total cost \(list-price estimate\)\. "
           r"Target-priced \(metered\): \$0\.01; subscription sessions: 1; unknown: 1\.$")
elif check == "day-old":
    s = day("B01")
    assert s == "**The day (2026-02-01):** 1 session ended (B01), $0.50 total cost (list-price estimate).", repr(s)
else:
    raise SystemExit("unknown check " + check)
PY
rep() { python3 -I -B "$tmp/rep.py" "$src" "$state" "$NOW" "$1"; }

ck "C06-AC-3 billing_text, metered: the target, its cost and the basis target-priced" rep metered
ck "C06-AC-3 billing_text, metered with an unknown attempt: the priced sum, and the unknown one counted with its reason" rep partial
ck "C06-AC-3 billing_text, metered with no priced attempt: spend unknown with a reason, no amount" rep unknown
ck "C06-AC-3 billing_text, subscription: the observed shared pool windows of billing.jsonl with their ages; per-run change unavailable" rep observed
ck "C06-AC-3 billing_text, subscription without billing.jsonl: the capacity ledger's windows" rep from-ledger
ck "C06-AC-3 billing_text, subscription with no observation: windows unavailable" rep none
ck "C06-AC-3 billing_text, subscription whose window has reset: windows unavailable" rep expired
ck "C06-AC-3 billing_text, subscription window with no observed time: observation age unknown" rep no-age
ck "C06-AC-3 billing_text of a historical session is None" rep historical-none
ck "C06-AC-3 cost_text, metered target: the billing line and the turns, not the list price" rep cost-text
ck "C06-AC-3 cost_text, subscription target: the billing line and the turns, no amount" rep cost-text-sub
ck "C06-AC-3 cost_text of a historical session is unchanged" rep cost-text-old
ck "C06-AC-3 the session-end line of a target session names its target, cost and basis" rep end-target
ck "C06-AC-3 the session-end line of a historical session is byte-identical" rep end-old
ck "C06-AC-3 day summary: the old total counts historical sessions only; target, subscription and unknown apart" rep day-mixed
ck "C06-AC-3 day summary with no target session is byte-identical" rep day-old

# --- status.sh: a billing line under a target session's RUNNING line, none under a historical one
mkdir -p "$tmp/bin" "$tmp/home/.config/noodlebot"
printf '#!/bin/sh\necho fake-token\n' >"$tmp/home/.config/noodlebot/token"
printf '#!/bin/sh\necho "[]"\n' >"$tmp/bin/gh"
chmod +x "$tmp/home/.config/noodlebot/token" "$tmp/bin/gh"
rs_script
for n in A03 B01 C04; do
	sh "$tmp/rs/run-session.sh" --node "$n" &
	pids="$pids $!"
	echo $! >"$state/node/$n/session.pid"
done
rs_wait $pids
env -u NOODLEBOT_FORGE -u NOODLEBOT_FORGE_REPO -u NOODLEBOT_FORGE_TOKEN_SCRIPT HOME="$tmp/home" PATH="$tmp/bin:$PATH" \
	NOODLEBOT_DATA="$root" bash "$src/status.sh" o/proj >"$tmp/screen" 2>&1
# under <unit>: the line under the unit's RUNNING line
under() { awk -v h="== $1 RUNNING" 'f {print; exit} index($0, h) == 1 {f=1}' "$tmp/screen"; }
ck "C06-AC-3 status.sh setup: the three sessions are listed as running" sh -c "[ \"\$(grep -c ' RUNNING ' '$tmp/screen')\" = 3 ]"
a03() { [ "$(under A03)" = '   billing: target t1: $0.0105 target-priced' ] || { echo "got: $(under A03)"; return 1; }; }
c04() { under C04 | grep -E '^   billing: target t1: subscription; shared pool windows: .*five_hour.*62%.*2h ago'; }
b01() { [ -n "$(under B01)" ] && ! under B01 | grep -q 'billing:'; }
ck "C06-AC-3 status.sh: a metered target session's billing line under its RUNNING line" a03
ck "C06-AC-3 status.sh: a subscription session's windows and age under its RUNNING line" c04
ck "C06-AC-3 status.sh: no billing line under a historical session" b01

[ "$fails" -eq 0 ]

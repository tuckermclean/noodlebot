#!/bin/sh
# C06 slice 2 (C06-AC-2, and the ledger side of C06-AC-1): scheduler/capacity.py settles a target session's attempts into
# the pool's record and its UTC month, once each. The state folders are built by hand (launch.json, session.jsonl,
# target.attempts, session.rc) and the clock is --now. Every check prints PASS or FAIL on a line of its own and the file
# runs to its end.
#   sh scheduler/capacity-c06.test.sh   (make test)
#
# The interface this file fixes:
#   capacity.py --now E settle-target --state-dir D --claim KEY   exit 0 when recorded; 1, nothing changed, without
#       launch.json or records, or on a corrupt ledger.
#   The pool's entry keeps settled_attempts {attempt id: the billing record plus "time", and for a subscription "windows"
#       and "allowance_delta": "unavailable"}. <D>/billing.jsonl holds one line per settled attempt of D.
#   capacity.observation(led, pool, now) -> [{"window","utilization","observed","resetsAt"}] of the unexpired windows.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/C06-capacity.XXXXXX") && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
. "$src/testdata/lib/common.sh"
unset NOODLEBOT_DATA NOODLEBOT_VERSION SCHED_PROFILE SCHED_PROFILES SCHED_HARNESS SCHED_MAX SCHED_START_GAP \
	USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN USAGE_PROBE USAGE_PROBE_AGE USAGE_PROBE_EVERY \
	METERED SPEND_LIMIT_USD SPEND_UNKNOWN_USD SPEND_RESERVE_USD MAX_SESSIONS COOLDOWN MONTHLY_USD
mkdir -p "$tmp/home" "$tmp/lib"

NOW=$(date -u -d '2026-12-15 12:00:00 UTC' +%s)
JAN=$(date -u -d '2027-01-02 12:00:00 UTC' +%s)

# h.py, the fixtures and the reader:
#   state <D> <metered|subscription>      a started attempt's launch.json and target.attempts, an empty log
#   turn <D> <n> result|cut               one turn in the log: its init line, then a result (cumulative totals n times
#                                         1000/200/10000/400 tokens) or only an assistant line; session.rc
#   resume <D>                            one more target.attempts line at the log's end
#   rates <D>                             launch.json's rates replaced by ten times as dear ones
#   claim <root> <D>                      the pool p1 claims D with a reservation of 3
#   win <root>                            p1's observed windows, unexpired at both clocks
#   is <file> <python expr over d>        exit 0 when true of the file's JSON
cat >"$tmp/lib/h.py" <<'PY'
import json, os, sys

RATES = {"input_usd_per_mtok": 3, "output_usd_per_mtok": 15, "cache_read_usd_per_mtok": 0.3,
         "cache_write_usd_per_mtok": 3.75}
FAR = 1800000000


def dump(path, doc):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(doc, f)


def read(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def attempt(d, n, billing):
    log = os.path.join(d, "session.jsonl")
    with open(os.path.join(d, "target.attempts"), "a", encoding="utf-8") as f:
        f.write(json.dumps({"attempt": "conv:%d" % n, "offset": os.path.getsize(log), "billing": billing,
                            "target_name": "t1", "pool": "p1", "subscription": None, "unknown_usd": 2.0}) + "\n")


def ledger(root):
    state = os.path.join(root, "state")
    os.makedirs(state, exist_ok=True)
    path = os.path.join(state, "capacities.json")
    if os.path.exists(path):
        return path, read(path)
    open(os.path.join(state, "capacities.initialized"), "w").close()
    return path, {"profiles": {}}


cmd, args = sys.argv[1], sys.argv[2:]
if cmd == "state":
    d, kind = args
    os.makedirs(d)
    billing = RATES if kind == "metered" else "subscription"
    dump(os.path.join(d, "launch.json"), {"harness": "claude-code", "conversation_id": "conv", "billing": billing,
                                          "target_name": "t1", "unknown_usd": 2.0, "pool": "p1", "subscription": None,
                                          "provider": {"name": "prov"}, "model": "m1", "effort": "high"})
    open(os.path.join(d, "session.jsonl"), "w").close()
    attempt(d, 1, billing)
elif cmd == "turn":
    d, n, how = args[0], int(args[1]), args[2]
    lines = [{"type": "system", "subtype": "init", "session_id": "conv"}]
    if how == "result":
        lines.append({"type": "result", "subtype": "success", "is_error": False, "result": "ok", "session_id": "conv",
                      "uuid": "u%d" % n, "total_cost_usd": 0.5 * n,
                      "modelUsage": {"m1": {"inputTokens": 1000 * n, "outputTokens": 200 * n,
                                            "cacheReadInputTokens": 10000 * n, "cacheCreationInputTokens": 400 * n}}})
    else:
        lines.append({"type": "assistant", "message": {"content": []}, "session_id": "conv"})
    with open(os.path.join(d, "session.jsonl"), "a", encoding="utf-8") as f:
        f.writelines(json.dumps(x) + "\n" for x in lines)
    with open(os.path.join(d, "session.rc"), "w") as f:
        f.write("0\n")
elif cmd == "resume":
    d = args[0]
    with open(os.path.join(d, "target.attempts")) as f:
        first = json.loads(f.readline())
        n = 2 + sum(1 for _ in f)
    attempt(d, n, first["billing"])
elif cmd == "rates":
    path = os.path.join(args[0], "launch.json")
    doc = read(path)
    doc["billing"] = {k: v * 10 for k, v in RATES.items()}
    dump(path, doc)
elif cmd == "claim":
    path, led = ledger(args[0])
    led["profiles"].setdefault("p1", {}).setdefault("claims", {})[args[1]] = {"time": 1797000000, "reserve": 3}
    dump(path, led)
elif cmd == "win":
    path, led = ledger(args[0])
    led["profiles"].setdefault("p1", {})["windows"] = {
        "five_hour": {"resetsAt": FAR, "utilization": 0.4, "observed": 1797000000},
        "seven_day": {"resetsAt": FAR, "utilization": 0.25}}
    dump(path, led)
elif cmd == "is":
    d = read(args[0])
    sys.exit(0 if eval(args[1]) else 1)
PY
h() { python3 -I -B "$tmp/lib/h.py" "$@"; }

# settle <root> <now> <D>: settle-target with D as the claim's key.
settle() {
	out=$(NOODLEBOT_DATA=$1 HOME=$tmp/home python3 -I -B "$src/capacity.py" --now "$2" settle-target --state-dir "$3" \
		--claim "$3" 2>"$tmp/err.txt")
	rc=$?
}
# led <root> <expr>: true of the pool p1's ledger entry, bound to p.
led() { h is "$1/state/capacities.json" "(lambda p: $2)(d['profiles']['p1'])"; }
# near/sums are python fragments: a pool's amounts and one month's.
amounts() {   # amounts <root> <settled> <unknown>
	led "$1" "abs(p.get('settled_usd', 0) - $2) < 1e-9 and abs(p.get('unknown_usd', 0) - $3) < 1e-9"
}
month() {   # month <root> <YYYY-MM> <settled> <unknown>
	led "$1" "(lambda m: abs(m.get('settled_usd', 0) - $3) < 1e-9 and abs(m.get('unknown_usd', 0) - $4) < 1e-9)(p.get('months', {}).get('$2', {}))"
}
# t <name> <cmd...>: PASS when the command succeeds; a FAIL shows the last settle and the ledger.
t() {
	_n=$1; shift
	if "$@" 2>/dev/null; then pass "$_n"; else
		fail "$_n"; echo "  rc=${rc-} err=$(tail -n 1 "$tmp/err.txt" 2>/dev/null)"
	fi
}
# new <name> <metered|subscription>: a fresh data root r with a state folder s whose attempt the pool has claimed.
new() {
	r=$tmp/$1
	s=$r/state/repo/node/X
	h state "$s" "$2" && h claim "$r" "$s"
}
# bill <D> <expr over l, the list of billing.jsonl's records>
bill() {
	python3 -I -B -c 'import json, sys
l = [json.loads(x) for x in open(sys.argv[1])]
sys.exit(0 if eval(sys.argv[2]) else 1)' "$1/billing.jsonl" "$2"
}

echo "== C06-AC-2: a target-priced attempt is settled into the pool and its UTC month"
new priced metered; h turn "$s" 1 result
settle "$r" "$NOW" "$s"
t "C06-AC-2: settle-target records a priced session (exit 0)" test "$rc" = 0
t "C06-AC-2: the amount 0.0105 is in the pool's settled_usd, nothing unknown" amounts "$r" 0.0105 0
t "C06-AC-2: the amount is in the month of --now, 2026-12" month "$r" 2026-12 0.0105 0
t "C06-AC-2: the claim's reservation is released" led "$r" "not p.get('claims') and not p.get('ended')"
t "C06-AC-2: settled_attempts records the attempt with its amount, basis and time" led "$r" \
	"(lambda a: sorted(a) == ['conv:1'] and a['conv:1']['usd'] == '0.0105' and a['conv:1']['basis'] == 'target-priced' and a['conv:1']['time'] == $NOW)(p.get('settled_attempts', {}))"
t "C06-AC-2: billing.jsonl holds the settled attempt" bill "$s" \
	"len(l) == 1 and l[0]['attempt'] == 'conv:1' and l[0]['usd'] == '0.0105'"

echo "== C06-AC-2: a repeated settlement adds nothing, and repairs billing.jsonl"
cp "$s/billing.jsonl" "$tmp/bill.first" 2>/dev/null
rm -f "$s/billing.jsonl"
settle "$r" "$NOW" "$s"
t "C06-AC-2: repeat in the same month: exit 0, pool and month unchanged" \
	eval 'test "$rc" = 0 && amounts "$r" 0.0105 0 && month "$r" 2026-12 0.0105 0'
t "C06-AC-2: repeat rewrites a lost billing.jsonl as it was" cmp -s "$tmp/bill.first" "$s/billing.jsonl"
printf 'torn' >"$s/billing.jsonl"
h claim "$r" "$s"
settle "$r" "$JAN" "$s"
t "C06-AC-2: repeat in a later month: exit 0, the pool unchanged" eval 'test "$rc" = 0 && amounts "$r" 0.0105 0'
t "C06-AC-2: repeat in a later month charges January nothing and keeps December" \
	eval 'month "$r" 2027-01 0 0 && month "$r" 2026-12 0.0105 0'
t "C06-AC-2: the later repeat keeps the first settlement time" led "$r" "p['settled_attempts']['conv:1']['time'] == $NOW"
t "C06-AC-2: with every attempt settled a later claim is released, not kept" led "$r" "not p.get('claims') and not p.get('ended')"
t "C06-AC-2: repeat replaces a torn billing.jsonl" cmp -s "$tmp/bill.first" "$s/billing.jsonl"

echo "== C06-AC-2: after a resume only the new attempt is added"
new resumed metered; h turn "$s" 1 result
settle "$r" "$NOW" "$s"
h resume "$s"; h turn "$s" 2 result; h claim "$r" "$s"
settle "$r" "$JAN" "$s"
t "C06-AC-2: resume: the pool holds both attempts once, 0.021" eval 'test "$rc" = 0 && amounts "$r" 0.021 0'
t "C06-AC-2: resume: each attempt is in the month it was settled" \
	eval 'month "$r" 2026-12 0.0105 0 && month "$r" 2027-01 0.0105 0'
t "C06-AC-2: resume: billing.jsonl holds both attempts" bill "$s" "sorted(x['attempt'] for x in l) == ['conv:1', 'conv:2']"
t "C06-AC-2: resume: the second claim is released" led "$r" "not p.get('claims') and not p.get('ended')"

echo "== C06-AC-2: the rate card is the one pinned at the start"
new pinned metered; h turn "$s" 1 result
h rates "$s"
settle "$r" "$NOW" "$s"
t "C06-AC-2: rates edited after the start do not change the amount" amounts "$r" 0.0105 0

echo "== C06-AC-1: an unknown attempt is charged unknown_usd and keeps its reservation"
new unknown metered; h turn "$s" 1 cut
settle "$r" "$NOW" "$s"
t "C06-AC-1: unknown: recorded (exit 0) with unknown_usd 2 in the pool and nothing settled" \
	eval 'test "$rc" = 0 && amounts "$r" 0 2'
t "C06-AC-1: unknown: the month's unknown_usd is 2" month "$r" 2026-12 0 2
t "C06-AC-1: unknown: the reservation of 3 is kept in ended, not released as zero" led "$r" \
	"not p.get('claims') and p.get('ended') == [{'claim': '$s', 'time': $NOW, 'reserve': 3}]"
h claim "$r" "$s"
settle "$r" "$JAN" "$s"
t "C06-AC-2: unknown: a repeat charges it once and keeps the one exposure" eval \
	'test "$rc" = 0 && amounts "$r" 0 2 && month "$r" 2027-01 0 0 && led "$r" "not p.get(\"claims\") and len(p[\"ended\"]) == 1"'
h resume "$s"; h turn "$s" 2 cut; h claim "$r" "$s"
settle "$r" "$JAN" "$s"
t "C06-AC-1: a new unknown attempt under a later claim adds its charge and keeps that reservation too" eval \
	'amounts "$r" 0 4 && month "$r" 2027-01 0 2 && led "$r" "not p.get(\"claims\") and [e[\"reserve\"] for e in p[\"ended\"]] == [3, 3]"'

echo "== C06-AC-2: a subscription is charged nothing and records its windows"
new subs subscription; h win "$r"; h turn "$s" 1 result
settle "$r" "$NOW" "$s"
t "C06-AC-2: subscription: exit 0, nothing settled or unknown in the pool or month" \
	eval 'test "$rc" = 0 && amounts "$r" 0 0 && month "$r" 2026-12 0 0'
t "C06-AC-2: subscription: the claim is released, no exposure" led "$r" "not p.get('claims') and not p.get('ended')"
t "C06-AC-2: subscription: the record holds the windows observed at settlement and no allowance delta" led "$r" \
	"(lambda a: a['basis'] == 'subscription' and a['usd'] is None and a['allowance_delta'] == 'unavailable' and a['windows']['five_hour']['utilization'] == 0.4 and a['windows']['five_hour']['observed'] == 1797000000 and a['windows']['seven_day']['utilization'] == 0.25)(p['settled_attempts']['conv:1'])"
t "C06-AC-2: subscription: billing.jsonl says the allowance change is unavailable" bill "$s" \
	"len(l) == 1 and l[0]['allowance_delta'] == 'unavailable' and 'five_hour' in l[0]['windows']"

echo "== C06-AC-2: without records nothing is settled"
new norec metered; h turn "$s" 1 result
cp "$r/state/capacities.json" "$tmp/before.json"
rm "$s/target.attempts"
settle "$r" "$NOW" "$s"
t "C06-AC-2: no target.attempts: exit 1, the ledger unchanged, no billing.jsonl" \
	eval 'test "$rc" = 1 && cmp -s "$tmp/before.json" "$r/state/capacities.json" && ! test -e "$s/billing.jsonl"'
rm "$s/launch.json"
settle "$r" "$NOW" "$s"
t "C06-AC-2: no launch.json: exit 1, the ledger unchanged" \
	eval 'test "$rc" = 1 && cmp -s "$tmp/before.json" "$r/state/capacities.json"'

echo "== C06-AC-2: a settled_attempts that is no dict makes the ledger corrupt"
new corrupt metered; h turn "$s" 1 result
python3 -I -B -c 'import json, sys
d = json.load(open(sys.argv[1])); d["profiles"]["p1"]["settled_attempts"] = ["conv:1"]
json.dump(d, open(sys.argv[1], "w"))' "$r/state/capacities.json"
cp "$r/state/capacities.json" "$tmp/before.json"
t "C06-AC-2: corrupt: pools reads no pool from it" eval \
	'NOODLEBOT_DATA=$r HOME=$tmp/home python3 -I -B "$src/capacity.py" --now "$NOW" pools >"$tmp/pools.json" && h is "$tmp/pools.json" "d[\"pools\"] == []"'
settle "$r" "$NOW" "$s"
t "C06-AC-2: corrupt: settle-target exits 1 and leaves it unchanged" \
	eval 'test "$rc" = 1 && cmp -s "$tmp/before.json" "$r/state/capacities.json"'

echo "== C06-AC-3: capacity.observation gives the unexpired windows"
obs() {   # obs <expr over o(pool), now = 1000>
	python3 -I -B -c 'import sys
sys.path.insert(0, sys.argv[1])
import capacity
led = {"profiles": {"p1": {"windows": {
    "five_hour": {"resetsAt": 2000, "utilization": 0.4, "observed": 900},
    "seven_day": {"resetsAt": 3000, "utilization": 0.25},
    "old": {"resetsAt": 999, "utilization": 0.9, "observed": 900},
    "edge": {"resetsAt": 1000, "utilization": 0.8, "observed": 900}}}}}
o = lambda pool: sorted(capacity.observation(led, pool, 1000), key=lambda w: w["window"])
sys.exit(0 if eval(sys.argv[2]) else 1)' "$src" "$1" 2>"$tmp/err.txt"
}
rc=
t "C06-AC-3: observation lists the windows not yet reset, expired ones dropped" obs \
	'o("p1") == [{"window": "five_hour", "utilization": 0.4, "observed": 900, "resetsAt": 2000}, {"window": "seven_day", "utilization": 0.25, "observed": None, "resetsAt": 3000}]'
t "C06-AC-3: observation of a pool with no record is unavailable ([])" obs 'o("none") == []'

[ "$fails" = 0 ]

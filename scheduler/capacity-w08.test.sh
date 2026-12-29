#!/bin/sh
# W08 slice 1 (W08-AC-1, W08-AC-2): `capacity.py pools` reports each recorded pool with the verdict select gives it for the
# same record, its harness, windows and (metered only) spend, the month with a budget file, and no profile file text. It
# writes nothing. The expected verdicts and reasons come from running select on a copy of the record. Every check prints
# PASS or FAIL on a line of its own, and the file runs to its end whatever is missing.
#   sh scheduler/capacity-w08.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/W08-capacity.XXXXXX") && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
. "$src/testdata/lib/common.sh"
for v in $(env | sed -n 's/^\(SCHED_[A-Z0-9_]*\|NOODLEBOT_[A-Z0-9_]*\)=.*/\1/p'); do unset "$v"; done
unset USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN METERED SPEND_LIMIT_USD SPEND_UNKNOWN_USD SPEND_RESERVE_USD \
	MAX_SESSIONS COOLDOWN HARNESS MONTHLY_USD

home=$tmp/home
root=$tmp/root
mkdir -p "$home/.config/noodlebot/profiles" "$root/state" "$tmp/bin" "$tmp/login" || exit 1
# A stand-in codex that records every call: select may try to read the quota, pools must not.
printf '#!/bin/sh\necho called >>"%s/codex.log"\nexit 1\n' "$tmp" >"$tmp/bin/codex"
chmod +x "$tmp/bin/codex"
export PATH="$tmp/bin:$PATH" HOME="$home" CODEX_HOME="$tmp/login" TZ=UTC SCHED_START_GAP=60 SCHED_THROTTLE=0

T=$(date +%s)
NOW=$((T + 5))
R=$(((T / 60) * 60 + 3600))   # the Codex usage limit's reset: a whole minute

printf 'MK-credential\n' >"$tmp/MK-tokenpath"
# prof <name> <lines...>: a profile file with a marker in its credential path, endpoint, model and key.
prof() {
	n=$1
	shift
	printf '%s\n' AUTH=api-key "TOKEN_FILE=$tmp/MK-tokenpath" ANTHROPIC_BASE_URL=https://MK-endpoint.example \
		ANTHROPIC_MODEL=MK-model API_KEY=MK-key "$@" >"$home/.config/noodlebot/profiles/$n"
}
prof budget METERED=1 SPEND_LIMIT_USD=2.00 SPEND_RESERVE_USD=0.50
prof capped MAX_SESSIONS=1
prof cool
prof elig MAX_SESSIONS=2
prof nocred "TOKEN_FILE=$tmp/MK-missing"
prof paid METERED=1 SPEND_LIMIT_USD=5.00 SPEND_RESERVE_USD=0.40 SPEND_UNKNOWN_USD=0.25
prof rej
prof soft

# rec <args...>: one command on the fixture's record at T.
rec() { NOODLEBOT_DATA=$root python3 -I -B "$src/capacity.py" --now "$T" "$@" >/dev/null 2>&1 || fail "fixture command: $*"; }
for p in cool elig nocred rej soft codex; do rec refresh --profile "$p"; done
rec select --profiles capped --claim "$tmp/u/c1"   # a pending claim holds capped's only slot
rec select --profiles budget --claim "$tmp/u/b1"
rec settle --profile budget --claim "$tmp/u/b1" --basis reported --cost 1.60
rec select --profiles paid --claim "$tmp/u/p1"   # reserved 0.40
rec select --profiles paid --claim "$tmp/u/p2"
rec settle --profile paid --claim "$tmp/u/p2" --basis reported --cost 0.60
rec select --profiles paid --claim "$tmp/u/p3"
rec settle --profile paid --claim "$tmp/u/p3" --basis unknown   # unknown 0.25
rec hold --profile cool --kind cooldown --until $((T + 900))

# The windows no command sets; expected.json is what pools must report of them.
python3 -I -B - "$root/state/capacities.json" "$T" "$R" "$tmp/windows.json" <<'PY' || fail "fixture: the record was not patched"
import json, sys
path, T, R, out = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
d = json.load(open(path))
def w(u, reset, status="allowed"):
    return {"utilization": u, "resetsAt": reset, "status": status, "observed": T - 60}
wins = {
    "codex": {"seven_day": w(0.30, T + 3 * 86400)},
    "elig": {"five_hour": w(0.10, T + 3600), "seven_day": w(0.20, T + 3 * 86400)},
    "paid": {"seven_day": w(0.70, T - 100)},
    "rej": {"five_hour": w(0.10, T + 3600), "seven_day": w(0.50, T + 2 * 86400, "rejected")},
    "soft": {"five_hour": w(0.80, T + 7200), "seven_day": w(0.30, T + 3 * 86400)},
}
for name, ws in wins.items():
    d["profiles"][name]["windows"] = ws
json.dump(d, open(path, "w"), indent=1, sort_keys=True)
exp = {name: sorted(({"name": k, "utilization": v["utilization"], "resets_at": v["resetsAt"], "status": v["status"]}
                     for k, v in wins.get(name, {}).items()), key=lambda x: x["name"]) for name in d["profiles"]}
exp["codex"].append({"name": "usage_limit", "utilization": None, "resets_at": R, "status": "rejected"})
json.dump(exp, open(out, "w"))
PY

# A codex session whose log holds a usage limit until R (S27's shape of Codex's output).
u=$root/state/repo/node/L1
mkdir -p "$u" || exit 1
printf 'codex\n' >"$u/profile"
printf 'codex\n' >"$u/harness"
when=$(LC_ALL=C date -d "@$R" '+%b %dth, %Y %I:%M %p')
msg="You've hit your usage limit. Upgrade to Plus to continue using Codex, or try again at $when."
printf '{"type":"thread.started","thread_id":"01a25a3e-e100-7a1b-82c3-d4e5f6071829"}\n{"type":"turn.started"}\n{"type":"error","message":"%s"}\n{"type":"turn.failed","error":{"message":"%s"}}\n' \
	"$msg" "$msg" >"$u/session.jsonl"

# pool: name, state, reopens (the fixture's intent); the reason is select's own.
cat >"$tmp/want.txt" <<EOF
budget hard_hold null
capped hard_hold null
codex hard_hold $R
cool hard_hold $((T + 900))
elig eligible null
nocred off null
paid eligible null
rej hard_hold $((T + 2 * 86400))
soft soft_hold $((T + 7200))
EOF

# What select says of each pool, on a copy of the record (select writes it): plain, then with --priority.
: >"$tmp/select.txt"
while read -r name state reopens; do
	for mode in plain priority; do
		copy=$tmp/sel-$name-$mode
		cp -a "$root" "$copy" || exit 1
		flag=
		[ "$mode" = priority ] && flag=--priority
		out=$(NOODLEBOT_DATA=$copy python3 -I -B "$src/capacity.py" --now "$NOW" select --profiles "$name" \
			--claim "$copy/state/repo/node/Q" $flag 2>/dev/null)
		printf '%s\t%s\t%s\n' "$name" "$mode" "$out" >>"$tmp/select.txt"
	done
	plain=$(awk -F '\t' -v n="$name" '$1 == n && $2 == "plain" { print $3 }' "$tmp/select.txt")
	prio=$(awk -F '\t' -v n="$name" '$1 == n && $2 == "priority" { print $3 }' "$tmp/select.txt")
	case $state in
	eligible) [ "$plain" = "$name" ] ;;
	soft_hold) [ "$plain" != "$name" ] && [ "$prio" = "$name" ] ;;
	*) [ "$plain" != "$name" ] && [ "$prio" != "$name" ] ;;
	esac || fail "W08-AC-1: fixture: select does not treat $name as $state (plain [$plain], priority [$prio])"
done <"$tmp/want.txt"

# snap: the runtime root's files, with their contents.
snap() { (cd "$root" && find . | LC_ALL=C sort && find . -type f -exec cksum {} + | LC_ALL=C sort); }

budget_file=$home/.config/noodlebot/budget
printf 'MONTHLY_USD=50\n' >"$budget_file"
cp "$root/state/capacities.json" "$tmp/before.json"
snap >"$tmp/snap.before"
rm -f "$tmp/codex.log"
NOODLEBOT_DATA=$root python3 -I -B "$src/capacity.py" --now "$NOW" pools >"$tmp/pools.json" 2>"$tmp/pools.err"
rc=$?
rm "$budget_file"
NOODLEBOT_DATA=$root python3 -I -B "$src/capacity.py" --now "$NOW" pools >"$tmp/nobudget.json" 2>>"$tmp/pools.err"
rc2=$?
snap >"$tmp/snap.after"

python3 -I -B - "$tmp" "$rc" "$rc2" "$(date -u -d "@$NOW" +%Y-%m)" <<'PY'
import json, sys
tmp, rc, rc2, month = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
fails = 0
def check(name, ok, got=""):
    global fails
    print("%s: %s%s" % ("PASS" if ok else "FAIL", name, "" if ok else " (got %s)" % got))
    fails += not ok
def read(f):
    try:
        with open("%s/%s" % (tmp, f)) as s:
            return s.read()
    except OSError:
        return ""
def doc(f):
    try:
        d = json.loads(read(f))
        return d, {p["name"]: p for p in d["pools"]}
    except (ValueError, KeyError, TypeError):
        return {}, {}
d, pools = doc("pools.json")
d2, pools2 = doc("nobudget.json")
want = [line.split() for line in read("want.txt").splitlines()]
names = [w[0] for w in want]
said = dict((n, out) for n, mode, out in (l.split("\t", 2) for l in read("select.txt").splitlines()) if mode == "plain")
ran = rc == "0" and [p for p in pools] == names

check("W08-AC-1: pools prints the recorded pools, in the record's order", ran,
      "rc %s, %s, stderr %r" % (rc, list(pools), read("pools.err")[-200:]))
for name, state, reopens in want:
    out = said.get(name, "")
    prefix = "none: %s: " % name
    reason = out[len(prefix):] if out.startswith(prefix) else None
    expect = (state, reason, None if reopens == "null" else int(reopens))
    p = pools.get(name, {})
    got = tuple(p.get(k, "absent") for k in ("state", "reason", "reopens"))
    check("W08-AC-1: %s is %s with select's reason and its reopening time" % (name, state), got == expect,
          "%r, want %r" % (got, expect))
check("W08-AC-1: pools takes no claim and leaves capacities.json byte-identical",
      ran and read("before.json") == read("root/state/capacities.json"), "rc %s" % rc)
check("W08-AC-1: pools writes nothing under the runtime root", ran and read("snap.before") == read("snap.after"),
      "rc %s" % rc)
check("W08-AC-1: pools makes no codex call", ran and read("codex.log") == "", "rc %s, %r" % (rc, read("codex.log")))

windows = json.loads(read("windows.json") or "{}")
keys = {"name", "harness", "state", "reason", "reopens", "windows", "running", "max_sessions", "spend"}
check("W08-AC-2: every pool carries the contract's keys", ran and all(set(p) == keys for p in pools.values()),
      [sorted(set(p) ^ keys) for p in pools.values()][:3])
for name in names:
    p = pools.get(name, {})
    harness = "codex" if name == "codex" else "claude-code"
    got = (p.get("harness"), p.get("windows"))
    check("W08-AC-2: %s has its harness and its windows as recorded" % name, got == (harness, windows.get(name)),
          "%r, want %r" % (got, (harness, windows.get(name))))
spends = {"budget": (1.60, 0.0, 0.0, 2.00), "paid": (0.60, 0.25, 0.40, 5.00)}
for name, (settled, unknown, reserved, limit) in spends.items():
    s = pools.get(name, {}).get("spend")
    fields = ("settled_usd", "unknown_usd", "reserved_usd", "limit_usd")
    ok = isinstance(s, dict) and set(s) == set(fields) and all(
        isinstance(s[k], (int, float)) and abs(s[k] - v) < 1e-6 for k, v in zip(fields, (settled, unknown, reserved, limit)))
    check("W08-AC-2: metered %s carries its spend against its limit" % name, ok, repr(s))
check("W08-AC-2: a subscription pool carries no spend",
      ran and all(pools[n].get("spend", "absent") is None for n in names if n not in spends),
      {n: p.get("spend") for n, p in pools.items() if n not in spends})
m = d.get("month")
check("W08-AC-2: with a budget file the month's metered spend and budget are reported once",
      ran and set(d) == {"pools", "month"} and isinstance(m, dict) and set(m) == {"month", "spend_usd", "budget_usd"}
      and m["month"] == month and abs(m["spend_usd"] - 2.85) < 1e-6 and m["budget_usd"] == 50, repr(m))
check("W08-AC-2: without a budget file there is no month",
      rc2 == "0" and list(pools2) == names and d2.get("month", "absent") is None, "rc %s, %r" % (rc2, d2.get("month")))
output = read("pools.json") + read("nobudget.json") + read("pools.err")
check("W08-AC-2: no key, endpoint, model or credential text of a profile file is in the output",
      ran and "MK-" not in output, "rc %s, marker %s" % (rc, "present" if "MK-" in output else "absent"))
sys.exit(1 if fails else 0)
PY
rc=$?

# W08-AC-2, AC-3: every time pools prints is an integer, as site-pools-schema.json has it, though the Codex usage limit
# of a message with no reset time ends a COOLDOWN after the log's fractional mtime and stored resetsAt are fractional.
froot=$tmp/froot
mkdir -p "$froot/state/repo/node/L1" || exit 1
for p in elig rej codex; do
	NOODLEBOT_DATA=$froot python3 -I -B "$src/capacity.py" --now "$T" refresh --profile "$p" >/dev/null 2>&1 ||
		fail "fixture command: refresh $p (fractional)"
done
python3 -I -B - "$froot/state/capacities.json" "$T" <<'PY' || fail "fixture: the fractional record was not patched"
import json, sys
path, T = sys.argv[1], int(sys.argv[2])
d = json.load(open(path))
def w(u, reset, status="allowed"):
    return {"utilization": u, "resetsAt": reset, "status": status, "observed": T - 60}
d["profiles"]["elig"]["windows"] = {"five_hour": w(0.10, T + 3600.5), "seven_day": w(0.20, T + 3 * 86400 + 0.25)}
d["profiles"]["rej"]["windows"] = {"seven_day": w(0.50, T + 2 * 86400 + 0.75, "rejected")}
json.dump(d, open(path, "w"), indent=1, sort_keys=True)
PY
u=$froot/state/repo/node/L1
printf 'codex\n' >"$u/profile"
printf 'codex\n' >"$u/harness"
msg="You've hit your usage limit. Upgrade to Plus to continue using Codex."
printf '{"type":"thread.started","thread_id":"01a25a3e-e100-7a1b-82c3-d4e5f6071829"}\n{"type":"turn.started"}\n{"type":"error","message":"%s"}\n{"type":"turn.failed","error":{"message":"%s"}}\n' \
	"$msg" "$msg" >"$u/session.jsonl"
touch -d "@$T.5" "$u/session.jsonl" || fail "fixture: the log's mtime was not set"
NOODLEBOT_DATA=$froot python3 -I -B "$src/capacity.py" --now "$NOW" pools >"$tmp/frac.json" 2>"$tmp/frac.err"
frc=$?
python3 -I -B - "$tmp" "$frc" <<'PY' || rc=1
import json, sys
tmp, frc = sys.argv[1], sys.argv[2]
try:
    pools = {p["name"]: p for p in json.load(open(tmp + "/frac.json"))["pools"]}
except (OSError, ValueError, KeyError, TypeError):
    pools = {}
times = {}
for n, p in pools.items():
    times[n + ".reopens"] = p.get("reopens")
    for w in p.get("windows", []):
        times["%s.%s.resets_at" % (n, w.get("name"))] = w.get("resets_at")
# the control: each fractional source reaches the output
reached = all(times.get(k) is not None for k in ("elig.five_hour.resets_at", "elig.seven_day.resets_at",
                                                "rej.seven_day.resets_at", "rej.reopens",
                                                "codex.usage_limit.resets_at", "codex.reopens"))
bad = {k: v for k, v in times.items() if v is not None and type(v) is not int}
ok = frc == "0" and reached and not bad
print("%s: W08-AC-2 W08-AC-3: every resets_at and reopens is an integer or null for a usage limit with no reset time "
      "and fractional stored resets%s" % ("PASS" if ok else "FAIL",
      "" if ok else " (rc %s, sources reached %s, not int: %r)" % (frc, reached, bad)))
sys.exit(0 if ok else 1)
PY
[ "$rc" = 0 ] && [ "$fails" = 0 ]

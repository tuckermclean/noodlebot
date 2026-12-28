#!/bin/sh
# S27 slice 1 (S27-AC-1, -2, -3): scheduler/capacity.py gives a profile whose harness is codex its own capacity record. A
# Codex usage limit in a codex session's events (S25's recorded output, translated in memory through the folder's `harness`
# file) holds `codex` until its reset, or for COOLDOWN when it has none, and holds no other profile; an anthropic rejected
# window does not hold codex; codex is never metered (no SPEND_LIMIT_USD, no reservation, no spend) and METERED=1 in a
# profile file with HARNESS=codex makes it ineligible, the reason naming the key. Every check prints PASS or FAIL on a line
# of its own, and the file runs to its end whatever is missing.
#   sh scheduler/capacity-s27.test.sh   (make test)
#
# The interface this file fixes, beside the one scheduler/capacity.test.sh fixes:
#   a codex session is a folder state/REPO/node/ID with `profile` (codex or a profile file's name), `harness` (codex) and
#   the raw session.jsonl; its usage event (status rejected, windows {}, reset or null) is read by capacity.py itself, the
#   folder's profile (or a later start event's) naming the profile it holds; the observation of an event with no time is
#   the raw log's mtime (usage.observation), and a hold with no reset lasts COOLDOWN from it (default 300 s).
#   the built-in profile `codex` has no file; a profile file with HARNESS=codex (no AUTH) is a codex profile too.
#   capacity.py runs with TZ=UTC (the recorded date-form reset is local time).
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S27-capacity.XXXXXX") && [ -d "$tmp" ] || exit 1
cleanup() {
	chmod -R u+w "$tmp" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT
. "$src/testdata/lib/common.sh"
# The synthetic subscription is available to capacity, independently of the recorded session rejections.
mkdir -p "$tmp/s45-bin" "$tmp/s45-login" || exit 1
ln -s "$src/testdata/harness/codex/codex" "$tmp/s45-bin/codex" || exit 1
printf 'chatgpt\n' >"$tmp/s45-login/fake-login"
export PATH="$tmp/s45-bin:$PATH" CODEX_HOME="$tmp/s45-login"
unset NOODLEBOT_DATA NOODLEBOT_VERSION SCHED_PROFILE SCHED_PROFILES SCHED_HARNESS SCHED_MAX SCHED_START_GAP \
	USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN USAGE_PROBE USAGE_PROBE_AGE USAGE_PROBE_EVERY \
	METERED SPEND_LIMIT_USD SPEND_UNKNOWN_USD SPEND_RESERVE_USD MAX_SESSIONS COOLDOWN HARNESS
fx=$src/testdata/harness/codex

home=$tmp/home
mkdir -p "$home/.config/noodlebot/profiles"
printf 'stand-in\n' >"$home/.config/noodlebot/oauth-token"   # the credential of the built-in anthropic profile
T=$(date +%s)   # every mtime and every --now is relative to this clock (or to the recorded reset), so no case depends on when it runs
r5=$((T + 4 * 3600)) r7=$((T + 3 * 86400))
R=$(((T / 60) * 60 + 3600))   # the reset of the generated usage limit: a whole minute, an hour from now

# prof <name> <lines...>: a profile file of KEY=value lines.
prof() { n=$1; shift; printf '%s\n' "$@" >"$home/.config/noodlebot/profiles/$n"; }
prof cdx HARNESS=codex COOLDOWN=60
prof cdxp HARNESS=codex
prof cdxm HARNESS=codex METERED=1
prof cdxl HARNESS=codex METERED=1 SPEND_LIMIT_USD=5

# cap <data root> <now> COMMAND...: capacity.py in the test's environment; sets out (stdout), err (stderr), rc.
cap() {
	_cd=$1 _cn=$2
	shift 2
	out=$(NOODLEBOT_DATA=$_cd HOME=$home TZ=UTC SCHED_START_GAP=60 python3 -I "$src/capacity.py" --now "$_cn" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
# isnone: the last stdout was a refusal ("none", then the reasons).
isnone() { case $out in none | none:*) return 0 ;; esac; return 1; }
# pick <data root> <now> <profiles> <key>: select <profiles>, claiming under the unit folder <key>; prints nothing, sets out.
pick() { cap "$1" "$2" select --profiles "$3" --claim "$(unit "$1" repo node "$4")"; }
# unit <data root> <repo> <kind> <ID>: a unit folder (a claim's key); prints its path.
unit() { mkdir -p "$1/state/$2/$3/$4" && printf '%s' "$1/state/$2/$3/$4"; }
# sess <data root> <repo> <kind> <ID> <profile>: a session folder whose profile file names the profile; prints its path.
sess() { mkdir -p "$1/state/$2/$3/$4" && printf '%s\n' "$5" >"$1/state/$2/$3/$4/profile" && printf '%s' "$1/state/$2/$3/$4"; }
# cx <data root> <ID> <profile> <raw log> <mtime>: a codex session folder of the profile, its raw log copied from <raw log>
# and set to <mtime> (the usage event's observation).
cx() {
	_f=$(sess "$1" repo node "$2" "$3")
	printf 'codex\n' >"$_f/harness"
	cp "$4" "$_f/session.jsonl"
	touch -d "@$5" "$_f/session.jsonl"
}
# genlimit <file> <reset>: Codex's usage-limit output, in the shape of the recorded limit-date.jsonl, with the reset
# (epoch seconds, a whole minute) in its full-date form.
genlimit() {
	_w=$(LC_ALL=C TZ=UTC date -d "@$2" '+%b %dth, %Y %I:%M %p')
	_m="You've hit your usage limit. Upgrade to Plus to continue using Codex, or try again at $_w."
	printf '{"type":"thread.started","thread_id":"01a25a3e-e100-7a1b-82c3-d4e5f6071829"}\n{"type":"turn.started"}\n{"type":"error","message":"%s"}\n{"type":"turn.failed","error":{"message":"%s"}}\n' "$_m" "$_m" >"$1"
}
# ev <folder> <5h utilization> <5h resetsAt> <5h status>: an anthropic rate_limit_event in the folder's session.jsonl, ten
# minutes before the clock.
ev() {
	mkdir -p "$1"
	printf '{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s,"status":"%s"},"seven_day":{"utilization":0.30,"resetsAt":%s,"status":"allowed"}}}}\n' \
		"$2" "$3" "$4" "$r7" >>"$1/session.jsonl"
	touch -d "@$((T - 600))" "$1/session.jsonl"
}
# rec <record> <profile> <field path> <want>: 0 when the record's field is <want>: true, false, null, a string or a number.
rec() {
	python3 -I -c '
import json, sys
path, prof, field, want = sys.argv[1:5]
try:
    v = json.load(open(path))["profiles"][prof]
    for k in field.split("."):
        v = v[k]
except Exception:
    sys.exit(1)
if want in ("true", "false"):
    ok = (v is True or v == 1) if want == "true" else (v is False or v == 0)
elif want == "null":
    ok = v is None
else:
    try:
        w = float(want)
    except ValueError:
        ok = v == want
    else:
        ok = isinstance(v, (int, float)) and not isinstance(v, bool) and abs(float(v) - w) < 1e-9
sys.exit(0 if ok else 1)
' "$@"
}
# claimsof <record> <profile>: the reserve of each claim the profile holds, space separated ("absent" when unreadable).
claimsof() {
	python3 -I -c '
import json, sys
try:
    cl = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]].get("claims", {})
    print(" ".join("0" if c["reserve"] == 0 else str(c["reserve"]) for c in cl.values()))
except Exception:
    print("absent")
' "$1" "$2"
}
# expect <name> <profiles> <want>: the last select printed <want> (the profile it chose).
expect() {
	if [ "$out" = "$3" ]; then pass "$1"; else fail "$1 (want [$3], got rc $rc, out [$out], err [$err])"; fi
}

echo "== S27-AC-1: a Codex usage limit with a reset holds codex until that reset"
genlimit "$tmp/limit-gen.jsonl" "$R"
r1=$tmp/r1
cx "$r1" L1 codex "$tmp/limit-gen.jsonl" "$((T - 600))"
pick "$r1" "$((R - 60))" codex,anthropic K1
expect "S27-AC-1: select --profiles codex,anthropic prints anthropic a minute before the reset" x anthropic
rf=$r1/state/capacities.json
if rec "$rf" codex hard true && rec "$rf" codex available false && rec "$rf" anthropic hard false && rec "$rf" anthropic available true; then
	pass "S27-AC-1: the record holds codex (hard, unavailable) and leaves anthropic available"
else fail "S27-AC-1: the record of codex is not hard and unavailable, or anthropic's is not available (codex hard: $(rec "$rf" codex hard true && echo y || echo n))"; fi
pick "$r1" "$((R - 60))" codex K2
if isnone && case $out in *codex*) true ;; *) false ;; esac; then
	pass "S27-AC-1: select --profiles codex alone is refused before the reset, the refusal naming codex"
else fail "S27-AC-1: select --profiles codex alone was not refused with a reason naming codex before the reset (out [$out])"; fi
pick "$r1" "$((R + 60))" codex,anthropic K3
expect "S27-AC-1: select --profiles codex,anthropic prints codex a minute after the reset" x codex
if rec "$rf" codex hard false && rec "$rf" codex available true; then
	pass "S27-AC-1: after the reset the record of codex is not hard and is available"
else fail "S27-AC-1: after the reset the record of codex is still hard or unavailable"; fi

r2=$tmp/r2   # the same limit, with no reset passed: the recorded Codex output, whose reset is 2026-12-09T15:15:00Z
cx "$r2" L1 codex "$fx/limit-date.jsonl" "$((T - 600))"
pick "$r2" "$((1796829300 - 60))" codex,anthropic K1
expect "S27-AC-1: the recorded limit-date output holds codex a minute before its reset (anthropic is chosen)" x anthropic
pick "$r2" "$((1796829300 + 60))" codex,anthropic K2
expect "S27-AC-1: the recorded limit-date output releases codex a minute after its reset" x codex

r3=$tmp/r3   # an anthropic rejected window holds anthropic only
cx "$r3" N1 codex "$fx/normal.jsonl" "$((T - 600))"
ev "$(sess "$r3" repo node A1 anthropic)" 0.99 "$r5" rejected
pick "$r3" "$T" codex,anthropic K1
expect "S27-AC-1: an anthropic rejected window does not hold codex (select --profiles codex,anthropic prints codex)" x codex
pick "$r3" "$T" anthropic K2
if isnone; then pass "S27-AC-1: the same anthropic rejected window does hold anthropic (the fixture is in effect)"
else fail "S27-AC-1: the anthropic rejected window did not hold anthropic (out [$out])"; fi

r4=$tmp/r4   # control: a codex session with no limit leaves codex eligible at the same instant
cx "$r4" N1 codex "$fx/normal.jsonl" "$((T - 600))"
pick "$r4" "$((R - 60))" codex,anthropic K1
expect "S27-AC-1: with no usage limit in the codex session's events, codex is chosen first" x codex

echo "== S27-AC-2: a Codex usage limit with no reset holds codex for COOLDOWN and no longer"
O=$((T - 100))   # the observation: the raw log's mtime
r5d=$tmp/r5d
cx "$r5d" L1 codex "$fx/limit-none.jsonl" "$O"
pick "$r5d" "$((O + 60))" codex,anthropic K1
expect "S27-AC-2: a limit with no reset holds codex a minute after it (anthropic is chosen)" x anthropic
pick "$r5d" "$((O + 299))" codex,anthropic K2
expect "S27-AC-2: ... still held at COOLDOWN (default 300 s) less a second" x anthropic
pick "$r5d" "$((O + 301))" codex,anthropic K3
expect "S27-AC-2: ... and released a second after COOLDOWN" x codex

r6=$tmp/r6   # a profile file's COOLDOWN is the hold's length
cx "$r6" L1 cdx "$fx/limit-none.jsonl" "$O"
pick "$r6" "$((O + 59))" cdx,anthropic K1
expect "S27-AC-2: a codex profile file with COOLDOWN=60 holds its profile 59 s after the limit" x anthropic
pick "$r6" "$((O + 61))" cdx,anthropic K2
expect "S27-AC-2: ... and releases it 61 s after the limit, the 300 s default not applying" x cdx

echo "== S27-AC-3: codex is never metered"
r7d=$tmp/r7d
pick "$r7d" "$T" codex,anthropic K1
expect "S27-AC-3: codex is eligible with no profile file and no SPEND_LIMIT_USD" x codex
rf=$r7d/state/capacities.json
if rec "$rf" codex metered false && rec "$rf" codex settled_usd 0 && rec "$rf" codex reserved_usd 0 &&
	rec "$rf" codex unknown_usd 0 && rec "$rf" codex exposure_usd 0 && rec "$rf" codex admission_limit_usd null; then
	pass "S27-AC-3: the record of codex is not metered and shows no spend, no reservation and no admission budget"
else fail "S27-AC-3: the record of codex shows a metering or spend field (metered/settled/reserved/unknown/exposure/limit)"; fi
if [ "$(claimsof "$rf" codex)" = 0 ]; then pass "S27-AC-3: the selection of codex recorded its claim with reserve 0"
else fail "S27-AC-3: codex's claim reserves [$(claimsof "$rf" codex)], not 0"; fi
cap "$r7d" "$T" settle --profile codex --claim "$r7d/state/repo/node/K1" --basis none
cap "$r7d" "$T" refresh --profile codex
if rec "$rf" codex unknown_usd 0 && rec "$rf" codex settled_usd 0 && rec "$rf" codex reserved_usd 0; then
	pass "S27-AC-3: a codex session that ended with no result charges no unknown spend"
else fail "S27-AC-3: settling a codex session left spend or a reservation on codex"; fi

pick "$tmp/r7p" "$T" cdxp,anthropic K1
expect "S27-AC-3: a profile file with HARNESS=codex alone (no AUTH, no SPEND_LIMIT_USD) is eligible" x cdxp

r8=$tmp/r8
pick "$r8" "$T" cdxm,anthropic K1
expect "S27-AC-3: HARNESS=codex with METERED=1 is skipped (anthropic is chosen)" x anthropic
pick "$r8" "$T" cdxm K2
if isnone && case $out in *cdxm*METERED* | *METERED*cdxm*) true ;; *) false ;; esac; then
	pass "S27-AC-3: the refusal of HARNESS=codex with METERED=1 names the profile and the key METERED"
else fail "S27-AC-3: select --profiles cdxm gave no refusal naming cdxm and METERED (out [$out])"; fi
case $out in *METERED=*) fail "S27-AC-3: the refusal repeats a line of the profile file (SPEC principle 4): [$out]" ;; *) pass "S27-AC-3: the refusal repeats no line of the profile file" ;; esac
pick "$r8" "$T" cdxl K3
if isnone && case $out in *METERED*) true ;; *) false ;; esac; then
	pass "S27-AC-3: a SPEND_LIMIT_USD does not make a metered codex profile eligible; the reason names METERED"
else fail "S27-AC-3: select --profiles cdxl (METERED=1 and a SPEND_LIMIT_USD) was not refused naming METERED (out [$out])"; fi

[ "$fails" -eq 0 ] || exit 1

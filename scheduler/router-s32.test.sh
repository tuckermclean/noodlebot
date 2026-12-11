#!/bin/sh
# S32 routed-sessions (slice 1): scheduler/router.py start picks the rung of a session start from the unit's failed starts and
# scheduler/router.py refused holds a refused model. Covers S32-AC-2 (the rung, the needs, --priority and the pool allowlist) and the
# router part of S32-AC-3 (the hold, the exclusion, the move sideways within the rung, the end of a hold). The loop's use of both
# (the start, the wait line, the end of a refused session) is scheduler/loop-s32.test.sh's. Every case is a PASS or FAIL line of
# its own and the file runs to its end whatever is missing: while router.py has no `start` or `refused` command (or no file at all)
# each case sees a refusal or the status 127, so no case passes without the subject.
#
# The interface these tests pin (the implementer builds it):
#
#   python3 -I scheduler/router.py start --state DIR --role ROLE --kind KIND [--policy FILE] [--catalog FILE] [--priority] [--unit KIND/ID]
#     DIR is the unit's state folder (absolute); FILE defaults to $HOME/.config/noodlebot/models.json (policy) and to
#     $HOME/.config/noodlebot/catalog.json (catalog). KIND is node, followup, update, feedback, adopt, triage, pickup or review.
#     The rung is k = the integer in DIR/starts (missing, empty or not a number: 0) + 1, capped at ROLE's ladder length; the pick is
#     asked for the 0-based rung k - 1 (its "rung" key). start does not change DIR/starts (the loop gives a refused, limited or
#     errored start back). The pick is router.py pick's: --pools is SCHED_PROFILES (comma list) when set non-empty, else
#     SCHED_PROFILE when set non-empty, else every catalog pool; --needs roles for the kinds node followup update feedback only;
#     --priority when given; --exclude-model for each model held in $NOODLEBOT_DATA/state/model-holds.json whose hold has not ended
#     and for each model named at this rung in DIR/refused; the claim key is DIR itself; the routes.jsonl "unit" is --unit.
#     Output as pick: one JSON object, exit 0; or `none` and a line per candidate, exit 1; exit 2 and a message on a bad argument.
#   python3 -I scheduler/router.py refused --state DIR [--catalog FILE]
#     reads DIR/route.json (the pick the unit's last start ran on: name, pool, rung ...), appends "<rung> <name>" to DIR/refused and
#     records {"<name>": {"pool": P, "until": EPOCH}} in $NOODLEBOT_DATA/state/model-holds.json, EPOCH = now + the pool's COOLDOWN
#     (the pool's profile-file COOLDOWN, else 300); holds that have ended are dropped when the file is written and ignored when read.
#     A missing, empty or unreadable route.json: exit 2 with a message on stderr, nothing changed. Else exit 0. DIR/starts is not touched.
#
# "roles" is not a line of a backend's capabilities() (harness.py roles_capable() answers it, FAKE_HARNESS_ROLES=0 turns it off in the
# fake harness), so `--needs roles` must be understood by the router as roles_capable().
#
#   sh scheduler/router-s32.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN SCHED_PROFILE SCHED_PROFILES SCHED_HARNESS
unset FAKE_HARNESS_CAPS FAKE_HARNESS_ROLES SCHED_START_GAP
w=$tmp/S32
mkdir -p "$w" || exit 1
PYOPT=-I

# The pools: sa, sb, sc and sd subscription pools (sd gets a soft hold), sfake on the fake harness, ca a pool with COOLDOWN=120 and
# cb one without a COOLDOWN. Every one holds a readable credential file.
home=$w/home
pd=$home/.config/noodlebot/profiles
mkdir -p "$pd" || exit 1
printf 'k\n' >"$w/key"
for p in sa sb sc sd cb; do printf 'AUTH=api-key\nTOKEN_FILE=%s/key\n' "$w" >"$pd/$p"; done
printf 'AUTH=api-key\nTOKEN_FILE=%s/key\nHARNESS=fake\n' "$w" >"$pd/sfake"
printf 'AUTH=api-key\nTOKEN_FILE=%s/key\nCOOLDOWN=120\n' "$w" >"$pd/ca"

cat >"$w/j.py" <<'PY'
import json, sys
a = sys.argv[1:]
cmd = a[0]
def out(v):
    print(v if isinstance(v, str) else json.dumps(v, sort_keys=True))
try:
    if cmd == "mkcat":   # mkcat OUT name:pool:tier:effort,effort:cost ... (cost: sub)
        ms = []
        for s in a[2:]:
            name, pool, tier, efforts, cost = s.split(":")
            ms.append({"name": name, "pool": pool, "model": "id-" + name, "efforts": efforts.split(","),
                       "tier": int(tier), "cost": "subscription"})
        json.dump({"version": 1, "token_mix": {"input": 3, "output": 1}, "models": ms}, open(a[1], "w"))
    elif cmd == "mkpol":   # mkpol OUT LO:HI:EFFORT ...: every role has the ladder of these rungs
        ladder = [{"tiers": [int(x.split(":")[0]), int(x.split(":")[1])], "effort": x.split(":")[2]} for x in a[2:]]
        d = {"version": 2}
        for r in "orchestrator triage pickup tester slice_reviewer final_reviewer implementer difficult".split():
            d[r] = {"ladder": ladder[:1] if r == "difficult" else ladder}
        json.dump(d, open(a[1], "w"))
    elif cmd == "windows":   # windows CAPACITIES T pool:five:seven ...
        d = json.load(open(a[1]))
        T = int(a[2])
        for s in a[3:]:
            p, f, v = s.split(":")
            win = {"five_hour": {"utilization": float(f), "resetsAt": T + 3600, "status": "allowed", "observed": T - 600},
                   "seven_day": {"utilization": float(v), "resetsAt": T + 3 * 86400, "status": "allowed", "observed": T - 600}}
            d.setdefault("profiles", {}).setdefault(p, {})["windows"] = win
        json.dump(d, open(a[1], "w"), indent=1, sort_keys=True)
    elif cmd == "get":   # get FILE N PATH: a value of the JSON file (N=0) or of its Nth line; PATH dotted
        t = open(a[1]).read()
        v = json.loads(t) if a[2] == "0" else json.loads([l for l in t.splitlines() if l.strip()][int(a[2]) - 1])
        for k in [x for x in a[3].split(".") if x]:
            v = v[int(k)] if isinstance(v, list) else v[k]
        out(v)
    elif cmd == "keys":   # keys FILE: the sorted keys of the object
        out(" ".join(sorted(json.load(open(a[1])))))
    elif cmd == "sethold":   # sethold FILE name:pool:until ...
        d = {}
        for s in a[2:]:
            n, p, u = s.split(":")
            d[n] = {"pool": p, "until": int(u)}
        json.dump(d, open(a[1], "w"))
    elif cmd == "holdchk":   # holdchk FILE NAME POOL LO HI: ok when the hold names POOL and ends between LO and HI
        h = json.load(open(a[1]))[a[2]]
        if h.get("pool") != a[3]:
            print("pool %s" % h.get("pool"))
        elif not (isinstance(h.get("until"), (int, float)) and int(a[4]) <= h["until"] <= int(a[5])):
            print("until %s" % h.get("until"))
        else:
            print("ok")
    elif cmd == "outcome":   # outcome FILE N NAME: the candidate's outcome in the Nth line
        t = open(a[1]).read()
        ls = [l for l in t.splitlines() if l.strip()]
        d = json.loads(ls[-1] if a[2] == "last" else ls[int(a[2]) - 1])
        c = [c for c in d["candidates"] if c["name"] == a[3]]
        out(c[0]["outcome"] if len(c) == 1 else "NOCANDIDATE")
    elif cmd == "claims":   # claims CAPACITIES: every pool and claim key, one per line
        d = json.load(open(a[1]))
        print("\n".join(sorted("%s %s" % (p, k) for p, r in d.get("profiles", {}).items() for k in (r.get("claims") or {}))))
except Exception as e:
    print("ERR %s" % e.__class__.__name__)
PY
j() { python3 $PYOPT "$w/j.py" "$@"; }

n=0
# newroot: a data root of its own in $root, the time $T of its readings, a fresh policy, catalog and unit folders.
newroot() {
	n=$((n + 1))
	root=$w/d$n
	mkdir -p "$root/state" || exit 1
	T=$(date +%s)
	cap=$root/state/capacities.json
	rl=$root/state/routes.jsonl
	holds=$root/state/model-holds.json
	XE=
}
newunit() { dir=$w/unit$n.$1; mkdir -p "$dir" || exit 1; }
cap_() { NOODLEBOT_DATA=$root HOME=$home SCHED_START_GAP=60 python3 $PYOPT "$src/capacity.py" --now "$T" "$@" >/dev/null 2>&1; }
led() {
	for _s in "$@"; do cap_ refresh --profile "${_s%%:*}" || return 1; done
	j windows "$cap" "$T" "$@" >/dev/null
}
# policy <lo:hi:effort>...: the one ladder of every role; catalog <name:pool:tier:efforts:sub>...
policy() { pol=$w/pol$n.json; j mkpol "$pol" "$@"; }
catalog() { cat=$w/cat$n.json; j mkcat "$cat" "$@"; }
XE=
# runr <subcommand> <arguments...>: router.py <subcommand> with HOME, the data root and the variables of $XE; the standard output
# in $tmp/out, the standard error in $tmp/err, the status in $rc (127 when router.py does not exist).
runr() {
	_sub=$1; shift
	: >"$tmp/out"
	: >"$tmp/err"
	rc=0
	if [ ! -f "$src/router.py" ]; then
		rc=127
		echo "no $src/router.py" >"$tmp/err"
		return 0
	fi
	env HOME="$home" NOODLEBOT_DATA="$root" SCHED_START_GAP=60 $XE python3 $PYOPT "$src/router.py" "$_sub" "$@" >"$tmp/out" 2>"$tmp/err"
	rc=$?
	return 0
}
# st <dir> <kind> [arguments]: router.py start for the folder, the role tester, $pol and $cat.
st() { _d=$1; _k=$2; shift 2; runr start --state "$_d" --role tester --kind "$_k" --policy "$pol" --catalog "$cat" "$@"; }
# rf <dir>: router.py refused for the folder.
rf() { runr refused --state "$1" --catalog "$cat"; }
why() { printf 'exit %s; stdout: %s; stderr: %s' "$rc" "$(tr '\n' '|' <"$tmp/out" | cut -c1-200)" "$(tr '\n' '|' <"$tmp/err" | cut -c1-200)"; }
# picked <name> <rung>: the last run exited 0 and its stdout is a JSON object with this name and 0-based rung.
picked() { [ "$rc" -eq 0 ] && [ "$(j get "$tmp/out" 0 name)" = "$1" ] && [ "$(j get "$tmp/out" 0 rung)" = "$2" ]; }
ck() { _n=$1; shift; if "$@"; then pass "$_n"; else fail "$_n ($(why))"; fi; }
# refusal: exit 2 and a message that is not argparse's complaint about an unknown command.
refusal() { [ "$rc" -eq 2 ] && [ -s "$tmp/err" ] && ! grep -qiE 'invalid choice|^usage:|unrecognized arguments' "$tmp/err"; }
# outcome_has <name> <regexp>: the candidate's outcome in the first routes.jsonl line matches the regexp.
outcome_has() { j outcome "$rl" 1 "$1" | grep -qiE -- "$2"; }
# last_has <name> <regexp>: the same in the last routes.jsonl line (the last decision).
last_has() { j outcome "$rl" last "$1" | grep -qiE -- "$2"; }
# route <dir> <name> <pool> <rung>: the route.json of a unit's last start.
route() { printf '{"name": "%s", "pool": "%s", "harness": "claude-code", "model": "id-%s", "tier": 1, "effort": "low", "rung": %s}\n' "$2" "$3" "$2" "$4" >"$1/route.json"; }
# nothing_changed: a refusal (exit 2 and a message) that left no holds file and no refused file.
nothing_changed() { refusal && [ ! -e "$holds" ] && [ ! -e "$dir/refused" ]; }
# none_excluded: the last run said none and its record gives m2 and m2b the reason that they are excluded.
none_excluded() { [ "$rc" -eq 1 ] && last_has m2 '^not qualified: .*exclude' && last_has m2b '^not qualified: .*exclude'; }
# refused_is <dir> <text>: the unit's refused file holds exactly the text
refused_is() { [ "$(cat "$1/refused" 2>/dev/null)" = "$2" ]; }

# --- S32-AC-2: the rung is the unit's failed starts plus one, capped at the ladder's length ----------------------------------------
# Three rungs: tier 1 low, tier 2 medium, tier 3 high; two models at tier 2.
newroot; policy 1:1:low 2:2:medium 3:3:high
catalog m1:sa:1:low,medium,high:sub m2:sb:2:low,medium,high:sub m2b:sc:2:low,medium,high:sub m3:sa:3:low,medium,high:sub
newunit none
st "$dir" node
ck "S32-AC-2: a unit with no starts file starts on the ladder's first rung (rung 0, the tier 1 model)" picked m1 0
newunit empty; : >"$dir/starts"
st "$dir" node
ck "S32-AC-2: an empty starts file counts as no failed start (first rung)" picked m1 0
newunit junk; echo 'many' >"$dir/starts"
st "$dir" node
ck "S32-AC-2: a starts file that is not a number counts as no failed start (first rung)" picked m1 0
newunit s0; echo 0 >"$dir/starts"
st "$dir" node
ck "S32-AC-2: 0 failed starts: the first rung" picked m1 0
newunit s1; echo 1 >"$dir/starts"
st "$dir" node
ck "S32-AC-2: 1 failed start: the second rung (rung 1, the tier 2 model)" picked m2 1
s1dir=$dir
newunit s2; echo 2 >"$dir/starts"
st "$dir" node
ck "S32-AC-2: 2 failed starts: the third rung (rung 2, the tier 3 model)" picked m3 2
newunit s3; echo 3 >"$dir/starts"
st "$dir" node
ck "S32-AC-2: more failed starts than the ladder has rungs: the last rung, rung 2 (3 failed starts)" picked m3 2
newunit s9; echo 9 >"$dir/starts"
st "$dir" node
ck "S32-AC-2: more failed starts than the ladder has rungs: the last rung, rung 2 (9 failed starts)" picked m3 2
st "$s1dir" node
ck "S32-AC-2: start does not change the unit's starts (the loop gives a start back or counts it)" test "$rc" -eq 0 -a "$(cat "$s1dir/starts")" = 1
# the claim key is the state folder, the record's unit is --unit
newroot; policy 1:1:low 2:2:medium 3:3:high
catalog m1:sa:1:low,medium,high:sub m2:sb:2:low,medium,high:sub m2b:sc:2:low,medium,high:sub m3:sa:3:low,medium,high:sub
newunit claim; echo 1 >"$dir/starts"
st "$dir" node --unit node/Q1
ck "S32-AC-2: with --unit the routes.jsonl record names that unit and the rung, the role" \
	test "$rc" -eq 0 -a "$(j get "$rl" 1 unit)" = node/Q1 -a "$(j get "$rl" 1 rung)" = 1 -a "$(j get "$rl" 1 role)" = tester
ck "S32-AC-2: the chosen pool's claim key is the unit's state folder" test "$(j claims "$cap" | grep -c -x "sb $dir")" = 1

# --- S32-AC-2: the rung from starts, the policy and the catalog at their defaults under $HOME/.config/noodlebot -----------------
newroot; policy 1:1:low 2:2:medium
catalog m1:sa:1:low,medium:sub m2:sb:2:low,medium:sub
cp "$pol" "$home/.config/noodlebot/models.json"; cp "$cat" "$home/.config/noodlebot/catalog.json"
newunit dflt; echo 1 >"$dir/starts"
runr start --state "$dir" --role tester --kind node
ck "S32-AC-2: without --policy and --catalog the files under \$HOME/.config/noodlebot are read" picked m2 1

# --- S32-AC-2: a start given back adds no rung; --needs roles for the role-dispatching kinds -----------------------------------
# A start the loop gives back (hard limit, provider error, model refusal) leaves the count where it was: the same rung is asked.
newroot; policy 1:1:low 2:2:medium
catalog m1:sa:1:low,medium:sub m2:sb:2:low,medium:sub m2b:sc:2:low,medium:sub
newunit back; echo 1 >"$dir/starts"
st "$dir" node
ck "S32-AC-2: the unit's first start of the rung runs on the first model of rung 1" picked m2 1
echo 2 >"$dir/starts"; echo 1 >"$dir/starts"   # the second start ended on a limit: the loop gave it back (count 1 again)
st "$dir" node
ck "S32-AC-2: a start given back leaves the count and the rung unchanged (rung 1 again)" picked m2 1

# --needs roles: the fake-harness pool says roles_capable() false (FAKE_HARNESS_ROLES=0); the claude-code pool sa has roles.
newroot; policy 1:1:low
catalog fk:sfake:1:low:sub re:sa:1:low:sub
led sfake:0.10:0.10 sa:0.50:0.50
for k in node followup update feedback; do
	newunit "r$k"
	XE=FAKE_HARNESS_ROLES=0
	st "$dir" "$k"
	ck "S32-AC-2: kind $k dispatches role agents: the pool whose harness lacks roles is passed over, the claude-code pool is picked" picked re 0
done
ck "S32-AC-2: the pool passed over is named not qualified, its reason naming roles" outcome_has fk '^not qualified: .*roles'
for k in adopt triage pickup review; do
	newroot; policy 1:1:low
	catalog fk:sfake:1:low:sub re:sa:1:low:sub
	led sfake:0.10:0.10 sa:0.50:0.50
	newunit "r$k"
	XE=FAKE_HARNESS_ROLES=0
	st "$dir" "$k"
	ck "S32-AC-2: kind $k needs no role agents: the pool whose harness lacks roles is still picked (least used)" picked fk 0
done

# --- S32-AC-2: --pools is SCHED_PROFILES, else SCHED_PROFILE, else every catalog pool --------------------------------------------
newroot; policy 1:1:low
catalog pa:sa:1:low:sub pb:sb:1:low:sub pc:sc:1:low:sub
newunit pools
st "$dir" node
ck "S32-AC-2: with neither SCHED_PROFILES nor SCHED_PROFILE every catalog pool is allowed (the first model)" picked pa 0
newroot; policy 1:1:low
catalog pa:sa:1:low:sub pb:sb:1:low:sub pc:sc:1:low:sub
newunit pools; XE=SCHED_PROFILES=sc,sb
st "$dir" node
ck "S32-AC-2: SCHED_PROFILES, a comma list, allows only its pools (sa is out: the first model of sb is picked)" picked pb 0
ck "S32-AC-2: a model outside SCHED_PROFILES is not qualified, its outcome naming --pools" outcome_has pa '^not qualified: .*--pools'
newroot; policy 1:1:low
catalog pa:sa:1:low:sub pb:sb:1:low:sub pc:sc:1:low:sub
newunit pools; XE=SCHED_PROFILE=sc
st "$dir" node
ck "S32-AC-2: with no SCHED_PROFILES, SCHED_PROFILE allows its pool only" picked pc 0
newroot; policy 1:1:low
catalog pa:sa:1:low:sub pb:sb:1:low:sub pc:sc:1:low:sub
newunit pools; XE="SCHED_PROFILES=sb SCHED_PROFILE=sc"
st "$dir" node
ck "S32-AC-2: SCHED_PROFILES wins over SCHED_PROFILE" picked pb 0
newroot; policy 1:1:low
catalog pa:sa:1:low:sub pb:sb:1:low:sub pc:sc:1:low:sub
newunit pools; XE="SCHED_PROFILES= SCHED_PROFILE=sc"
st "$dir" node
ck "S32-AC-2: an empty SCHED_PROFILES is as unset: SCHED_PROFILE allows its pool" picked pc 0

# --- S32-AC-2: --priority passes a soft hold -------------------------------------------------------------------------------------
newroot; policy 1:1:low
catalog soft:sd:1:low:sub
led sd:0.95:0.30
newunit prio
st "$dir" node
ck "S32-AC-2: without --priority a soft-held pool gives no pick (exit 1, none)" test "$rc" -eq 1 -a "$(sed -n 1p "$tmp/out")" = none
newroot; policy 1:1:low
catalog soft:sd:1:low:sub
led sd:0.95:0.30
newunit prio
st "$dir" node --priority
ck "S32-AC-2: with --priority the soft-held pool is picked" picked soft 0

# --- S32-AC-3: a pool S19 marked ineligible is not picked, with its reason --------------------------------------------------------
newroot; policy 1:1:low
catalog x:sa:1:low:sub y:sb:1:low:sub
led sa:0.10:0.10 sb:0.20:0.20
cap_ hold --profile sa --kind cooldown --until $((T + 900))
newunit cool
st "$dir" node
ck "S32-AC-3: a pool in a provider-error cooldown is not picked (the other pool's model of the rung is)" picked y 0
newroot; policy 1:1:low
catalog x:sa:1:low:sub
led sa:0.10:0.10
cap_ hold --profile sa --kind cooldown --until $((T + 900))
newunit cool
st "$dir" node
ck "S32-AC-3: with the only pool in a cooldown the router says none, exit 1, with the candidate's line" \
	test "$rc" -eq 1 -a "$(sed -n 1p "$tmp/out")" = none -a "$(grep -c '^x ' "$tmp/out")" = 1

# --- S32-AC-3: a refused model is held for its pool's COOLDOWN and excluded until the hold ends ----------------------------------
newroot; policy 1:1:low
catalog ma:ca:1:low:sub mb:cb:1:low:sub
newunit hold; route "$dir" ma ca 0; echo 4 >"$dir/starts"
t0=$(date +%s)
rf "$dir"
t1=$(date +%s)
ck "S32-AC-3: refused exits 0" test "$rc" -eq 0
ck "S32-AC-3: refused holds the model for its pool's COOLDOWN (120 s) in state/model-holds.json under the model's name and pool" \
	test "$(j holdchk "$holds" ma ca $((t0 + 120)) $((t1 + 120)))" = ok
ck "S32-AC-3: refused records the unit's refusal as the rung and the name in DIR/refused" refused_is "$dir" "0 ma"
ck "S32-AC-3: refused does not change the unit's starts" test "$rc" -eq 0 -a "$(cat "$dir/starts")" = 4
newroot; policy 1:1:low
catalog ma:ca:1:low:sub mb:cb:1:low:sub
newunit hold; route "$dir" mb cb 0
t0=$(date +%s)
rf "$dir"
t1=$(date +%s)
ck "S32-AC-3: a pool with no COOLDOWN holds the refused model for 300 s" test "$(j holdchk "$holds" mb cb $((t0 + 300)) $((t1 + 300)))" = ok

# the next start of the same unit runs another model of the same rung, no start used
newroot; policy 1:1:low 2:2:medium 3:3:high
catalog m1:sa:1:low,medium,high:sub m2:sb:2:low,medium,high:sub m2b:sc:2:low,medium,high:sub m3:sa:3:low,medium,high:sub
newunit side; echo 1 >"$dir/starts"
st "$dir" node
ck "S32-AC-3: the unit's start on rung 1 runs the first model of the rung" picked m2 1
printf '%s\n' "$(cat "$tmp/out")" >"$dir/route.json"
rf "$dir"
ck "S32-AC-3: refused takes the pick as it was written to route.json (exit 0)" test "$rc" -eq 0
ck "S32-AC-3: the refusal is the unit's at rung 1 (DIR/refused)" refused_is "$dir" "1 m2"
st "$dir" node
ck "S32-AC-3: the next start of the unit runs the other model of the same rung (m2b on sc, rung 1)" picked m2b 1
ck "S32-AC-3: no start was used: the unit's starts are still 1" test "$rc" -eq 0 -a "$(cat "$dir/starts")" = 1
ck "S32-AC-3: the refused model is named excluded in the decision's record" test "$(j outcome "$rl" 2 m2 | grep -ciE '^not qualified: .*exclude')" = 1
# the hold is the pool's, kept for the others: another unit at the same rung skips the model too, though it never refused it
newunit other; echo 1 >"$dir/starts"
st "$dir" node
ck "S32-AC-3: another unit at the same rung does not get the held model either" picked m2b 1
newunit other0; echo 0 >"$dir/starts"
st "$dir" node
ck "S32-AC-3: a hold on a model of rung 1 leaves rung 0 alone" picked m1 0
# the second refusal, nothing is eligible on the rung: no climb to rung 2, none with a line per candidate
newunit side2; echo 1 >"$dir/starts"; route "$dir" m2b sc 1
rf "$dir"
st "$dir" node
ck "S32-AC-3: with every model of the rung held the router says none (exit 1), it does not climb to the next rung" \
	test "$rc" -eq 1 -a "$(sed -n 1p "$tmp/out")" = none
ck "S32-AC-3: the decision's record gives each held model of the rung the reason that it is excluded" \
	none_excluded
ck "S32-AC-3: none names no model outside the rung" test "$rc" -eq 1 -a "$(grep -cE '^(m1|m3) ' "$tmp/out")" = 0

# the unit's own refusals exclude at that rung only
newroot; policy 3:3:low 3:3:medium
catalog ua:sa:3:low,medium:sub ub:sb:3:low,medium:sub
newunit own; printf '0 ua\n' >"$dir/refused"
st "$dir" node
ck "S32-AC-3: a model the unit refused at rung 0 is passed over at rung 0 (the other model is picked)" picked ub 0
echo 1 >"$dir/starts"
st "$dir" node
ck "S32-AC-3: the same refusal does not exclude the model at rung 1" picked ua 1
newunit own2
st "$dir" node
ck "S32-AC-3: another unit that refused nothing gets the first model at rung 0" picked ua 0

# a hold that has ended is ignored; a hold that has not is excluded without any refusal of the unit's
newroot; policy 1:1:low
catalog ha:sa:1:low:sub hb:sb:1:low:sub
T=$(date +%s)
j sethold "$holds" ha:sa:$((T + 600)) >/dev/null
newunit held
st "$dir" node
ck "S32-AC-3: a model held until a time to come is excluded (the other model is picked)" picked hb 0
j sethold "$holds" ha:sa:$((T - 5)) >/dev/null
st "$dir" node
ck "S32-AC-3: a hold that has ended is ignored: the model is picked again" picked ha 0
# an ended hold is dropped when the file is rewritten, a live one is kept
j sethold "$holds" ha:sa:$((T - 5)) hb:sb:$((T + 600)) >/dev/null
newunit rewrite; route "$dir" hb sb 0
rf "$dir"
ck "S32-AC-3: refused drops the holds that have ended and keeps the live ones when it writes the file" test "$(j keys "$holds")" = "hb"
j sethold "$holds" ha:sa:$((T + 600)) >/dev/null
newunit rewrite2; route "$dir" hb sb 0
rf "$dir"
ck "S32-AC-3: refused keeps another model's live hold and adds its own" test "$(j keys "$holds")" = "ha hb"

# a route.json that cannot be used changes nothing and exits 2
newroot; policy 1:1:low
catalog ma:ca:1:low:sub
newunit noroute
rf "$dir"
ck "S32-AC-3: refused with no route.json exits 2 with a message" refusal
ck "S32-AC-3: refused with no route.json changes nothing (no holds file, no refused file)" nothing_changed
newunit emptyroute; : >"$dir/route.json"
rf "$dir"
ck "S32-AC-3: refused with an empty route.json exits 2 with a message" refusal
ck "S32-AC-3: refused with an empty route.json changes nothing" nothing_changed
newunit junkroute; echo 'not json {' >"$dir/route.json"
rf "$dir"
ck "S32-AC-3: refused with a route.json that is not JSON exits 2 with a message" refusal
ck "S32-AC-3: refused with a route.json that is not JSON changes nothing" nothing_changed

[ "$fails" -eq 0 ]

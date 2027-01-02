#!/bin/sh
# S31 market-router (slice B): scheduler/router.py pick returns the best-value qualified catalog model whose pool has capacity
# now, claims that pool through T06's selection (scheduler/capacity.py select) and records the decision in
# $NOODLEBOT_DATA/state/routes.jsonl. Covers S31-AC-2 (the candidates), S31-AC-3 (the order), S31-AC-4 (the claim) and
# S31-AC-5 (the record). The policy file's version 2 format is scheduler/models-s31.test.sh's; the README is
# scheduler/readme-s31.test.sh's. The catalogs and policies are written below, one per case, into a scratch folder; the pools are
# profile files written into a scratch $HOME/.config/noodlebot/profiles/, and each case keeps a data root of its own, whose
# state/capacities.json is made by scheduler/capacity.py's own commands (as scheduler/testdata/lib/capacity-t06.sh does) plus
# the window readings no command sets. Every case is a PASS or FAIL line of its own and the file runs to its end whatever is
# missing: while scheduler/router.py does not exist each case sees the status 127, so no case passes without the subject.
#
# The interface these tests pin (the implementer builds it):
#
#   python3 -I scheduler/router.py pick --policy FILE --catalog FILE --role ROLE --rung K [--exclude-model NAME]...
#       [--exclude-pool POOL]... [--pools A,B] [--needs CAPABILITY]... [--priority] --unit KIND/ID
#     run with HOME (the pools' profile files) and NOODLEBOT_DATA (the runtime root) in its environment, and SCHED_START_GAP
#     (T06's) set; FILE is a version 2 policy (rung K of ROLE's ladder gives the tiers LO..HI and the effort) and a version 1
#     catalog of S30. A catalog model is a candidate when its tier is in LO..HI, its efforts include the effort, its name is
#     not excluded, its pool is not excluded and is in the --pools allowlist when one is given, and its pool's harness (S26's
#     selection, catalog.harness_of) has every --needs capability (harness.py's capabilities). The candidates' order: the
#     subscription models first, the one whose pool's most used window (the highest utilization among the pool's windows in
#     T06's record, state/capacities.json) is least used leading; then the metered models by blended price (token_mix.input x
#     input_usd_per_mtok + token_mix.output x output_usd_per_mtok, the mix normalised to sum 1), cheapest first; a tie keeps the
#     catalog's order. In that order the router asks capacity.py select --profiles POOL (--priority when given) for the model's
#     pool: the first pool selected keeps its claim (and, when metered, its reservation), under a claim key made from --unit that
#     holds the unit's ID as a substring, and its model is the pick. A refused pool's reason (capacity.py's own text after
#     "none: ") is kept for each of its models.
#     Not pinned: the order of a pool that has no reading in the record, and the claim key when --unit is absent.
#     A pick: exit 0 and one JSON object on stdout with exactly the keys name, pool, harness, model, tier, effort, rung (the
#       catalog model's own fields; effort is the rung's; rung the number asked).
#     Nothing selected: exit 1, the first stdout line is `none`, then one line per candidate that holds its model name and the
#       reason it was refused; no claim is made anywhere in capacities.json.
#   $NOODLEBOT_DATA/state/routes.jsonl: each decision, a pick or none, appends exactly one JSON line with exactly the keys
#     time, unit (the --unit value), role, rung (number), tiers ([LO, HI]), effort, candidates and pick. candidates is a list of
#     objects with exactly name, key (the candidate's order key; its form is free, it is not null) and outcome: `chosen`,
#     `refused: <reason>` (the reason holds capacity.py's text) or `not qualified: <reason>`; every catalog model that is not
#     a candidate is listed as not qualified, its reason naming why: the word "tier" (outside the rung's range), "effort" (not
#     among its efforts), "exclude" (model or pool excluded), "--pools" (outside the allowlist), the capability's own name
#     (the harness lacks it). pick is the pick's object (as on stdout) or the string "none".
#
#   sh scheduler/router.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN SCHED_PROFILE SCHED_HARNESS
unset FAKE_HARNESS_CAPS SCHED_START_GAP
w=$tmp/S31
mkdir -p "$w" || exit 1
PYOPT=-I

# The pools. sa, sb: subscription pools; smax: a subscription pool with one session slot; sd: a subscription pool (the soft
# hold's); sfake: a subscription pool on the fake harness; m1, m2: metered pools (admission budget 5.00, reserve 0.40); mt: a
# metered pool with a small budget (2.00, reserve 0.50). Every one holds a readable credential file.
home=$w/home
pd=$home/.config/noodlebot/profiles
mkdir -p "$pd" || exit 1
printf 'k\n' >"$w/key"
for p in sa sb sd; do printf 'AUTH=api-key\nTOKEN_FILE=%s/key\n' "$w" >"$pd/$p"; done
printf 'AUTH=api-key\nTOKEN_FILE=%s/key\nMAX_SESSIONS=1\n' "$w" >"$pd/smax"
printf 'AUTH=api-key\nTOKEN_FILE=%s/key\nHARNESS=fake\n' "$w" >"$pd/sfake"
for p in m1 m2; do printf 'AUTH=api-key\nTOKEN_FILE=%s/key\nMETERED=1\nSPEND_LIMIT_USD=5.00\nSPEND_RESERVE_USD=0.40\n' "$w" >"$pd/$p"; done
printf 'AUTH=api-key\nTOKEN_FILE=%s/key\nMETERED=1\nSPEND_LIMIT_USD=2.00\nSPEND_RESERVE_USD=0.50\n' "$w" >"$pd/mt"

# j.py: the JSON helpers (the files are written, read and compared with the standard library only).
cat >"$w/j.py" <<'PY'
import json, sys
a = sys.argv[1:]
cmd = a[0]
def load(path, n):
    t = open(path).read()
    if n == 0:
        return json.loads(t)
    return json.loads([l for l in t.splitlines() if l.strip()][n - 1])
def out(v):
    print(v if isinstance(v, str) else json.dumps(v, sort_keys=True))
try:
    if cmd == "mkcat":   # mkcat OUT name:pool:tier:effort,effort:cost ... (cost: sub or IN/OUT)
        ms = []
        for s in a[2:]:
            name, pool, tier, efforts, cost = s.split(":")
            if cost != "sub":
                i, o = cost.split("/")
                cost = {"input_usd_per_mtok": float(i), "output_usd_per_mtok": float(o)}
            else:
                cost = "subscription"
            ms.append({"name": name, "pool": pool, "model": "id-" + name, "efforts": efforts.split(","),
                       "tier": int(tier), "cost": cost})
        json.dump({"version": 1, "token_mix": {"input": 3, "output": 1}, "models": ms}, open(a[1], "w"))
    elif cmd == "mkpol":   # mkpol OUT LO HI EFFORT: every role has the one rung
        rung = {"tiers": [int(a[2]), int(a[3])], "effort": a[4]}
        d = {"version": 2}
        for r in "orchestrator triage pickup tester slice_reviewer final_reviewer implementer difficult".split():
            d[r] = {"ladder": [rung]}
        json.dump(d, open(a[1], "w"))
    elif cmd == "windows":   # windows CAPACITIES T pool:five:seven ... (readings observed 10 minutes before T)
        d = json.load(open(a[1]))
        T = int(a[2])
        for s in a[3:]:
            p, f, v = s.split(":")
            win = {"five_hour": {"utilization": float(f), "resetsAt": T + 3600, "status": "allowed", "observed": T - 600},
                   "seven_day": {"utilization": float(v), "resetsAt": T + 3 * 86400, "status": "allowed", "observed": T - 600}}
            d.setdefault("profiles", {}).setdefault(p, {})["windows"] = win
        json.dump(d, open(a[1], "w"), indent=1, sort_keys=True)
    elif cmd == "get":   # get FILE N PATH: a value of the JSON file (N=0) or of its Nth line; PATH dotted, a number indexes a list
        v = load(a[1], int(a[2]))
        for k in [x for x in a[3].split(".") if x]:
            v = v[int(k)] if isinstance(v, list) else v[k]
        out(v)
    elif cmd == "keys":   # keys FILE N: the sorted keys of the object
        out(" ".join(sorted(load(a[1], int(a[2])))))
    elif cmd == "count":
        print(len([l for l in open(a[1]).read().splitlines() if l.strip()]))
    elif cmd == "outcome":   # outcome FILE N NAME: the candidate's outcome in the Nth line
        c = [c for c in load(a[1], int(a[2]))["candidates"] if c["name"] == a[3]]
        out(c[0]["outcome"] if len(c) == 1 else "NOCANDIDATE")
    elif cmd == "shape":   # shape FILE N: ok, or what is wrong with the Nth line
        d = load(a[1], int(a[2]))
        ks = set(d)
        want = {"time", "unit", "role", "rung", "tiers", "effort", "candidates", "pick"}
        if ks != want:
            print("keys %s" % sorted(ks))
        elif not isinstance(d["candidates"], list) or not d["candidates"]:
            print("no candidates")
        else:
            bad = [c for c in d["candidates"] if not isinstance(c, dict) or set(c) != {"name", "key", "outcome"}
                   or c["key"] is None or not isinstance(c["outcome"], str)
                   or not (c["outcome"] == "chosen" or c["outcome"].startswith(("refused: ", "not qualified: ")))]
            print("ok" if not bad else "bad candidate %s" % json.dumps(bad[0]))
    elif cmd == "unitclaims":   # unitclaims CAPACITIES ID: the pools holding a claim whose key holds ID
        d = json.load(open(a[1]))
        print(" ".join(sorted(p for p, r in d.get("profiles", {}).items() for k in (r.get("claims") or {}) if a[2] in k)))
    elif cmd == "claimreserve":   # claimreserve CAPACITIES ID
        d = json.load(open(a[1]))
        print(" ".join(str(c.get("reserve")) for r in d.get("profiles", {}).values() for k, c in (r.get("claims") or {}).items() if a[2] in k))
    elif cmd == "claims":   # claims CAPACITIES: every pool and claim key, one per line
        d = json.load(open(a[1]))
        print("\n".join(sorted("%s %s" % (p, k) for p, r in d.get("profiles", {}).items() for k in (r.get("claims") or {}))))
except Exception as e:
    print("ERR %s" % e.__class__.__name__)
PY
j() { python3 $PYOPT "$w/j.py" "$@"; }

n=0
# newroot: a data root of its own in $root and the time $T of its readings.
newroot() {
	n=$((n + 1))
	root=$w/d$n
	mkdir -p "$root/state" || exit 1
	T=$(date +%s)
	cap=$root/state/capacities.json
	rl=$root/state/routes.jsonl
}
# cap_ <capacity.py arguments...>: capacity.py as T06's fixture runs it, at --now $T, on $root.
cap_() { NOODLEBOT_DATA=$root HOME=$home SCHED_START_GAP=60 python3 $PYOPT "$src/capacity.py" --now "$T" "$@" >/dev/null 2>&1; }
# led pool:five:seven ...: a record with the pools' windows (refreshed by capacity.py, the readings put in).
led() {
	# Only pristine subscription records are reusable. windows sets all times at this case's T.
	_record=$w/refresh
	for _s in "$@"; do
		case ${_s%%:*} in
			sa|sb|sd|sfake|smax) _record=$_record-${_s%%:*} ;;
			*) _record=; break ;;
		esac
	done
	if [ -f "$cap" ] || [ -z "$_record" ]; then
		for _s in "$@"; do cap_ refresh --profile "${_s%%:*}" || return 1; done
	elif [ -f "$_record" ]; then
		cp "$_record" "$cap" || exit 1
		: >"$root/state/capacities.initialized" && (umask go-w && : >"$root/state/capacities.lock") || exit 1
	else
		for _s in "$@"; do cap_ refresh --profile "${_s%%:*}" || return 1; done
		cp "$cap" "$_record" || exit 1
	fi
	j windows "$cap" "$T" "$@" >/dev/null
}
# why_: capacity.py's own refusal of the pool, the text after "none: " ("" when the pool is selected).
why_() {
	_o=$(NOODLEBOT_DATA=$root HOME=$home SCHED_START_GAP=60 python3 $PYOPT "$src/capacity.py" --now "$T" select --profiles "$1" --claim "$w/probe" 2>/dev/null)
	case $_o in "none: "*) printf '%s' "${_o#none: }" ;; esac
}
# catalog <name:pool:tier:efforts:cost>... into $cat; policy <lo> <hi> <effort> into $pol.
catalog() { cat=$w/cat$n.json; j mkcat "$cat" "$@"; }
policy() {
	pol=$w/pol$n.json
	[ "$#" -eq 3 ] || { j mkpol "$pol" "$@"; return; }
	case "$*" in
		"3 3 medium"|"2 4 medium"|"3 4 high") ;;
		*) j mkpol "$pol" "$@"; return ;;
	esac
	_template=$w/policy-$1-$2-$3
	if [ ! -f "$_template" ]; then
		j mkpol "$pol" "$@" || return 1
		cp "$pol" "$_template" || exit 1
	else
		cp "$_template" "$pol" || exit 1
	fi
}
XE=
# rp <router.py pick arguments...>: router.py with HOME and the data root; the standard output in $tmp/out, the standard error
# in $tmp/err and the status in $rc; 127 when scheduler/router.py does not exist. The role is tester, the rung 0 and the unit
# rt$n (kind node) unless the arguments say otherwise.
rp() {
	: >"$tmp/out"
	: >"$tmp/err"
	rc=0
	if [ ! -f "$src/router.py" ]; then
		rc=127
		echo "no $src/router.py" >"$tmp/err"
		return 0
	fi
	env HOME="$home" NOODLEBOT_DATA="$root" SCHED_START_GAP=60 ${XE:+$XE} python3 $PYOPT "$src/router.py" pick \
		--policy "$pol" --catalog "$cat" --role tester --rung 0 "$@" >"$tmp/out" 2>"$tmp/err"
	rc=$?
	return 0
}
unit() { echo "node/rt$n"; }
why() { printf 'exit %s; stdout: %s; stderr: %s' "$rc" "$(tr '\n' '|' <"$tmp/out" | cut -c1-200)" "$(tr '\n' '|' <"$tmp/err" | cut -c1-200)"; }
# picked <name>: the last run exited 0 and its stdout is a JSON object whose name is <name>.
picked() { [ "$rc" -eq 0 ] && [ "$(j get "$tmp/out" 0 name)" = "$1" ]; }
# ck <name> <command...>: PASS when the command succeeds, else FAIL with the last run's output.
ck() { _n=$1; shift; if "$@"; then pass "$_n"; else fail "$_n ($(why))"; fi; }
# ocname <name> <candidate> <regexp>: the candidate's outcome in the first routes.jsonl line matches the case-insensitive regexp.
ocname() { _o=$(j outcome "$rl" 1 "$2"); if printf '%s\n' "$_o" | grep -qiE -- "$3"; then pass "$1"; else fail "$1 (outcome of $2: $_o)"; fi; }

# --- S31-AC-3: the order -----------------------------------------------------------------------------------------------------
# Two subscription pools: the one whose most used window is least used first (sa's five-hour window is the lower one, its
# seven-day window the higher: the most used window decides).
newroot; policy 3 3 medium
catalog first-sa:sa:3:medium:sub second-sb:sb:3:medium:sub
led sa:0.10:0.45 sb:0.40:0.30
rp --unit "$(unit)"
ck "S31-AC-3: of two subscription pools the one whose most used window is less used leads, over the catalog's order" picked second-sb
newroot; policy 3 3 medium
catalog first-sa:sa:3:medium:sub second-sb:sb:3:medium:sub
led sa:0.20:0.10 sb:0.50:0.30
rp --unit "$(unit)"
ck "S31-AC-3: with the readings the other way round the other subscription pool leads" picked first-sa
# Two metered models: the cheaper blended price (mix 3:1 normalised) first. weighted: heavy-out 2.0, heavy-in 2.15 (a plain
# average of the two prices would say the opposite: 3.0 against 1.5).
newroot; policy 3 3 medium
catalog heavy-in:m1:3:medium:2.8/0.2 heavy-out:m2:3:medium:1.0/5.0
rp --unit "$(unit)"
ck "S31-AC-3: of two metered models the cheaper blended price (token_mix weighted) leads, over the catalog's order" picked heavy-out
# A subscription before a cheaper metered model, however used its allowance is.
newroot; policy 3 3 medium
catalog cheap-metered:m1:3:medium:0.1/0.1 sub-late:sa:3:medium:sub
led sa:0.60:0.40
rp --unit "$(unit)"
ck "S31-AC-3: a subscription model comes before a cheaper metered one" picked sub-late
# Ties keep the catalog's order.
newroot; policy 3 3 medium
catalog tie-b:m2:3:medium:1.0/1.0 tie-a:m1:3:medium:1.0/1.0
rp --unit "$(unit)"
ck "S31-AC-3: metered models of one blended price keep the catalog's order" picked tie-b
newroot; policy 3 3 medium
catalog ts-b:sb:3:medium:sub ts-a:sa:3:medium:sub
led sa:0.30:0.20 sb:0.30:0.20
rp --unit "$(unit)"
ck "S31-AC-3: subscription pools of one most used window keep the catalog's order" picked ts-b

# --- S31-AC-2: the candidates --------------------------------------------------------------------------------------------------
# The rung is tiers 2-4, effort medium: lowt (tier 1), hight (tier 6) and effmiss (no medium) are out although their pool is the
# least used; ok qualifies.
newroot; policy 2 4 medium
catalog lowt:sa:1:medium:sub hight:sa:6:medium:sub effmiss:sa:3:low:sub ok:sb:3:low,medium:sub
led sa:0.10:0.10 sb:0.50:0.20
rp --unit "$(unit)"
ck "S31-AC-2: only a model whose tier is in the rung's range and whose efforts include its effort is considered" picked ok
ocname "S31-AC-2: a model below the tier range is not qualified, its outcome naming the tier" lowt '^not qualified: .*tier'
ocname "S31-AC-2: a model above the tier range is not qualified, its outcome naming the tier" hight '^not qualified: .*tier'
ocname "S31-AC-2: a model without the rung's effort is not qualified, its outcome naming the effort" effmiss '^not qualified: .*effort'
# --exclude-model, repeatable
newroot; policy 3 3 medium
catalog ex1:sa:3:medium:sub ex2:sb:3:medium:sub ex3:m1:3:medium:1.0/1.0
led sa:0.10:0.10 sb:0.20:0.20
rp --unit "$(unit)" --exclude-model ex1
ck "S31-AC-2: --exclude-model passes over the model (the next pool's model is picked)" picked ex2
ocname "S31-AC-2: an excluded model is not qualified, its outcome saying it is excluded" ex1 '^not qualified: .*exclude'
newroot; policy 3 3 medium
catalog ex1:sa:3:medium:sub ex2:sb:3:medium:sub ex3:m1:3:medium:1.0/1.0
led sa:0.10:0.10 sb:0.20:0.20
rp --unit "$(unit)" --exclude-model ex1 --exclude-model ex2
ck "S31-AC-2: --exclude-model is repeatable" picked ex3
# --exclude-pool, repeatable
newroot; policy 3 3 medium
catalog xp1:sa:3:medium:sub xp2:sb:3:medium:sub xp3:m1:3:medium:1.0/1.0
led sa:0.10:0.10 sb:0.20:0.20
rp --unit "$(unit)" --exclude-pool sa
ck "S31-AC-2: --exclude-pool passes over the pool's models (the next pool's model is picked)" picked xp2
ocname "S31-AC-2: a model of an excluded pool is not qualified, its outcome saying it is excluded" xp1 '^not qualified: .*exclude'
newroot; policy 3 3 medium
catalog xp1:sa:3:medium:sub xp2:sb:3:medium:sub xp3:m1:3:medium:1.0/1.0
led sa:0.10:0.10 sb:0.20:0.20
rp --unit "$(unit)" --exclude-pool sa --exclude-pool sb
ck "S31-AC-2: --exclude-pool is repeatable" picked xp3
# --pools, a comma list
newroot; policy 3 3 medium
catalog pl1:sa:3:medium:sub pl2:sb:3:medium:sub pl3:m1:3:medium:1.0/1.0
led sa:0.10:0.10 sb:0.20:0.20
rp --unit "$(unit)" --pools sb
ck "S31-AC-2: --pools passes over a pool outside the allowlist (sa is less used and is not picked)" picked pl2
ocname "S31-AC-2: a model of a pool outside --pools is not qualified, its outcome naming --pools" pl1 '^not qualified: .*--pools'
newroot; policy 3 3 medium
catalog pl1:sa:3:medium:sub pl2:sb:3:medium:sub pl3:m1:3:medium:1.0/1.0
led sa:0.10:0.10 sb:0.20:0.20
rp --unit "$(unit)" --pools sb,m1 --exclude-model pl2
ck "S31-AC-2: --pools takes a comma list (sb and m1 allowed: the metered model is picked)" picked pl3
# --needs: the fake harness is given the capabilities usage and resume only (FAKE_HARNESS_CAPS), claude-code has bg-wait.
newroot; policy 3 3 medium
catalog fk:sfake:3:medium:sub re:sa:3:medium:sub
led sfake:0.10:0.10 sa:0.50:0.50
XE=FAKE_HARNESS_CAPS=usage,resume
rp --unit "$(unit)"
ck "S31-AC-2: without --needs the fake-harness pool (least used) leads" picked fk
newroot; policy 3 3 medium
catalog fk:sfake:3:medium:sub re:sa:3:medium:sub
led sfake:0.10:0.10 sa:0.50:0.50
rp --unit "$(unit)" --needs bg-wait
ck "S31-AC-2: --needs passes over a pool whose harness lacks the capability" picked re
ocname "S31-AC-2: a model whose pool's harness lacks the capability is not qualified, its outcome naming it" fk '^not qualified: .*bg-wait'
newroot; policy 3 3 medium
catalog fk:sfake:3:medium:sub re:sa:3:medium:sub
led sfake:0.10:0.10 sa:0.50:0.50
rp --unit "$(unit)" --needs usage --needs bg-wait
ck "S31-AC-2: --needs is repeatable (every capability needed)" picked re
XE=

# --- S31-AC-4: the claim -----------------------------------------------------------------------------------------------------
# The pick: its object, and the claim of the chosen pool alone (a metered pool's with its reservation).
newroot; policy 3 3 medium
catalog ca:sa:3:medium:sub cb:sb:3:medium:sub
led sa:0.40:0.40 sb:0.10:0.10
rp --unit "$(unit)"
ck "S31-AC-4: a pick exits 0 and prints one JSON object of name, pool, harness, model, tier, effort and rung" \
	sh -c '[ "$1" -eq 0 ] && [ "$2" = "effort harness model name pool rung tier" ] && [ "$3" = "cb sb claude-code id-cb 3 medium 0" ]' sh "$rc" \
	"$(j keys "$tmp/out" 0)" "$(for k in name pool harness model tier effort rung; do printf '%s ' "$(j get "$tmp/out" 0 $k)"; done | sed 's/ $//')"
ck "S31-AC-4: the chosen pool alone holds T06's claim for the unit" test "$(j unitclaims "$cap" "rt$n")" = "sb"
newroot; policy 3 3 medium
catalog cm:m1:3:medium:1.0/1.0
rp --unit "$(unit)"
ck "S31-AC-4: a metered pool's claim holds T06's reservation (SPEND_RESERVE_USD 0.40)" \
	sh -c '[ "$1" = "m1" ] && [ "$2" = "0.4" ]' sh "$(j unitclaims "$cap" "rt$n")" "$(j claimreserve "$cap" "rt$n")"
# A pool T06 refuses is passed over for the next candidate and named with its reason. The pool is tried first (a subscription
# model before the metered fallback fb, or the cheaper metered model before the dearer fallback fb); the second model of the
# refused pool is passed over with the same reason.
refused_case() {   # refused_case <label> <reason of the refused pool> <the pool that holds the claim>
	ck "S31-AC-4: $1: the next candidate is picked" picked fb
	ocname "S31-AC-4: $1: the pool's model is named refused with T06's reason" rx "^refused: "
	_r=$2
	_o=$(j outcome "$rl" 1 rx)
	case $_o in *"$_r"*) [ -n "$_r" ] && pass "S31-AC-4: $1: the outcome holds capacity.py's reason" || fail "S31-AC-4: $1: capacity.py gave no reason" ;; *) fail "S31-AC-4: $1: the outcome lacks the reason ($_r): $_o" ;; esac
	ck "S31-AC-4: $1: only the pool that is picked holds the unit's claim" test "$(j unitclaims "$cap" "rt$n")" = "$3"
}
# a soft hold (window readings that project past the limit)
newroot; policy 3 3 medium
catalog rx:sd:3:medium:sub fb:m1:3:medium:1.0/1.0
led sd:0.95:0.30
reason=$(why_ sd)
rp --unit "$(unit)"
refused_case "a soft-held pool" "$reason" m1
newroot; policy 3 3 medium
catalog rx:sd:3:medium:sub fb:m1:3:medium:1.0/1.0
led sd:0.95:0.30
rp --unit "$(unit)" --priority
ck "S31-AC-4: --priority passes a soft hold (the soft-held pool's model is picked)" picked rx
ck "S31-AC-4: --priority: the soft-held pool holds the claim" test "$(j unitclaims "$cap" "rt$n")" = "sd"
# MAX_SESSIONS reached by a pending claim
newroot; policy 3 3 medium
catalog rx:smax:3:medium:sub fb:m1:3:medium:1.0/1.0
led smax:0.10:0.10
cap_ select --profiles smax --claim "$w/pre$n"
reason=$(why_ smax)
rp --unit "$(unit)"
refused_case "a pool at MAX_SESSIONS" "$reason" m1
# the admission budget: settled 1.60 plus reserve 0.50 is past 2.00
newroot; policy 3 3 medium
catalog rx:mt:3:medium:0.1/0.1 fb:m2:3:medium:1.0/1.0
cap_ select --profiles mt --claim "$w/b$n"
cap_ settle --profile mt --claim "$w/b$n" --basis reported --cost 1.60
reason=$(why_ mt)
rp --unit "$(unit)"
refused_case "a pool past its admission budget" "$reason" m2
# a cooldown; the pool's second model is passed over with the same reason
newroot; policy 3 3 medium
catalog rx:sa:3:medium:sub rx2:sa:3:medium:sub fb:m1:3:medium:1.0/1.0
led sa:0.10:0.10
cap_ hold --profile sa --kind cooldown --until $((T + 900))
reason=$(why_ sa)
rp --unit "$(unit)"
refused_case "a pool in a cooldown" "$reason" m1
_o=$(j outcome "$rl" 1 rx2)
case $_o in "refused: "*) [ -n "$reason" ] && case $_o in *"$reason"*) pass "S31-AC-4: the refused pool's other model is passed over with the same reason" ;; *) fail "S31-AC-4: the other model's outcome lacks the reason: $_o" ;; esac || fail "S31-AC-4: no reason" ;; *) fail "S31-AC-4: the refused pool's other model is not named refused: $_o" ;; esac
# nothing selected: none, every candidate's reason, no claim, exit 1
newroot; policy 3 3 medium
catalog candcool:sa:3:medium:sub candbudget:mt:3:medium:0.1/0.1
led sa:0.10:0.10
cap_ hold --profile sa --kind cooldown --until $((T + 900))
cap_ select --profiles mt --claim "$w/b$n"
cap_ settle --profile mt --claim "$w/b$n" --basis reported --cost 1.60
rsa=$(why_ sa)
rmt=$(why_ mt)
j claims "$cap" >"$tmp/claims0"
rp --unit "$(unit)"
ck "S31-AC-4: with nothing selected the router exits 1 and the first stdout line is none" \
	sh -c '[ "$1" -eq 1 ] && [ "$(sed -n 1p "$2")" = none ]' sh "$rc" "$tmp/out"
# a candidate's line holds its name and its reason (the line is the only one with the name)
linefor() { grep -F -- "$1" "$tmp/out" | grep -cF -- "$2" ; }
ck "S31-AC-4: none: a line names the first candidate with T06's reason" test "$([ -n "$rsa" ] && linefor candcool "$rsa")" = 1
ck "S31-AC-4: none: a line names the second candidate with T06's reason" test "$([ -n "$rmt" ] && linefor candbudget "$rmt")" = 1
j claims "$cap" >"$tmp/claims1"
ck "S31-AC-4: with nothing selected no claim is held (the record's claims are as before)" \
	sh -c '[ "$4" -eq 1 ] && cmp -s "$1" "$2" && [ -z "$3" ]' sh "$tmp/claims0" "$tmp/claims1" "$(j unitclaims "$cap" "rt$n")" "$rc"
# the none decision's record
ck "S31-AC-5: a decision of none appends one line whose pick is the string none" \
	sh -c '[ "$1" = 1 ] && [ "$2" = none ]' sh "$(j count "$rl")" "$(j get "$rl" 1 pick)"
ocname "S31-AC-5: none: the first candidate's outcome is refused with T06's reason" candcool "^refused: "
ocname "S31-AC-5: none: the second candidate's outcome is refused with T06's reason" candbudget "^refused: "

# --- S31-AC-5: the record ----------------------------------------------------------------------------------------------------
# One pick with a candidate of each outcome: nq (tier 6, outside the rung), rx (soft-held, refused), fb (chosen).
newroot; policy 3 4 high
catalog nq:sa:6:high:sub rx:sd:3:high:sub fb:m1:4:high:1.0/1.0
led sd:0.95:0.30
reason=$(why_ sd)
rp --unit "$(unit)"
ck "S31-AC-5: the pick of the record's case is fb" picked fb
ck "S31-AC-5: a pick appends one routes.jsonl line with exactly the keys time, unit, role, rung, tiers, effort, candidates, pick" \
	sh -c '[ "$1" = 1 ] && [ "$2" = ok ]' sh "$(j count "$rl")" "$(j shape "$rl" 1)"
ck "S31-AC-5: the line holds the unit, role, rung, tiers and effort" \
	sh -c '[ "$1" = "node/rt$2" ] && [ "$3" = tester ] && [ "$4" = 0 ] && [ "$5" = "[3, 4]" ] && [ "$6" = high ]' sh "$(j get "$rl" 1 unit)" "$n" \
	"$(j get "$rl" 1 role)" "$(j get "$rl" 1 rung)" "$(j get "$rl" 1 tiers)" "$(j get "$rl" 1 effort)"
ck "S31-AC-5: the chosen candidate's outcome is chosen" test "$(j outcome "$rl" 1 fb)" = chosen
ocname "S31-AC-5: the refused candidate's outcome is refused with T06's reason" rx "^refused: "
case $(j outcome "$rl" 1 rx) in *"$reason"*) [ -n "$reason" ] && pass "S31-AC-5: the refused outcome holds capacity.py's reason" || fail "S31-AC-5: no reason probed" ;; *) fail "S31-AC-5: the refused outcome lacks the reason ($reason)" ;; esac
ocname "S31-AC-5: the candidate outside the rung is listed as not qualified" nq '^not qualified: '
ck "S31-AC-5: the line's pick is the pick object (name fb, pool m1)" \
	sh -c '[ "$1" = fb ] && [ "$2" = m1 ]' sh "$(j get "$rl" 1 pick.name)" "$(j get "$rl" 1 pick.pool)"
# one line per decision
newroot; policy 3 3 medium
catalog one:sa:3:medium:sub
led sa:0.10:0.10
rp --unit node/two-a
rp --unit node/two-b
ck "S31-AC-5: two picks append two lines, one each (the second line's unit is its own)" \
	sh -c '[ "$1" = 2 ] && [ "$2" = node/two-a ] && [ "$3" = node/two-b ]' sh "$(j count "$rl")" "$(j get "$rl" 1 unit)" "$(j get "$rl" 2 unit)"

[ "$fails" -eq 0 ]

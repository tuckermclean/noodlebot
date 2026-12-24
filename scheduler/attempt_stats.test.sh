#!/bin/sh
# C04 attempt-stats: `attempt_stats.py [--repo R] [--since D] [--until D] [--json]` on the fixture ledgers of
# testdata/attempt-stats/ (two repositories with ledgers, one whose ledger path is a directory, one with no ledger), in a
# scratch runtime root and scratch HOME (its ~/.config/noodlebot/repos), with TZ=XXX-2 (UTC+2). Covers C04-AC-1 to AC-5
# (AC-5's README clause is checked by review; AC-6, the weekly line, is report-c04.test.sh). Every expected figure is
# worked out by hand in testdata/attempt-stats/README.md, with the JSON shape the checks read. A missing
# scheduler/attempt_stats.py is a FAIL line for every case, never a crash. Scratch under $tmp.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/attempt-stats
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
# env that leaks into direct runs (vars run-session.sh exports, the loop's)
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION
AS=${ATTEMPT_STATS:-$src/attempt_stats.py}
TZ_FIX=XXX-2

ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; tail -n 3 "$tmp/ck.out" | sed 's/^/    /'; fi; }

# run <name> <args...>: attempt_stats.py in the scratch home $hm and runtime root $dt; stdout, stderr, status kept
run() {
	n=$1; shift
	env HOME="$hm" NOODLEBOT_DATA="$dt" TZ="$TZ_FIX" python3 -I "$AS" "$@" >"$tmp/$n.out" 2>"$tmp/$n.err"
	echo $? >"$tmp/$n.rc"
}
rc_is() {
	! grep -q "can't open file" "$tmp/$1.err" || { echo "no script"; return 1; }
	[ "$(cat "$tmp/$1.rc")" = "$2" ] || { echo "status $(cat "$tmp/$1.rc"), want $2"; head -n 3 "$tmp/$1.err"; return 1; }; }
# no_out <run>: the run exited 2 (the script ran) and printed nothing on stdout
no_out() { rc_is "$1" 2 && [ ! -s "$tmp/$1.out" ]; }
# a message on stderr that is neither python's missing-script error nor a traceback
msg_err() {
	[ -s "$tmp/$1.err" ] || { echo "no message on stderr"; return 1; }
	! grep -qE "can't open file|Traceback" "$tmp/$1.err" || { cat "$tmp/$1.err"; return 1; }
}
# has / hasnt <file> <fixed string>
has() { grep -qF -- "$2" "$1" || { echo "no '$2' in $1"; head -n 20 "$1"; return 1; }; }
hasnt() { [ -s "$1" ] && ! grep -qF -- "$2" "$1" || { echo "unexpected '$2' in $1"; return 1; }; }

# The reader: q.py <json file> <repo|-> <role> <model> <path> <expected>. The group (repo, role, model) is found, the
# dotted path followed (keys are strings: attempts.1.rate), and the value compared with the expected one: JSON text, or
# a fraction like 2/7 (floats compare to 1e-9); `absent` wants no such group; a leading `?` also accepts no such group.
# Repo `-` reads the top-level object.
cat >"$tmp/q.py" <<'PY'
import json
import sys

f, repo, role, model, path, exp = sys.argv[1:7]


def want(text):
    if "/" in text and not text.startswith('"') and not text.startswith("["):
        a, b = text.split("/")
        return float(a) / float(b)
    return json.loads(text)


def same(a, b):
    if isinstance(a, bool) or isinstance(b, bool) or a is None or b is None:
        return a is b
    if isinstance(a, (int, float)) and isinstance(b, (int, float)):
        return abs(a - b) < 1e-9
    return a == b


try:
    d = json.load(open(f))
    if repo == "-":
        v = d
    else:
        g = [x for x in d["groups"] if (x["repo"], x["role"], x["model"]) == (repo, role, model)]
        if exp == "absent" or exp.startswith("?"):
            if not g:
                sys.exit(0)
            if exp == "absent":
                print("group %s %s %s exists" % (repo, role, model))
                sys.exit(1)
            exp = exp[1:]
        if len(g) != 1:
            print("%d groups for %s %s %s" % (len(g), repo, role, model))
            sys.exit(1)
        v = g[0]
    for k in path.split("."):
        if k:
            v = v[k]
    e = want(exp)
    if not same(v, e):
        print("%s %s %s %s: got %r, want %r" % (repo, role, model, path, v, e))
        sys.exit(1)
except SystemExit:
    raise
except Exception as x:
    print("%s: %s" % (type(x).__name__, x))
    sys.exit(1)
PY
# q <check name> <run name> <repo|-> <role> <model> <path> <expected>
q() { n=$1; r=$2; shift 2; ck "$n" python3 -I "$tmp/q.py" "$tmp/$r.out" "$@"; }

H=claude-haiku-5-5; S=claude-sonnet-5-5; O=claude-opus-5-5
W=acme/widgets; G=acme/gears; IMP=implementer

# ---- the scratch root: fixture ledgers, the repos file, a directory at gadgets' ledger path, nothing for ghost ----
hm=$tmp/home; dt=$tmp/data
mkdir -p "$hm/.config/noodlebot" "$dt/state" || exit 1
cp "$fx/repos" "$hm/.config/noodlebot/repos"
cp -R "$fx/state/." "$dt/state/"
mkdir -p "$dt/state/gadgets/role-runs.jsonl" || exit 1

R="--since 2026-03-10 --until 2026-03-12"
# shellcheck disable=SC2086
run main $R --json
ck "C04-AC-4 the command prints a JSON object and exits 0 with a ledger skipped and a line malformed" sh -c \
	"python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d[\"version\"]==1' '$tmp/main.out' && [ \"\$(cat '$tmp/main.rc')\" = 0 ]"
q "C04-AC-4 the object gives the range as asked (since)" main - - - since '"2026-03-10"'
q "C04-AC-4 the object gives the range as asked (until)" main - - - until '"2026-03-12"'
ck "C04-AC-5 repos lists every listed repository" python3 -I -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert sorted(d["repos"]) == ["acme/gadgets", "acme/gears", "acme/ghost", "acme/widgets"], d["repos"]' "$tmp/main.out"

# -- AC-1: the pass rate at attempts 1 to 4 per implementer model, with counts; `unrecorded` left out --
q "C04-AC-1 widgets haiku attempt 1: green" main $W $IMP $H attempts.1.green 1
q "C04-AC-1 widgets haiku attempt 1: total" main $W $IMP $H attempts.1.total 3
q "C04-AC-1 widgets haiku attempt 1: rate 1/3 (the unrecorded haiku a1 is not counted)" main $W $IMP $H attempts.1.rate 1/3
q "C04-AC-1 widgets haiku first_attempt_pass_rate" main $W $IMP $H first_attempt_pass_rate.rate 1/3
q "C04-AC-1 widgets haiku first_attempt_pass_rate counts" main $W $IMP $H first_attempt_pass_rate.total 3
q "C04-AC-1 widgets haiku attempt 2: 2 of 3" main $W $IMP $H attempts.2.green 2
q "C04-AC-1 widgets haiku attempt 2: total" main $W $IMP $H attempts.2.total 3
q "C04-AC-1 widgets haiku attempt 2: rate 2/3" main $W $IMP $H attempts.2.rate 2/3
q "C04-AC-1 widgets haiku attempt 3: 0 of 1" main $W $IMP $H attempts.3.total 1
q "C04-AC-1 widgets haiku attempt 3: rate 0" main $W $IMP $H attempts.3.rate 0
q "C04-AC-1 widgets haiku attempt 4: no attempts, rate null" main $W $IMP $H attempts.4.total 0
q "C04-AC-1 widgets haiku attempt 4: rate null, not 0" main $W $IMP $H attempts.4.rate null
q "C04-AC-1 widgets haiku outcomes keep unrecorded" main $W $IMP $H outcomes.unrecorded 1
q "C04-AC-1 widgets haiku outcomes green" main $W $IMP $H outcomes.green 3
q "C04-AC-1 widgets sonnet attempt 1: 2 of 3 (the model that ran, not the one asked)" main $W $IMP $S attempts.1.total 3
q "C04-AC-1 widgets sonnet attempt 1: green" main $W $IMP $S attempts.1.green 2
q "C04-AC-1 widgets sonnet attempt 2: 0 of 1" main $W $IMP $S attempts.2.total 1
q "C04-AC-1 widgets sonnet attempt 3: 0 of 1" main $W $IMP $S attempts.3.total 1
q "C04-AC-1 widgets opus attempt 4: 1 of 1, rate 1" main $W $IMP $O attempts.4.rate 1
q "C04-AC-1 widgets opus attempt 1: no attempts" main $W $IMP $O attempts.1.total 0
q "C04-AC-1 a run with an unknown model is grouped under unknown" main $W $IMP unknown attempts.1.rate 1
q "C04-AC-1 widgets all models attempt 1: 4 of 7" main $W $IMP all attempts.1.total 7
q "C04-AC-1 widgets all models attempt 1: green" main $W $IMP all attempts.1.green 4
q "C04-AC-1 widgets all models attempt 2: 2 of 4" main $W $IMP all attempts.2.total 4
q "C04-AC-1 widgets all models attempt 3: 0 of 2" main $W $IMP all attempts.3.total 2
q "C04-AC-1 widgets all models attempt 4: 1 of 1" main $W $IMP all attempts.4.green 1

q "C04-AC-1 widgets haiku attempt 3: zero green" main $W $IMP $H attempts.3.green 0
q "C04-AC-1 widgets haiku attempt 4: zero green" main $W $IMP $H attempts.4.green 0
q "C04-AC-1 widgets sonnet attempt 1: rate 2/3" main $W $IMP $S attempts.1.rate 2/3
q "C04-AC-1 widgets sonnet attempt 2: zero green" main $W $IMP $S attempts.2.green 0
q "C04-AC-1 widgets sonnet attempt 2: rate 0/1" main $W $IMP $S attempts.2.rate 0
q "C04-AC-1 widgets sonnet attempt 3: zero green" main $W $IMP $S attempts.3.green 0
q "C04-AC-1 widgets sonnet attempt 3: rate 0/1" main $W $IMP $S attempts.3.rate 0
q "C04-AC-1 widgets opus attempt 4: green" main $W $IMP $O attempts.4.green 1
q "C04-AC-1 widgets opus attempt 4: total" main $W $IMP $O attempts.4.total 1
q "C04-AC-1 widgets unknown attempt 1: counts and rate" main $W $IMP unknown attempts.1 '{"green":1,"total":1,"rate":1}'
q "C04-AC-1 gears haiku attempt 1: counts and rate" main $G $IMP $H attempts.1 '{"green":1,"total":1,"rate":1}'
q "C04-AC-1 gears sonnet attempt 1: counts and rate" main $G $IMP $S attempts.1 '{"green":0,"total":1,"rate":0}'
no_attempts='{"green":0,"total":0,"rate":null}'
q "C04-AC-1 widgets sonnet attempt 4: no attempts" main $W $IMP $S attempts.4 "$no_attempts"
for attempt in 1 2 3; do
	q "C04-AC-1 widgets opus attempt $attempt: no attempts" main $W $IMP $O "attempts.$attempt" "$no_attempts"
done
for attempt in 2 3 4; do
	q "C04-AC-1 widgets unknown attempt $attempt: no attempts" main $W $IMP unknown "attempts.$attempt" "$no_attempts"
	q "C04-AC-1 gears haiku attempt $attempt: no attempts" main $G $IMP $H "attempts.$attempt" "$no_attempts"
	q "C04-AC-1 gears sonnet attempt $attempt: no attempts" main $G $IMP $S "attempts.$attempt" "$no_attempts"
done

# -- AC-2: fail rate by reason, slices reaching attempt 4 and stopping, the reviewer's request_changes rate --
q "C04-AC-2 widgets haiku fail gate_failed 2 of 7" main $W $IMP $H fail.gate_failed.count 2
q "C04-AC-2 widgets haiku fail total 7 (unrecorded not counted)" main $W $IMP $H fail.gate_failed.total 7
q "C04-AC-2 widgets haiku fail gate_failed rate" main $W $IMP $H fail.gate_failed.rate 2/7
q "C04-AC-2 widgets haiku fail review_rejected 2 of 7" main $W $IMP $H fail.review_rejected.count 2
q "C04-AC-2 widgets haiku fail review_rejected rate" main $W $IMP $H fail.review_rejected.rate 2/7
q "C04-AC-2 widgets haiku fail abandoned 0 of 7" main $W $IMP $H fail.abandoned.rate 0
q "C04-AC-2 widgets sonnet fail gate_failed 1 of 5" main $W $IMP $S fail.gate_failed.rate 1/5
q "C04-AC-2 widgets sonnet fail review_rejected 1 of 5" main $W $IMP $S fail.review_rejected.rate 1/5
q "C04-AC-2 widgets sonnet fail abandoned 1 of 5" main $W $IMP $S fail.abandoned.count 1
q "C04-AC-2 widgets sonnet fail abandoned rate" main $W $IMP $S fail.abandoned.rate 1/5
q "C04-AC-2 widgets haiku slices: 4 with a slice line (a slice counts in its last run's range, the unfinished ones not at all)" main $W $IMP $H slices.count 4
q "C04-AC-2 widgets haiku slices reaching attempt 4: 1" main $W $IMP $H slices.reached_4.count 1
q "C04-AC-2 widgets haiku slices reaching attempt 4: rate 1/4" main $W $IMP $H slices.reached_4.rate 1/4
q "C04-AC-2 widgets haiku slices stopped: 0" main $W $IMP $H slices.stopped.count 0
q "C04-AC-2 widgets sonnet slices: 3" main $W $IMP $S slices.count 3
q "C04-AC-2 widgets sonnet slices stopped: the stopped slice counted, 1 of 3" main $W $IMP $S slices.stopped.count 1
q "C04-AC-2 widgets sonnet slices stopped: rate 1/3" main $W $IMP $S slices.stopped.rate 1/3
q "C04-AC-2 widgets sonnet slices reaching attempt 4: 0" main $W $IMP $S slices.reached_4.count 0
q "C04-AC-2 widgets opus slices: none grouped under the model that only ran attempt 4" main $W $IMP $O slices.count 0
q "C04-AC-2 widgets all models fail gate_failed 3 of 14" main $W $IMP all fail.gate_failed.rate 3/14
q "C04-AC-2 widgets all models fail abandoned 1 of 14" main $W $IMP all fail.abandoned.count 1
q "C04-AC-2 widgets all models slices 8" main $W $IMP all slices.count 8
q "C04-AC-2 widgets all models slices reaching attempt 4: 1" main $W $IMP all slices.reached_4.count 1
q "C04-AC-2 widgets all models slices stopped: 1" main $W $IMP all slices.stopped.count 1
q "C04-AC-2 widgets reviewer of haiku: 5 reviews" main $W reviewer $H reviews.count 5
q "C04-AC-2 widgets reviewer of haiku: 2 request_changes" main $W reviewer $H reviews.request_changes 2
q "C04-AC-2 widgets reviewer of haiku: rate 0.4" main $W reviewer $H reviews.rate 0.4
q "C04-AC-2 widgets reviewer of sonnet: 3 reviews, rate 1/3" main $W reviewer $S reviews.rate 1/3
q "C04-AC-2 widgets reviewer of sonnet: 3 reviews" main $W reviewer $S reviews.count 3
q "C04-AC-2 widgets reviewer of opus (the attempt 4 run): 1 review, rate 0" main $W reviewer $O reviews.count 1
q "C04-AC-2 widgets reviewer of opus: no request_changes" main $W reviewer $O reviews.rate 0
q "C04-AC-2 widgets reviewer of all models: 3 of 9" main $W reviewer all reviews.rate 3/9

# -- AC-3: the cost per completed slice --
q "C04-AC-3 widgets haiku cost: 4 passed slices" main $W $IMP $H cost.passed 4
q "C04-AC-3 widgets haiku cost: 4 known" main $W $IMP $H cost.known 4
q "C04-AC-3 widgets haiku cost: mean (1.0 + 1.25 + 3.75 + 1.0) / 4 = 1.75" main $W $IMP $H cost.mean_usd 1.75
q "C04-AC-3 widgets haiku cost: none unknown" main $W $IMP $H cost.unknown 0
q "C04-AC-3 widgets sonnet cost: 2 passed slices" main $W $IMP $S cost.passed 2
q "C04-AC-3 widgets sonnet cost: the unknown-cost slice is left out, 1 known" main $W $IMP $S cost.known 1
q "C04-AC-3 widgets sonnet cost: the output counts the one left out" main $W $IMP $S cost.unknown 1
q "C04-AC-3 widgets sonnet cost: mean 0.75 (not the stopped slice's 1.75, not an unknown as 0)" main $W $IMP $S cost.mean_usd 0.75
q "C04-AC-3 widgets unknown-model group cost mean 0.25" main $W $IMP unknown cost.mean_usd 0.25
q "C04-AC-3 widgets all models cost: 7 passed, 6 known, 1 unknown" main $W $IMP all cost.unknown 1
q "C04-AC-3 widgets all models cost: known 6" main $W $IMP all cost.known 6
q "C04-AC-3 widgets all models cost: mean 8.0 / 6" main $W $IMP all cost.mean_usd 8/6
q "C04-AC-3 widgets opus cost: nothing passed, mean null" main $W $IMP $O cost.mean_usd null

# the variant ledger: the same slice with cost 0 gives a different mean
vdt=$tmp/vdata; mkdir -p "$vdt/state/widgets" || exit 1
cp "$fx/variant/widgets-cost0.jsonl" "$vdt/state/widgets/role-runs.jsonl"
dt_main=$dt; dt=$vdt
# shellcheck disable=SC2086
run variant $R --repo $W --json
dt=$dt_main
q "C04-AC-3 variant (cost 0) sonnet: the slice is known now, 2 known" variant $W $IMP $S cost.known 2
q "C04-AC-3 variant (cost 0) sonnet: none unknown" variant $W $IMP $S cost.unknown 0
q "C04-AC-3 variant (cost 0) sonnet: mean (0 + 0.75) / 2 = 0.375, not 0.75" variant $W $IMP $S cost.mean_usd 0.375
q "C04-AC-3 variant (cost 0) haiku mean unchanged" variant $W $IMP $H cost.mean_usd 1.75
q "C04-AC-3 variant (cost 0) all models mean 8.0 / 7" variant $W $IMP all cost.mean_usd 8/7

# -- AC-4: per repository, per role, per model and over all; --repo; --since and --until, both ends included --
q "C04-AC-4 per repository: gears implementer haiku attempt 1" main $G $IMP $H attempts.1.rate 1
q "C04-AC-4 per repository: gears implementer haiku cost mean 0.75" main $G $IMP $H cost.mean_usd 0.75
q "C04-AC-4 per repository: gears implementer sonnet attempt 1: 0 of 1" main $G $IMP $S attempts.1.total 1
q "C04-AC-4 per repository: gears sonnet fail gate_failed 1 of 1" main $G $IMP $S fail.gate_failed.rate 1
q "C04-AC-4 gears sonnet: no slice line, no slice" main $G $IMP $S slices.count 0
q "C04-AC-4 per role: gears reviewer of haiku 1 review" main $G reviewer $H reviews.count 1
q "C04-AC-4 per role: widgets tester model sonnet: 4 runs (A, B, D, E; C's is before the range)" main $W tester $S runs 4
q "C04-AC-4 per role: widgets tester outcomes red_ok 3" main $W tester $S outcomes.red_ok 3
q "C04-AC-4 per role: widgets tester outcomes red_invalid 1" main $W tester $S outcomes.red_invalid 1
q "C04-AC-4 per role: widgets tester all models 4 runs" main $W tester all runs 4
q "C04-AC-4 per role: gears tester 1 run" main $G tester $S runs 1
q "C04-AC-4 over all models: gears implementer all attempt 1: 1 of 2" main $G $IMP all attempts.1.total 2
q "C04-AC-4 over all repositories: implementer haiku attempt 1: 2 of 4" main all $IMP $H attempts.1.rate 2/4
q "C04-AC-4 over all repositories: implementer haiku attempt 1 total" main all $IMP $H attempts.1.total 4
q "C04-AC-4 over all repositories: implementer haiku fail gate_failed 2 of 8" main all $IMP $H fail.gate_failed.rate 2/8
q "C04-AC-4 over all repositories: implementer haiku slices 5" main all $IMP $H slices.count 5
q "C04-AC-4 over all repositories: implementer haiku cost mean (7.0 + 0.75) / 5 = 1.55" main all $IMP $H cost.mean_usd 1.55
q "C04-AC-4 over all repositories: implementer haiku cost known 5" main all $IMP $H cost.known 5
q "C04-AC-4 over all repositories and models: attempt 1 5 of 9" main all $IMP all attempts.1.total 9
q "C04-AC-4 over all repositories and models: attempt 1 green" main all $IMP all attempts.1.green 5
q "C04-AC-4 over all repositories: reviewer of haiku 6 reviews" main all reviewer $H reviews.count 6
q "C04-AC-4 over all repositories: reviewer of haiku 2 request_changes" main all reviewer $H reviews.request_changes 2
q "C04-AC-4 over all repositories: tester 5 runs" main all tester all runs 5
# the range: runs before (03-09 local), on the first day (03-10 00:00 local, UTC date 03-09), the last second of the last
# day, and after (03-13 00:30 local, UTC date 03-12) are told apart in the figures above; its ends are included:
q "C04-AC-4 since is included: C's attempt 1 at local 2026-03-10 00:00 (a UTC date before it) counts" main $W $IMP $H attempts.1.total 3
q "C04-AC-4 until is included: D's reviewer at local 2026-03-12 23:59:59 counts" main $W reviewer $S reviews.count 3
q "C04-AC-4 runs before the range are left out: G's reviewer (local 03-09 23:45), 5 reviews of haiku" main $W reviewer $H reviews.count 5
q "C04-AC-4 runs after the range are left out: N9's attempts (local 03-13), haiku attempt 1 total 3" main $W $IMP $H attempts.1.total 3
q "C04-AC-4 a slice counts in the range of its last run: G2 (attempt 1 before, attempt 2 in), its attempt 2 counts" main $W $IMP $H attempts.2.green 2

# one day: --since and --until the same date
run day --since 2026-03-11 --until 2026-03-11 --json
q "C04-AC-4 one day (03-11): widgets sonnet attempt 1: 1 of 2" day $W $IMP $S attempts.1.total 2
q "C04-AC-4 one day (03-11): widgets sonnet attempt 1 green" day $W $IMP $S attempts.1.green 1
q "C04-AC-4 one day (03-11): widgets sonnet attempts total (fail total) 4" day $W $IMP $S fail.abandoned.total 4
q "C04-AC-4 one day (03-11): widgets sonnet slices 2, stopped 1" day $W $IMP $S slices.stopped.rate 1/2
q "C04-AC-4 one day (03-11): widgets sonnet cost mean 0.75" day $W $IMP $S cost.mean_usd 0.75
q "C04-AC-4 one day (03-11): widgets haiku has no attempt 1 (C's, at local 03-10 00:00, is out)" day $W $IMP $H attempts.1.total '?0'
q "C04-AC-4 one day (03-11): widgets reviewer of sonnet 2 reviews" day $W reviewer $S reviews.count 2
q "C04-AC-4 one day (03-11): widgets tester 1 run, red_invalid" day $W tester $S outcomes.red_invalid 1

# --since alone: --until is today (local)
run since13 --since 2026-03-13 --json
today=$(TZ=$TZ_FIX date +%Y-%m-%d)
q "C04-AC-4 --since alone: until is today" since13 - - - until "\"$today\""
q "C04-AC-4 --since alone: widgets haiku attempt 1 (N9 s1 at local 03-13 00:30): 0 of 1" since13 $W $IMP $H attempts.1.total 1
q "C04-AC-4 --since alone: widgets sonnet attempt 1 green 1 of 1 (N9 s2)" since13 $W $IMP $S attempts.1.rate 1
q "C04-AC-4 --since alone: widgets sonnet cost mean 0.5" since13 $W $IMP $S cost.mean_usd 0.5
q "C04-AC-4 --since alone: gears has nothing that late" since13 $G $IMP $H attempts.1.total '?0'

# --repo
# shellcheck disable=SC2086
run repo $R --repo $G --json
q "C04-AC-4 --repo: repos is that repository only" repo - - - repos '["acme/gears"]'
q "C04-AC-4 --repo: its figures" repo $G $IMP $H attempts.1.rate 1
q "C04-AC-4 --repo: no group of another repository (widgets)" repo $W $IMP $H attempts.1.total absent
q "C04-AC-4 --repo: no all-repositories row of other repositories' runs" repo all $IMP $H attempts.1.total '?1'
q "C04-AC-4 --repo: the other repositories' ledgers are not read (no line skipped)" repo - - - skipped.lines 0
q "C04-AC-4 --repo: the directory ledger is not read (nothing skipped)" repo - - - skipped.ledgers '[]'

# C03 preserves the producer's .000Z format (testdata/harness/c02/main/session.jsonl).
# Isolate C's first attempt, whose UTC day is March 9 and whose local day is March 10.
fractional_dt=$tmp/fractional
mkdir -p "$fractional_dt/state/widgets" || exit 1
sed -n 's/2026-03-09T22:00:00Z/2026-03-09T22:00:00.000Z/p' "$fx/state/widgets/role-runs.jsonl" \
	>"$fractional_dt/state/widgets/role-runs.jsonl"
dt_main=$dt; dt=$fractional_dt
run fractional --repo "$W" --since 2026-03-10 --until 2026-03-10 --json
run fractional_previous --repo "$W" --since 2026-03-09 --until 2026-03-09 --json
dt=$dt_main
q "C04-AC-4 fractional UTC timestamp: the attempt counts on local March 10" fractional "$W" "$IMP" "$H" attempts.1 '{"green":0,"total":1,"rate":0}'
q "C04-AC-4 fractional UTC timestamp: the attempt is absent on local March 9" fractional_previous "$W" "$IMP" "$H" attempts.1.total absent

# C03 keeps the outcome and attempt number when no dispatch matches, with all dispatch figures null.
history_dt=$tmp/history
mkdir -p "$history_dt/state/widgets" || exit 1
cat >"$history_dt/state/widgets/role-runs.jsonl" <<'JSONL'
{"kind":"run","node":"X1","slice":1,"role":"implementer","attempt":1,"review":null,"label":"X1 s1 implementer a1","model_asked":"claude-haiku-5-5","effort_asked":null,"outcome":"gate_failed","findings":null,"repo":"acme/widgets","session":"history","dispatch":null,"matched":false,"model":null,"models":null,"input_tokens":null,"output_tokens":null,"cache_read_tokens":null,"cache_write_tokens":null,"cost_usd":null,"started":null,"wall_s":null}
{"kind":"run","node":"X1","slice":1,"role":"implementer","attempt":2,"outcome":"green","matched":true,"model":"claude-sonnet-5-5","cost_usd":0.25,"started":"2026-03-11T12:00:00Z"}
{"kind":"slice","node":"X1","slice":1,"outcome":"passed","passed_at":2,"repo":"acme/widgets","session":"history","cost_usd":null,"runs_unknown":1}
{"kind":"run","node":"X1","slice":2,"role":"implementer","attempt":1,"outcome":"gate_failed","matched":true,"model":"claude-haiku-5-5","cost_usd":0.25,"started":"2026-03-10T12:00:00Z"}
{"kind":"run","node":"X1","slice":2,"role":"implementer","attempt":3,"outcome":"gate_failed","matched":true,"model":"claude-opus-5-5","cost_usd":0.25,"started":"2026-03-11T12:00:00Z"}
{"kind":"run","node":"X1","slice":2,"role":"implementer","attempt":4,"review":null,"label":"X1 s2 implementer a4","model_asked":"claude-opus-5-5","effort_asked":null,"outcome":"gate_failed","findings":null,"repo":"acme/widgets","session":"history","dispatch":null,"matched":false,"model":null,"models":null,"input_tokens":null,"output_tokens":null,"cache_read_tokens":null,"cache_write_tokens":null,"cost_usd":null,"started":null,"wall_s":null}
{"kind":"slice","node":"X1","slice":2,"outcome":"stopped","passed_at":null,"repo":"acme/widgets","session":"history","cost_usd":null,"runs_unknown":1}
JSONL
dt_main=$dt; dt=$history_dt
run history --repo "$W" --since 2026-03-11 --until 2026-03-11 --json
run history_previous --repo "$W" --since 2026-03-10 --until 2026-03-10 --json
dt=$dt_main
q "C04-AC-2 C04-AC-4 the passed slice belongs to unknown after an unmatched first attempt" history "$W" "$IMP" unknown cost.passed 1
q "C04-AC-2 C04-AC-4 Sonnet gets the dated pass but no slice with an unmatched first attempt" history "$W" "$IMP" "$S" slices.count 0
q "C04-AC-2 C04-AC-4 the last dated run's day includes the stopped Haiku slice as having reached attempt 4" \
	history "$W" "$IMP" "$H" slices '{"count":1,"reached_4":{"count":1,"rate":1},"stopped":{"count":1,"rate":1}}'
q "C04-AC-4 the stopped slice is absent on its first dated run's day" history_previous "$W" "$IMP" all slices.count 0
q "C04-AC-1 C04-AC-4 the dated Sonnet second attempt is green" history "$W" "$IMP" "$S" attempts.2 '{"green":1,"total":1,"rate":1}'
q "C04-AC-1 C04-AC-4 the unmatched first attempt is excluded from attempt counts" history "$W" "$IMP" all attempts.1.total 0
q "C04-AC-1 C04-AC-4 the unmatched fourth attempt is excluded from attempt counts" history "$W" "$IMP" all attempts.4.total 0
q "C04-AC-2 C04-AC-4 only dated attempts contribute to outcomes" history "$W" "$IMP" all outcomes '{"gate_failed":1,"green":1}'
q "C04-AC-5 both unmatched timestamps are counted as skipped lines" history - - - skipped.lines 2

# The middle record has valid JSON syntax with a byte that cannot appear in UTF-8 inside its model string.
bytes_dt=$tmp/invalid-utf8
mkdir -p "$bytes_dt/state/widgets" || exit 1
{
	printf '%s\n' '{"kind":"run","node":"X2","slice":1,"role":"implementer","attempt":1,"outcome":"green","model":"claude-haiku-5-5","started":"2026-03-11T12:00:00Z"}'
	printf '%s\377%s\n' '{"kind":"run","node":"X2","slice":2,"role":"implementer","attempt":1,"outcome":"green","model":"claude-' '","started":"2026-03-11T12:01:00Z"}'
	printf '%s\n' '{"kind":"run","node":"X2","slice":3,"role":"implementer","attempt":1,"outcome":"gate_failed","model":"claude-sonnet-5-5","started":"2026-03-11T12:02:00Z"}'
} >"$bytes_dt/state/widgets/role-runs.jsonl"
dt_main=$dt; dt=$bytes_dt
run invalid_utf8 --repo "$W" --since 2026-03-11 --until 2026-03-11 --json
dt=$dt_main
ck "C04-AC-5 an invalid UTF-8 record does not stop the command" rc_is invalid_utf8 0
q "C04-AC-5 the invalid UTF-8 record alone is skipped" invalid_utf8 - - - skipped '{"ledgers":[],"lines":1}'
q "C04-AC-5 the valid run before the invalid UTF-8 record survives" invalid_utf8 "$W" "$IMP" "$H" attempts.1.total 1
q "C04-AC-5 the valid run after the invalid UTF-8 record survives" invalid_utf8 "$W" "$IMP" "$S" attempts.1.total 1
q "C04-AC-5 only the two valid runs enter the figures" invalid_utf8 "$W" "$IMP" all attempts.1 '{"green":1,"total":2,"rate":0.5}'

# -- AC-5: skips, the exit 2s, the default range --
q "C04-AC-5 a directory at a ledger's path: the repository is in skipped.ledgers" main - - - skipped.ledgers '["acme/gadgets"]'
q "C04-AC-5 a malformed line and a line with no start time are counted in skipped.lines" main - - - skipped.lines 2
ck "C04-AC-5 neither skip stops the command (status 0, the other repositories' figures given)" rc_is main 0
q "C04-AC-5 a missing ledger gives no runs: no group for ghost" main acme/ghost $IMP $H attempts.1.total absent
ck "C04-AC-5 a missing ledger is no skip: ghost is not in skipped.ledgers" python3 -I -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert "acme/ghost" not in d["skipped"]["ledgers"], d["skipped"]' "$tmp/main.out"
ck "C04-AC-5 no group of the unreadable repository either" python3 -I -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d["groups"] and not [g for g in d["groups"] if g["repo"] in ("acme/gadgets", "acme/ghost")], d["groups"][:2]' "$tmp/main.out"

run baddate1 --since 2026-13-45 --json
ck "C04-AC-5 a bad --since date exits 2" rc_is baddate1 2
ck "C04-AC-5 a bad --since date: a message on stderr" msg_err baddate1
run baddate2 --until tomorrow --json
ck "C04-AC-5 a bad --until date exits 2" rc_is baddate2 2
ck "C04-AC-5 a bad --until date: a message on stderr" msg_err baddate2
run baddate3 --since 2026/03/10 --json
ck "C04-AC-5 a date not as YYYY-MM-DD exits 2" rc_is baddate3 2
ck "C04-AC-5 a date not as YYYY-MM-DD: a message on stderr" msg_err baddate3
run badrepo --repo acme/nope --json
ck "C04-AC-5 an unknown repository exits 2" rc_is badrepo 2
ck "C04-AC-5 an unknown repository: a message on stderr" msg_err badrepo
ck "C04-AC-5 an unknown repository: nothing on stdout" no_out badrepo


# the default range: ledgers with dates relative to today (the real clock), local dates in TZ_FIX
d2=$tmp/home2; dt2=$tmp/data2
mkdir -p "$d2/.config/noodlebot" "$dt2/state/widgets" "$dt2/state/gears" || exit 1
printf 'acme/widgets\nacme/gears\n' >"$d2/.config/noodlebot/repos"
ago() { date -u -d "$1 days ago 12:00" +%Y-%m-%dT%H:%M:%SZ; }
line() { # line <repo> <model> <outcome> <days ago> <slice>
	printf '{"kind":"run","node":"X1","slice":%s,"role":"implementer","attempt":1,"review":null,"label":"X1 s%s implementer a1","model_asked":null,"outcome":"%s","repo":"%s","session":"s-x","matched":true,"model":"%s","cost_usd":0.25,"started":"%s"}\n' "$5" "$5" "$3" "$1" "$2" "$(ago "$4")"
}
{ line $W $H green 3 1; line $W $S green 8 2; } >"$dt2/state/widgets/role-runs.jsonl"
{ line $G $O gate_failed 5 1; line $G $S green 10 2; } >"$dt2/state/gears/role-runs.jsonl"
since=$(TZ=$TZ_FIX date -d '6 days ago' +%Y-%m-%d)
hm_main=$hm; hm=$d2; dt_main=$dt; dt=$dt2
run table
run dflt --json
direct_rc=0
env HOME="$hm" NOODLEBOT_DATA="$dt" TZ="$TZ_FIX" "$AS" >"$tmp/direct.out" 2>"$tmp/direct.err" || direct_rc=$?
echo "$direct_rc" >"$tmp/direct.rc"
hm=$hm_main; dt=$dt_main
ck "C04-AC-5 no options: exits 0" rc_is table 0
ck "C04-AC-5 no options: a table on stdout, not JSON" test -s "$tmp/table.out"
ck "C04-AC-5 no options: the table names the first listed repository" has "$tmp/table.out" acme/widgets
ck "C04-AC-5 no options: the table names the second listed repository" has "$tmp/table.out" acme/gears
ck "C04-AC-5 no options: the table is for the last 7 days (the first day, today minus 6)" has "$tmp/table.out" "$since"
ck "C04-AC-5 no options: the table is for the last 7 days (the last day, today)" has "$tmp/table.out" "$today"
ck "C04-AC-5 no options: a model's run 3 days ago is in the table" has "$tmp/table.out" "$H"
ck "C04-AC-5 no options: a model's run 5 days ago in the second repository is in the table" has "$tmp/table.out" "$O"
ck "C04-AC-5 no options: runs 8 and 10 days ago are left out of the table" hasnt "$tmp/table.out" "$S"
ck "C04-AC-5 no options: not JSON" hasnt "$tmp/table.out" '"version"'
q "C04-AC-5 no options with --json: since is today minus 6" dflt - - - since "\"$since\""
q "C04-AC-5 no options with --json: until is today" dflt - - - until "\"$today\""
q "C04-AC-5 no options with --json: the run 3 days ago is in" dflt $W $IMP $H attempts.1.total 1
q "C04-AC-5 no options with --json: the run 8 days ago is out" dflt $W $IMP $S attempts.1.total absent
q "C04-AC-5 no options with --json: the run 10 days ago in the other repository is out" dflt $G $IMP $S attempts.1.total absent

ck "C04-AC-5 the README command runs directly with no options" rc_is direct 0

# Check figures within the model's row in the named repository.
table_figure() {
	awk -v repo="$1" -v model="$2" -v figure="$3" '
		/^[^[:space:]]/ { in_repo = ($0 == repo); in_model = 0 }
		/^  implementer / { in_model = ($2 == model) }
		in_repo && in_model && index($0, figure) { found = 1 }
		END { exit !found }
	' "$tmp/table.out"
}
ck "C04-AC-5 default table: widgets haiku first attempt passed 1 of 1" \
	table_figure "$W" "$H" '1 (first) 1/1 (100.0%)'
ck "C04-AC-5 default table: gears opus first attempt passed 0 of 1" \
	table_figure "$G" "$O" '1 (first) 0/1 (0.0%)'
ck "C04-AC-5 default table: gears opus gate failed 1 of 1" \
	table_figure "$G" "$O" 'gate_failed 1/1 (100.0%)'

# Two configured repositories share the widgets ledger, with C03's repo field identifying each run.
identity_home=$tmp/identity-home
identity_data=$tmp/identity-data
mkdir -p "$identity_home/.config/noodlebot" "$identity_data/state/widgets" || exit 1
identity_list=$identity_home/.config/noodlebot/repos
printf '%s\n' acme/widgets beta/widgets >"$identity_list"
{
	line acme/widgets "$H" green 3 1
	line github:beta/widgets "$S" gate_failed 3 1
} >"$identity_data/state/widgets/role-runs.jsonl"
hm_main=$hm; hm=$identity_home; dt_main=$dt; dt=$identity_data
run shared --json
ck "C04-AC-4 shared ledger: the command exits 0" rc_is shared 0
q "C04-AC-4 shared ledger: acme counts only its green run" shared acme/widgets "$IMP" all outcomes '{"green":1}'
q "C04-AC-4 shared ledger: beta counts only its prefixed gate-failed run" shared beta/widgets "$IMP" all outcomes '{"gate_failed":1}'
q "C04-AC-4 shared ledger: acme has its Haiku run" shared acme/widgets "$IMP" "$H" attempts.1.total 1
q "C04-AC-4 shared ledger: beta has its Sonnet run" shared beta/widgets "$IMP" "$S" attempts.1.total 1
q "C04-AC-4 shared ledger: acme has no beta model group" shared acme/widgets "$IMP" "$S" attempts.1.total absent
q "C04-AC-4 shared ledger: beta has no acme model group" shared beta/widgets "$IMP" "$H" attempts.1.total absent
q "C04-AC-4 shared ledger: aggregate counts each physical run once" shared all "$IMP" all outcomes '{"green":1,"gate_failed":1}'

# The scheduler treats the list's github: prefix as an alias for the bare owner/name.
line acme/widgets "$H" green 3 1 >"$identity_data/state/widgets/role-runs.jsonl"
printf '%s\n' github:acme/widgets >"$identity_list"
run prefixed --json
run prefixed_selected --repo acme/widgets --json
ck "C04-AC-5 prefixed list entry: the command exits 0" rc_is prefixed 0
q "C04-AC-5 prefixed list entry: repos contains the canonical name" prefixed - - - repos '["acme/widgets"]'
prefixed_selection() {
	rc_is prefixed_selected 0 &&
		python3 -I "$tmp/q.py" "$tmp/prefixed_selected.out" - - - repos '["acme/widgets"]' &&
		python3 -I "$tmp/q.py" "$tmp/prefixed_selected.out" acme/widgets "$IMP" all outcomes '{"green":1}'
}
ck "C04-AC-4 C04-AC-5 prefixed-only list: --repo acme/widgets succeeds with its canonical repo and owned run" prefixed_selection

printf '%s\n' github:acme/widgets acme/widgets >"$identity_list"
run aliases --json
run alias_selected --repo acme/widgets --json
hm=$hm_main; dt=$dt_main
ck "C04-AC-5 alias list: the command exits 0" rc_is aliases 0
q "C04-AC-5 alias list: repos contains one canonical name" aliases - - - repos '["acme/widgets"]'
q "C04-AC-4 alias list: aggregate counts the owned run once" aliases all "$IMP" all outcomes '{"green":1}'
ck "C04-AC-4 alias list: --repo acme/widgets exits 0" rc_is alias_selected 0
q "C04-AC-4 alias list: bare selection reports canonical repos" alias_selected - - - repos '["acme/widgets"]'
q "C04-AC-4 alias list: bare selection reports the owned run once" alias_selected acme/widgets "$IMP" all outcomes '{"green":1}'

# Config alone makes the ledger shared: its only labeled run names acme/widgets.
hm=$identity_home; dt=$identity_data
ownership_ledger=$dt/state/widgets/role-runs.jsonl
printf '%s\n' acme/widgets beta/widgets >"$identity_list"
{
	line acme/widgets "$H" green 3 1
	line acme/widgets "$O" abandoned 3 2 | sed 's/"repo":"acme\/widgets",//'
	line acme/widgets "$O" abandoned 3 3 | sed 's/"repo":"acme\/widgets",//'
	printf '%s\n' '{malformed'
} >"$ownership_ledger"
run configured_shared --json
run configured_selected --repo acme/widgets --json
for request in configured_shared configured_selected; do
	ck "C04-AC-5 $request: the command exits 0" rc_is "$request" 0
	q "C04-AC-5 $request: two ambiguous rows and one malformed line are skipped once each" "$request" - - - skipped '{"ledgers":[],"lines":3}'
	q "C04-AC-4 $request: acme counts only its labeled green run" "$request" acme/widgets "$IMP" all outcomes '{"green":1}'
	q "C04-AC-4 $request: beta has no unlabeled runs" "$request" beta/widgets "$IMP" all outcomes absent
done
q "C04-AC-4 configured shared ledger: the aggregate contains only the labeled run" configured_shared all "$IMP" all outcomes '{"green":1}'
q "C04-AC-4 --repo on a configured shared path: any aggregate contains only the labeled run" configured_selected all "$IMP" all outcomes '?{"green":1}'
q "C04-AC-4 --repo on a configured shared path: only the selected repo is listed" configured_selected - - - repos '["acme/widgets"]'

# The same file has one identifiable owner when the second configured repository is removed.
printf '%s\n' acme/widgets >"$identity_list"
run legacy_owner --json
q "C04-AC-4 single-owner ledger: unlabeled runs still belong to the owner" legacy_owner acme/widgets "$IMP" all outcomes '{"green":1,"abandoned":2}'
q "C04-AC-5 single-owner ledger: only the malformed line is skipped" legacy_owner - - - skipped.lines 1

# A foreign label makes the ledger shared even with only acme/widgets configured.
{
	sed '$d' "$ownership_ledger"
	line beta/gears "$S" gate_failed 3 1
} >"$tmp/label-shared.jsonl"
mv "$tmp/label-shared.jsonl" "$ownership_ledger" || exit 1
run label_shared --json
q "C04-AC-4 label-shared ledger: only the owner's labeled run enters its figures" label_shared acme/widgets "$IMP" all outcomes '{"green":1}'
q "C04-AC-4 label-shared ledger: neither foreign nor unlabeled runs enter the aggregate" label_shared all "$IMP" all outcomes '{"green":1}'
q "C04-AC-5 label-shared ledger: the two ambiguous rows are skipped once each" label_shared - - - skipped '{"ledgers":[],"lines":2}'

# The ledger filename itself is a symlink. Initially the two paths share one ledger.
widget_ledger=$ownership_ledger
gear_ledger=$dt/state/gears/role-runs.jsonl
mkdir -p "$dt/state/gears" || exit 1
ln -s ../widgets/role-runs.jsonl "$gear_ledger" || exit 1
printf '%s\n' acme/widgets beta/gears >"$identity_list"
{
	line acme/widgets "$H" green 3 1
	line acme/widgets "$O" abandoned 3 2 | sed 's/"repo":"acme\/widgets",//'
	printf '%s\n' '{malformed'
} >"$widget_ledger"
run stable_alias --json
q "C04-AC-4 stable ledger symlink: the aggregate counts only the labeled run once" stable_alias all "$IMP" all outcomes '{"green":1}'
q "C04-AC-5 stable ledger symlink: one ambiguous row and one malformed line each count once" stable_alias - - - skipped '{"ledgers":[],"lines":2}'

# Replace both entries immediately before the first ledger open, after a reader
# may have discovered the alias. The replacements contain three malformed
# lines in total, distinct from the two skips while the alias was stable.
cp "$widget_ledger" "$widget_ledger.next" || exit 1
{
	line beta/gears "$S" gate_failed 3 1
	printf '%s\n' '{malformed' '{also malformed'
} >"$gear_ledger.next"
env HOME="$hm" NOODLEBOT_DATA="$dt" TZ="$TZ_FIX" \
	python3 -I -B - "$AS" "$widget_ledger" "$gear_ledger" >"$tmp/diverged.out" 2>"$tmp/diverged.err" <<'PY'
import os
import runpy
import sys
from unittest.mock import patch

script, widget, gear = sys.argv[1:]
original_open = open
replaced = False


def open_after_rename(path, *args, **kwargs):
    global replaced
    if not replaced and path in (widget, gear):
        os.replace(gear + ".next", gear)
        os.replace(widget + ".next", widget)
        replaced = True
    return original_open(path, *args, **kwargs)


sys.argv = [script, "--json"]
with patch("builtins.open", open_after_rename):
    runpy.run_path(script, run_name="__main__")
PY
echo $? >"$tmp/diverged.rc"
ck "C04-AC-4 ledger symlink replacement: the request succeeds after both renames" \
	sh -c '[ "$1" = 0 ] && [ ! -L "$2" ] && [ ! -e "$3.next" ]' sh "$(cat "$tmp/diverged.rc")" "$gear_ledger" "$widget_ledger"
q "C04-AC-4 ledger symlink replacement: widgets keeps its labeled and legacy attempts" diverged acme/widgets "$IMP" all outcomes '{"green":1,"abandoned":1}'
q "C04-AC-4 ledger symlink replacement: gears counts its own Sonnet attempt" diverged beta/gears "$IMP" "$S" outcomes '{"gate_failed":1}'
q "C04-AC-5 ledger symlink replacement: each of the three malformed lines counts once" diverged - - - skipped '{"ledgers":[],"lines":3}'

# An incomplete producer record is malformed before its foreign label can
# affect ownership. Keep only widgets in the configured population.
printf '%s\n' acme/widgets >"$identity_list"
{
	line acme/widgets "$H" green 3 1
	line acme/widgets "$O" abandoned 3 2 | sed 's/"repo":"acme\/widgets",//'
	line acme/widgets "$O" abandoned 3 3 | sed 's/"repo":"acme\/widgets",//'
} >"$tmp/legacy-ownership.jsonl"
for kind in run slice node; do
	{
		cat "$tmp/legacy-ownership.jsonl"
		printf '{"kind":"%s","repo":"beta/gears"}\n' "$kind"
	} >"$widget_ledger"
	run "incomplete_$kind" --json
	q "C04-AC-4 incomplete foreign $kind: widgets keeps its labeled and legacy attempts" "incomplete_$kind" acme/widgets "$IMP" all outcomes '{"green":1,"abandoned":2}'
	q "C04-AC-5 incomplete foreign $kind: the record counts as one malformed skip" "incomplete_$kind" - - - skipped '{"ledgers":[],"lines":1}'
done

# Contradictory dispatch metadata cannot make a single-owner ledger shared.
{
	line acme/widgets "$H" green 3 1 | sed 's/"matched":true/"matched":true,"dispatch":"dispatch-own"/'
	line acme/widgets "$O" green 3 2 | sed 's/"repo":"acme\/widgets",//;s/"matched":true,//'
} >"$tmp/dispatch-owners.jsonl"
for matched in false true; do
	case "$matched" in
		false) detail='matched=false with dispatch ID and null started'; dispatch='"dispatch-17"'; started=null; model=null ;;
		true) detail='matched=true with null dispatch and valid started'; dispatch=null; started="\"$(ago 3)\""; model="\"$S\"" ;;
	esac
	{
		cat "$tmp/dispatch-owners.jsonl"
		printf '{"kind":"run","node":"C03","slice":1,"role":"implementer","attempt":1,"review":null,"label":"C03 s1 implementer a1","model_asked":"sonnet","effort_asked":null,"outcome":"green","findings":null,"repo":"beta/gears","session":"sess-foreign","matched":%s,"dispatch":%s,"model":%s,"models":null,"input_tokens":null,"output_tokens":null,"cache_read_tokens":null,"cache_write_tokens":null,"cost_usd":null,"started":%s,"wall_s":null}\n' \
			"$matched" "$dispatch" "$model" "$started"
	} >"$widget_ledger"
	request=dispatch_$matched
	run "$request" --json
	ck "C04-AC-5 $detail: the command exits 0" rc_is "$request" 0
	q "C04-AC-4 $detail: widgets counts its labeled model" "$request" acme/widgets "$IMP" "$H" outcomes '{"green":1}'
	q "C04-AC-4 $detail: widgets counts its legacy model" "$request" acme/widgets "$IMP" "$O" outcomes '{"green":1}'
	q "C04-AC-4 $detail: only the two owned attempts count overall" "$request" all "$IMP" all outcomes '{"green":2}'
	q "C04-AC-5 $detail: the foreign row is the only skipped line" "$request" - - - skipped '{"ledgers":[],"lines":1}'
done

# More readable ledgers than the process can hold open simultaneously.
: >"$identity_list"
i=1
while [ "$i" -le 28 ]; do
	printf 'acme/ledger-%s\n' "$i" >>"$identity_list"
	mkdir -p "$dt/state/ledger-$i" || exit 1
	line "acme/ledger-$i" "$H" green 3 1 >"$dt/state/ledger-$i/role-runs.jsonl"
	i=$((i + 1))
done
if (ulimit -S -n 24 && run bounded --json); then
	ck "C04-AC-5 ledger descriptor limit: the request exits 0" rc_is bounded 0
	q "C04-AC-4 ledger descriptor limit: all 28 green attempts count" bounded all "$IMP" all outcomes '{"green":28}'
	q "C04-AC-5 ledger descriptor limit: no readable ledger is skipped" bounded - - - skipped '{"ledgers":[],"lines":0}'
else
	fail "C04-AC-4 C04-AC-5 ledger descriptor limit: could not set the soft limit to 24"
fi

[ "$fails" -eq 0 ]

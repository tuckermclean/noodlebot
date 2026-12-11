#!/bin/sh
# S16: the reviewer (scheduler/reviewer.py). Slice A: S16-AC-1, `candidates` and `prepare`'s refusal.
#   sh scheduler/reviewer.test.sh   (make test)
#
#   S16-AC-1  `candidates` lists each open PR whose head the reviewer has not reviewed, ascending, as
#             <number> TAB <head sha> TAB <state>: `eligible`, or the first thing it waits for (`outside author`,
#             `bot login unknown`, `draft PR`, `CI running`, `settling`, `session live`); the owner's PRs and the
#             `--bot-login` login's are listed alike; a PR from a fork, a stranger's, another bot's (dependabot, another
#             App) is `outside author`; without `--bot-login` (or an empty one) no bot PR is eligible; `prepare` refuses
#             every PR that is not eligible (exit 1, one stderr line, nothing fetched or run: no git, no python3 child, no
#             job folder, no worktrees folder). The only file `candidates` writes is review/<N>/seen.
# The fake forge (`fake:<world>`, testdata/forge/world.py documents the files). All scratch is under $tmp/S16; HOME is scratch,
# the real token script is never run, and git and python3 on PATH are fakes that log (reviewer.py runs by its own interpreter).
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
for v in $(env | sed -n 's/^\(NOODLEBOT_FORGE[A-Za-z_]*\)=.*/\1/p'); do unset "$v"; done
unset GH_TOKEN USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION FAKE_FORGE_CALLS FAKE_GH_DIR
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
live=
trap '[ -z "$live" ] || kill "$live" 2>/dev/null; rm -rf "$tmp"' EXIT
G=$tmp/S16
mkdir -p "$G/home" "$G/bin" "$G/world" "$G/data"
export HOME=$G/home XDG_CONFIG_HOME=$G/home GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
real_py=$(command -v python3)
rv=$src/reviewer.py
cp -R "$src/testdata/forge/fixture/." "$G/world/"
printf 'n00dl3b0t-reviewer[bot]\n' >"$G/home/reviewer-login"
export NOODLEBOT_FORGE_REVIEWER_LOGIN=$G/home/reviewer-login

# a live process for the `session live` cases, and a dead pid for a stale session.pid
sleep 600 &
live=$!
(exit 0) & dead=$!
wait "$dead"
now=$(date +%s)

# the world: PRs 10.. by number (see the table below), the state folder, the sha of each PR in $G/shas
S=$G/state0
"$real_py" -I - "$G/world" "$S" "$G/shas" "$live" "$dead" "$now" <<'PY'
import json, os, sys
world, S, shas, live, dead, now = sys.argv[1:7]
def u(login, bot=False, owner=False):
    return {"login": login, "is_bot": bot, "is_owner": owner}
OWNER = u("acme", False, True)
BOT = u("n00dl3b0t[bot]", True)
# number: (author, head branch, extras)
PRS = {
    10: (OWNER, "feat/p10", {}), 11: (OWNER, "feat/p11", {"draft": True}), 12: (OWNER, "feat/p12", {}),
    13: (OWNER, "feat/p13", {}), 14: (OWNER, "feat/p14", {}), 15: (OWNER, "feat/p15", {}), 16: (OWNER, "feat/p16", {}),
    17: (u("eve"), "feat/p17", {}), 18: (OWNER, "feat/p18", {"fork": True}), 19: (u("dependabot[bot]", True), "feat/p19", {}),
    20: (u("other-app[bot]", True), "feat/p20", {}), 21: (BOT, "node/S77-bot", {}), 22: (BOT, "feat/p22", {"fork": True}),
    23: (OWNER, "node/S99-thing", {}), 24: (BOT, "spec/triage-5-x", {}), 25: (BOT, "spec/adopt-foo", {}),
    26: (OWNER, "feat/p26", {}), 28: (OWNER, "feat/p28", {}), 29: (OWNER, "feat/p29", {}), 31: (u("eve"), "feat/p31", {"draft": True}),
    32: (u("eve"), "feat/p32", {}), 33: (BOT, "feat/p33", {"draft": True}), 34: (OWNER, "feat/p34", {}),
    35: (OWNER, "feat/p35", {}), 36: (OWNER, "feat/p36", {"draft": True}), 37: (OWNER, "feat/p37", {}),
    38: (OWNER, "feat/p38", {}), 39: (BOT, "feat/p39", {}), 40: (u("n00dl3b0t[bot]", False), "feat/p40", {}),
    41: (u("owner-bot[bot]", True, True), "feat/p41", {}), 42: (OWNER, "node/S98-other", {}), 43: (OWNER, "feat/p43", {"draft": True}),
}
sha = lambda n: "%040x" % (0xabc000000 + n)
prs = [p for p in json.load(open(os.path.join(world, "prs.json"))) if p["number"] < 10 and p["state"] != "open"]
for n, (author, head, extra) in sorted(PRS.items()):
    p = {"number": n, "title": "PR %d" % n, "body": "Body %d" % n, "state": "open", "head": head, "head_sha": sha(n), "base": "main",
         "author": author, "mergeable": "MERGEABLE", "created_at": "2026-05-03T10:00:00Z", "merged_at": None, "closed_at": None,
         "draft": False, "fork": False}
    p.update(extra)
    prs.append(p)
prs.append({"number": 27, "title": "closed", "body": "", "state": "closed", "head": "feat/p27", "head_sha": sha(27), "base": "main",
            "author": OWNER, "mergeable": "UNKNOWN", "created_at": "2026-05-03T10:00:00Z", "merged_at": None,
            "closed_at": "2026-05-04T10:00:00Z", "draft": False, "fork": False})
def dump(name, value):
    with open(os.path.join(world, name + ".json"), "w") as f:
        json.dump(value, f)
dump("prs", prs)
def run(n, status, conclusion, i):
    return {"workflow": "ci.yml", "branch": "feat/p%d" % n, "event": "pull_request", "id": 7000 + i, "status": status,
            "conclusion": conclusion, "head_sha": sha(n), "created_at": "2026-05-03T11:00:00Z"}
dump("ci_runs", [run(10, "completed", "success", 1), run(12, "queued", None, 2), run(36, "in_progress", None, 3),
                 run(37, "queued", None, 4), run(14, "completed", "success", 5), run(35, "completed", "success", 6)])
rev = lambda i, login, n, c: {"id": i, "state": "COMMENTED", "body": "", "author": u(login, True), "submitted_at": "2026-05-03T12:00:00Z", "commit": c}
dump("reviews", {"16": [rev(401, "n00dl3b0t-reviewer[bot]", 16, sha(16))],
                 "28": [rev(402, "someone-else[bot]", 28, sha(28))],
                 "38": [rev(403, "n00dl3b0t-reviewer[bot]", 38, "%040x" % 0x1234)]})
with open(shas, "w") as f:
    for n in sorted(list(PRS) + [27]):
        f.write("%d %s\n" % (n, sha(n)))
# the state folder: settled heads (seen long ago), except 13 (seen just now), 34 and 37 (never seen), 35 (another head seen)
nosee = {13, 34, 35, 37}
for n in PRS:
    os.makedirs(os.path.join(S, "review", str(n)), exist_ok=True)
    if n not in nosee:
        open(os.path.join(S, "review", str(n), "seen"), "w").write("%s 1000\n" % sha(n))
open(os.path.join(S, "review", "13", "seen"), "w").write("%s %s\n" % (sha(13), now))
open(os.path.join(S, "review", "35", "seen"), "w").write("%s 1000\n" % ("%040x" % 0x9999))
for n in (15, 32):
    d = os.path.join(S, "review", str(n), sha(n))
    os.makedirs(d)
    open(os.path.join(d, "record.json"), "w").write("{}\n")
def pid(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w").write("%s\n" % value)
pid(os.path.join(S, "pr", "14", "session.pid"), live)
pid(os.path.join(S, "node", "S99", "session.pid"), live)
pid(os.path.join(S, "issue", "5", "session.pid"), live)
pid(os.path.join(S, "adopt", "foo", "session.pid"), live)
pid(os.path.join(S, "pr", "29", "session.pid"), dead)
pid(os.path.join(S, "pr", "36", "session.pid"), live)
pid(os.path.join(S, "node", "S98", "session.pid"), dead)
pid(os.path.join(S, "pr", "10", "session.pid"), dead)
# a live session of an unrelated unit does not hold PR 26 (feat/p26), nor PR 42's own dead one
pid(os.path.join(S, "node", "S55", "session.pid"), live)
PY
[ -s "$G/shas" ] || fail "S16-AC-1: the world was not made"
sha_of() { sed -n "s/^$1 //p" "$G/shas"; }

# fakes: git and python3 on PATH log their calls (the refusal must fetch nothing and run no checker)
for c in git python3; do
	printf '#!/bin/sh\necho "%s $*" >>"%s/calls"\nexit 1\n' "$c" "$G" >"$G/bin/$c"
	chmod +x "$G/bin/$c"
done
: >"$G/calls"

repo=fake:$G/world
cand() { # cand <state folder> <outfile> [reviewer.py options...]
	_s=$1 _o=$2; shift 2
	"$real_py" "$rv" candidates --repo "$repo" --state "$_s" "$@" >"$_o" 2>"$_o.err"
}
state_in() { awk -F'\t' -v n="$2" '$1 == n {print $3}' "$1"; }
sha_in() { awk -F'\t' -v n="$2" '$1 == n {print $2}' "$1"; }

# expectation tables: <number> <state with --bot-login n00dl3b0t[bot]> <state without or with an empty one>
cat >"$G/expect" <<'EOT'
10 eligible eligible
11 draft_PR draft_PR
12 CI_running CI_running
13 settling settling
14 session_live session_live
17 outside_author outside_author
18 outside_author outside_author
19 outside_author bot_login_unknown
20 outside_author bot_login_unknown
21 eligible bot_login_unknown
22 outside_author -
23 session_live session_live
24 session_live bot_login_unknown
25 session_live bot_login_unknown
26 eligible eligible
28 eligible eligible
29 eligible eligible
31 outside_author outside_author
33 draft_PR bot_login_unknown
34 settling settling
35 settling settling
36 draft_PR draft_PR
37 CI_running CI_running
38 eligible eligible
39 eligible bot_login_unknown
40 outside_author outside_author
41 outside_author bot_login_unknown
42 eligible eligible
43 draft_PR draft_PR
EOT
NOTLISTED="15 16 27 32"

check_run() { # check_run <label> <column 2|3> <outfile>
	_l=$1 _c=$2 _f=$3
	while read -r n a b; do
		if [ "$_c" = 2 ]; then want=$a; else want=$b; fi
		[ "$want" != - ] || continue
		want=$(echo "$want" | tr _ ' ')
		got=$(state_in "$_f" "$n")
		if [ "$got" = "$want" ]; then pass "S16-AC-1: $_l: PR $n is '$want'"
		else fail "S16-AC-1: $_l: PR $n is '$want' (got '$got'$([ -s "$_f.err" ] && echo "; stderr: $(head -n 1 "$_f.err")"))"; fi
	done <"$G/expect"
	for n in $NOTLISTED; do
		if grep -q "^$n	" "$_f" 2>/dev/null || [ ! -s "$_f" ]; then fail "S16-AC-1: $_l: PR $n (reviewed at its head, or not open) is not listed"
		else pass "S16-AC-1: $_l: PR $n is not listed"; fi
	done
}
checkpoint() { (cd "$1" && find . | LC_ALL=C sort); }

# ---- with --bot-login n00dl3b0t[bot] ----
SA=$G/stateA
cp -R "$S" "$SA"
checkpoint "$SA" >"$G/before"
cand "$SA" "$G/outA" --bot-login 'n00dl3b0t[bot]'
rcA=$?
[ "$rcA" -eq 0 ] && pass "S16-AC-1: candidates exits 0" || fail "S16-AC-1: candidates exits 0 (got $rcA; $(head -n 1 "$G/outA.err" 2>/dev/null))"
check_run "--bot-login n00dl3b0t[bot]" 2 "$G/outA"
for n in $(cut -f1 "$G/outA"); do echo "$n"; done >"$G/numsA"
if [ -s "$G/numsA" ] && [ "$(LC_ALL=C sort -n "$G/numsA")" = "$(cat "$G/numsA")" ]; then pass "S16-AC-1: the lines are ascending by PR number"
else fail "S16-AC-1: the lines are ascending by PR number"; fi
bad=$(awk -F'\t' 'NF != 3 {print $0}' "$G/outA" | head -n 1)
[ -s "$G/outA" ] && [ -z "$bad" ] && pass "S16-AC-1: each line has three tab-separated fields" || fail "S16-AC-1: each line has three tab-separated fields (got '$bad')"
wrong=
for n in $(cut -f1 "$G/outA"); do [ "$(sha_in "$G/outA" "$n")" = "$(sha_of "$n")" ] || wrong="$wrong $n"; done
[ -s "$G/outA" ] && [ -z "$wrong" ] && pass "S16-AC-1: the second field is the head sha" || fail "S16-AC-1: the second field is the head sha (wrong:$wrong)"
checkpoint "$SA" >"$G/after"
extra=$(diff "$G/before" "$G/after" | sed -n 's/^> //p' | grep -v '^\./review/[0-9]*/seen$' | head -n 3 | tr '\n' ' ')
if [ -s "$G/outA" ] && [ -z "$extra" ] && [ "$(diff "$G/before" "$G/after" | grep -c '^<')" -eq 0 ]; then pass "S16-AC-1: candidates writes only review/<N>/seen"
else fail "S16-AC-1: candidates writes only review/<N>/seen (new: $extra)"; fi
# the first sight of a head: seen holds "<sha> <epoch>" of now; a later pass keeps it; another head rewrites it
seen34=$(cat "$SA/review/34/seen" 2>/dev/null)
e=${seen34#* }
if [ "${seen34%% *}" = "$(sha_of 34)" ] && [ "$e" -ge "$now" ] 2>/dev/null && [ "$e" -le "$(($(date +%s) + 1))" ] 2>/dev/null; then pass "S16-AC-1: a head seen for the first time gets 'review/34/seen' with its sha and the time"
else fail "S16-AC-1: a head seen for the first time gets 'review/34/seen' with its sha and the time (got '$seen34')"; fi
seen35=$(cat "$SA/review/35/seen" 2>/dev/null)
e=${seen35#* }
if [ "${seen35%% *}" = "$(sha_of 35)" ] && [ "$e" -ge "$now" ] 2>/dev/null; then pass "S16-AC-1: another head in 'review/35/seen' is rewritten with the new sha and the time"
else fail "S16-AC-1: another head in 'review/35/seen' is rewritten with the new sha and the time (got '$seen35')"; fi
cand "$SA" "$G/outA2" --bot-login 'n00dl3b0t[bot]'
if [ "$(cat "$SA/review/34/seen" 2>/dev/null)" = "$seen34" ] && [ "$(state_in "$G/outA2" 34)" = settling ]; then pass "S16-AC-1: a second pass keeps the first-seen time of the same head"
else fail "S16-AC-1: a second pass keeps the first-seen time of the same head"; fi
# --settle 0: nothing is settling
SZ=$G/stateZ
cp -R "$S" "$SZ"
cand "$SZ" "$G/outZ" --bot-login 'n00dl3b0t[bot]' --settle 0
if [ "$(state_in "$G/outZ" 34)" = eligible ] && [ "$(state_in "$G/outZ" 13)" = eligible ]; then pass "S16-AC-1: with --settle 0 a head first seen now is eligible"
else fail "S16-AC-1: with --settle 0 a head first seen now is eligible (34: '$(state_in "$G/outZ" 34)', 13: '$(state_in "$G/outZ" 13)')"; fi
# a large --settle holds a head seen long ago? (seen 1000 is older than any settle below the epoch)
cand "$SZ" "$G/outY" --bot-login 'n00dl3b0t[bot]' --settle 99999999999
if [ "$(state_in "$G/outY" 10)" = settling ]; then pass "S16-AC-1: --settle is the seconds a head must have been seen"
else fail "S16-AC-1: --settle is the seconds a head must have been seen (PR 10: '$(state_in "$G/outY" 10)')"; fi

# ---- without --bot-login, and with an empty one ----
SB=$G/stateB
cp -R "$S" "$SB"
cand "$SB" "$G/outB"
check_run "no --bot-login" 3 "$G/outB"
SC=$G/stateC
cp -R "$S" "$SC"
cand "$SC" "$G/outC" --bot-login ''
check_run "empty --bot-login" 3 "$G/outC"
# an exact login only: a prefix or another case is no match
cand "$SA" "$G/outD" --bot-login 'n00dl3b0t'
[ "$(state_in "$G/outD" 39)" = "outside author" ] && pass "S16-AC-1: a bot login that only starts with the --bot-login value is outside author" || fail "S16-AC-1: a bot login that only starts with the --bot-login value is outside author (got '$(state_in "$G/outD" 39)')"
cand "$SA" "$G/outE" --bot-login 'N00DL3B0T[BOT]'
[ "$(state_in "$G/outE" 39)" = "outside author" ] && pass "S16-AC-1: the --bot-login match is exact (case)" || fail "S16-AC-1: the --bot-login match is exact (case; got '$(state_in "$G/outE" 39)')"

# ---- prepare refuses each PR that is not eligible, nothing fetched or run ----
refuse() { # refuse <label> <state folder> <N> <state> [reviewer.py options...]
	_l=$1 _s=$2 _n=$3 _w=$4; shift 4
	: >"$G/calls"
	rm -rf "$G/data" && mkdir -p "$G/data"
	PATH="$G/bin:$PATH" NOODLEBOT_DATA=$G/data "$real_py" "$rv" prepare "$_n" --repo "$repo" --state "$_s" "$@" >"$G/p.out" 2>"$G/p.err"
	_rc=$?
	_why=
	[ "$_rc" -eq 1 ] || _why="exit $_rc, want 1; "
	[ "$(wc -l <"$G/p.err")" -eq 1 ] || _why="${_why}stderr is not one line ($(wc -l <"$G/p.err")); "
	grep -q -- "$_w" "$G/p.err" || _why="${_why}stderr does not name '$_w'; "
	[ ! -s "$G/calls" ] || _why="${_why}ran: $(head -n 1 "$G/calls"); "
	[ -z "$(ls "$_s/review/$_n" 2>/dev/null | grep -v '^seen$')" ] || _why="${_why}review/$_n holds $(ls "$_s/review/$_n" | tr '\n' ' '); "
	[ ! -e "$G/data/worktrees" ] || _why="${_why}worktrees/ made; "
	[ -z "$(ls -A "$G/data" 2>/dev/null)" ] || _why="${_why}NOODLEBOT_DATA written; "
	if [ -z "$_why" ]; then pass "S16-AC-1: $_l: prepare $_n ('$_w') exits 1 with nothing fetched or run"
	else fail "S16-AC-1: $_l: prepare $_n ('$_w') exits 1 with nothing fetched or run (${_why%; })"; fi
}
while read -r n a b; do
	[ "$a" != eligible ] || continue
	w=$(echo "$a" | tr _ ' ')
	refuse "--bot-login n00dl3b0t[bot]" "$SA" "$n" "$w" --bot-login 'n00dl3b0t[bot]'
done <"$G/expect"
for n in 19 20 39 41; do
	refuse "no --bot-login" "$SB" "$n" "bot login unknown"
	refuse "empty --bot-login" "$SC" "$n" "bot login unknown" --bot-login ''
done
refuse "no --bot-login" "$SB" 17 "outside author"
refuse "no --bot-login" "$SB" 18 "outside author"

# ---- a record of `post` that posted nothing does not make a head reviewed (reviewer.py post: outcome head moved, closed) ----
# the records `post` writes: `posted` and `no verdict` reviewed the head; `head moved` and `closed` did not (the head is still
# listed with the state it has); the older `{}` record (PRs 15 and 32 above) still counts as reviewed
SR=$G/stateR
cp -R "$S" "$SR"
for pair in 10:head_moved 26:closed 28:posted 29:no_verdict; do
	n=${pair%%:*} o=$(echo "${pair#*:}" | tr _ ' ')
	mkdir -p "$SR/review/$n/$(sha_of "$n")"
	printf '{"outcome": "%s"}\n' "$o" >"$SR/review/$n/$(sha_of "$n")/record.json"
done
cand "$SR" "$G/outR" --bot-login 'n00dl3b0t[bot]'
for pair in 10:'head moved' 26:closed; do
	n=${pair%%:*}
	if [ "$(state_in "$G/outR" "$n")" = eligible ]; then pass "S16-AC-1: PR $n with a record whose outcome is '${pair#*:}' is still listed (eligible)"
	else fail "S16-AC-1: PR $n with a record whose outcome is '${pair#*:}' is still listed (eligible; got '$(state_in "$G/outR" "$n")')"; fi
done
for pair in 28:posted 29:'no verdict' 15:'{}'; do
	n=${pair%%:*}
	if grep -q "^$n	" "$G/outR" 2>/dev/null || [ ! -s "$G/outR" ]; then fail "S16-AC-1: PR $n with a record of outcome '${pair#*:}' is not listed (reviewed)"
	else pass "S16-AC-1: PR $n with a record of outcome '${pair#*:}' is not listed (reviewed)"; fi
done

[ "$fails" -eq 0 ] || { echo "reviewer: $fails check(s) failed"; exit 1; }
echo "reviewer: all checks passed"

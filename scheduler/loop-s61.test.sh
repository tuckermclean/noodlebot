#!/bin/bash
# S61 role rung bounds (slice 2): the loop's part of serving role requests. Covers S61-AC-3 and S61-AC-7.
# One real loop (the fakes of testdata/lib/loop-s33-end.sh, a version 2 policy whose every role has one rung, the catalog's two pools; the
# final reviewer's one model sits on a pool this loop is not given). The fake claude of a role call with --agent noodlebot-reviewer prints
# some output and exits without a result, so it gives no report. Node A01 asks for a slice reviewer (rung 1, launched), a final reviewer
# (rung 1, eligible but waiting) and a tester at rung 2 (past the ladder, refused by start). Then requests are planted as if published with
# a longer ladder: one tester at rung 3, and, with the unit's policy copy made unusable, another tester. The folders are under $tmp/S33.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after the fixture's node
mv "$S23" "$tmp/S33" && S23=$tmp/S33 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s33-end.sh"

# the reviewer's role call: output, no result event (so no report), a clean exit; every other call is the fixture's fake
mv "$S23/bin/claude" "$S23/bin/claude.s33" || exit 1
cat >"$S23/bin/claude" <<'EOT'
#!/bin/sh
prev= agent=
for a in "$@"; do
	[ "$prev" = --agent ] && agent=$a
	prev=$a
done
if [ "$agent" = noodlebot-reviewer ]; then
	printf '{"type":"system","subtype":"init","session_id":"sid-s61"}\n'
	printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"S61-OUTPUT-MARKER"}]}}\n'
	exit 0
fi
exec "$0.s33" "$@"
EOT
chmod +x "$S23/bin/claude"

has_result() { [ -s "$(s33rdir se "$1")/result.json" ]; }
reason() { cat "$(s33rdir se "$1")/status" 2>/dev/null; }
reason_has() {   # <id> <text>...: the status is "waiting: <reason>" and holds every text
	local r w
	r=$(reason "$1"); shift
	case $r in 'waiting: '?*) ;; *) return 1 ;; esac
	for w; do s23has "$r" "$w" || return 1; done
}
reason_lacks() {   # <id> <text>...: the status is a waiting one and holds none of the texts
	local r w
	r=$(reason "$1"); shift
	case $r in 'waiting: '?*) ;; *) return 1 ;; esac
	for w; do ! s23has "$r" "$w" || return 1; done
}
# never_started <id>: no route, no session, no claim, no result, and request.json as planted
never_started() {
	local q
	q=$(s33rdir se "$1")
	[ ! -e "$q/route.json" ] && [ ! -e "$q/session.pid" ] && [ ! -e "$q/result.json" ] &&
		[ "$(s33end_claims se "$1")" = 0 ] && cmp -s "$q/request.json" "$S23/se/planted.$1" && s23ncalls se 1
}
plant() {   # <id> <role> <rung>: a published request, its folder renamed into roles/ whole
	local s=$S23/se/plant.$1
	mkdir "$s" && printf 'S61-PLANTED %s\n' "$1" >"$s/prompt.md" &&
		printf '{"id": %s, "role": "%s", "rung": %s, "agent": "noodlebot-tester", "guard": "tester"}\n' "$1" "$2" "$3" >"$s/request.json" &&
		cp "$s/request.json" "$S23/se/planted.$1" && mv -T "$s" "$(s33rdir se "$1")"
}
start_past() {   # the node session's own start, run again for its exit status (a refusal writes nothing)
	local rc=0
	env NOODLEBOT_STATE="$(s33unit se)" python3 -I "$S23/se/nb/scheduler/roles.py" start --role tester --rung 2 --agent noodlebot-tester \
		--prompt-file "$S23/se/rec/1/prompt.3" >/dev/null 2>&1 || rc=$?
	[ "$rc" = 2 ]
}
refused_nothing() {
	[ "$(wc -l <"$S23/se/rec/1/role.ids")" = 2 ] && s23has "$(cat "$S23/se/rec/1/roles.err.3")" 'not to be made again' &&
		[ ! -e "$(s33rdir se 3)" ] && [ "$(s23nlines se 'role (session of role )?request 3[^0-9]|role tester, rung 2')" = 0 ] &&
		[ "$(s33end_claims se 3)" = 0 ] && s23ncalls se 1
}
no_report_review() {   # request 1: ended with its one route (route.json's) and an empty report
	python3 -I -c 'import json, sys
q = sys.argv[1]
v = json.load(open(q + "/result.json"))
route = json.load(open(q + "/route.json"))
r = v["routes"]
ok = v["report"] == "" and len(r) == 1 and all(r[0][k] == route[k] for k in ("name", "pool", "model", "effort"))
sys.exit(0 if ok else 1)' "$(s33rdir se 1)" 2>/dev/null
}

echo "== setup: one loop, a version 2 policy and the catalog"
s23new se
s32pools se
s32catalog se
s32policy se
s23profile se poolgamma AUTH=oauth
python3 -I -c 'import json, sys
p, c = (json.load(open(f)) for f in sys.argv[1:])
p["final_reviewer"] = {"ladder": [{"tiers": [2, 2], "effort": "high"}]}
c["models"].append({"name": "cat-gamma", "pool": "poolgamma", "model": "fake-id-gamma", "efforts": ["high"], "tier": 2, "cost": "subscription"})
for f, v in zip(sys.argv[1:], (p, c)):
    json.dump(v, open(f, "w"))' "$S23/se/home/.config/noodlebot/models.json" "$S23/se/home/.config/noodlebot/catalog.json"
s33todo se "slice_reviewer 1 noodlebot-reviewer" "final_reviewer 1 noodlebot-reviewer" "tester 2 noodlebot-tester"
s23loop se SCHED_PROFILES=poolalpha,poolbeta SCHED_MAX=1
lse=$s23pid

s23okw se "setup: node A01 made its requests" 30 test -s "$S23/se/rec/1/roles.err.3"
plant 7 tester 3 || exit 1
echo "== S61-AC-7: a launched review that gives no report"
s23okw se "S61-AC-7: the slice reviewer's request gets its result" 30 has_result 1
s23ok se "S61-AC-7: ... its one route (route.json's) and an empty report" no_report_review
s23ok se "S61-AC-7: ... and the harness's output is in its session.jsonl" grep -q S61-OUTPUT-MARKER "$(s33rdir se 1)/session.jsonl"

echo "== S61-AC-3: a start past the ladder, and requests that wait"
s23ok se "S61-AC-3: the node session's start past the ladder exits 2" start_past
s23ok se "S61-AC-3: ... and no request folder, status line, claim or role session follows" refused_nothing
s23okw se "S61-AC-3: an eligible request whose pool is not there waits with the router's reason" 15 \
	reason_has 2 'no model can take it' final_reviewer
s23ticks 1 se
s23ok se "S61-AC-3: ... a reason that is neither a missing rung nor an unavailable policy" reason_lacks 2 'never start' 'policy is unavailable'
s23ok se "S61-AC-3: a request past the ladder waits, naming the role, the rung, the number of rungs and that it can never start" \
	reason_has 7 tester 'rung 3' 'has 1 rung' 'never start'
s23ok se "S61-AC-3: ... with no route, session, claim or result, and request.json unchanged" never_started 7

printf 'S61 not a policy\n' >"$(s33unit se)/models.json.tmp" && mv -f "$(s33unit se)/models.json.tmp" "$(s33unit se)/models.json" || exit 1
plant 8 tester 1 || exit 1
s23okw se "S61-AC-3: the second planted request is served" 15 reason_has 8
s23ticks 1 se
s23ok se "S61-AC-3: with the unit's policy copy unusable a request waits saying the policy is unavailable" reason_has 8 'policy is unavailable'
s23ok se "S61-AC-3: ... a reason that is neither a missing rung nor the router's" reason_lacks 8 'never start' 'no model can take it'
s23ok se "S61-AC-3: ... with no route, session, claim or result, and request.json unchanged" never_started 8

# S61-AC-3, the review's finding: a unit copy that is there but is no regular file is unavailable, never replaced by the owner's policy. Each
# request is at rung 1, which the owner's policy has, so a fallback would launch it (the role calls end at once: s33release). A request that
# was checked leaves roles/ before the copy changes again, so a usable copy launches nothing. A FIFO is never opened by this test.
served() { [ -e "$(s33rdir se "$1")/route.json" ] || reason_has "$1"; }
set_aside() { mv -T "$(s33rdir se "$1")" "$S23/se/done.$1"; }
unit_copy() {   # <command>...: the unit's policy copy is removed, then made by the command, whose last word is its path
	local f=$(s33unit se)/models.json
	rm -rf -- "$f" && { [ $# = 0 ] || "$@" "$f"; }
}
not_regular() {   # <id> <what>
	plant "$1" tester 1 || exit 1
	s23okw se "S61-AC-3: with the unit's policy copy $2 the request is served" 15 served "$1"
	s23ticks 1 se
	s23ok se "S61-AC-3: with the unit's policy copy $2 the request waits saying the policy is unavailable" reason_has "$1" 'policy is unavailable'
	s23ok se "S61-AC-3: ... ($2) with no route, session, claim or result, and request.json unchanged" never_started "$1"
	set_aside "$1" || exit 1
}
set_aside 8 || exit 1
s33release se
unit_copy mkdir || exit 1
not_regular 9 "a folder"
unit_copy mkfifo || exit 1
not_regular 10 "a FIFO"
unit_copy ln -s "$S23/se/no-such-policy" || exit 1
not_regular 11 "a dangling symlink"

# the copy that is used shows in request 7's reason: the owner's policy gives tester 1 rung, the linked copy 2
python3 -I -c 'import json, sys
p = json.load(open(sys.argv[1]))
p["tester"] = {"ladder": p["tester"]["ladder"] * 2}
json.dump(p, open(sys.argv[2], "w"))' "$S23/se/home/.config/noodlebot/models.json" "$S23/se/two-rungs.json" || exit 1
unit_copy ln -s "$S23/se/two-rungs.json" || exit 1
s23okw se "S61-AC-3: a unit copy that is a symlink to a regular file is the policy used" 15 reason_has 7 'has 2 rungs' 'never start'
unit_copy || exit 1
s23okw se "S61-AC-3: with no unit copy the owner's policy is used" 15 reason_has 7 'has 1 rung,' 'never start'
s23ok se "S61-AC-3: ... and request 7 still has no route, session, claim or result" never_started 7

echo "== S61-AC-7: an eligible review stopped before launch"
s23ok se "S61-AC-7: the eligible review still waits, with no route and no result" sh -c '[ ! -e "$1/route.json" ] && [ ! -e "$1/result.json" ]' sh "$(s33rdir se 2)"
s33end_node se
s23okw se "S61-AC-7: its unit's session ends and the request gets a result" 20 has_result 2
s23ok se "S61-AC-7: ... outcome stopped with an empty route list" s33end_stopped_ok se 2 none
s23ok se "S61-AC-7: ... and no route.json" sh -c '[ ! -e "$1/route.json" ]' sh "$(s33rdir se 2)"

s23release se
s23stop "$lse"
loop_end

#!/bin/bash
# T05 (review of slice 2, finding 3; U01's mapping): a resumed session of a spec PR (state/pr/<N> with no `node` file) has the
# home issue K of its branch spec/triage-<K>-... (report.py's pr_home: open-prs.tsv column 2, else FEEDBACK.md `Branch:`), so
# while the throttle holds for a soft reason it resumes when issue #K is priority, and the status log has a priority start line.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh). Loops at once, each over its own
# repository o/<tag>; the 7-day pace holds; the session of PR 7 is idle by the usage limit (its log ends with the rejection, the
# reset 300 s past) and alive (a stand-in process whose command line is a run-session.sh one ending in 7).
#   rsa: branch from open-prs.tsv, #11 priority    rsb: branch from FEEDBACK.md only, #11 priority
#   rsc (control): branch from open-prs.tsv, #11 not priority
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in rsa rsb rsc; do
	t5new $t "N01:0"
	[ $t = rsc ] && t5issue $t 11 "" || t5issue $t 11 noodlebot-priority-no-throttle 2026-11-30T09:00:00Z
	t5soft7 $t
	sd=$(t5state $t)/pr/7; mkdir -p "$sd" "$T5/$t/data/worktrees/$t/pr-7"
	reset=$(($(date +%s) - 300))
	printf '{"type":"system","subtype":"init","session_id":"sid-7"}\n{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s,"rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":1.0,"resetsAt":%s,"status":"rejected"}}},"session_id":"sid-7"}\n' "$reset" "$reset" >"$sd/session.jsonl"
	mkdir -p "$T5/$t/fake"
	printf '#!/bin/sh\nwhile :; do sleep 0.2; done\n' >"$T5/$t/fake/run-session.sh"; chmod +x "$T5/$t/fake/run-session.sh"
	# like the real run-session.sh: when its child (what stop_idle TERMs) or it is stopped, it writes session.rc
	printf '#!/bin/sh\ntrap '"'"'echo 143 >"%s/session.rc"; exit 143'"'"' TERM\nwhile :; do sleep 0.2 || { echo 143 >"%s/session.rc"; exit 143; }; done\n' "$sd" "$sd" >"$T5/$t/fake/run-session.sh"
	( cd "$T5/$t/data/worktrees/$t/pr-7" && exec "$T5/$t/fake/run-session.sh" "$T5/$t/data/worktrees/$t/pr-7" claude "/noodlebot:triage --feedback 7" ) </dev/null >/dev/null 2>&1 &
	echo $! >"$sd/session.pid"; pids+=("$!")
	if [ $t = rsb ]; then printf 'PR: 7\nBranch: spec/triage-11-plan\n' >"$sd/FEEDBACK.md"
	else printf '7 spec/triage-11-plan oid7 true MERGEABLE\n' >"$T5/$t/forge/open.tsv"; fi
done
for t in rsa rsb rsc; do t5loop $t; done

t5anyprio() { grep -q 'no-throttle start despite' "$(t5log "$1")" 2>/dev/null; }
t5resumed() { grep -q 'resuming session' "$(t5log "$1")" 2>/dev/null; }
for t in rsa rsb rsc; do
	t5ok $t "T05 setup ($t): the throttle engages" wait_until 15 grep -q "throttle engaged" "$(t5log $t)"
done
t5ok rsa "T05 (resume, rsa): the idle session of a spec PR whose branch names priority issue #11 (open-prs.tsv) is resumed while the throttle holds" wait_until 15 t5resumed rsa
t5ok rsa "T05 (resume, rsa): the status log has a no-throttle start line" wait_until 15 t5anyprio rsa
t5ok rsb "T05 (resume, rsb): the same with the branch from FEEDBACK.md only: it is resumed, with a no-throttle start line" wait_until 15 sh -c "grep -q 'resuming session' '$(t5log rsb)' && grep -q 'no-throttle start despite' '$(t5log rsb)'"
wait_ticks 3 "$(t5state rsc)"
t5ok rsc "T05 (resume, control): the same session with no priority is not resumed within 3 ticks" sh -c "! grep -q 'resuming session' '$(t5log rsc)'"
t5ok rsc "T05 (resume, control): and the status log has no priority start line" t5noprio rsc

loop_end

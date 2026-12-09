#!/bin/bash
# T05-AC-10, the loop part: an API mark (a POST record) makes a node's issue priority from the loop's next tick, with no label;
# an API unmark (a DELETE record) ends it. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh).
# THE RECORD (written by api.py, see api-t05.test.sh): state/<name>/priority-requests/<issue>, one line, "mark <UTC ISO time>"
# or "unmark <UTC ISO time>"; the loop's end-of-tick `priority.py sync` applies it, as it does the labels.
# One loop over o/api, the 7-day pace holds (soft); graph N01 (resolves #20, never marked), R01 (resolves #11, an open issue
# with no label at all). #11 is marked by the record; once priority.json no longer lists #11 (the unmark), a second node R02
# resolving #11 is added to main and must not start within 3 ticks.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

t=api
t5new $t "N01:20 R01:11"
t5issue $t 11 ""
t5issue $t 20 ""
t5soft7 $t
t5loop $t
req() {   # <issue> <mark|unmark>: the API's request record, written whole (rename), as api.py does
	local d; d=$(t5state $t)/priority-requests
	mkdir -p "$d"; echo "$2 $(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$d/.tmp-$1"; mv "$d/.tmp-$1" "$d/$1"
}
listed11() { grep -qE '"number": *11[,}]' "$(t5state $t)/priority.json" 2>/dev/null; }
unlisted11() { [ -s "$(t5state $t)/priority.json" ] && ! listed11; }

t5ok $t "T05-AC-10 setup: the throttle engages for the 7-day window" wait_until 15 grep -q 'throttle engaged.*7-day window' "$(t5log $t)"
t5ok $t "T05-AC-10 setup: the loop has synced once (priority.json exists, without #11)" wait_until 15 unlisted11
wait_ticks 3 "$(t5state $t)"
t5ok $t "T05-AC-10 setup: with no mark, the node resolving #11 does not start within 3 ticks" t5notran $t R01
t5req=$(t5ticks $t)   # ticks begun when the POST record is written (T05-AC-10, finding 2: read before R01 starts)
req 11 mark
t5apitick=0; sync11() { t5apitick=$(t5ticks $t); listed11; }   # the tick count when the sync of the record shows (at a tick's end, so the sync is in that tick or the one before)
t5ok $t "T05-AC-10: after the POST record for #11, the loop syncs the mark with no label (priority.json lists #11) within 15 s" wait_until 15 listed11
t5ok $t "T05-AC-10: priority.json lists #11 as an API mark" wait_until 4 grep -qE '"by": *"api"' "$(t5state $t)/priority.json"
t5ok $t "T05-AC-10 setup: the sync of the POST record is seen (priority.json lists #11)" wait_until 4 sync11
# T07 (Changes 6): the API mark is seen from the next tick, as before, but its effect is now R01's waiting line, not a start.
# t5wl_seen records the ticks begun at the moment R01's waiting line is first seen; a tick may begin between the write and the poll, so +1 is allowed.
t5wl_seen() { t5own $t R01 | grep -qF "R01: priority start waits: the throttle holds (7-day window" && { t5wltick=$(t5ticks $t); return 0; }; return 1; }
t5wltick=0
t5ok $t "T05-AC-10 (T07) setup: R01's waiting line is written (within 6 s)" wait_until 6 t5wl_seen
t5wl_le() { [ "$t5wltick" -ge 1 ] && [ "$t5wltick" -le "$1" ]; }   # seen at all, with at most <n> ticks begun
t5ok $t "T05-AC-10 (T07), in ticks: R01's waiting line is written no later than the tick after the one whose end synced the POST record (sync seen in tick $t5apitick; line seen with $t5wltick ticks begun, one more allowed for a tick that began between the write and the poll)" t5wl_le $((t5apitick + 2))
t5ok $t "T05-AC-10 (T07), in ticks, from the record: R01's waiting line is seen with at most $((t5req + 3)) ticks begun: the record written after tick $t5req began is synced at the end of tick $t5req or $((t5req + 1)), and the line is in the next tick (seen with $t5wltick ticks begun)" t5wl_le $((t5req + 3))
wait_ticks 3 "$(t5state $t)"
t5ok $t "T05-AC-10 (T07): an API mark is plain priority, which waits for the throttle: a ready node resolving #11 does not start within 3 ticks (no session of R01)" t5notran $t R01
t5waitline() { t5own $t R01 | grep -qF "R01: priority start waits: the throttle holds (7-day window"; }
t5ok $t "T05-AC-10 (T07): its wait is the status log's 'R01: priority start waits: the throttle holds (7-day window ...'" wait_until 4 t5waitline
t5ok $t "T05-AC-10: the node whose issue (#20) is not marked does not start" t5notran $t N01
# DELETE: the mark ends; then a second ready node of #11
req 11 unmark
t5ok $t "T05-AC-10: after the DELETE record, priority.json no longer lists #11 (within 6 s)" wait_until 6 unlisted11
printf '# R02\n\n| Track | Deps | Unlocks | Size |\n|---|---|---|---|\n| now | none | none | S |\n**Resolves:** #11\n' >"$T5/$t/work/nodes/R02-u-R02.md"
printf '  - {id: R02, name: u-R02, deps: []}\n' >>"$T5/$t/work/docs/graph.yaml"
git -C "$T5/$t/work" add -A && git -C "$T5/$t/work" -c user.name=t -c user.email=t@t commit -q -m r02 && git -C "$T5/$t/work" push -q "$T5/$t/remote.git" main
t5file $t node/R02/issue 11
t5ok $t "T05-AC-10 setup: the loop has read the new node R02 (its graph copy names it)" wait_until 8 grep -q 'id: *R02' "$(t5state $t)/graph.yaml"
wait_ticks 3 "$(t5state $t)"
t5ok $t "T05-AC-10: after the DELETE, a second ready node of #11 does not start within 3 ticks (no session of R02)" t5notran $t R02
t5ok $t "T05-AC-10: nor is it logged as a priority start" test -z "$(t5prio $t R02 '.*')"
loop_end

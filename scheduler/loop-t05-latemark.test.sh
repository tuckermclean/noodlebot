#!/bin/bash
# T05 change 4 (review of slice 2c, finding 1): the priority sync runs on every tick, also when the tick returns early: with no
# graph on origin/main (an adoption in progress) and when ready.py fails. A mark added after the first tick reaches priority.json.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh). Two loops at once, SCHED_TICK=1:
#   adoc: no graph, the 5-hour projection holds (soft), issue #41 (the adoption's issue) unlabelled at start, marked later:
#         the mark reaches priority.json within 15 s, then the adoption step starts despite the hold
#   rdf:  the graph on main is broken (ready.py fails), nothing holds, issue #51 marked later: the mark reaches priority.json
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

t5mark() {   # <tag> <n>: the owner labels issue n noodlebot-priority-no-throttle now
	python3 -I -c '
import json, sys
f, n = sys.argv[1], sys.argv[2]
iss = json.load(open(f + "/issues.json")); ev = json.load(open(f + "/events.json"))
for i in iss:
    if str(i["number"]) == n: i["labels"] = ["noodlebot-priority-no-throttle"]
ev[n] = [{"event": "labeled", "label": {"name": "noodlebot-priority-no-throttle"}, "actor": {"login": "o"}, "created_at": "2026-11-30T09:00:00Z"}]
json.dump(iss, open(f + "/issues.json", "w")); json.dump(ev, open(f + "/events.json", "w"))' "$T5/$1/forge" "$2"
}
t5marked() { grep -q "\"number\": *$2" "$(t5state "$1")/priority.json" 2>/dev/null; }

t5new adoc "N01:0" nograph
t5issue adoc 41 ""
t5file adoc adopt/scaffold/issue 41
t5soft5 adoc
t5new rdf "N01:0"
t5issue rdf 51 ""
printf 'nodes: [{{{\n' >"$T5/rdf/work/docs/graph.yaml"
git -C "$T5/rdf/work" -c user.name=t -c user.email=t@t commit -q -am broken && git -C "$T5/rdf/work" push -q "$T5/rdf/remote.git" main
t5open rdf
t5loop adoc; t5loop rdf

t5ok adoc "T05-AC-2 (no graph) setup: throttle engages" wait_until 15 grep -q "throttle engaged" "$(t5log adoc)"
t5ok adoc "T05-AC-2 (no graph) setup: priority.json written" wait_until 15 test -e "$(t5state adoc)/priority.json"
t5ok rdf "T05-AC-2 (ready.py fails) setup: ready.py fails on the tick" wait_until 15 grep -q "ready.py failed" "$(t5log rdf)"
t5ok rdf "T05-AC-2 (ready.py fails) setup: priority.json written" wait_until 15 test -e "$(t5state rdf)/priority.json"
wait_ticks 2 "$(t5state adoc)"
t5mark adoc 41; t5mark rdf 51
t5all() { t5marked adoc 41 && t5marked rdf 51 && t5ran adoc adopt; }
wait_until 15 t5all   # one bound of 15 s for the three checks
t5ok adoc "T05-AC-2/AC-4 (no graph): a mark added after the first tick reaches priority.json within 15 s" t5marked adoc 41
t5ok adoc "T05-AC-5 (no graph): the adoption step then starts under the soft hold" t5ran adoc adopt
t5ok adoc "T05-AC-5 (no graph): the start is logged as a no-throttle start despite the hold" grep -q 'no-throttle start despite' "$(t5log adoc)"
t5ok rdf "T05-AC-2/AC-4 (ready.py fails): a mark added after the first tick reaches priority.json within 15 s" t5marked rdf 51

loop_end

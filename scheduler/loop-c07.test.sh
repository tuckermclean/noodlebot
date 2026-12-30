#!/bin/bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
mv "$S23" "$tmp/S33" && S23=$tmp/S33 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s33-end.sh"

s23new se
s32pools se
s32catalog se
s32policy se
s33todo se "tester 1 noodlebot-tester"
s23loop se SCHED_PROFILES=poolalpha,poolbeta SCHED_MAX=1
pid=$s23pid
s23okw se "C07-AC-3 first launch" 30 s23called se 2
first=$(s23flagval se 2 --model)
s32refuse se "$first"
s23okw se "C07-AC-3 relaunch" 25 s23called se 3
second=$(s23flagval se 3 --model)
s33end_release se 3
unit=$(s33unit se)
s23okw se "C07-AC-3 result published" 20 test -s "$unit/roles/1/result.json"
wt=$(cat "$S23/se/rec/1/pwd")
if [[ $wt == "$tmp"/* ]]; then
    folder=$wt/out/node/A01
    mkdir -p "$folder"
    echo '{"kind":"run","node":"A01","slice":1,"attempt":1,"role":"tester","request_id":1,"outcome":"red_ok"}' > "$folder/role-runs.jsonl"
fi
s33end_node se
s23okw se "C07-AC-3 node ended" 20 test -s "$unit/QUESTION.md"
s23release se
s23stop "$pid"

evidence() {
    [ -s "$1" ] || return 1
    python3 - "$1" "$first" "$second" <<'PY'
import json
import sys
path, first, second = sys.argv[1:]
with open(path) as stream:
    rows = [json.loads(line) for line in stream]
runs = [row for row in rows if row.get("request_id")==1 and row.get("launch_id")]
assert first and second and first != second
assert len(runs)==2 and len({row["launch_id"] for row in runs})==2
assert {row["model"] for row in runs}=={first, second}
assert [row["model"] for row in rows if row.get("outcome")=="red_ok"]==[second]
assert any(row.get("status")=="refused" and row["model"]==first for row in runs)
PY
}
s23ok se "C07-AC-3 refusal and producing model in archive input" evidence "$wt/out/node/A01/role-runs.jsonl"
s23ok se "C07-AC-3 one verdict on second launch in ledger" evidence "$(s23state se)/role-runs.jsonl"
loop_end

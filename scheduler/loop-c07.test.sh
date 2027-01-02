#!/bin/bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
mv "$S23" "$tmp/S33" && S23=$tmp/S33 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s33-end.sh"
# This test needs the model observed at init on both the refused launch and the successful launch.
sed '/"session_id":"sid-s33-%s"/{s/sid-s33-%s"}/sid-s33-%s","model":"%s"}/;s/$/ "$id"/;}' \
    "$S23/bin/claude" >"$S23/bin/claude.c07" &&
    chmod +x "$S23/bin/claude.c07" &&
    mv "$S23/bin/claude.c07" "$S23/bin/claude" || exit 1

s23new se
s32pools se
s32catalog se
s32policy se
s23profile se poolgamma AUTH=oauth
python3 -B -I -c 'import json, sys
p, c = (json.load(open(f)) for f in sys.argv[1:])
p["final_reviewer"] = {"ladder": [{"tiers": [2, 2], "effort": "high"}]}
c["models"].append({"name": "cat-gamma", "pool": "poolgamma", "model": "fake-id-gamma", "efforts": ["high"], "tier": 2, "cost": "subscription"})
for f, v in zip(sys.argv[1:], (p, c)):
    json.dump(v, open(f, "w"))' "$S23/se/home/.config/noodlebot/models.json" "$S23/se/home/.config/noodlebot/catalog.json"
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
s33todo se "implementer 1 noodlebot-implementer" "final_reviewer 1 noodlebot-reviewer"
s23okw se "C07-AC-3 running before cancellation" 20 s23called se 4
s23okw se "C07-AC-3 waiting before shutdown" 10 grep -q '^waiting:' "$unit/roles/3/status"
s33end_node se
s23okw se "C07-AC-3 waiting request stopped" 15 test -s "$unit/roles/3/result.json"
s23okw se "C07-AC-3 node ended" 20 test -s "$unit/QUESTION.md"
s23release se
s23stop "$pid"

evidence() {
    [ -s "$1" ] || { echo "Missing or empty evidence file: $1" >&2; return 1; }
    python3 -B - "$1" "$first" "$second" <<'PY'
import json
import sys
path, first, second = sys.argv[1:]
with open(path) as stream:
    rows = [json.loads(line) for line in stream]
runs = [row for row in rows if row.get("request_id")==1 and row.get("launch_id")]
if not (first and second and first != second):
    sys.exit("expected two distinct nonempty route models")
if not (len(runs)==2 and len({row["launch_id"] for row in runs})==2):
    sys.exit("expected two distinct request 1 launch IDs")
if not ({row["model"] for row in runs}=={first, second}):
    sys.exit("expected both route models on request 1 launches")
if not ([row["model"] for row in rows if row.get("outcome")=="red_ok"]==[second]):
    sys.exit("expected exactly one red_ok on the second model")
if not (any(row.get("status")=="refused" and row["model"]==first for row in runs)):
    sys.exit("expected refusal on first model")
PY
}
s23ok se "C07-AC-3 refusal and producing model in archive input" evidence "$wt/out/node/A01/role-runs.jsonl"
s23ok se "C07-AC-3 one verdict on second launch in ledger" evidence "$(s23state se)/role-runs.jsonl"
ledger=$(s23state se)/role-runs.jsonl
cancelled() {
    [ -s "$ledger" ] || { echo "Missing or empty evidence file: $ledger" >&2; return 1; }
    python3 -B - "$ledger" <<'CHECK'
import json, sys
with open(sys.argv[1]) as stream:
    rows = [json.loads(line) for line in stream]
if not ([r.get("outcome") for r in rows if r.get("request_id")==2 and r.get("launch_id")] == ["cancelled"]):
    sys.exit("expected one cancelled request 2 launch")
CHECK
}
s23ok se "C07-AC-3 cancellation before verdict" cancelled
waiting_only() {
    [ -s "$ledger" ] || { echo "Missing or empty evidence file: $ledger" >&2; return 1; }
    python3 -B - "$ledger" <<'CHECK'
import json, sys
with open(sys.argv[1]) as stream:
    waits = [row for row in map(json.loads, stream) if row.get("request_id")==3]
if not (any(row.get("status")=="waiting" for row in waits)):
    sys.exit("expected waiting status for request 3")
if not (all(not row.get("launch_id") and not row.get("attempt") for row in waits)):
    sys.exit("waiting request 3 has launch or attempt")
CHECK
}
s23ok se "C07-AC-3 waiting without launch consumes no attempt" waiting_only
loop_end

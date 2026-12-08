#!/bin/bash
# S20-AC-5: the pickup step under the work scope. Fixture: testdata/lib/loop-s09.sh (the S09 pickup world), plus node
# specs on its origin/main: A01 resolves #11, C03/F06/H09 #13, D04/E05 #14, B02 none (issue 12 is its Build issue).
# Interface these cases pin:
#   - pickup.py reads SCHED_SCOPE_ISSUES from its environment (it is the loop's child) and maps with the clone of --clone.
#   - a pending item is in scope when its thread's issue is a listed home issue: not an unprefixed log-issue comment
#     (where "log"), and not a thread that is only a node's Build issue, even when listed.
#   - an out-of-scope item is not listed, makes no small-model call, gets no reply (also when the budget or the ceiling
#     denies a run) and stays pending, not handled: a wider scope picks it up.
#   - `items` and the run's prompt list only in-scope questions, PRs and units.
#   - unset: as today. Present but empty, or with no valid number: nothing.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|S20_)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s09.sh"
S20=$tmp/S20
mkdir -p "$S20"

mkdir -p "$tmp/work08/nodes"
for s in A01:11 B02: C03:13 D04:14 E05:14 F06:13 H09:13; do
	{ printf '# %s - s\n\n**Owns:** nothing\n' "${s%%:*}"; [ -z "${s#*:}" ] || printf '**Resolves:** #%s\n' "${s#*:}"; } >"$tmp/work08/nodes/${s%%:*}-s.md"
done
git -C "$tmp/work08" add -A && git -C "$tmp/work08" -c user.name=t -c user.email=t@t commit -q -m specs &&
	git -C "$tmp/work08" push -q "$tmp/remote08.git" main

# ---- pickup.py by itself ----
# world <name>: an S09 world with H09's open question, a feedback unit of PR 26, PRs 28 and 29 and the issue 900 (the log)
world() {
	s09world "$1"
	local st; st=$(s09st "$1")
	mkdir -p "$st/node/H09" "$st/pr/26" "$st/pickup/pending"
	echo 'Q1: which way for H09?' >"$st/node/H09/QUESTION.md"
	echo 13 >"$st/node/H09/issue"
	printf 'PR: 26\nBranch: spec/triage-5-thing\nbody: x\n' >"$st/pr/26/FEEDBACK.md"
	printf '28 spec/triage-13-x 28 true MERGEABLE\n29 node/D04-x 29 true MERGEABLE\n' >>"$st/open-prs.tsv"
	python3 -I -c '
import json, sys
p = sys.argv[1] + "/issues.json"
d = json.load(open(p))
d.append(dict(d[0], number=900, title="noodlebot log 2026-06-01", labels=["noodlebot-status"]))
json.dump(d, open(p, "w"))' "$(fk "$1")"
}
# pend <name> <id> <issue> <home|log>: a pending item as report.py --pickup writes it
pend() {
	python3 -I -c '
import json, sys
d, i, n, where = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
json.dump({"id": i, "url": "fake://owner/repo/issues/%d#c%d" % (n, i), "issue": n, "where": where,
           "created_at": "2026-06-02T10:00:00Z", "author": {"login": "owner", "is_bot": False, "is_owner": True},
           "body": "owner words of item %d" % i, "reply": "Not recorded as an answer: item %d." % i},
          open("%s/%d.json" % (d, i), "w"))' "$(s09st "$1")/pickup/pending" "$2" "$3" "$4"
}
four() { pend "$1" 501 13 home; pend "$1" 502 14 home; pend "$1" 503 900 log; pend "$1" 504 12 home; }
# pk <name> <command> [VAR=value...]
pk() {
	local n=$1 c=$2; shift 2
	env NOODLEBOT_DATA="$tmp/d-$n" SCHED_HARNESS=fake FAKE_HARNESS_LOG="$S08/$n.log" FAKE_HARNESS_SMALL_SCRIPT="$S09/$n.small" "$@" \
		python3 -I "$nb08/scheduler/pickup.py" --repo "fake:$(fk "$n")" --state "$(s09st "$n")" --owner owner --clone "$tmp/d-$n/repos/$n" \
		--worktrees "$tmp/d-$n/worktrees/$n" --version 9.9 --signature SIG-9 "$c" 2>>"$S20/$n.err"
}
SC='SCHED_SCOPE_ISSUES=13 12 900'
ids() { tool json "$1" 'sorted(i["id"] for i in d["items"])'; }
# units_of <items file> questions|prs|units: the first word of each line, sorted
first() { tool json "$1" "sorted(l.split()[0].rstrip(':') for l in d['$2'])"; }
eq() { [ "$1" = "$2" ] || { echo "      got: $1  want: $2"; return 1; }; }

world i; four i
pk i items "$SC" >"$S20/items.scoped"
pk i items >"$S20/items.unset"
pk i items SCHED_SCOPE_ISSUES= >"$S20/items.empty"
pk i items SCHED_SCOPE_ISSUES=abc >"$S20/items.bad"
ok "S20-AC-5: only the item on a listed home issue is listed (not the unlisted issue's, the log's, the Build-only thread's)" eq "$(ids "$S20/items.scoped")" '[501]'
ok "S20-AC-5: only the in-scope unit's open question is listed" eq "$(first "$S20/items.scoped" questions)" "['H09']"
ok "S20-AC-5: only the in-scope PRs are listed (#20 of F06, #28 of #13's triage)" eq "$(first "$S20/items.scoped" prs)" "['#20', '#28']"
ok "S20-AC-5: only the in-scope units are listed" eq "$(first "$S20/items.scoped" units)" "['C03', 'F06', 'H09']"
ok "S20-AC-5: unset: every item is listed, as today" eq "$(ids "$S20/items.unset")" '[501, 502, 503, 504]'
ok "S20-AC-5: unset: every question, PR and unit is listed, as today" eq \
	"$(tool json "$S20/items.unset" '[len(d["questions"]), len(d["prs"]), len(d["units"])]')" '[5, 4, 8]'
ok "S20-AC-5: a present but empty setting lists nothing" eq "$(tool json "$S20/items.empty" '[d["items"], d["questions"], d["prs"], d["units"]]')" '[[], [], [], []]'
ok "S20-AC-5: a setting with no valid number lists nothing" eq "$(tool json "$S20/items.bad" '[d["items"], d["questions"], d["prs"], d["units"]]')" '[[], [], [], []]'

# the run: one small-model call over the in-scope item
world r; four r; s09decide r 501 note
pk r run "$SC" >"$S20/r.out"
rp=$(ls "$(s09st r)"/pickup/*/prompt.md 2>/dev/null | head -n 1)
prompt() { [ -n "$rp" ] && grep -qE -- "$1" "$rp"; }
absent() { [ -n "$rp" ] && ! grep -qE -- "$1" "$rp"; }
pending() { [ -e "$(s09st "$1")/pickup/pending/$2.json" ]; }
quiet() { is_ "$(tool nbot "$(fk "$1")" "$2")" 0; }
is_() { [ "$1" = "$2" ]; }
untouched() { quiet "$1" "$2" && pending "$1" "$3" && ! handled "$1" "$3"; }
ok "S20-AC-5: the run makes one small-model call" is_ "$(s09small r)" 1
ok "S20-AC-5: its prompt holds the in-scope item" prompt 'owner words of item 501'
ok "S20-AC-5: its prompt holds no out-of-scope item" absent 'item 50[234]'
ok "S20-AC-5: its prompt holds no out-of-scope question" absent 'for (A01|B02|D04|E05)\?'
ok "S20-AC-5: its prompt holds no out-of-scope PR" absent '#26 |#29 |spec/triage-5-|node/D04-'
ok "S20-AC-5: its prompt holds no out-of-scope unit" absent '^- (A01|B02|D04|E05|PR #26)[ :(]'
ok "S20-AC-5: setup: its prompt holds the in-scope question and PRs" eval "prompt '^- H09' && prompt '^- #28 spec/triage-13-x'"
ok "S20-AC-5: the in-scope item is handled as S09 does: one reply on its thread (a note, naming the comment)" sh -c \
	"python3 -I '$TOOL' reply '$(fk r)' 13 'fake://owner/repo/issues/13#c501' | grep -qi nothing"
ok "S20-AC-5: and it is recorded as handled" handled r 501
ok "S20-AC-5: the item on the unlisted issue gets no reply and stays pending" untouched r 14 502
ok "S20-AC-5: the unprefixed log-issue comment gets no reply and stays pending, though its number is listed" untouched r 900 503
ok "S20-AC-5: the item on a Build-only thread gets no reply and stays pending, though its number is listed" untouched r 12 504
ok "S20-AC-5: a wider scope lists the item that waited" eq "$(pk r items 'SCHED_SCOPE_ISSUES=13,14' >"$S20/items.wide"; ids "$S20/items.wide")" '[502]'

# more out-of-scope items before it than one run takes: they do not crowd the in-scope one out
world c; for i in $(seq 100 141); do pend c "$i" 14 home; done; pend c 501 13 home; s09decide c 501 note
pk c run "$SC" >"$S20/c.out"
ok "S20-AC-5: older out-of-scope items do not take the run's places: the in-scope item is handled" handled c 501
ok "S20-AC-5: and none of them is replied to" quiet c 14

# the budget or the ceiling denies the run: the deny path replies to in-scope items only
ceil() { printf '{"windows": {"five_hour": {"resetsAt": %s, "utilization": 0.95, "status": "allowed"}}}\n' $(($(date +%s) + 3600)) >"$tmp/d-$1/state/usage.json"; }
world d; four d; ceil d
pk d run "$SC" >"$S20/d.out"
ok "S20-AC-5: at the ceiling the in-scope item gets its deterministic reply, as S09 does" sh -c "python3 -I '$TOOL' reply '$(fk d)' 13 'item 501' | grep -q ."
ok "S20-AC-5: at the ceiling the unlisted issue's item gets no reply" untouched d 14 502
ok "S20-AC-5: at the ceiling the log-issue comment gets no reply" untouched d 900 503
ok "S20-AC-5: at the ceiling the Build-only thread's item gets no reply" untouched d 12 504

# only out-of-scope items: no run at all
for t in o p; do world "$t"; pend "$t" 502 14 home; pend "$t" 503 900 log; pend "$t" 504 12 home; s09decide "$t" 502 note; done
ceil p
pk o run "$SC" >"$S20/o.out"
pk p run "$SC" >"$S20/p.out"
norun() { [ "$(s09small "$1")" = 0 ] && [ ! -s "$S20/$1.out" ] && ! ls "$(s09st "$1")"/pickup/*/items.json >/dev/null 2>&1; }
ok "S20-AC-5: only out-of-scope items: no pickup run, no small-model call, nothing said" norun o
ok "S20-AC-5: only out-of-scope items: no reply on any thread" eval 'untouched o 14 502 && untouched o 900 503 && untouched o 12 504'
ok "S20-AC-5: only out-of-scope items at the ceiling: no 'no run' line and no reply" eval 'norun p && untouched p 14 502 && untouched p 900 503 && untouched p 12 504'
world h; four h; s09decide h 501 note
pk h run SCHED_SCOPE_ISSUES= >"$S20/h.out"
ok "S20-AC-5: an empty setting: no run and no reply to any item" eval 'norun h && untouched h 13 501 && untouched h 14 502'

# in-scope comments (thread 13) that the model decides onto an out-of-scope unit (A01, its question open) and an
# out-of-scope bot PR (#29, node D04): refused, nothing written to either, the deterministic reply
world g; pend g 501 13 home; pend g 505 13 home
cp "$(s09st g)/pickup/pending/501.json" "$S20/g.501"; cp "$(s09st g)/pickup/pending/505.json" "$S20/g.505"
tool script "$S09/g.small" '[{"item": 501, "action": "answer", "unit": "A01", "reason": "r"}, {"item": 505, "action": "feedback", "pr": 29, "reason": "r"}]'
pk g run "$SC" >"$S20/g.out"
gst=$(s09st g)
refused() { grep -E "refused .*#c$1:" "$S20/$2.err" 2>/dev/null | grep -q 'out of the work scope'; }
detreply() { is_ "$(tool samereply "$S20/g.$1" "$(fk g)" 13 "item $1.")" True; }
ok "S20-AC-5: setup: one small-model call decided both in-scope comments" is_ "$(s09small g)" 1
ok "S20-AC-5: an answer decided for an out-of-scope unit is refused as out of the work scope" refused 501 g
ok "S20-AC-5: nothing is written to that unit (no ANSWER.md, no reaction)" eval '[ ! -e "$gst/node/A01/ANSWER.md" ] && [ "$(tool nreact "$(fk g)")" = 0 ]'
ok "S20-AC-5: that comment gets the deterministic refusal reply" detreply 501
ok "S20-AC-5: feedback decided for an out-of-scope bot PR is refused as out of the work scope" refused 505 g
ok "S20-AC-5: nothing is written to that PR's unit (no FEEDBACK.md)" eval '[ ! -e "$gst/node/D04/FEEDBACK.md" ]'
ok "S20-AC-5: that comment gets the deterministic refusal reply too" detreply 505
ok "S20-AC-5: the two refusals are the thread's only replies" is_ "$(tool nbot "$(fk g)" 13)" 2

# a run whose items go out of scope before its apply: the run folder as `run` leaves it before applying
# (real comments on the thread: carrying out an answer reacts to its comment)
world x; X1=$(s09comment x 13 "an answer"); X2=$(s09comment x 13 "a request"); pend x "$X1" 13 home; pend x "$X2" 13 home
tool script "$S09/x.small" '[{"item": '"$X1"', "action": "answer", "unit": "H09", "reason": "r"}, {"item": '"$X2"', "action": "request", "title": "A late request", "reason": "r"}]'
xst=$(s09st x); xr=$xst/pickup/20260602T100000Z
mkdir -p "$xr"
python3 -I -c 'import json, sys; json.dump([json.load(open(p)) for p in sys.argv[2:]], open(sys.argv[1], "w"))' \
	"$xr/items.json" "$xst/pickup/pending/$X1.json" "$xst/pickup/pending/$X2.json"
echo prompt >"$xr/prompt.md"
env SCHED_HARNESS=fake FAKE_HARNESS_LOG="$S08/x.log" FAKE_HARNESS_SMALL_SCRIPT="$S09/x.small" \
	python3 -I "$nb08/scheduler/harness.py" small-start "$xr" "$xr/prompt.md" </dev/null >"$xr/session.jsonl" 2>"$xr/session.stderr"
# applyx <VAR=value>: `apply --run` of that folder (pk passes one command word, so it is spelled out)
applyx() { env NOODLEBOT_DATA="$tmp/d-x" SCHED_HARNESS=fake "$1" python3 -I "$nb08/scheduler/pickup.py" --repo "fake:$(fk x)" --state "$xst" --owner owner \
	--clone "$tmp/d-x/repos/x" --worktrees "$tmp/d-x/worktrees/x" --version 9.9 --signature SIG-9 apply --run "$xr" >>"$S20/x.out" 2>>"$S20/x.err"; }
ok "S20-AC-5: the apply after the scope narrowed succeeds" applyx 'SCHED_SCOPE_ISSUES=14'
ok "S20-AC-5: an item now out of scope is not carried out (no answer recorded, no issue opened)" eval \
	'[ ! -e "$xst/node/H09/ANSWER.md" ] && [ -z "$(tool titled "$(fk x)" "A late request")" ] && [ "$(tool nreact "$(fk x)")" = 0 ]'
ok "S20-AC-5: and is not replied to, and stays pending, not handled" eval 'untouched x 13 "$X1" && untouched x 13 "$X2"'
ok "S20-AC-5: setup: the same run applied with the item in scope again succeeds" applyx "$SC"
ok "S20-AC-5: setup: and then carries both out (so the run folder was a good one)" eval \
	'[ -s "$xst/node/H09/ANSWER.md" ] && [ -n "$(tool titled "$(fk x)" "A late request")" ] && handled x "$X1" && handled x "$X2"'

# ---- the loop ----
# NOODLEBOT_NOW: the day of s09seed, so that the loop's report does not roll the log issue over (a comment on a closed
# log issue gets report.py's own reply, not pickup's).
# L: scope 13, comments on #13 (in), on #14 and unprefixed on the log issue (out). M: scope 999, all out.
for n in L M; do s09world "$n"; s09seed "$n"; s09usage "u$n" open; done
LOG_L=$(tool logissue "$(fk L)"); LOG_M=$(tool logissue "$(fk M)")
IN=$(s09comment L 13 "in-scope words for C03")
s09comment L 14 "unrelated words on fourteen" >/dev/null
s09comment L "${LOG_L:-0}" "unrelated words on the log" >/dev/null
s09decide L "$IN" note
MI=$(s09comment M 13 "words nobody may sort")
s09comment M "${LOG_M:-0}" "unrelated words on the log" >/dev/null
s09decide M "$MI" note
s09loop L $(UV L) NOODLEBOT_NOW=2026-06-01T12:00:00 SCHED_SCOPE_ISSUES=13 FAKE_HARNESS_SCRIPT="$S08/plain.events"
s09loop M $(UV M) NOODLEBOT_NOW=2026-06-01T12:00:00 SCHED_SCOPE_ISSUES=999 FAKE_HARNESS_SCRIPT="$S08/plain.events"
ticker L; ticker M
DL=$(($(date +%s) + 15))
# quiet_since <run> <issue>: no pickup reply (a decision's or the deterministic one) on that thread
quiet_since() { [ "$(tool count "$(fk "$1")" "$2" 'Noted (')" = 0 ] && [ "$(tool count "$(fk "$1")" "$2" 'Not recorded')" = 0 ]; }
npend() { ls "$(s09st "$1")"/pickup/pending/*.json 2>/dev/null | wc -l; }
ok "S20-AC-5: the loop's tick with an in-scope comment runs the pickup session and handles it" dl handled L "$IN"
ok "S20-AC-5: setup: the scoped-out loop's report left both comments for pickup" dl ge npend 2 M
mark L M; ticks_since 2 L M
ok "S20-AC-5: one small-model call in the in-scope loop" is s09small 1 L
lp=$(ls "$(s09st L)"/pickup/*/prompt.md 2>/dev/null | head -n 1)
ok "S20-AC-5: its prompt holds the in-scope comment and no unrelated one" sh -c "[ -n '$lp' ] && grep -q 'in-scope words' '$lp' && ! grep -q 'unrelated words' '$lp'"
ok "S20-AC-5: the in-scope comment got its one reply" is_ "$(tool count "$(fk L)" 13 'Noted (')" 1
ok "S20-AC-5: no reply on the unlisted issue's thread or the log issue" eval 'quiet_since L 14 && quiet_since L "$LOG_L"'
ok "S20-AC-5: a tick with only out-of-scope comments starts no pickup run" is s09small 0 M
ok "S20-AC-5: it says nothing of a pickup run" is s09count 0 M 'pickup run|pickup: no run'
ok "S20-AC-5: and neither comment gets a reply" is nrec 0 M
loop_end

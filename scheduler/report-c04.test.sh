#!/bin/sh
# Tests scheduler/report.py: the weekly "Models & attempts" line of the morning overview (C04-AC-6).
#   sh scheduler/report-c04.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
fakegh_lib=$src/testdata/lib
. "$fakegh_lib/report-fakegh.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
pyc_setup
. "$fakegh_lib/report-units.sh"
# C04-AC-6: the log issue's first comment (the morning overview) on a Monday and on another day. Own scratch runtime root
# ($root, also NOODLEBOT_DATA) with a state folder per repository (state/<name>/role-runs.jsonl is its ledger), a scratch
# HOME whose ~/.config/noodlebot/repos lists them all, TZ=UTC, and the units' fake gh. 2026-03-09, 2026-03-16, 2026-03-23 and 2026-03-30
# are Mondays, 2026-03-10 a Tuesday. report.py is run once per case on a day of its own (the overview is posted once a day).
# The wording of a model's line, fixed here (<pct> is a number with at most one decimal):
#   - <model>: first attempt <pct>% (<green>/<n>), fail gate_failed <pct>% (<c>/<n>) / review_rejected <pct>% (<c>/<n>) /
#   abandoned <pct>% (<c>/<n>), reached attempt 4 <pct>% (<c>/<slices>), stopped <pct>% (<c>/<slices>),
#   $<mean> per completed slice (<known> slices, <unknown> unknown cost), <slices> slices
root=$tmp/root home=$tmp/home live=$tmp/live
mkdir -p "$home/.config/noodlebot" "$live"
git -C "$live" init -q -b main && git -C "$live" -c user.name=t -c user.email=t@t commit -q --allow-empty -m live
for n in widgets other ghost empty dirled; do mkdir -p "$root/state/$n"; : >"$root/state/$n/status.log"; done
printf '%s\n' 'owner/widgets' 'owner/other  # a second repository' '' 'owner/ghost' 'owner/empty' 'owner/dirled' >"$home/.config/noodlebot/repos"
H=claude-haiku-5-5 S=claude-sonnet-5-5 O=claude-opus-5-5 X=claude-other-9-9
# run <repo> <node> <slice> <role> <attempt> <outcome> <model> <started>; sl <repo> <node> <slice> <outcome> <passed_at> <cost>
run() {
	rv=null
	[ "$4" = reviewer ] && rv='"slice"'
	printf '{"kind":"run","node":"%s","slice":%s,"role":"%s","attempt":%s,"review":%s,"label":"x","model_asked":"x","outcome":"%s","repo":"owner/%s","session":"s","matched":true,"model":"%s","cost_usd":0.25,"started":"%s"}\n' "$2" "$3" "$4" "$5" "$rv" "$6" "$1" "$7" "$8"
}
sl() { printf '{"kind":"slice","node":"%s","slice":%s,"outcome":"%s","passed_at":%s,"repo":"owner/%s","session":"s","cost_usd":%s,"runs_unknown":0}\n' "$2" "$3" "$4" "$5" "$1" "$6"; }
{
	run widgets N1 1 implementer 1 green $H 2026-03-02T00:00:00Z; run widgets N1 1 reviewer 1 approve $O 2026-03-02T00:30:00Z
	sl widgets N1 1 passed 1 1.0
	run widgets N1 2 implementer 1 gate_failed $H 2026-03-04T09:00:00Z; run widgets N1 2 implementer 2 green $H 2026-03-04T10:00:00Z
	sl widgets N1 2 passed 2 2.0
	run widgets N2 1 implementer 1 review_rejected $S 2026-03-05T09:00:00Z; run widgets N2 1 implementer 2 abandoned $S 2026-03-05T10:00:00Z
	run widgets N2 1 implementer 3 gate_failed $S 2026-03-05T11:00:00Z; run widgets N2 1 implementer 4 gate_failed $S 2026-03-05T12:00:00Z
	sl widgets N2 1 stopped null 3.0
	run widgets N2 2 implementer 1 green $S 2026-03-06T09:00:00Z; sl widgets N2 2 passed 1 0.5
	run widgets N2 3 implementer 1 green $S 2026-03-06T11:00:00Z; sl widgets N2 3 passed 1 null
	run widgets N2 4 implementer 1 gate_failed $S 2026-03-07T09:00:00Z; run widgets N2 4 implementer 2 green $S 2026-03-08T23:59:59Z
	sl widgets N2 4 passed 2 1.5
	run widgets N0 1 implementer 1 green $H 2026-03-01T23:59:59Z; sl widgets N0 1 passed 1 100.0
	run widgets N0 2 implementer 1 green $S 2026-03-09T00:00:00Z; sl widgets N0 2 passed 1 100.0
} >"$root/state/widgets/role-runs.jsonl"
{ run other M1 1 implementer 1 green $X 2026-03-04T09:00:00Z; sl other M1 1 passed 1 7.0; } >"$root/state/other/role-runs.jsonl"
: >"$root/state/empty/role-runs.jsonl"
mkdir "$root/state/dirled/role-runs.jsonl"
crun() { # <name> <now>: report.py of owner/<name> with the clock at <now>; stderr in $tmp/cerr
	env PATH="$ubin:$PATH" TZ=UTC NOODLEBOT_NOW="$2" NOODLEBOT_LIVE="$live" HOME="$home" NOODLEBOT_DATA="$root" \
		python3 -I "$src/report.py" --repo "owner/$1" --state "$root/state/$1" --worktrees "$tmp/worktrees/$1" --clone "$uclone" --owner owner 2>"$tmp/cerr"
}
cfirst() { # <date> <file>: the first comment of that day's log issue
	pyc "
import json
db = json.load(open('$udb'))
ns = [str(i['number']) for i in db['issues'].values() if i['title'] == 'noodlebot log $1']
cs = [c for c in db['comments'] if ns and c['issue'] == ns[0]]
print(cs[0]['body'] if cs else '', end='')" >"$2"
}
lineno() { grep -nF -- "$1" "$2" | head -n 1 | cut -d: -f1; }

# A Monday, the widgets repository: the heading and one line per implementer model of that repository.
crun widgets 2026-03-09T09:00:00; cfirst 2026-03-09 "$tmp/mon"
hd='**Models & attempts, 2026-03-02 to 2026-03-08:**'
grep -F -- "- $H:" "$tmp/mon" >"$tmp/hl"; grep -F -- "- $S:" "$tmp/mon" >"$tmp/sl"
ok "C04-AC-6: the morning overview is posted on the Monday" grep -qF 'Morning overview, 2026-03-09' "$tmp/mon"
ok "C04-AC-6: on a Monday it has the heading for the 7 days before (Monday-7 to Monday-1)" grep -qxF "$hd" "$tmp/mon"
ok "C04-AC-6: the heading comes after the summary lines and before 'Waiting on you'" sh -c "
	a=\$(grep -nF -- '- Units that wrote FAILED' '$tmp/mon' | head -n 1 | cut -d: -f1); h=\$(grep -nxF -- '$hd' '$tmp/mon' | cut -d: -f1)
	w=\$(grep -nF -- '**Waiting on you:**' '$tmp/mon' | head -n 1 | cut -d: -f1)
	[ -n \"\$a\" ] && [ -n \"\$h\" ] && [ -n \"\$w\" ] && [ \"\$a\" -lt \"\$h\" ] && [ \"\$h\" -lt \"\$w\" ]"
ok "C04-AC-6: one line per implementer model of the repository (haiku and sonnet; no reviewer's model, none from other)" test "$(grep -c '^- claude-' "$tmp/mon")" = 2
ok "C04-AC-6: the haiku line has the first-attempt pass rate with its counts (1 of 2, 50%)" grep -Eq 'first attempt 50(\.0+)?% \(1/2\)' "$tmp/hl"
ok "C04-AC-6: the haiku line has the fail rate by reason with counts (gate_failed 1/3, review_rejected 0/3, abandoned 0/3)" grep -Eq 'gate_failed [0-9.]+% \(1/3\).*review_rejected 0(\.0+)?% \(0/3\).*abandoned 0(\.0+)?% \(0/3\)' "$tmp/hl"
ok "C04-AC-6: the haiku line has the share reaching attempt 4 and the share stopped (0 of 2 slices each)" grep -Eq 'reached attempt 4 0(\.0+)?% \(0/2\).*stopped 0(\.0+)?% \(0/2\)' "$tmp/hl"
ok "C04-AC-6: the haiku line has the cost per completed slice (\$1.50, 2 slices, 0 unknown) and its slice count" grep -Eq '[$]1\.50 per completed slice \(2 slices, 0 unknown cost\), 2 slices *$' "$tmp/hl"
ok "C04-AC-6: the sonnet line has the first-attempt pass rate with its counts (2 of 4, 50%)" grep -Eq 'first attempt 50(\.0+)?% \(2/4\)' "$tmp/sl"
ok "C04-AC-6: the sonnet line has the fail rate by reason with counts (3/8, 1/8, 1/8)" grep -Eq 'gate_failed [0-9.]+% \(3/8\).*review_rejected [0-9.]+% \(1/8\).*abandoned [0-9.]+% \(1/8\)' "$tmp/sl"
ok "C04-AC-6: the sonnet line has the shares reaching attempt 4 and stopped (1 of 4 slices each, 25%)" grep -Eq 'reached attempt 4 25(\.0+)?% \(1/4\).*stopped 25(\.0+)?% \(1/4\)' "$tmp/sl"
ok "C04-AC-6: the sonnet cost leaves the stopped slice and the unknown cost out (\$1.00, 2 slices, 1 unknown cost) and counts 4 slices" grep -Eq '[$]1\.00 per completed slice \(2 slices, 1 unknown cost\), 4 slices *$' "$tmp/sl"
ok "C04-AC-6: nothing from the second listed repository's ledger (its model) is in the overview" sh -c "! grep -qF '$X' '$tmp/mon'"
ok "C04-AC-6: runs outside the 7 days (before Monday-7, on Monday) are not in the figures (no \$100 cost or 3 haiku attempts at 1)" sh -c "! grep -qF '100.0' '$tmp/mon' && ! grep -qF '(2/3)' '$tmp/hl'"
ok "C04-AC-6: the Monday overview has no 'no role runs recorded' where there are runs" sh -c "! grep -qF 'no role runs recorded' '$tmp/mon'"

# Another day (the Tuesday after, same repository and ledger): no heading, no line.
crun widgets 2026-03-10T09:00:00; cfirst 2026-03-10 "$tmp/tue"
ok "C04-AC-6: the overview is posted on the Tuesday" grep -qF 'Morning overview, 2026-03-10' "$tmp/tue"
ok "C04-AC-6: on a Tuesday the overview has no 'Models & attempts' heading" sh -c "! grep -qF 'Models & attempts' '$tmp/tue'"
ok "C04-AC-6: and no model line" sh -c "! grep -q '^- claude-' '$tmp/tue' && ! grep -qF 'no role runs recorded' '$tmp/tue'"

# A Monday, a repository whose ledger is missing, and one whose ledger is empty: the heading and 'no role runs recorded'.
crun ghost 2026-03-16T09:00:00; cfirst 2026-03-16 "$tmp/ghost"
crun empty 2026-03-23T09:00:00; cfirst 2026-03-23 "$tmp/empty"
for w in ghost empty; do
	case $w in ghost) hd2='**Models & attempts, 2026-03-09 to 2026-03-15:**' ;; *) hd2='**Models & attempts, 2026-03-16 to 2026-03-22:**' ;; esac
	ok "C04-AC-6: a Monday with a $w ledger: the heading for the 7 days" grep -qxF "$hd2" "$tmp/$w"
	ok "C04-AC-6: a Monday with a $w ledger: 'no role runs recorded' under it, after the heading and before 'Waiting on you'" sh -c "
		h=\$(grep -nxF -- '$hd2' '$tmp/$w' | cut -d: -f1); n=\$(grep -nxF -- 'no role runs recorded' '$tmp/$w' | cut -d: -f1)
		x=\$(grep -nF -- '**Waiting on you:**' '$tmp/$w' | head -n 1 | cut -d: -f1)
		[ -n \"\$h\" ] && [ -n \"\$n\" ] && [ -n \"\$x\" ] && [ \"\$h\" -lt \"\$n\" ] && [ \"\$n\" -lt \"\$x\" ]"
	ok "C04-AC-6: a Monday with a $w ledger: no model line (none of another listed repository)" sh -c "! grep -q '^- claude-' '$tmp/$w'"
done

# A Monday, a directory at the ledger's path: the overview is posted without the heading, one line on stderr.
crun dirled 2026-03-30T09:00:00; cfirst 2026-03-30 "$tmp/dir"
ok "C04-AC-6: with a directory at the ledger's path the overview is still posted" grep -qF 'Morning overview, 2026-03-30' "$tmp/dir"
ok "C04-AC-6: with a directory at the ledger's path the overview has no heading" sh -c "! grep -qF 'Models & attempts' '$tmp/dir' && ! grep -qF 'no role runs recorded' '$tmp/dir'"
ok "C04-AC-6: with a directory at the ledger's path stderr has exactly one line, starting 'report.py: '" sh -c "[ \"\$(wc -l <'$tmp/cerr')\" = 1 ] && grep -q '^report\.py: ' '$tmp/cerr'"

# Both rows are in the ledger read through --state, but the overview belongs to owner/empty.
{
	run empty N1 1 implementer 1 green "$H" 2026-04-01T09:00:00Z
	run other N1 1 implementer 1 gate_failed "$X" 2026-04-01T10:00:00Z
} >"$root/state/empty/role-runs.jsonl"
crun empty 2026-04-06T09:00:00; cfirst 2026-04-06 "$tmp/mixed"
ok "C04-AC-6: the Monday overview is posted with a mixed ledger" grep -qF 'Morning overview, 2026-04-06' "$tmp/mixed"
ok "C04-AC-6: the mixed ledger overview has the weekly heading" grep -qxF '**Models & attempts, 2026-03-30 to 2026-04-05:**' "$tmp/mixed"
ok "C04-AC-6: the mixed ledger overview counts the log repository's run" grep -Eq "^- $H: first attempt 100(\.0+)?% \(1/1\)" "$tmp/mixed"
ok "C04-AC-6: the mixed ledger overview omits the foreign repository's model" sh -c "! grep -qF -- '- $X:' '$tmp/mixed'"

# Both configured repos map to state/empty, but only owner/empty has a label in the ledger.
printf '%s\n' 'github:beta/empty' >>"$home/.config/noodlebot/repos"
{
	run empty N1 1 implementer 1 green "$H" 2026-04-08T09:00:00Z
	run empty N1 2 implementer 1 gate_failed "$H" 2026-04-08T10:00:00Z | sed 's/"repo":"owner\/empty",//'
} >"$root/state/empty/role-runs.jsonl"
ok "C04-AC-6: the configured shared ledger report exits 0" crun empty 2026-04-13T09:00:00
cfirst 2026-04-13 "$tmp/configured-shared"
ok "C04-AC-6: the configured shared ledger gets the Monday heading" grep -qxF '**Models & attempts, 2026-04-06 to 2026-04-12:**' "$tmp/configured-shared"
ok "C04-AC-6: the configured shared ledger counts only the labeled attempt (1 of 1)" grep -Eq "^- $H: first attempt 100(\.0+)?% \(1/1\)" "$tmp/configured-shared"

# Use the exact --state ledger outside the runtime layout. A different ledger at the canonical
# path has an in-range decoy. Only the labels in the supplied ledger reveal that it is shared.
exact_state=$tmp/custom/report-state
mkdir -p "$exact_state" || exit 1
: >"$exact_state/status.log"
{
	run ghost N1 1 implementer 1 green "$H" 2026-04-15T09:00:00Z
	run other N1 1 implementer 1 green "$X" 2026-04-15T10:00:00Z
	run ghost N1 2 implementer 1 green "$S" 2026-04-15T11:00:00Z | sed 's/"repo":"owner\/ghost",//'
} >"$exact_state/role-runs.jsonl"
run ghost N1 1 implementer 1 gate_failed "$O" 2026-04-15T09:00:00Z >"$root/state/ghost/role-runs.jsonl"
ok "C04-AC-6: the label-shared report at the exact --state path exits 0" \
	env PATH="$ubin:$PATH" TZ=UTC NOODLEBOT_NOW=2026-04-20T09:00:00 NOODLEBOT_LIVE="$live" HOME="$home" NOODLEBOT_DATA="$root" \
	python3 -I "$src/report.py" --repo owner/ghost --state "$exact_state" --worktrees "$tmp/worktrees/ghost" --clone "$uclone" --owner owner 2>"$tmp/cerr"
cfirst 2026-04-20 "$tmp/label-shared"
ok "C04-AC-6: the exact --state ledger supplies the log repo's labeled attempt" grep -Eq "^- $H: first attempt 100(\.0+)?% \(1/1\)" "$tmp/label-shared"
ok "C04-AC-6: the label-shared overview omits unlabeled, foreign and canonical-path decoy models" test "$(grep -c '^- claude-' "$tmp/label-shared")" = 1

# An ordinary per-repo ledger with no labels still supplies its own model line.
run ghost N1 1 implementer 1 green "$S" 2026-04-22T09:00:00Z | sed 's/"repo":"owner\/ghost",//' >"$root/state/ghost/role-runs.jsonl"
ok "C04-AC-6: the single-owner legacy ledger report exits 0" crun ghost 2026-04-27T09:00:00
cfirst 2026-04-27 "$tmp/legacy"
ok "C04-AC-6: a single-owner ledger keeps its unlabeled run" grep -Eq "^- $S: first attempt 100(\.0+)?% \(1/1\)" "$tmp/legacy"

# A stable ledger symlink makes the legacy row ambiguous in the Monday overview.
widget_ledger=$root/state/widgets/role-runs.jsonl
other_ledger=$root/state/other/role-runs.jsonl
rm "$other_ledger" && ln -s ../widgets/role-runs.jsonl "$other_ledger" || exit 1
{
	run widgets N1 1 implementer 1 green "$H" 2026-04-29T09:00:00Z
	run widgets N1 2 implementer 1 green "$S" 2026-04-29T10:00:00Z | sed 's/"repo":"owner\/widgets",//'
} >"$widget_ledger"
crun widgets 2026-05-04T09:00:00; cfirst 2026-05-04 "$tmp/stable-alias"
ok "C04-AC-6 stable ledger symlink: the overview counts the labeled model once" grep -Eq "^- $H: first attempt 100(\.0+)?% \(1/1\)" "$tmp/stable-alias"
ok "C04-AC-6 stable ledger symlink: the overview has only the labeled model" test "$(grep -c '^- claude-' "$tmp/stable-alias")" = 1

# Replace the alias entry and its target before the first ledger open, while
# posting the overview through report.py and the same fake forge as above.
{
	run widgets N1 1 implementer 1 green "$H" 2026-05-06T09:00:00Z
	run widgets N1 2 implementer 1 green "$S" 2026-05-06T10:00:00Z | sed 's/"repo":"owner\/widgets",//'
} >"$widget_ledger.next"
run other N1 1 implementer 1 gate_failed "$X" 2026-05-06T09:00:00Z >"$other_ledger.next"
env PATH="$ubin:$PATH" TZ=UTC NOODLEBOT_NOW=2026-05-11T09:00:00 NOODLEBOT_LIVE="$live" HOME="$home" NOODLEBOT_DATA="$root" \
	python3 -I -B - "$src/report.py" "$widget_ledger" "$other_ledger" \
	--repo owner/widgets --state "$root/state/widgets" --worktrees "$tmp/worktrees/widgets" --clone "$uclone" --owner owner 2>"$tmp/cerr" <<'PY'
import os
import runpy
import sys
from unittest.mock import patch

script, widget, other = sys.argv[1:4]
original_open = open
replaced = False


def open_after_rename(path, *args, **kwargs):
    global replaced
    if not replaced and path in (widget, other):
        os.replace(other + ".next", other)
        os.replace(widget + ".next", widget)
        replaced = True
    return original_open(path, *args, **kwargs)


sys.argv = [script, *sys.argv[4:]]
with patch("builtins.open", open_after_rename):
    runpy.run_path(script, run_name="__main__")
PY
ok "C04-AC-6 ledger symlink replacement: the report exits 0 after both renames" \
	sh -c '[ "$1" = 0 ] && [ ! -L "$2" ] && [ ! -e "$3.next" ]' sh "$?" "$other_ledger" "$widget_ledger"
cfirst 2026-05-11 "$tmp/diverged"
ok "C04-AC-6 ledger symlink replacement: the overview has the weekly heading" grep -qxF '**Models & attempts, 2026-05-04 to 2026-05-10:**' "$tmp/diverged"
ok "C04-AC-6 ledger symlink replacement: the overview keeps the labeled model and excludes the other model" \
	sh -c 'grep -qF -- "- $1:" "$3" && ! grep -qF -- "- $2:" "$3"' sh "$H" "$X" "$tmp/diverged"
ok "C04-AC-6 ledger symlink replacement: the overview restores the legacy model count" grep -Eq "^- $S: first attempt 100(\.0+)?% \(1/1\)" "$tmp/diverged"

# Foreign records incomplete at the producer level leave the legacy row
# attributable to the sole owner of this ordinary ledger.
{
	run widgets N1 1 implementer 1 green "$H" 2026-05-13T09:00:00Z
	run widgets N1 2 implementer 1 green "$S" 2026-05-13T10:00:00Z | sed 's/"repo":"owner\/widgets",//'
	printf '%s\n' '{"kind":"run","repo":"owner/other"}' '{"kind":"slice","repo":"owner/other"}' '{"kind":"node","repo":"owner/other"}'
} >"$widget_ledger"
crun widgets 2026-05-18T09:00:00; cfirst 2026-05-18 "$tmp/incomplete-foreign"
ok "C04-AC-6 incomplete foreign records: the overview has the weekly heading" grep -qxF '**Models & attempts, 2026-05-11 to 2026-05-17:**' "$tmp/incomplete-foreign"
ok "C04-AC-6 incomplete foreign records: the overview keeps the legacy model count" grep -Eq "^- $S: first attempt 100(\.0+)?% \(1/1\)" "$tmp/incomplete-foreign"

# Each contradictory foreign row leaves both models in the Monday overview.
printf '%s\n' owner/widgets >"$home/.config/noodlebot/repos"
for matched in false true; do
	case "$matched" in
		false)
			detail='matched=false with dispatch ID and null started'
			monday=2026-05-25; since=2026-05-18; until=2026-05-24
			dispatch='"dispatch-17"'; started=null; model=null ;;
		true)
			detail='matched=true with null dispatch and valid started'
			monday=2026-06-01; since=2026-05-25; until=2026-05-31
			dispatch=null; started="\"${since}T11:00:00Z\""; model="\"$X\"" ;;
	esac
	{
		run widgets N1 1 implementer 1 green "$H" "${since}T09:00:00Z" |
			sed 's/"matched":true/"matched":true,"dispatch":"dispatch-own"/'
		run widgets N1 2 implementer 1 green "$S" "${since}T10:00:00Z" |
			sed 's/"repo":"owner\/widgets",//;s/"matched":true,//'
		printf '{"kind":"run","node":"C03","slice":1,"role":"implementer","attempt":1,"review":null,"label":"C03 s1 implementer a1","model_asked":"sonnet","effort_asked":null,"outcome":"green","findings":null,"repo":"beta/gears","session":"sess-foreign","matched":%s,"dispatch":%s,"model":%s,"models":null,"input_tokens":null,"output_tokens":null,"cache_read_tokens":null,"cache_write_tokens":null,"cost_usd":null,"started":%s,"wall_s":null}\n' \
			"$matched" "$dispatch" "$model" "$started"
	} >"$widget_ledger"
	overview=$tmp/dispatch-$matched
	ok "C04-AC-6 $detail: the report exits 0" crun widgets "${monday}T09:00:00"
	cfirst "$monday" "$overview"
	ok "C04-AC-6 $detail: the overview has the weekly heading" grep -qxF "**Models & attempts, $since to $until:**" "$overview"
	ok "C04-AC-6 $detail: the overview keeps the labeled model count" grep -Eq "^- $H: first attempt 100(\.0+)?% \(1/1\)" "$overview"
	ok "C04-AC-6 $detail: the overview keeps the legacy model count" grep -Eq "^- $S: first attempt 100(\.0+)?% \(1/1\)" "$overview"
	ok "C04-AC-6 $detail: the overview has exactly two model lines" test "$(grep -c '^- claude-' "$overview")" = 2
done

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi

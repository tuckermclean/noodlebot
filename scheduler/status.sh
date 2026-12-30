#!/bin/bash
# One-screen status of the node scheduler. Keep it open next to htop:
#   watch -n 10 -c ~/gitrepos/noodlebot/scheduler/status.sh [owner/name]
set -u
nb=$(cd "$(dirname "$0")/.." && pwd -P)
here=$nb/scheduler
repo=${1:-tuckermclean/themonolith}
root=${NOODLEBOT_DATA:-$HOME/.local/share/noodlebot}
case $root in /*) ;; *) root=$PWD/$root ;; esac
# the runtime name, as loop.sh: owner/name needs no process (forge.py's `runtime` gives the same); another forge's spec asks forge.py
ghrepo='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
if [[ $repo =~ $ghrepo ]]; then rt=${repo#*/}; else rt=$(python3 -I "$here/forge.py" --repo "$repo" runtime 2>/dev/null | cut -f1); rt=${rt:-${repo#*/}}; fi
state=$root/state/$rt
wtroot=$root/worktrees/$rt

echo "== $(date '+%F %T %Z')"
if ! flock -n "$state/loop.lock" true 2>/dev/null; then echo "loop:    running; stop with: touch ~/STOP"
else echo "loop:    NOT running; start with: tmux new -d -s sched-$rt $nb/scheduler/loop.sh $repo"; fi
if ! flock -n "$state/loop.lock" true 2>/dev/null; then
	v=$(cat "$state/version" 2>/dev/null); [ -n "$v" ] && echo "version: $v"
fi
[ -e ~/STOP ] && echo "         ~/STOP exists: the loop exits within seconds"
hb=$(cat "$state/heartbeat" 2>/dev/null || echo 0)
if [ "$hb" = 0 ]; then echo "last GitHub check: never"; else echo "last GitHub check: $(( $(date +%s) - hb ))s ago"; fi
# One forge process for the status issue's web link (its number from report.json) and the open PRs shown at the end: its
# first line is "-" (no status issue) or "+<link>", then the forge's open-PR display form (a row's `line` is "   #N title";
# dependabot's PRs left out); it exits non-zero when the list failed (the token script included): "(gh unavailable)".
# It runs with -S, as the loop's forge processes: it needs only the standard library.
fout=$(env -u GH_TOKEN NOODLEBOT_FORGE_TOKEN_SCRIPT="$HOME/.config/noodlebot/token" python3 -I -S -c 'import json, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
try:
    iss = str(json.load(open(sys.argv[3]))["issue"]).rstrip("\n")
except Exception:
    iss = ""
import forge
link = ""
if iss:
    try:
        link = json.dumps(forge.web_url(sys.argv[2], "issue", iss)).replace("\"", "")
    except Exception:
        pass
print("+" + link if iss else "-", flush=True)
print("\n".join(r["line"] for r in forge.open(sys.argv[2]).pr_list(state="open", fields=["number", "title"])))' "$here" "$repo" "$state/report.json" 2>/dev/null)
frc=$?
fhead=${fout%%$'\n'*}
case $fout in *$'\n'*) prs=${fout#*$'\n'} ;; *) prs= ;; esac
[ "${fhead:0:1}" = + ] && echo "on GitHub: ${fhead#+} (reply there to answer a question)"
[ "$state/report.log" -nt "$state/report.json" ] && echo "status issue: FAILING: $(tail -n 1 "$state/report.log" | cut -c1-140)"
python3 -I -B -c '
import json, sys, time
try: u = json.load(open(sys.argv[1]))
except Exception: u = None
sys.path.insert(0, sys.argv[2])
import report   # read_ago, status_usage_window and selected_claude: the reading age and the wording of each window (T06-AC-2, S57-AC-3); profile_list: the capacity record
t = report.now().timestamp()   # the clock is report.py'\''s ($NOODLEBOT_NOW), as the status issue uses (S57-AC-3)
claude = report.selected_claude(sys.argv[3])
if u is None and not claude: sys.exit(0)
u = u or {}
w = u.get("windows") or {}
p = u.get("projected5h")
lim = u.get("limits") or {}
profiles = report.profile_list(sys.argv[3], t)
if profiles:   # with a capacity record the throttle follows the profiles, as the status issue shows it: open while one is eligible (T06-AC-8)
    thr = "open" if any(not why for _, _, why in profiles) else "HOLDING: no profile can start"   # the reasons of each profile are on its own line below: one screen line names a profile
else:
    thr = "HOLDING: " + u["reason"] if u.get("hold") else "open"
proj = ", projected %.0f%%" % (p * 100) if p is not None and (not claude or not report.window_unavailable(w.get("five_hour"), t)) else ""
print("usage:   %s%s, %s; throttle %s" % (report.status_usage_window("5-hour", w.get("five_hour"), t, claude), proj, report.status_usage_window("7-day", w.get("seven_day"), t, claude), thr) +
      ((", weekly pace hold on (margin %.0f%%)" % (lim.get("seven_day_margin", 0.10) * 100) if lim["seven_day_pace"] else ", weekly pace hold off") if "seven_day_pace" in lim else ""))' "$(dirname "$state")/usage.json" "$here" "$state"
# the monthly budget's line, as the status issue's Usage section shows it (T08-AC-4): above the profiles; none without the budget file
python3 -I -B -c '
import sys
sys.path.insert(0, sys.argv[1])
import report
b = report.budget_text(sys.argv[2])
if b is not None: print("budget:  %s" % b)' "$here" "$state"
# each profile of the capacity record: its line of the status issue's Usage section (T06-AC-8, T06-AC-13); none without a record;
# then the local profile's state, "local: qualified" or "local: unqualified", from its profile file (S21-AC-7); none without the file
python3 -I -B -c '
import sys
sys.path.insert(0, sys.argv[1])
import report
for n, text in report.profile_states(sys.argv[2]):
    print("profile %s: %s" % (n, text))
s = report.local_state()
if s: print("local: %s" % s)' "$here" "$state"
# the work scope, as the loop recorded it at its start (no file: no scope)
if [ -e "$state/scope" ]; then
	sc=$(cat "$state/scope" 2>/dev/null)
	case $sc in
	'scope '*) read -r -a sc <<<"${sc#scope }"; echo "scope:   only$(printf ' #%s' "${sc[@]}") (SCHED_SCOPE_ISSUES)" ;;
	*) echo "scope:   every start is held (SCHED_SCOPE_ISSUES)" ;;
	esac
fi
echo "last change: $(tail -n 1 "$state/status.log" 2>/dev/null | cut -c1-150)"

# The sessions: every node, issue or adoption unit whose session.pid names a live session process (an adoption unit is
# found by its state folder in the command line).
n_live=0
for f in "$state"/node/*/session.pid "$state"/issue/*/session.pid "$state"/adopt/*/session.pid; do
	[ -e "$f" ] || continue
	p=$(cat "$f") id=$(basename "$(dirname "$f")") sdir=$(dirname "$f")
	[[ $sdir == */adopt/* ]] && id=$sdir
	python3 -I -B "$nb/scheduler/harness.py" matches "$id" "$(tr '\0' ' ' 2>/dev/null <"/proc/$p/cmdline")" || continue
	n_live=$((n_live + 1)) label=$id
	[[ $sdir == */issue/* ]] && label="triage of #$id"
	[[ $sdir == */adopt/* ]] && label="adopt/$(basename "$sdir")"
	# the log's size and last write (harness.py log-stat), then the last actions; a subagent's are marked with ">"
	sess=$(python3 -I -B -c '
import sys, time
sys.path.insert(0, sys.argv[1] + "/scheduler")
import harness
st = harness.log_stat(sys.argv[2])
if st.get("size") is None: print("LOG - -")
else:
    size = st["size"]
    h = "%d" % size if size < 1024 else ("%.1fK" % (size / 1024.0) if size < 1048576 else "%.1fM" % (size / 1048576.0))
    print("LOG %s %s" % (h, time.strftime("%T", time.localtime(st["mtime"]))))
acts = []
for e in harness.events(sys.argv[2], write=False):
    if e.get("type") == "tool":
        acts.append("   %s%s: %s" % ("> " if e.get("subagent") else "", e.get("name"), e.get("label") or ""))
    elif e.get("type") == "result":
        acts.append("   [turn ended: %s, %s turns]" % (e.get("subtype"), e.get("turns")))
if harness.target_launch(sys.argv[2]) is not None:   # C06-AC-3: the target billing line, printed under the RUNNING line
    try:
        import report   # imported for a target session only
        bt = report.billing_text(sys.argv[2])
        if bt is not None: print("BILLING " + bt)
    except Exception:
        pass   # the billing line is left out; the lines of the session still print
print("\n".join(acts[-4:]) or "   (none yet)")' "$nb" "$sdir" 2>/dev/null)
	logline=$(printf '%s\n' "$sess" | sed -n 's/^LOG //p')
	echo "== $label RUNNING (pid $p, for $(ps -o etime= -p "$p" | tr -d ' ')); log ${logline% *}, last written ${logline##* }"
	printf '%s\n' "$sess" | sed -n 's/^BILLING /   billing: /p'
	printf '%s\n' "$sess" | grep -v -e '^LOG ' -e '^BILLING '
	if [[ $sdir == */adopt/* ]]; then git -C "$wtroot/adopt-$(basename "$sdir")" log --oneline -3 origin/main..HEAD 2>/dev/null | sed 's/^/   commit /'
	elif [[ $sdir != */issue/* ]]; then git -C "$wtroot/$id" log --oneline -3 origin/main..HEAD 2>/dev/null | sed 's/^/   commit /'; fi
done
if [ "$n_live" = 0 ]; then
	echo "sessions: none running (last started: $(sed -n 's/.*started \(.*\) in .*/\1/p' "$state/status.log" 2>/dev/null | tail -n 1))"
fi

echo "-- waiting on you:"
found=0
for d in "$state"/node/*/ "$state"/issue/*/ "$state"/adopt/*/; do
	[ -d "$d" ] || continue
	id=$(basename "$d") d=${d%/}
	[[ $d == */issue/* ]] && id="#$id"
	[[ $d == */adopt/* ]] && id="adopt/$id"
	head1() { grep -m1 -v '^\s*$' "$1" | sed 's/^# *//' | cut -c1-100; }
	if [ -e "$d/FAILED" ]; then
		found=1; echo "   $id FAILED: $(head1 "$d/FAILED")"
		echo "      to retry: rm $d/FAILED"
	elif [ -e "$d/QUESTION.md" ] && [ -e "$d/ANSWER.md" ]; then
		found=1
		clause=$(python3 -I "$nb/scheduler/report.py" --repo "$repo" --state "$state" --clause "$id" 2>/dev/null | head -n 1)
		echo "   $id answered: ${clause:-restarts at the next tick}"
	elif [ -e "$d/QUESTION.md" ]; then
		found=1; echo "   $id QUESTION: $(head1 "$d/QUESTION.md")"
		echo "      read it: less $d/QUESTION.md"
		echo "      answer:  write $d/ANSWER.md (it restarts at the next tick)"
	elif [ -e "$d/WAITING-PR" ]; then
		pr=$(cat "$d/WAITING-PR")
		if grep -qxF -- "$pr" "$state/merged-prs.txt" 2>/dev/null; then found=1; echo "   $id spec PR #$pr merged; waits for its turn"
		else found=1; echo "   $id waits for you to merge spec PR #$pr; restarts at the tick after"; fi
	fi
done
[ $found = 0 ] && echo "   nothing"

echo "-- open PRs:"
# the open PRs the forge process above listed
[ "$frc" = 0 ] &&
	{ [ -z "$prs" ] || echo "$prs"; } ||
	echo "   (gh unavailable)"

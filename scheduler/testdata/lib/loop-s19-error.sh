# Shared by loop-s19-error.test.sh (bash; source it after loop-prelude.sh, loop-t06.sh and loop-s19.sh:
# . "$src/testdata/lib/loop-s19-error.sh"). The fixture of S19's provider-failure end handling, start timeout and hang check, on
# loop-s19.sh (its one-node remote, its wrapped turn.py, s19profile, s19loop ...) with the fake harness wrapped once more
# (fake-harness-s19.py: T06_HOLD_START with S19_CHILD / S19_GROW keeps a session running silent, with a live child, or growing).
#   s19script FILE [KIND RETRY]       a session script: a `start` event, then, with KIND, a provider_error of that kind (RETRY: seconds
#                                     or null); with no KIND just the start
#   s19eloop ROOT NAME SCRIPT RC [VAR=value...]
#                                     s19loop with FAKE_HARNESS_SCRIPT=SCRIPT and FAKE_HARNESS_RC=RC (the session's exit code)
#   s19profs NAME                     the profiles of the fake harness's node starts of the loop NAME, in order, on one line
#   s19ncalls NAME                    how many node starts the fake harness was asked for
#   s19gap NAME N                     seconds between the Nth and the N+1st node start (decimals)
#   s19ends NAME                      status lines of NAME's loop saying a session of N01 ended
#   s19holdcalls ROOT                 the logged capacity.py hold calls on ROOT, one a line, without the root
#   s19cooling ROOT PROFILE           the capacity record has a cooldown set for PROFILE
#   s19desc PID                       a `sleep 777` process is a descendant of PID

mv "$nb06/scheduler/testdata/harness/fake.py" "$nb06/scheduler/testdata/harness/fake_t06.py"
cp "$src/testdata/lib/fake-harness-s19.py" "$nb06/scheduler/testdata/harness/fake.py"

s19script() {
	{
		printf '%s\n' '{"t":null,"type":"start","session":"sess-s19"}'
		[ -z "${2:-}" ] || printf '{"t":null,"type":"provider_error","kind":"%s","retry":%s}\n' "$2" "${3:-null}"
	} >"$1"
}
s19eloop() {
	local root=$1 n=$2 script=$3 rc=$4
	shift 4
	s19loop "$root" "$n" FAKE_HARNESS_SCRIPT="$script" FAKE_HARNESS_RC="$rc" "$@"
}
s19profs() { grep -E " start [^ ]*/state/$1/node/N01 " "$T06/$1.calls" 2>/dev/null | awk '{printf "%s%s", (NR > 1 ? " " : ""), $4}'; }
s19ncalls() { local c; c=$(grep -cE " start [^ ]*/state/$1/node/N01 " "$T06/$1.calls" 2>/dev/null); echo "${c:-0}"; }
s19gap() { grep -E " start [^ ]*/state/$1/node/N01 " "$T06/$1.calls" 2>/dev/null | awk -v n="$2" 'NR == n { a = $1 } NR == n + 1 { b = $1 } END { if (a != "" && b != "") printf "%.3f\n", b - a }'; }
s19ends() { grep -E "session N01 " "$1/status.log" 2>/dev/null; }
s19holdcalls() { grep -F -- "$1 hold " "$T06/cap.log" 2>/dev/null | sed "s|^$1 ||"; }
s19cooling() { s19rec "$1" "$2" '"cooldown_until": [0-9]'; }
s19desc() {
	local p q
	for p in $(pgrep -f 'sleep 777' 2>/dev/null); do
		q=$p
		while [ -n "$q" ] && [ "$q" -gt 1 ]; do
			[ "$q" = "$1" ] && return 0
			q=$(sed 's/^.*) [A-Z] //' "/proc/$q/stat" 2>/dev/null | cut -d' ' -f1)
		done
	done
	return 1
}

# ---- slice D rework (loop-s19-error2.test.sh): a session that recovered is no provider error; a node's feedback session is infrastructure
#   s19recovered FILE                 a session script: a start, a provider_error (server, from an API retry), then work (text, a tool and its
#                                     result) and a successful result: the session recovered
#   s19tr ROOT NAME                   a triage unit of issue #7 as a restarted loop finds it (state/NAME/issue/7): its session's pid gone, rc 0, its
#                                     log a start, a provider_error, a text and a successful result (profile a, starts 1); its worktree
#                                     worktrees/NAME/issue-7; the fake forge $T06/fk/NAME with the issue #7 labelled `noodlebot`
#   s19tr_labels NAME                 the labels of issue #7 in that forge, one line
#   s19fb ROOT NAME                   s19strand ... perr, as the unit of a node's FEEDBACK session: session.kind feedback, a FEEDBACK.md for PR #30, its
#                                     branch on origin (the forge's repo.git), so that a restart can start the feedback session again
s19recovered() {
	{
		printf '%s\n' '{"t":null,"type":"start","session":"sess-s19"}'
		printf '%s\n' '{"t":null,"type":"provider_error","kind":"server","retry":null}'
		printf '%s\n' '{"t":null,"type":"text","text":"Back at work.","subagent":false}'
		printf '%s\n' '{"t":null,"type":"tool","id":"toolu_r1","name":"Bash","text":"make test","label":"make test","subagent":false,"background":false,"delay":null,"desc":null}'
		printf '%s\n' '{"t":null,"type":"tool_result","id":"toolu_r1","subagent":false,"bg_id":null}'
		printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"Done.","cost":0.4,"turns":4,"limit":false,"cost_basis":"reported"}'
	} >"$1"
}
s19tr() {
	local root=$1 n=$2 clone=$1/repos/$2 d=$1/state/$2/issue/7 p now f=$T06/fk/$2
	now=$(date +%s)
	mkdir -p "$root/worktrees/$n" "$f" "$d"
	[ -d "$clone" ] || git clone -q "$s19remote" "$clone"
	git -C "$clone" worktree add -q --detach "$root/worktrees/$n/issue-7" origin/main
	git clone -q --bare "$s19remote" "$f/repo.git"
	python3 -I - "$f" <<'PY'
import json, os, sys
f = sys.argv[1]
bot = {"login": "noodlebot[bot]", "is_bot": True, "is_owner": False}
iss = {"number": 7, "title": "an issue", "body": "", "state": "open", "labels": ["noodlebot"], "is_pr": False, "author": bot,
       "created_at": "2026-06-01T08:00:00Z"}
for name, data in (("forge", {"owner": "owner", "name": "repo", "private": False, "default_branch": "main", "bot": "noodlebot[bot]"}),
                   ("prs", []), ("issues", [iss]), ("comments", {}), ("labels", [{"name": "noodlebot", "color": "000000", "description": ""}])):
    with open(os.path.join(f, name + ".json"), "w") as fh:
        json.dump(data, fh)
PY
	echo a >"$d/profile"
	printf 'fake\n' >"$d/harness"
	{
		printf '%s\n' '{"t":null,"type":"start","session":"sess-s19","profile":"a"}'
		printf '%s\n' '{"t":null,"type":"provider_error","kind":"server","retry":null}'
		printf '%s\n' '{"t":null,"type":"text","text":"Back at work.","subagent":false}'
		printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"Done.","cost":0.4,"turns":4,"limit":false,"cost_basis":"reported"}'
	} | tee "$d/events.jsonl" >"$d/session.jsonl"
	touch -d "@$((now - 60))" "$d/events.jsonl" "$d/session.jsonl"
	echo 1 >"$d/starts"
	sh -c 'exit 0' &
	p=$!
	wait "$p"
	echo "$p" >"$d/session.pid"
	echo 0 >"$d/session.rc"
}
s19tr_labels() { python3 -I -c 'import json, sys
print(" ".join(sorted(next(i for i in json.load(open(sys.argv[1] + "/issues.json")) if i["number"] == 7)["labels"])))' "$T06/fk/$1"; }
s19fb() {
	local root=$1 n=$2 wt=$1/worktrees/$2/N01 d=$1/state/$2/node/N01 clone=$1/repos/$2
	s19strand "$root" "$n" perr none
	echo feedback >"$d/session.kind"
	printf 'PR: 30\nkind: comment\nurl: fake://owner/repo/issues/30#c9\n\nPlease change the name.\n' >"$d/FEEDBACK.md"
	git -C "$wt" push -q "$T06/fk/$n/repo.git" node/N01-first &&
		git -C "$clone" remote set-url origin "$T06/fk/$n/repo.git" && git -C "$clone" fetch -q origin
}

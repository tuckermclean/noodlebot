# Shared by loop-s19-restart.test.sh (bash; source it after loop-prelude.sh, loop-t06.sh and loop-s19.sh).
# The fixture of S19 slice C: the hard limit and the fresh cross-profile restart. Names:
#   s19loopr REMOTE ROOT NAME [VAR=value...]   s19loop on the bare remote REMOTE (SCHED_MAX=1 still, unless a VAR says otherwise)
#   $s19remote2                       a remote whose main has N01 and N02 (no dependencies)
#   s19wt ROOT NAME ID                a git worktree of the unit's clone on node/ID-first (worktrees/NAME/ID): a base commit, a RED
#                                     commit with the frozen test tests/red.test.sh, out/node/ID/{brief.md,red.log} (ignored through
#                                     the clone's info/exclude, as the real worktrees'), and uncommitted work (impl.txt modified,
#                                     new.txt untracked)
#   s19snap ROOT NAME ID              what a restart must leave alone: the branch and its HEAD, the commits past origin/main, the frozen
#                                     test and everything under out/node/ID (cksum), one line each
#   s19idle ROOT NAME ID PROFILE      a live session of the unit on PROFILE that is idle by the usage limit (S06's state): a stand-in
#                                     run-session.sh whose command line is the real one's, its log (events.jsonl and session.jsonl)
#                                     ending with a rejected five-hour window that reset 300 s ago, session id sid-old, starts = 1.
#                                     It ends as the real script does when stopped: session.rc 143 (pid in $t6live_pid)
#   s19calln NAME ID N FIELD          the Nth start call of the fake harness for the unit (FIELD time or profile)
#   s19hlog NAME / s19resumes NAME ID the fake harness's call log / how many resume calls the unit has in it
s19remote2=$T06/remote2.git
s19w2=$T06/work2
git init -q -b main "$s19w2" && mkdir -p "$s19w2/docs"
printf 'nodes:\n  - {id: N01, name: first, deps: []}\n  - {id: N02, name: second, deps: []}\n' >"$s19w2/docs/graph.yaml"
git -C "$s19w2" add -A && git -C "$s19w2" -c user.name=t -c user.email=t@t commit -q -m init
git clone -q --bare "$s19w2" "$s19remote2"

s19loopr() {
	local rem=$1 root=$2 n=$3
	shift 3
	mkdir -p "$root/repos"
	[ -d "$root/repos/$n" ] || git clone -q "$rem" "$root/repos/$n"
	t6loop "$root" "$n" SCHED_MAX=1 "$@"
}
s19wt() {
	local root=$1 n=$2 id=$3 c=$1/repos/$2 w=$1/worktrees/$2/$3 g gi=(-c user.name=t -c user.email=t@t)
	mkdir -p "$root/worktrees/$n" "$root/repos"
	[ -d "$c" ] || git clone -q "$s19remote" "$c" || return 1
	git -C "$c" worktree add -q -b "node/$id-first" "$w" origin/main || return 1
	g=$(git -C "$c" rev-parse --git-common-dir)
	case $g in /*) ;; *) g=$c/$g ;; esac
	mkdir -p "$g/info" && echo 'out/' >>"$g/info/exclude"
	printf 'impl v1\n' >"$w/impl.txt"
	git -C "$w" add impl.txt && git -C "$w" "${gi[@]}" commit -q -m "feat($id): base" || return 1
	mkdir -p "$w/tests" "$w/out/node/$id"
	printf '#!/bin/sh\necho red\nexit 1\n' >"$w/tests/red.test.sh"
	git -C "$w" add tests/red.test.sh && git -C "$w" "${gi[@]}" commit -q -m "test($id): RED" || return 1
	printf 'the brief of %s\n' "$id" >"$w/out/node/$id/brief.md"
	printf 'RED: tests/red.test.sh fails\n' >"$w/out/node/$id/red.log"
	printf 'impl v2, not committed\n' >"$w/impl.txt"
	printf 'untracked work\n' >"$w/new.txt"
}
s19snap() {
	local w=$1/worktrees/$2/$3
	git -C "$w" rev-parse HEAD
	git -C "$w" symbolic-ref --short HEAD
	git -C "$w" log --format=%H origin/main..HEAD | cksum
	cksum <"$w/tests/red.test.sh"
	( cd "$w/out/node/$3" 2>/dev/null && find . -type f | sort | xargs cksum )
}
mkdir -p "$T06/idle"
cat >"$T06/idle/run-session.sh" <<'EOT2'
#!/bin/sh
# an idle session's stand-in: its command line is run-session.sh <worktree> <dir> <prompt>; stopped, it leaves session.rc 143
trap 'kill "$c" 2>/dev/null; echo 143 >"$2/session.rc"; exit 0' TERM INT
sleep 600 & c=$!
wait "$c"
EOT2
s19idle() {
	local d=$1/state/$2/node/$3 r=$(($(date +%s) - 300))
	mkdir -p "$d" "$1/worktrees/$2/$3"
	printf '%s\n' "$4" >"$d/profile"
	printf '%s %s\n' "$(date +%s)" "$4" >"$d/profiles"
	echo 0 >"$d/profiles.pos"
	printf 'fake\n' >"$d/harness"
	echo 1 >"$d/starts"
	{ printf '{"t":null,"type":"start","session":"sid-old","profile":"%s"}\n' "$4"; t6usage 1.0 "$r" rejected; } >"$d/events.jsonl"
	cp "$d/events.jsonl" "$d/session.jsonl"
	sh "$T06/idle/run-session.sh" "$1/worktrees/$2/$3" "$d" "/fake:node $3" &
	t6live_pid=$!
	disown "$t6live_pid"   # a killed stand-in leaves no "Terminated" line in the output
	pids+=("$t6live_pid")
	printf '%s\n' "$t6live_pid" >"$d/session.pid"
	wait_until 5 grep -q "node $3" "/proc/$t6live_pid/cmdline"
}
s19hlog() { printf '%s\n' "$T06/$1.log"; }
s19resumes() { local c; c=$(grep -cE "^resume [^ ]*/state/$1/node/$2 " "$T06/$1.log" 2>/dev/null); echo "${c:-0}"; }
s19calln() { grep -E " start [^ ]*/state/$1/node/$2 " "$T06/$1.calls" 2>/dev/null | sed -n "${3}p" | awk -v f="$4" '{ print (f == "time" ? $1 : $4) }'; }
# s19idleat ROOT NAME ID PROFILE RESET: s19idle with the rejected window's reset RESET (epoch s) in the log, in the future (the
# pre-reset case, slice H) or a minute ago (still inside S06's 120 s grace). The stand-in, the pid and the log are s19idle's.
s19idleat() {
	local d=$1/state/$2/node/$3 r=$5
	mkdir -p "$d" "$1/worktrees/$2/$3"
	printf '%s\n' "$4" >"$d/profile"
	printf '%s %s\n' "$(date +%s)" "$4" >"$d/profiles"
	echo 0 >"$d/profiles.pos"
	printf 'fake\n' >"$d/harness"
	echo 1 >"$d/starts"
	{ printf '{"t":null,"type":"start","session":"sid-old","profile":"%s"}\n' "$4"; t6usage 1.0 "$r" rejected; } >"$d/events.jsonl"
	cp "$d/events.jsonl" "$d/session.jsonl"
	sh "$T06/idle/run-session.sh" "$1/worktrees/$2/$3" "$d" "/fake:node $3" &
	t6live_pid=$!
	disown "$t6live_pid"
	pids+=("$t6live_pid")
	printf '%s\n' "$t6live_pid" >"$d/session.pid"
	wait_until 5 grep -q "node $3" "/proc/$t6live_pid/cmdline"
}

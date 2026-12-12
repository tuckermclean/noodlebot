#!/bin/sh
# S36-AC-5 (run-session.sh, the worktree of a role session): a role session's state folder holds request.json; its worktree is recorded before the
# harness starts and checked after it. Over the fake harness (SCHED_HARNESS=fake; FAKE_HARNESS_LOG has one line per harness start):
#   a  a worktree with a .git entry for which `git rev-parse --git-dir` fails (a .git file that names a missing gitdir) fails closed: no harness
#      starts, session.rc 2, exit 2, one stderr line that names git
#   b  a worktree with no .git entry, outside any git repository, is skipped with the one stderr line `no git repository` and the session runs
#      (exit 0, session.rc 0, the harness started): the frozen run-session-s33 test relies on it
#   c  a normal git worktree: a role session (tester) that writes src/app.c leaves a `violation` file with the tester's reason and the file is gone
# Cases run together; scratch under $tmp. RUN_SESSION overrides the script under test.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
RUN_SESSION=${RUN_SESSION:-$src/run-session.sh}
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_HARNESS_[A-Za-z0-9_]*\|GIT_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN CLAUDE_CONFIG_DIR TMUX
export GIT_CEILING_DIRECTORIES=$tmp   # a plain folder under $tmp is outside every repository, wherever $tmp is
G="git -c user.name=t -c user.email=t@t"
REASON="the tester may write only test and fixture paths; src/app.c is not one"
events=$src/testdata/role-runs/one/events.jsonl

# mk <case> [git|gitfile|plain]: $c/wt, $c/home and the role session's state folder $c/st (request.json: guard tester)
mk() {
	c=$tmp/$1; wt=$c/wt; st=$c/st
	mkdir -p "$wt" "$c/home" "$st" || exit 1
	case $2 in
	git | gitfile)
		git init -q -b main "$wt" && printf 'x\n' >"$wt/a.txt" && git -C "$wt" add -A && $G -C "$wt" commit -q -m init || exit 1
		;;
	esac
	[ "$2" != gitfile ] || { rm -rf "$wt/.git" && printf 'gitdir: /nonexistent\n' >"$wt/.git"; } || exit 1
	printf '{"id":1,"role":"tester","agent":"noodlebot-tester","prompt":"p","guard":"tester"}\n' >"$st/request.json"
	printf '{"name":"m","pool":"p","model":"fake-id","effort":"high","rung":1,"tier":"t","harness":"claude"}\n' >"$st/route.json"
}
rs() {   # <case> [path first on PATH]
	c=$tmp/$1; p=${2:+$2:}$PATH
	env HOME="$c/home" PATH="$p" SCHED_HARNESS=fake FAKE_HARNESS_SCRIPT="$events" FAKE_HARNESS_LOG="$c/harness.log" \
		bash "$RUN_SESSION" "$c/wt" "$c/st" "/node C03" >"$c/out" 2>"$c/err"
	echo $? >"$c/exit"
}

mk a gitfile
mk b plain
mk c git
# the shim: a python3 that writes src/app.c in its working folder (the worktree) when its arguments name exec-start, then runs the real python3
realpy=$(command -v python3) || exit 1
mkdir -p "$tmp/shim" || exit 1
cat >"$tmp/shim/python3" <<SHIM
#!/bin/sh
for a in "\$@"; do case \$a in exec-start) mkdir -p src && printf 'x\n' >src/app.c; break ;; esac; done
exec "$realpy" "\$@"
SHIM
chmod +x "$tmp/shim/python3"
rs a &
rs b &
rs c "$tmp/shim" &
wait

a=$tmp/a b=$tmp/b c=$tmp/c

echo "== S36-AC-5: a worktree whose .git cannot be read fails closed"
[ "$(git -C "$a/wt" rev-parse --git-dir 2>/dev/null | wc -l)" = 0 ] && pass "S36-AC-5 (a): setup: git rev-parse --git-dir fails in the worktree (.git names a missing gitdir)" \
	|| fail "S36-AC-5 (a): setup: git rev-parse --git-dir fails in the worktree (.git names a missing gitdir)"
[ "$(cat "$a/exit" 2>/dev/null)" = 2 ] && pass "S36-AC-5 (a): run-session.sh exits 2" || fail "S36-AC-5 (a): run-session.sh exits 2 ($(cat "$a/exit" 2>/dev/null))"
[ "$(cat "$a/st/session.rc" 2>/dev/null)" = 2 ] && pass "S36-AC-5 (a): session.rc is 2" || fail "S36-AC-5 (a): session.rc is 2 ($(cat "$a/st/session.rc" 2>/dev/null))"
[ ! -s "$a/harness.log" ] && pass "S36-AC-5 (a): no harness started (the fake harness was never called)" || fail "S36-AC-5 (a): no harness started (the fake harness was never called)"
[ "$(grep -c . "$a/err" 2>/dev/null)" = 1 ] && grep -qi 'git' "$a/err" && pass "S36-AC-5 (a): one stderr line, which names git" \
	|| fail "S36-AC-5 (a): one stderr line, which names git ($(grep -c . "$a/err" 2>/dev/null) lines)"

echo "== S36-AC-5: a worktree with no .git outside any repository is skipped, the session runs"
[ ! -e "$b/wt/.git" ] && ! git -C "$b/wt" rev-parse --git-dir >/dev/null 2>&1 && pass "S36-AC-5 (b): setup: the worktree has no .git and lies in no repository" \
	|| fail "S36-AC-5 (b): setup: the worktree has no .git and lies in no repository"
[ "$(cat "$b/exit" 2>/dev/null)" = 0 ] && [ "$(cat "$b/st/session.rc" 2>/dev/null)" = 0 ] && pass "S36-AC-5 (b): the session runs to its end (exit 0, session.rc 0)" \
	|| fail "S36-AC-5 (b): the session runs to its end (exit 0, session.rc 0)"
[ -s "$b/harness.log" ] && pass "S36-AC-5 (b): the harness started" || fail "S36-AC-5 (b): the harness started"
[ "$(grep -c 'no git repository' "$b/err" 2>/dev/null)" = 1 ] && pass "S36-AC-5 (b): one stderr line says 'no git repository'" \
	|| fail "S36-AC-5 (b): one stderr line says 'no git repository' ($(grep -c 'no git repository' "$b/err" 2>/dev/null))"
[ ! -e "$b/st/violation" ] && pass "S36-AC-5 (b): ... and no violation is recorded" || fail "S36-AC-5 (b): ... and no violation is recorded"

echo "== S36-AC-5: a normal git worktree is checked"
[ "$(cat "$c/exit" 2>/dev/null)" = 0 ] && [ -s "$c/harness.log" ] && pass "S36-AC-5 (c): the session ran (exit 0, the harness started)" \
	|| fail "S36-AC-5 (c): the session ran (exit 0, the harness started)"
[ "$(cat "$c/st/violation" 2>/dev/null)" = "$REASON" ] && pass "S36-AC-5 (c): the violation file holds the tester's reason" \
	|| fail "S36-AC-5 (c): the violation file holds the tester's reason ($(cat "$c/st/violation" 2>/dev/null))"
[ ! -e "$c/wt/src/app.c" ] && [ -z "$(git -C "$c/wt" status --porcelain --ignored 2>/dev/null)" ] && pass "S36-AC-5 (c): the written file src/app.c is gone, the worktree is clean" \
	|| fail "S36-AC-5 (c): the written file src/app.c is gone, the worktree is clean"
[ "$fails" = 0 ] || exit 1

# ---- S36 slice 5 (the whole-node review, finding 6)
#   d  a role session whose worktree is a plain folder INSIDE a parent git repository (the repository's top folder is not the worktree) is treated
#      as non-git, like b: the session runs (the harness started, exit 0, session.rc 0), one stderr line says `no git repository`, and the parent
#      repository is untouched: HEAD, the index and its files as they were, and no `snapshot` folder anywhere (the state folder's included)
mk dp/role plain
dp=$tmp/dp
git init -q -b main "$dp" && printf 'parent\n' >"$dp/p.txt" && git -C "$dp" add p.txt && $G -C "$dp" commit -q -m init || exit 1
d_head=$(git -C "$dp" rev-parse HEAD) d_idx=$(git -C "$dp" write-tree)
rs dp/role
d=$dp/role

echo "== S36-AC-5 (slice 5): a plain folder inside a parent repository is no git worktree"
[ "$(git -C "$d/wt" rev-parse --show-toplevel 2>/dev/null)" = "$dp" ] && [ ! -e "$d/wt/.git" ] && pass "S36-AC-5 (d): setup: the worktree is a plain folder inside the parent repository" \
	|| fail "S36-AC-5 (d): setup: the worktree is a plain folder inside the parent repository"
[ "$(cat "$d/exit" 2>/dev/null)" = 0 ] && [ "$(cat "$d/st/session.rc" 2>/dev/null)" = 0 ] && [ -s "$d/harness.log" ] && pass "S36-AC-5 (d): the session runs to its end (exit 0, session.rc 0, the harness started)" \
	|| fail "S36-AC-5 (d): the session runs to its end (exit 0, session.rc 0, the harness started) (exit $(cat "$d/exit" 2>/dev/null), rc $(cat "$d/st/session.rc" 2>/dev/null))"
[ "$(grep -c 'no git repository' "$d/err" 2>/dev/null)" = 1 ] && pass "S36-AC-5 (d): one stderr line says 'no git repository'" \
	|| fail "S36-AC-5 (d): one stderr line says 'no git repository' ($(grep -c 'no git repository' "$d/err" 2>/dev/null): $(head -n 3 "$d/err" 2>/dev/null | tr '\n' '|'))"
[ -z "$(find "$tmp/dp" -name snapshot 2>/dev/null)" ] && [ ! -e "$d/st/violation" ] && pass "S36-AC-5 (d): no snapshot folder is made and no violation is recorded" \
	|| fail "S36-AC-5 (d): no snapshot folder is made and no violation is recorded ($(find "$tmp/dp" -name snapshot 2>/dev/null))"
[ "$(git -C "$dp" rev-parse HEAD)" = "$d_head" ] && [ "$(git -C "$dp" write-tree)" = "$d_idx" ] && [ "$(cat "$dp/p.txt")" = parent ] && git -C "$dp" diff --quiet && git -C "$dp" diff --cached --quiet \
	&& pass "S36-AC-5 (d): the parent repository is untouched (HEAD, index and its file as they were)" \
	|| fail "S36-AC-5 (d): the parent repository is untouched (HEAD, index and its file as they were)"
[ "$fails" = 0 ] || exit 1

# ---- S36 slice 7 (the second whole-node review, finding 3)
#   e  a role session (its state folder holds request.json) runs its harness with PYTHONDONTWRITEBYTECODE=1: a python test it runs leaves no
#      ignored __pycache__ folder that the result check would take for a violation
#   f  a session with no request.json: run-session.sh does not set the variable (it is as the caller exported it: unset here)
# The probe is a python3 shim, first on PATH, that records the variable (UNSET when absent) when its arguments name exec-start: the harness stage.
unset PYTHONDONTWRITEBYTECODE
mkdir -p "$tmp/pshim" || exit 1
cat >"$tmp/pshim/python3" <<SHIM
#!/bin/sh
for a in "\$@"; do case \$a in exec-start) printf '%s\n' "\${PYTHONDONTWRITEBYTECODE-UNSET}" >"\$PWD/../pyvar"; break ;; esac; done
exec "$realpy" "\$@"
SHIM
chmod +x "$tmp/pshim/python3"
mk e git
mk f git
rm -f "$tmp/f/st/request.json"
rs e "$tmp/pshim" &
rs f "$tmp/pshim" &
wait

echo "== S36-AC-5 (slice 7): a role session's harness runs with PYTHONDONTWRITEBYTECODE=1"
[ "$(cat "$tmp/e/exit" 2>/dev/null)" = 0 ] && [ -s "$tmp/e/harness.log" ] && pass "S36-AC-5 (e): setup: the role session ran (exit 0, the harness started)" \
	|| fail "S36-AC-5 (e): setup: the role session ran (exit 0, the harness started) (exit $(cat "$tmp/e/exit" 2>/dev/null))"
[ "$(cat "$tmp/e/pyvar" 2>/dev/null)" = 1 ] && pass "S36-AC-5 (e): the role session's harness stage sees PYTHONDONTWRITEBYTECODE=1" \
	|| fail "S36-AC-5 (e): the role session's harness stage sees PYTHONDONTWRITEBYTECODE=1 (is: $(cat "$tmp/e/pyvar" 2>/dev/null || echo 'not recorded'))"
[ "$(cat "$tmp/f/exit" 2>/dev/null)" = 0 ] && [ -s "$tmp/f/harness.log" ] && pass "S36-AC-5 (f): setup: the session without request.json ran (exit 0, the harness started)" \
	|| fail "S36-AC-5 (f): setup: the session without request.json ran (exit 0, the harness started) (exit $(cat "$tmp/f/exit" 2>/dev/null))"
[ "$(cat "$tmp/f/pyvar" 2>/dev/null)" = UNSET ] && pass "S36-AC-5 (f): a session with no request.json: PYTHONDONTWRITEBYTECODE is not set" \
	|| fail "S36-AC-5 (f): a session with no request.json: PYTHONDONTWRITEBYTECODE is not set (is: $(cat "$tmp/f/pyvar" 2>/dev/null || echo 'not recorded'))"
[ "$fails" = 0 ] || exit 1

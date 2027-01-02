#!/bin/bash
# run-session.sh <worktree> <state-dir> <prompt> [<session id>]: one unattended session ("/node B03",
# "/noodlebot:triage 46"), with the bot's plugin (../plugin) loaded, started by loop.sh
# under setsid, so it has its own process group and no terminal: stopping the loop or closing its
# tmux window never stops a session. Writes the exit code to <node-state-dir>/session.rc (the loop
# reads it, even after a restart). stdout/stderr are set up by the loop. With a session id it resumes
# that conversation (the harness's resume) with the prompt in <state-dir>/resume-prompt.md, after the
# usage limit left it idle; <prompt> then only names the task, as the loop's process check reads it.
# S12: with SCHED_UNITS=1 (loop.sh: ~/.config/noodlebot/units exists) and a working `systemd-run --user`, the first stage runs
# in a transient scope (systemd-run execs: the agent CLI stays this script's direct child) with MemoryMax/MemorySwapMax from
# SCHED_MEMORY_MAX/SCHED_SWAP_MAX (default: half of MemTotal/SwapTotal of SCHED_MEMINFO, default /proc/meminfo) and
# <state-dir>/session.unit gets "<unit> <result> <MemoryMax>"; else it runs directly and one stderr line says why. The
# script raises its own oom_score_adj to SCHED_OOM_ADJ (default 500), never lowers it. TMPDIR of the session is
# <state-dir>/tmp, emptied first and removed at the end. As soon as the first stage exits, what it left is ended: the scope
# is stopped, else (or when that fails) its process group gets SIGTERM, SIGKILL after 3 s, except this script and the
# record stage; the exit code is still the first stage's.
# C03: after the record stage and before session.rc, a worktree with a role-run file (out/<kind>/<key>/role-runs.jsonl) gets the
# fill: SCHED_FILL_CMD (default `python3 -I <scheduler>/role_runs.py fill`) with <worktree> <state-dir> --repo <owner/name>
# (NOODLEBOT_FORGE_REPO) appended, under `timeout -k 1` for SCHED_FILL_TIMEOUT whole seconds (default 60; empty, non-numeric or
# zero: the default). Its output is discarded; a failure or a timeout is one stderr line, and the exit code and session.rc stay
# the session's. S33: a role session (its state folder holds request.json) gets no fill, and no forge variable or NOODLEBOT_ROLES.
# S36: a role session's state folder is made absolute, and its worktree is recorded before its harness starts (role_check.py snapshot, in
# <state-dir>/snapshot; a complete one is kept, so a sideways restart is checked against the first). After the record stage its result is checked
# against its guard role (role_check.py check): a change the rule forbids, or a check that cannot run, is the one line in <state-dir>/violation, and
# the worktree is put back to the snapshot (role_check.py restore). session.rc stays the first stage's exit code. A worktree with no .git entry that
# is no git repository (`git -C <worktree> rev-parse --git-dir` fails, or its top-level folder is not the worktree: a plain folder inside another
# repository) gets none of these: no snapshot, no check, no restore, and one stderr line says so. A worktree with a .git entry that git cannot read
# (a .git file naming a missing folder) fails closed: one stderr line, session.rc 2, exit 2, and no harness starts. A role session that this script
# does not end itself (it is killed, or stopped with its unit's session) is not checked here: the loop checks it once it is gone (loop.sh role_end,
# role_stop), from the snapshot, with session.rc absent; a leftover process that left the session's process group is outside the check.
# S36 scope (documented residuals): the snapshot folder is the request's folder, outside the repository. Under Claude Code a role session's guard
# allows writes outside the repository, so a Claude implementer can rewrite the snapshot there: it is not protected there. Under Codex the
# sandbox's writable roots keep it out of reach. The check also compares the git configuration and hooks (config, config.worktree, hooks, info, commondir
# and gitdir of the common git directory and of the worktree's own): a change is a violation, and restore puts back those that changed. The worktree's .git file (a linked
# worktree's pointer to its git directory) is saved by snapshot, compared by check before any other git command, and put back by
# restore before any other git command. config and config.worktree are compared by their entries, without the branch.* ones (another unit's
# worktree add writes those; restore keeps the ones the file holds now, and a file git cannot read is a change put back from the copy). A nested .git (a repository a session makes inside the worktree) is a changed
# path <dir>/.git: refused for every role, and removed by restore. An unreadable folder, even an ignored one, fails the snapshot (exit 1). Residuals (S36 F3-F5, and the rest) are in scheduler/harnesses/README.md, Codex role
# sessions: a config include the snapshot already named, <snap>/dotgit writable by a Claude role, and
# an ignored build file that a test run rewrites. Not held either (scheduler/harnesses/README.md, Codex role sessions): a deliberate attack on the git store
# (a forged loose object, a hook in the common git directory), two role sessions of one unit at once, a held index.lock (the snapshot
# fails and no session starts; a check that cannot run is a violation, and its restore fails on the index step while the lock is held),
# and a `.gitattributes` the implementer writes outside the test and spec paths (at the root, or in a folder that holds test
# files) that changes a file's bytes unseen.
# S36: a role session's harness runs with PYTHONDONTWRITEBYTECODE=1, so a python test it runs leaves no __pycache__ for the check to judge.
# S19: each start also appends session.stderr's size to <state-dir>/stderr.pos (one line per attempt, parallel to profiles.pos).
# S17: SCHED_READ_ONLY=1 requests the read-only start (harness.py exec-start --read-only, the deny list in the argv); such a
# session gets no NOODLEBOT_FORGE* variable and no token, secret or password variable in its environment. The variable is
# read here and unset, so it never reaches the harness.
set -u
wt=$1 dir=$2 prompt=$3 sid=${4:-}
loop_handoff=${SCHED_ROLE_LOOP_HANDOFF:-}
unset SCHED_ROLE_LOOP_HANDOFF
read_only=${SCHED_READ_ONLY:-}
unset SCHED_READ_ONLY
here=$(cd "$(dirname "$0")" && pwd -P)   # before the cd: $0 may be relative
plugin=$(cd "$here/../plugin" && pwd -P)
# S36: a role session's state folder is made absolute before anything names it (the snapshot, the check and codex's writable roots do)
if [ -e "$dir/request.json" ]; then
	case $dir in /*) ;; *) dir=$(cd "$dir" 2>/dev/null && pwd -P) || exit 2 ;; esac
fi
# S18: the inference profile this session runs under (SCHED_PROFILE, unset: anthropic). <state-dir>/profile records it
# before the harness starts, and the backend builds the child's provider environment from the same setting; an unknown
# profile or an unreadable one fails here, naming the profile, and nothing starts.
prof=$(python3 -I "$here/harness.py" profile) || { echo 2 >"$dir/session.rc"; exit 2; }
# S23: the session's model policy. With a role (the loop's SCHED_MODEL_ROLE) and the owner's policy file present, the session gets its
# own copy of the file in its state folder, written to a temp file and renamed into place, and the copy is checked (the copy is what the
# session reads: an edit of the file after the start changes nothing). NOODLEBOT_MODELS names the copy (an absolute path) and
# NOODLEBOT_MODEL_ROLE the role. An invalid or unreadable copy fails the start as an unknown profile does: nothing starts, and the
# check's text is not printed (it can hold the file's values). A file that is not a regular file (a FIFO: cp would block on it) is
# not copied, so it fails the start the same way. Without a role or without the file neither variable is set (never
# inherited) and nothing else changes.
# S32: a version 2 copy is checked against the catalog (models.py check --catalog, when the catalog file exists; a version 2 file with no
# catalog fails the start like an invalid copy). The two variables name the copy only for a version 1 copy: a routed session's model is its
# route.json's (the loop's pick, read by the backend), and S24's dispatch rules read a version 1 copy's pairs, which a version 2 copy has none of.
role=${SCHED_MODEL_ROLE:-} pf=${HOME:-}/.config/noodlebot/models.json
unset SCHED_MODEL_ROLE NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE
if [ -n "$role" ] && [ -e "$pf" ]; then
	mcopy=$dir/models.json
	case $mcopy in /*) ;; *) mcopy=$PWD/$mcopy ;; esac
	mtmp=$dir/models.json.$$.tmp
	if [ ! -f "$pf" ] || ! cp "$pf" "$mtmp" 2>/dev/null || ! mv -f "$mtmp" "$mcopy"; then
		rm -f "$mtmp"
		echo "run-session.sh: the model policy file cannot be copied to $mcopy: no session starts" >&2
		echo 2 >"$dir/session.rc"; exit 2
	fi
	ca=(); [ -e "${HOME:-}/.config/noodlebot/catalog.json" ] && ca=(--catalog "$HOME/.config/noodlebot/catalog.json")
	python3 -I "$here/models.py" check "$mcopy" --profile "$prof" "${ca[@]}" >/dev/null 2>&1; mrc=$?
	if [ "$mrc" != 0 ]; then
		echo "run-session.sh: the model policy copy $mcopy is not valid (models.py check exit $mrc): no session starts" >&2
		echo 2 >"$dir/session.rc"; exit 2
	fi
	if python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if type(d) is dict and type(d.get("version")) is int and d["version"] == 2 else 1)' "$mcopy" 2>/dev/null; then :   # S32: a version 2 copy names no pairs
	else export NOODLEBOT_MODELS=$mcopy NOODLEBOT_MODEL_ROLE=$role
	fi
fi
printf '%s\n' "$prof" >"$dir/profile"
# S25 D6: the harness that runs this session (claude-code, codex or fake) is recorded in <state-dir>/harness before it
# starts: for a start, and for a resume whose folder records none (no file, or an empty one). A resume keeps the harness
# its folder records, so that the conversation goes on through the backend that started it, whatever SCHED_HARNESS is now.
# The state folder's events, log-stat and resume read the session through that backend (no file: claude-code).
hname=$(python3 -I "$here/harness.py" name) || { echo 2 >"$dir/session.rc"; exit 2; }
if [ -z "$sid" ] || [ ! -s "$dir/harness" ]; then
	printf '%s\n' "$hname" >"$dir/harness"
fi
# the unit's profiles record: one "<time> <profile>" line per attempt, appended before the harness starts, so that a
# later read pairs each start event of the raw log with its attempt's profile, live or rebuilt (S18-AC-4, S18-AC-10).
# profiles.pos holds the raw log's size at each attempt's start, one line per attempt, so that a start line is paired
# with the attempt that wrote it by its byte offset: an attempt that fails before its first init writes no start line,
# and a fresh start truncates the raw log back to an earlier attempt's size. A missing or misaligned companion record
# makes the read pair by order, as before.
printf '%s %s\n' "$(date +%s)" "$prof" >>"$dir/profiles"
rawsize=$(wc -c 2>/dev/null <"$dir/session.jsonl" | tr -dc '0-9')
printf '%s\n' "${rawsize:-0}" >>"$dir/profiles.pos"
# S19: stderr.pos holds session.stderr's size at each attempt's start, one line per attempt, parallel to profiles.pos: a resumed
# attempt appends to session.stderr too, so its own stderr is the bytes from its line to the next attempt's (the provider_error
# fallback reads an attempt's failure only). A missing or misaligned record makes the read take the log as one attempt.
errsize=$(wc -c 2>/dev/null <"$dir/session.stderr" | tr -dc '0-9')
printf '%s\n' "${errsize:-0}" >>"$dir/stderr.pos"
cd "$wt" || { echo 2 >"$dir/session.rc"; exit 2; }
# S36: a role session's worktree is recorded before its harness starts (a complete snapshot is kept: a sideways restart is checked against the first).
# A worktree with no .git entry that is no git repository has nothing to record or restore: it gets no snapshot and, below, no check and no restore
# (judged stays empty). A .git entry that git cannot read is no such worktree: the session does not start (a check that cannot be made fails closed).
judged=
if [ -e "$dir/request.json" ]; then
	if git -C "$wt" rev-parse --git-dir >/dev/null 2>&1 && [ "$(git -C "$wt" rev-parse --show-toplevel 2>/dev/null)" = "$(cd "$wt" && pwd -P)" ]; then
		judged=1
		if ! python3 -I "$here/role_check.py" snapshot --worktree "$wt" --dir "$dir/snapshot" --request "$dir"; then
			echo "run-session.sh: the worktree of this role session cannot be recorded: no session starts" >&2
			echo 2 >"$dir/session.rc"; exit 2
		fi
	elif [ -e "$wt/.git" ] || [ -L "$wt/.git" ]; then
		echo "run-session.sh: the .git of the worktree of this role session cannot be read by git: no session starts" >&2
		echo 2 >"$dir/session.rc"; exit 2
	else
		echo "run-session.sh: the worktree is no git repository: the role session's result is not checked" >&2
		if ! python3 -I "$here/role_check.py" prepare-notes --worktree "$wt" --dir "$dir"; then
			echo 2 >"$dir/session.rc"; exit 2
		fi
	fi
fi
unset ANTHROPIC_API_KEY GH_TOKEN GITHUB_TOKEN
# the forge the session reaches (G04): the repository and the forge CLI wrapper, which alone sets the token script for its own
# process; the session has no token and no token script variable (the loop exports it to this script: dropped here)
unset NOODLEBOT_FORGE_TOKEN_SCRIPT
[ -z "${NOODLEBOT_FORGE_REPO:-}" ] || export NOODLEBOT_FORGE_REPO
export NOODLEBOT_FORGE="$here/forge-cli.sh"
# S33-AC-3: a role session (its state folder holds request.json) gets no forge variable and no NOODLEBOT_ROLES: the harness process it starts
# holds neither (the backend's own scrub, claude_code.py's _role_env, is a second layer). Its fill is skipped below, so FORGE_REPO goes too.
if [ -e "$dir/request.json" ]; then unset NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_ROLES; fi
# S17-AC-1: a read-only review session gets no NOODLEBOT_FORGE* variable and no token variable (the loop exports the forge's to
# every other session); its fill is still none of the review session's business
if [ -n "$read_only" ]; then
	for v in $(compgen -e NOODLEBOT_FORGE 2>/dev/null); do unset "$v"; done
	while IFS= read -r v; do
		[ -n "$v" ] || continue
		case ${v^^} in *TOKEN* | *SECRET* | *PASSWORD*) unset "$v" ;; esac
	done < <(compgen -e 2>/dev/null)
fi
# S36: a role session's harness (and the tests it runs) writes no bytecode: a __pycache__ folder would be a change the result check judges
if [ -e "$dir/request.json" ]; then export PYTHONDONTWRITEBYTECODE=1; fi
[ -z "${NOODLEBOT_VERSION:-}" ] || export NOODLEBOT_VERSION
# the harness backend (harness.py, SCHED_HARNESS) runs the session, keeps its credential and writes events.jsonl: its
# first stage becomes the agent CLI (a direct child of this script, the process the loop signals), the second one
# passes the raw stream on and records the events. The exit code is the first stage's.
# oom_score_adj: raised to SCHED_OOM_ADJ when that is higher, before anything starts (a failed write is not an error)
adj=${SCHED_OOM_ADJ:-500}
case $adj in '' | *[!0-9]*) ;; *)
	cur=$(cat /proc/self/oom_score_adj 2>/dev/null) || cur=
	case ${cur#-} in '' | *[!0-9]*) ;; *)
		[ "$adj" -le "$cur" ] || { echo "$adj" >/proc/self/oom_score_adj; } 2>/dev/null || :
	esac
esac

# TMPDIR of the session: <state-dir>/tmp, emptied; when it cannot be, the inherited one stays
# (only for an absolute <state-dir> that resolves to a folder other than "/" or "//": an empty one, "/", "//", "/." or one
# that cannot be entered is refused, so this is never an rm -rf of /tmp; tmpd stays empty and no rm below runs)
tmpd= tmpmade=
case $dir in
/?*)
	real=$(cd "$dir" 2>/dev/null && pwd -P) || real=
	case $real in /*[!/]*) tmpd=$dir/tmp ;; esac
	;;
esac
if [ -n "$tmpd" ] && rm -rf "$tmpd" 2>/dev/null && mkdir -p "$tmpd" 2>/dev/null; then
	tmpmade=1; export TMPDIR=$tmpd
else
	echo "run-session.sh: cannot make a tmp folder in '$dir': keeping the inherited TMPDIR" >&2
fi

# the unit's settings are read once; neither stage (the agent CLI, the tests it runs) inherits them
units=${SCHED_UNITS:-} mmax_in=${SCHED_MEMORY_MAX:-} smax_in=${SCHED_SWAP_MAX:-} mem=${SCHED_MEMINFO:-/proc/meminfo}
unset SCHED_UNITS SCHED_MEMORY_MAX SCHED_SWAP_MAX SCHED_MEMINFO SCHED_OOM_ADJ
# the fill's settings (C03-AC-6) are read once the same way: its command as words (the default when empty), its timeout in whole
# seconds (empty, non-numeric or zero: 60)
fcmd=${SCHED_FILL_CMD:-} ftmo=${SCHED_FILL_TIMEOUT:-}
unset SCHED_FILL_CMD SCHED_FILL_TIMEOUT
fill=($fcmd); [ ${#fill[@]} -gt 0 ] || fill=(python3 -I "$here/role_runs.py" fill)
case $ftmo in '' | *[!0-9]*) ftmo=60 ;; esac
case $ftmo in *[1-9]*) ;; *) ftmo=60 ;; esac

# the unit: the first stage's scope when the units are on and systemd-run --user can make one
unit= mmax= smax= nounit=
if [ "$units" != 1 ]; then
	nounit="the units are off"
elif ! command -v systemd-run >/dev/null 2>&1 || ! command -v systemctl >/dev/null 2>&1; then
	nounit="systemd-run or systemctl is missing"
else
	half() { awk -v k="$1" '$1 == k":" { printf "%.0f\n", $2 * 512; f = 1 } END { exit !f }' "$mem" 2>/dev/null; }
	mmax=${mmax_in:-$(half MemTotal)} smax=${smax_in:-$(half SwapTotal)}
	[ -n "$mmax" ] || mmax=infinity
	[ -n "$smax" ] || smax=infinity
	# a probe with the session's own properties: only a scope that ran its command proves `systemd-run --user` works with them
	# (its failure, e.g. an invalid setting, comes before the command)
	why=$(systemd-run --user --scope --quiet -p "MemoryMax=$mmax" -p "MemorySwapMax=$smax" -p TimeoutStopSec=5 true 2>&1 >/dev/null) \
		|| nounit="systemd-run --user failed: $(echo "$why" | tr '\n' ' ')"
fi
if [ -z "$nounit" ]; then
	key=$(echo "$dir" | awk -F/ '{ print $(NF-2) "-" $(NF-1) "-" $NF }' | tr -c 'A-Za-z0-9:_.\n-' '-')
	unit="noodlebot-$key-$(date +%s).scope"
else
	echo "run-session.sh: no unit used for this session: $nounit" >&2
fi

# the first stage ends the session's own work; the second records the stream and reads to EOF. They talk through a fifo, so
# that this script sees the first stage's exit at once (not when the record stage has ended, which a leftover holding the
# stream open would delay)
pf="$dir/agent.pid"; rm -f "$pf"
fifo="$dir/stream.fifo"; rm -f "$fifo"
mkfifo "$fifo" || { [ -z "$tmpmade" ] || rm -rf "$tmpd"; echo 2 >"$dir/session.rc"; exit 2; }
if [ -n "$sid" ]; then
	first=(python3 -I "$here/harness.py" exec-resume "$pf" "$wt" "$dir" "$sid" "$(cat "$dir/resume-prompt.md")")
	rec=(python3 -I "$here/harness.py" record "$dir" append "$pf")
else
	first=(python3 -I "$here/harness.py" exec-start "$pf")
	[ -z "$read_only" ] || first+=(--read-only)
	first+=("$wt" "$dir" "$prompt" "$dir/unattended.md" "$plugin")
	rec=(python3 -I "$here/harness.py" record "$dir" fresh "$pf")
fi
if [ -n "$unit" ]; then
	first=(systemd-run --user --scope --quiet --unit "$unit" -p "MemoryMax=$mmax" -p "MemorySwapMax=$smax" -p TimeoutStopSec=5 "${first[@]}")
fi
"${rec[@]}" <"$fifo" &
recpid=$!
"${first[@]}" >"$fifo" &
wait $!
rc=$?

# what the first stage left: every process of the session except this script and the record stage
pgid= st=
{ read -r st </proc/$$/stat; } 2>/dev/null && { set -- ${st##*) }; pgid=${3:-}; }
left() {   # the pids of the group other than us (and our $(...) subshell) and the record stage, zombies apart
	local s st p
	for s in /proc/[0-9]*/stat; do
		{ read -r st <"$s"; } 2>/dev/null || continue
		set -- ${st##*) }
		p=${s#/proc/}; p=${p%%/*}
		[ "${3:-}" = "$pgid" ] && [ "$1" != Z ] && [ "$p" != "$$" ] && [ "$p" != "$BASHPID" ] && [ "$p" != "$recpid" ] && echo "$p"
	done
}
group_kill() {
	[ -n "$pgid" ] && [ "$pgid" = "$$" ] || return 0   # not a session of its own (loop.sh uses setsid): signal nothing
	local p t0=$SECONDS
	p=$(left); [ -n "$p" ] || return 0
	kill -s TERM $p 2>/dev/null
	# the grace is 3 s of the clock (a scan of /proc takes its time on a loaded machine)
	while [ $((SECONDS - t0)) -lt 3 ]; do
		p=$(left); [ -n "$p" ] || return 0
		sleep 0.1
	done
	p=$(left); [ -z "$p" ] || kill -s KILL $p 2>/dev/null
	return 0
}
stopped=
if [ -n "$unit" ]; then
	systemctl --user stop "$unit" >/dev/null 2>&1 && stopped=1
	res=$(systemctl --user show -p Result --value "$unit" 2>/dev/null) || res=
	echo "$unit ${res:-unknown} $mmax" >"$dir/session.unit.tmp" && mv "$dir/session.unit.tmp" "$dir/session.unit"
	[ "${res:-unknown}" = success ] || systemctl --user reset-failed "$unit" >/dev/null 2>&1
fi
[ -n "$stopped" ] || group_kill
wait "$recpid"
# S36-AC-5: the result check of a role session, once the record stage has ended: every change since the snapshot is judged by its guard role's rule
# (the guard is read from request.json). A change the rule forbids (check exit 2) or a check that cannot run is the violation: its reason (the check's
# first line, trimmed; never empty) goes to <state-dir>/violation, renamed into place, and the worktree is put back to the snapshot (restore), a failed
# restore being appended to the reason. rc stays the first stage's exit code. Only a session the snapshot was taken for is judged (judged is set):
# a worktree that is not a git repository is not. S60: restored is written after a restore that succeeded; without it the loop restores before its handoff
# (loop.sh role_restore). A violation that cannot be recorded, under the loop, is left to the loop as a killed session's is: no restore and no session.rc.
unrecorded=
if [ -n "$judged" ]; then
	guard=$(python3 -I -c 'import json, sys
g = json.load(open(sys.argv[1])).get("guard")
print(g if g in ("tester", "implementer", "reviewer") else "")' "$dir/request.json" 2>/dev/null)
	chk= chkrc=1
	if [ -n "$guard" ]; then
		chk=$(python3 -I "$here/role_check.py" check --worktree "$wt" --dir "$dir/snapshot" --role "$guard" --guard "$plugin/hooks/guard.py" 2>&1 >/dev/null)
		chkrc=$?
	fi
	if [ "$chkrc" != 0 ]; then
		reason=$(printf '%s\n' "$chk" | head -n 1)
		reason=${reason#"${reason%%[![:space:]]*}"} reason=${reason%"${reason##*[![:space:]]}"}
		[ "$chkrc" = 2 ] && [ -n "$reason" ] || reason='the result check could not run'
		printf '%s\n' "$reason" >"$dir/violation.tmp" && mv -f "$dir/violation.tmp" "$dir/violation" || {
			echo "run-session.sh: the violation of this role session cannot be recorded in $dir" >&2
			unrecorded=$loop_handoff
		}
		if [ -n "$unrecorded" ]; then :
		elif python3 -I "$here/role_check.py" restore --worktree "$wt" --dir "$dir/snapshot" >/dev/null; then : >"$dir/restored"
		else reason="$reason; the worktree could not be restored"; printf '%s\n' "$reason" >"$dir/violation.tmp" && mv -f "$dir/violation.tmp" "$dir/violation"
		fi
	fi
fi
# C07: keep each routed child launch's terminal evidence with its durable launch identity. Missing usage remains unknown;
# this never changes the session result or the loop's route, budget or settlement decisions.
if [ -e "$dir/request.json" ]; then
	launch_status=ended; [ "$rc" = 0 ] || launch_status=failed
	python3 -I "$here/role_runs.py" finish "$dir" --status "$launch_status" >/dev/null 2>&1 ||
		echo "run-session.sh: the role launch evidence could not be recorded in $dir" >&2
fi
# The loop publishes only when it knows that the request will not restart.
# A directly invoked runner has no loop to publish for it.
if [ -e "$dir/request.json" ] && [ -z "$loop_handoff" ]; then
	if ! python3 -I "$here/role_check.py" publish-notes --worktree "$wt" --dir "$dir"; then
		echo "run-session.sh: orchestrator notes could not be published from $dir" >&2
		rc=2
	fi
fi
# the role-run fill (C03-AC-6): once the record stage has ended and before session.rc, a worktree with a role-run file is filled
# (out/*/*/role-runs.jsonl); the fill's output goes nowhere, and its failure or timeout is one stderr line about it. S33-AC-3: a role
# session (its state folder holds request.json) gets no fill: its worktree's record is the node's own pending one
fq=
if [ ! -e "$dir/request.json" ]; then
	for f in "$wt"/out/*/*/role-runs.jsonl; do [ -f "$f" ] && fq=1 && break; done
	[ -n "$fq" ] || for f in "$dir"/roles/*/request.json; do [ -f "$f" ] && fq=1 && break; done
fi
if [ -n "$fq" ]; then
	timeout -k 1 "$ftmo" "${fill[@]}" "$wt" "$dir" --repo "${NOODLEBOT_FORGE_REPO:-}" </dev/null >/dev/null 2>&1
	frc=$?
	case $frc in
	0) ;;
	124 | 137) echo "run-session.sh: the role-run fill timed out after $ftmo s (exit $frc), the record is left as it was" >&2 ;;
	*) echo "run-session.sh: the role-run fill failed (exit $frc), the record is left as it was" >&2 ;;
	esac
fi
rm -f "$pf" "$fifo"
[ -z "$tmpmade" ] || [ "$tmpd" != "$dir/tmp" ] || rm -rf "$tmpd"
[ -n "$unrecorded" ] || { echo "$rc" >"$dir/session.rc.tmp" && mv "$dir/session.rc.tmp" "$dir/session.rc"; }
exit "$rc"

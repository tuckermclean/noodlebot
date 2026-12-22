#!/bin/sh
# S42 codex hooks, slice 2 (S42-AC-1): the Codex backend registers noodlebot's guard hook on every start and resume.
#  AC-1: for every session kind (node build, node-PR update/feedback, triage, adopt) and for a role session, the `codex exec`
#        argv carries `--enable hooks`, `--dangerously-bypass-hook-trust` and one `-c hooks.PreToolUse=[...]` value whose
#        matcher covers the tool names Bash and apply_patch, whose handler is a command and whose command is the absolute
#        <plugin>/hooks/codex.py; the node and pr kinds register the hook with `--role orchestrator`, the issue and adopt kinds
#        with no role, and a role session (a state folder with a request.json) with its guard role, its child environment
#        holding NOODLEBOT_ROLE=<guard> and none of NOODLEBOT_ROLES, NOODLEBOT_MODELS and NOODLEBOT_MODEL_ROLE; the sandbox and
#        approval options are the ones the session had before. A guarded start (node, pr, a role session) fails closed before
#        codex when the adapter file is missing (exit 2) or codex refuses the hook flags (non-zero); an unguarded kind still
#        runs codex without the adapter. Registration writes nothing: a node start and a role start change no tracked worktree
#        file, write no *.jsonl or events file there, leave Codex's login file unchanged, and put its text in no argv, no
#        recorded environment and no file of the state folder.
# Every missing piece is a FAIL line of its own; the file runs to its end whatever is missing. All scratch is under the folder
# S42 of this file's mktemp directory. Runs over the fake codex of testdata/harness/codex (records its argv NUL-separated,
# its cwd and its environment); that fake is not edited, a special fake is a tiny script in this file's scratch folder.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/harness/codex
root=$(cd "$src/.." && pwd)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|ANTHROPIC_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN CLAUDE_CODE_OAUTH_TOKEN GH_TOKEN GITHUB_TOKEN TMPDIR
TZ=UTC; export TZ
S=$tmp/S42
mkdir -p "$S"

ck() { ckn=$1; shift; if "$@" >"$S/ck.out" 2>&1; then pass "$ckn"; else fail "$ckn"; head -n 6 "$S/ck.out" | sed 's/^/    /'; fi; }

# --- the fixture: a scratch HOME and CODEX_HOME, a git worktree, a scratch plugin with the adapter, the fakes -------------
home=$S/home; mkdir -p "$home"
ch=$S/codexhome; mkdir -p "$ch"
echo chatgpt >"$ch/fake-login"
mark=CODEXLOGIN-S42-MARK-9f2c
printf '{"token":"%s"}\n' "$mark" >"$ch/auth.json"
printf 'You are unattended.\n' >"$S/unattended.md"
ck "S42-AC-1: setup: the scratch login file holds the marker text" grep -qF -- "$mark" "$ch/auth.json"

gits="git -c user.name=t -c user.email=t@example.invalid"
wt=$S/wt
mkdir -p "$wt/.claude/agents"
# agent <file> <name> <marker>: an agent definition with a YAML frontmatter and a body holding the marker
agent() {
	printf -- '---\nname: %s\ndescription: FRONT-%s\ntools: Read, Bash\n---\nYou are %s.\n%s\n' "$2" "$3" "$2" "$3" >"$1"
}
agent "$wt/.claude/agents/noodlebot-tester.md" noodlebot-tester BODYMARK-s42-tester-3d7a
echo tracked >"$wt/file.txt"
git -C "$wt" init -q && $gits -C "$wt" add -A && $gits -C "$wt" commit -q -m base
ck "S42-AC-1: setup: the scratch worktree starts clean" sh -c "[ -z \"\$(git -C '$wt' status --porcelain)\" ]"

# the plugin given to a start: it has the adapter file the hook command names
plugin=$S/plugin
mkdir -p "$plugin/hooks" "$plugin/agents"
: >"$plugin/hooks/codex.py"
# a plugin without the adapter: a guarded start must fail closed on it
plugin_no=$S/plugin-noadapter
mkdir -p "$plugin_no"
ck "S42-AC-1: setup: the repository plugin has the adapter at plugin/hooks/codex.py (the resume's plugin path)" \
	test -f "$root/plugin/hooks/codex.py"

# the reusable fake codex, first on PATH; and a fake that rejects the hook flags (a Codex version without them)
fb=$fx
fb2=$S/fakebin-reject
mkdir -p "$fb2"
cat >"$fb2/codex" <<'EOS'
#!/bin/sh
for a in "$@"; do
	if [ "$a" = --enable ]; then
		echo "fake codex: rejects the hook flags (this version has no --enable)" >&2
		exit 2
	fi
done
echo "fake codex: ran without --enable" >&2
exit 0
EOS
chmod +x "$fb2/codex"

# st <kind> <tag> [<request.json text>]: a fresh state folder <S>/st/repo/<kind>/<tag> (the kind is its grandparent's name)
st() {
	d=$S/st/repo/$1/$2
	rm -rf "$d"; mkdir -p "$d"
	cp "$S/unattended.md" "$d/unattended.md"
	printf 'codex\n' >"$d/harness"
	[ -z "${3:-}" ] || printf '%s\n' "$3" >"$d/request.json"
}
# req <agent> <guard>: a request.json as roles.py start writes it
req() { printf '{"id": 1, "role": "%s", "rung": 0, "agent": "%s", "guard": "%s"}' "$2" "$1" "$2"; }
# run <tag> <start|resume> <state dir> <plugin> [<session id>]: one session over the fake codex on $fb; $rc its exit code,
# $cl its log folder, $a its recorded argv one word per line
run() {
	rt=$1 rop=$2 rd=$3 rp=$4 rsid=${5:-}
	cl=$S/log-$rt; rm -rf "$cl"; mkdir -p "$cl"; a=$cl/argv.txt
	if [ "$rop" = start ]; then
		env -u SCHED_PROFILE SCHED_HARNESS=codex HOME="$home" CODEX_HOME="$ch" NOODLEBOT_ROLES=MK-S42-roles-list \
			FAKE_CODEX_LOG="$cl" FAKE_CODEX_OUTPUT="$fx/normal.jsonl" FAKE_CODEX_COUNT="$cl/count" PATH="$fb:$PATH" \
			python3 -I "$src/harness.py" exec-start "$S/pid-$rt" "$wt" "$rd" PROMPT-R42 "$S/unattended.md" "$rp" \
			>"$S/o-$rt" 2>"$S/e-$rt"
	else
		env -u SCHED_PROFILE SCHED_HARNESS=codex HOME="$home" CODEX_HOME="$ch" NOODLEBOT_ROLES=MK-S42-roles-list \
			FAKE_CODEX_LOG="$cl" FAKE_CODEX_OUTPUT="$fx/normal.jsonl" FAKE_CODEX_COUNT="$cl/count" PATH="$fb:$PATH" \
			python3 -I "$src/harness.py" exec-resume "$S/pid-$rt" "$wt" "$rd" "$rsid" RESUME-PROMPT-R42 \
			>"$S/o-$rt" 2>"$S/e-$rt"
	fi
	rc=$?
	tr '\0' '\n' <"$cl/argv" >"$a" 2>/dev/null || : >"$a"
}
# --- argv helpers ----------------------------------------------------------------------------------------------------------
ranonce() {
	[ -s "$a" ] || { echo "codex was not run (no argv recorded); exit $rc: $(head -n 2 "$S/e-$rt" 2>/dev/null)"; return 1; }
	[ "$(wc -l <"$cl/count" 2>/dev/null)" = 1 ] || { echo "codex ran $(wc -l <"$cl/count" 2>/dev/null) time(s), expected 1"; return 1; }
}
pair() { awk -v o="$2" -v v="$3" 'p && $0 == v { f = 1 } { p = ($0 == o) } END { exit !f }' "$1" || { echo "no '$2 $3' pair in the argv"; return 1; }; }
lastis() { [ "$(tail -n 1 "$1")" = "$2" ] || { echo "last word is '$(tail -n 1 "$1")', expected $2"; return 1; }; }
resumetail() {
	t=$(tail -n 3 "$1" | paste -sd ' ' -)
	[ "$t" = "resume $2 $3" ] || { echo "argv tail is '$t', expected 'resume $2 $3'"; return 1; }
}
# extract: the one -c hooks.PreToolUse=[...] value of $a into $S/hv.txt (the error into $S/hv.err)
extract() {
	python3 -I -c '
import sys
words = open(sys.argv[1], encoding="utf-8", errors="replace").read().split("\n")
found = [words[i + 1] for i in range(len(words) - 1) if words[i] == "-c" and words[i + 1].startswith("hooks.PreToolUse=[")]
if len(found) != 1:
    sys.exit("the argv holds %d -c hooks.PreToolUse=[ values" % len(found))
sys.stdout.write(found[0])
' "$a" >"$S/hv.txt" 2>"$S/hv.err"
}
hookone() { extract; [ -s "$S/hv.txt" ] || { cat "$S/hv.err"; return 1; }; }
hvmatcher() {
	grep -qF -- Bash "$S/hv.txt" && grep -qF -- apply_patch "$S/hv.txt" \
		|| { echo "no matcher for Bash and apply_patch: $(head -c 300 "$S/hv.txt")"; return 1; }
}
hvcmdtype() {
	tr -d ' \t' <"$S/hv.txt" >"$S/hvn.txt" 2>/dev/null
	grep -qF 'type="command"' "$S/hvn.txt" || grep -qF "type='command'" "$S/hvn.txt" \
		|| { echo "no type = command handler: $(head -c 300 "$S/hv.txt")"; return 1; }
}
hvadapter() {
	p=$1
	[ -n "$p" ] || { echo "the adapter's plugin path is empty"; return 1; }
	grep -qF -- "$p/hooks/codex.py" "$S/hv.txt" || grep -qF -- "$(realpath -m -- "$p")/hooks/codex.py" "$S/hv.txt" \
		|| { echo "the hook command does not name $p/hooks/codex.py: $(head -c 300 "$S/hv.txt")"; return 1; }
}
hvrole() { grep -qE -- "--role[ =]$1(\$|[^A-Za-z0-9_-])" "$S/hv.txt" || { echo "no --role $1: $(head -c 300 "$S/hv.txt")"; return 1; }; }
hvnorole() { ! grep -qE -- '--role[ =]' "$S/hv.txt" || { echo "the hook command names a role: $(head -c 300 "$S/hv.txt")"; return 1; }; }
addirdir() { awk 'p { print; p = 0 } $0 == "--add-dir" { p = 1 }' "$1" | grep -qxF -- "$2"; }

# --- every session kind registers the guard hook on start and on resume -----------------------------------------------------
echo "--- S42-AC-1: every session kind registers the guard hook on start and on resume"
sid=0197a1b2-c3d4-7e5f-8a6b-7c8d9e0f1a2b
for spec in "node orchestrator" "pr orchestrator" "issue none" "adopt none"; do
	kind=${spec%% *} role=${spec#* }
	for op in start resume; do
		tag=$kind-$op
		st "$kind" "$op"
		if [ "$op" = start ]; then
			ap=$plugin
			run "$tag" start "$d" "$plugin"
		else
			ap=$root/plugin
			run "$tag" resume "$d" "$plugin" "$sid"
		fi
		L="S42-AC-1: $kind $op"
		ck "$L: codex ran once with the fake's argv" ranonce
		ck "$L: the argv holds the pair --enable hooks" pair "$a" --enable hooks
		ck "$L: the argv word --dangerously-bypass-hook-trust is passed" grep -qxF -- --dangerously-bypass-hook-trust "$a"
		ck "$L: the argv holds one -c hooks.PreToolUse=[ value" hookone
		ck "$L: the hooks value's matcher covers Bash and apply_patch" hvmatcher
		ck "$L: the hooks value's handler is a command" hvcmdtype
		if [ "$op" = start ]; then
			ck "$L: the hook command names <plugin>/hooks/codex.py" hvadapter "$ap"
		else
			ck "$L: the hook command names the repository's plugin/hooks/codex.py" hvadapter "$ap"
		fi
		if [ "$role" = none ]; then
			ck "$L: the hook command names no role (the hook allows; permissions unchanged)" hvnorole
		else
			ck "$L: the hook command names --role $role" hvrole "$role"
		fi
		ck "$L: --sandbox workspace-write is unchanged" pair "$a" --sandbox workspace-write
		ck "$L: the approvals are off (approval_policy=\"never\") unchanged" pair "$a" -c 'approval_policy="never"'
		if [ "$op" = start ]; then
			ck "$L: the prompt is still the last argv word" lastis "$a" PROMPT-R42
		else
			ck "$L: resume <id> <prompt> is still at the end" resumetail "$a" "$sid" RESUME-PROMPT-R42
		fi
	done
done

# --- a role session registers its guard role, and its child environment -----------------------------------------------------------------
echo "--- S42-AC-1: a role session registers its guard role and drops the roles variables"
# envhas <line>: the recorded child environment holds the line
envhas() { grep -qxF -- "$1" "$cl/env" || { echo "the child env lacks $1"; return 1; }; }
envnorolevars() {
	for n in NOODLEBOT_ROLES NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE; do
		if grep -q "^$n=" "$cl/env"; then echo "$n is in the child env"; return 1; fi
	done
	return 0
}
st review role-start "$(req noodlebot-tester tester)"
run role-start start "$d" "$plugin"
L="S42-AC-1: role start"
ck "$L: codex ran once with the fake's argv" ranonce
ck "$L: the argv holds the pair --enable hooks" pair "$a" --enable hooks
ck "$L: the argv word --dangerously-bypass-hook-trust is passed" grep -qxF -- --dangerously-bypass-hook-trust "$a"
ck "$L: the argv holds one -c hooks.PreToolUse=[ value" hookone
ck "$L: the hooks value's matcher covers Bash and apply_patch" hvmatcher
ck "$L: the hooks value's handler is a command" hvcmdtype
ck "$L: the hook command names <plugin>/hooks/codex.py" hvadapter "$plugin"
ck "$L: the hook command names --role tester" hvrole tester
ck "$L: the tester's sandbox is unchanged (workspace-write)" pair "$a" --sandbox workspace-write
ck "$L: the tester's network is off (sandbox_workspace_write.network_access=false)" \
	pair "$a" -c sandbox_workspace_write.network_access=false
ck "$L: the tester's writable roots still include <state>/tmp" addirdir "$a" "$d/tmp"
ck "$L: the child environment holds NOODLEBOT_ROLE=tester" envhas NOODLEBOT_ROLE=tester
ck "$L: the child environment holds none of NOODLEBOT_ROLES, NOODLEBOT_MODELS, NOODLEBOT_MODEL_ROLE" envnorolevars
ck "$L: the prompt is still the last argv word" lastis "$a" PROMPT-R42

st review role-resume "$(req noodlebot-tester tester)"
run role-resume resume "$d" "$plugin" "$sid"
L="S42-AC-1: role resume"
ck "$L: codex ran once with the fake's argv" ranonce
ck "$L: the argv holds the pair --enable hooks" pair "$a" --enable hooks
ck "$L: the argv word --dangerously-bypass-hook-trust is passed" grep -qxF -- --dangerously-bypass-hook-trust "$a"
ck "$L: the argv holds one -c hooks.PreToolUse=[ value" hookone
ck "$L: the hooks value's matcher covers Bash and apply_patch" hvmatcher
ck "$L: the hooks value's handler is a command" hvcmdtype
ck "$L: the hook command names the repository's plugin/hooks/codex.py" hvadapter "$root/plugin"
ck "$L: the hook command names --role tester" hvrole tester
ck "$L: the child environment holds NOODLEBOT_ROLE=tester" envhas NOODLEBOT_ROLE=tester
ck "$L: the child environment holds none of NOODLEBOT_ROLES, NOODLEBOT_MODELS, NOODLEBOT_MODEL_ROLE" envnorolevars
ck "$L: resume <id> <prompt> is still at the end" resumetail "$a" "$sid" RESUME-PROMPT-R42

# --- guarded starts fail closed ----------------------------------------------------------------------------------------------
echo "--- S42-AC-1: a guarded start fails closed when registration is unavailable"
# fcnorun: exit 2 and no argv recorded
fcnorun() { [ "$rc" = 2 ] || { echo "exit $rc, expected 2"; return 1; }; [ ! -s "$cl/argv" ] || { echo "codex ran"; return 1; }; }
fcguardmsg() { grep -qiE 'guard|hook' "$S/e-$tag" || { echo "stderr does not say the guard cannot be registered: $(head -n 2 "$S/e-$tag")"; return 1; }; }
tag=fc-node
st node fc-node
run "$tag" start "$d" "$plugin_no"
ck "S42-AC-1: a node start with a plugin without hooks/codex.py exits 2 before codex runs" fcnorun
ck "S42-AC-1: ... and says on stderr that the guard cannot be registered" fcguardmsg
tag=fc-role
st review fc-role "$(req noodlebot-tester tester)"
run "$tag" start "$d" "$plugin_no"
ck "S42-AC-1: a role start with a plugin without hooks/codex.py exits 2 before codex runs" fcnorun
ck "S42-AC-1: ... and says on stderr that the guard cannot be registered" fcguardmsg

fb=$fb2
tag=fc-reject
st node fc-reject
run "$tag" start "$d" "$plugin"
fb=$fx
ck "S42-AC-1: a codex that rejects --enable makes a node start exit non-zero (fail closed)" \
	sh -c "[ '$rc' != 0 ]"
ck "S42-AC-1: ... and the fake's refusal is on stderr" grep -qF 'rejects the hook flags' "$S/e-$tag"

tag=unguarded
st issue unguarded
run "$tag" start "$d" "$plugin_no"
ck "S42-AC-1: an issue start with no adapter still runs codex (unguarded kinds are not failed closed)" ranonce

# --- a real role session, <state>/<repo>/node/N01/roles/<n>, is guarded and fails closed --------------------------------------
echo "--- S42-AC-1: a real roles/<n> role session registers its guard role and fails closed without the adapter"
# the scratch plugin a real role session's plugin path gets: the role agent, and no guard adapter
plugin_rno=$S/plugin-roles-noadapter
mkdir -p "$plugin_rno/agents"
printf -- '---\nname: tester\n---\nYou are the tester.\n' >"$plugin_rno/agents/tester.md"
# the same plugin carrying the adapter the hook command names
plugin_r=$S/plugin-roles
mkdir -p "$plugin_r/hooks" "$plugin_r/agents"
: >"$plugin_r/hooks/codex.py"
printf -- '---\nname: tester\n---\nYou are the tester.\n' >"$plugin_r/agents/tester.md"

st node/N01/roles 1 "$(req noodlebot-tester tester)"
tag=roles-fc
run "$tag" start "$d" "$plugin_rno"
ck "S42-AC-1: a real roles/<n> role start with a plugin without hooks/codex.py exits 2 before codex runs" fcnorun
ck "S42-AC-1: ... and says on stderr that the guard cannot be registered" fcguardmsg

st node/N01/roles 1 "$(req noodlebot-tester tester)"
tag=roles-reg
run "$tag" start "$d" "$plugin_r"
L="S42-AC-1: real roles/<n> role start"
ck "$L: codex ran once with the fake's argv" ranonce
ck "$L: the argv holds the pair --enable hooks" pair "$a" --enable hooks
ck "$L: the argv word --dangerously-bypass-hook-trust is passed" grep -qxF -- --dangerously-bypass-hook-trust "$a"
ck "$L: the argv holds one -c hooks.PreToolUse=[ value" hookone
ck "$L: the hooks value's matcher covers Bash and apply_patch" hvmatcher
ck "$L: the hooks value's handler is a command" hvcmdtype
ck "$L: the hook command names <plugin>/hooks/codex.py" hvadapter "$plugin_r"
ck "$L: the hook command names --role tester" hvrole tester
ck "$L: the child environment holds NOODLEBOT_ROLE=tester" envhas NOODLEBOT_ROLE=tester
ck "$L: the child environment holds none of NOODLEBOT_ROLES, NOODLEBOT_MODELS, NOODLEBOT_MODEL_ROLE" envnorolevars

# --- registration writes nothing ---------------------------------------------------------------------------------------------
echo "--- S42-AC-1: registration writes nothing (worktree, login file, state folder)"
cp "$ch/fake-login" "$S/login.before" && cp "$ch/auth.json" "$S/auth.before"
tag=touch-node
st node touch-node
run "$tag" start "$d" "$plugin"
ck "S42-AC-1: a node start changed no tracked worktree file (git status --porcelain is empty)" \
	sh -c "[ -z \"\$(git -C '$wt' status --porcelain)\" ]"
tag=touch-role
st review touch-role "$(req noodlebot-tester tester)"
run "$tag" start "$d" "$plugin"
ck "S42-AC-1: a role start changed no tracked worktree file (git status --porcelain is empty)" \
	sh -c "[ -z \"\$(git -C '$wt' status --porcelain)\" ]"
ck "S42-AC-1: neither start wrote a *.jsonl or events file into the worktree" sh -c "
	out=\$(find '$wt' -path '$wt/.git' -prune -o \\( -name '*.jsonl' -o -name '*events*' \\) -print)
	[ -z \"\$out\" ] || { echo \"the worktree holds: \$out\"; exit 1; }"
ck "S42-AC-1: the fake login file's content is unchanged" \
	sh -c "cmp -s '$S/login.before' '$ch/fake-login' && cmp -s '$S/auth.before' '$ch/auth.json'"
ck "S42-AC-1: the login marker text appears in no argv, no recorded env and no file of the state folders" \
	sh -c "! grep -rqaF -- '$mark' '$S/log-touch-node' '$S/log-touch-role' '$S/st/repo/node/touch-node' '$S/st/repo/review/touch-role' 2>/dev/null"

[ "$fails" = 0 ] && exit 0
echo "$fails check(s) failed"
exit 1

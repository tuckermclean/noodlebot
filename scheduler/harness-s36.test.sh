#!/bin/sh
# S36 codex role sessions, slice 2 (S36-AC-1, S36-AC-2):
#  AC-2: a Codex role start (a state folder with request.json, as roles.py writes it) runs `codex exec` with the sandbox of its
#        guard role: read-only for the reviewer, workspace-write limited to the worktree's git directories and the request's
#        scratch folder for the tester and the implementer, /tmp and $TMPDIR excluded, the network off; the role agent's
#        definition is the developer instructions; a request naming no agent or no guard role exits 2 before codex runs; an
#        ordinary start is unchanged. harness.py capabilities names role_sessions and role_session:<role> under Codex exactly
#        for the roles in scheduler/harnesses/codex-roles (none for an empty file), and Claude Code and the fake harness name
#        all three.
#  AC-1: the harness README's "Codex role sessions" section (one row per guard.py rule) and the top README's pointer to it.
# Every missing piece is a FAIL line of its own; the file runs to its end whatever is missing. All scratch is under the folder
# S36 of this file's mktemp directory. Runs over the fake codex (records its argv NUL-separated, its cwd and its environment).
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
S=$tmp/S36
mkdir -p "$S"

ck() { ckn=$1; shift; if "$@" >"$S/ck.out" 2>&1; then pass "$ckn"; else fail "$ckn"; head -n 6 "$S/ck.out" | sed 's/^/    /'; fi; }

home=$S/home
mkdir -p "$home/.config/noodlebot"
printf 'tok-S36-OAUTH-4711\n' >"$home/.config/noodlebot/oauth-token"
ch=$S/codexhome
mkdir -p "$ch" && echo chatgpt >"$ch/fake-login"
hr=$src/harnesses/README.md
croles=$src/harnesses/codex-roles

# --- capabilities ----------------------------------------------------------------------------------------------------------
echo "--- S36-AC-2: capabilities"
# hcaps <harness.py> [env assignment...]: the sorted capabilities of harness.py, comma-separated ("none" for none)
hcaps() {
	hp=$1; shift
	c=$(env "$@" HOME="$home" CODEX_HOME="$ch" python3 -I "$hp" capabilities 2>/dev/null) || { echo ERROR; return; }
	echo "${c:-none}" | LC_ALL=C sort | paste -sd, -
}
want() { got=$(hcaps "$src/harness.py" "$@"); [ "$got" = "$W" ] || { echo "capabilities: '$got', expected '$W'"; return 1; }; }
all3=role_session:implementer,role_session:reviewer,role_session:tester
W=bg-wait,resume,$all3,role_sessions,usage
ck "S36-AC-2: Claude Code reports bg-wait,resume,all three role_session:<role>,role_sessions,usage" want SCHED_HARNESS=claude-code
ck "S36-AC-2: the fake harness reports all three role_session:<role> by default" want SCHED_HARNESS=fake
W=bg-wait,resume,usage
ck "S36-AC-2: the fake harness with FAKE_HARNESS_CAPS lacking them reports no role_session:<role> and no role_sessions" \
	want SCHED_HARNESS=fake FAKE_HARNESS_CAPS=usage,resume,bg-wait
W=resume,role_session:tester,role_sessions
ck "S36-AC-2: the fake harness takes the role_session:<role> capabilities from FAKE_HARNESS_CAPS" \
	want SCHED_HARNESS=fake FAKE_HARNESS_CAPS=resume,role_sessions,role_session:tester

# the Codex backend: the real scheduler (codex-roles as shipped) and a scratch copy whose codex-roles is written per case
W=resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage
ck "S36-AC-2: Codex with the real codex-roles reports exactly resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage" want SCHED_HARNESS=codex
ck "S36-AC-2: scheduler/harnesses/codex-roles exists and names tester, implementer and reviewer" \
	sh -c "[ -f '$croles' ] && [ \"\$(grep -v '^[[:space:]]*\$' '$croles')\" = \"\$(printf '%s\n%s\n%s' tester implementer reviewer)\" ]"
sch=$S/sched
mkdir -p "$sch" && cp "$src/harness.py" "$sch/" && cp -R "$src/harnesses" "$sch/harnesses" && rm -f "$sch/harnesses/codex-roles"
cr=$sch/harnesses/codex-roles
sched_want() { got=$(hcaps "$sch/harness.py" SCHED_HARNESS=codex); [ "$got" = "$W" ] || { echo "capabilities: '$got', expected '$W'"; return 1; }; }
W=resume,usage
ck "S36-AC-2: Codex with no codex-roles file (missing counts as empty) reports exactly resume,usage" sched_want
: >"$cr"
ck "S36-AC-2: Codex with an empty codex-roles reports exactly resume,usage" sched_want
printf '\n   \nplanner\nTESTER\nnoodlebot-tester\n' >"$cr"
ck "S36-AC-2: Codex with blank and unknown lines in codex-roles reports exactly resume,usage" sched_want
printf 'tester\n' >"$cr"
W=resume,role_session:tester,role_sessions,usage
ck "S36-AC-2: Codex with codex-roles naming tester reports resume,role_session:tester,role_sessions,usage" sched_want
printf 'tester\nplanner\n\nreviewer\n' >"$cr"
W=resume,role_session:reviewer,role_session:tester,role_sessions,usage
ck "S36-AC-2: Codex with tester and reviewer (and unknown and blank lines) reports exactly those two roles" sched_want
printf 'implementer\n' >"$cr"
W=resume,role_session:implementer,role_sessions,usage
ck "S36-AC-2: Codex with codex-roles naming implementer reports only role_session:implementer" sched_want
ck "S36-AC-2: Codex roles_capable stays off (harness.py roles exits 1) with a role named" \
	sh -c "env SCHED_HARNESS=codex HOME='$home' CODEX_HOME='$ch' python3 -I '$sch/harness.py' roles >/dev/null 2>&1; [ \$? = 1 ]"

# --- the role start's argv ---------------------------------------------------------------------------------------------------
echo "--- S36-AC-2: a Codex role start's argv"
G="git -c user.name=t -c user.email=t@example.invalid"
repo=$S/repo; wt=$S/wt
mkdir -p "$repo" && git -C "$repo" init -q && $G -C "$repo" commit -q --allow-empty -m base \
	&& git -C "$repo" worktree add -q -b s36wt "$wt" >/dev/null 2>&1
plugin=$S/plugin
mkdir -p "$wt/.claude/agents" "$plugin/agents"
# agent <file> <name> <marker>: an agent definition with a YAML frontmatter and a body that holds the marker
agent() {
	printf -- '---\nname: %s\ndescription: FRONT-%s\ntools: Read, Bash\n---\nYou are %s.\n%s\nA second body line.\n' "$2" "$3" "$2" "$3" >"$1"
}
agent "$wt/.claude/agents/noodlebot-tester.md" noodlebot-tester BODYMARK-repo-tester-6b1f
agent "$wt/.claude/agents/noodlebot-implementer.md" noodlebot-implementer BODYMARK-repo-implementer-7c2e
agent "$wt/.claude/agents/noodlebot-reviewer.md" noodlebot-reviewer BODYMARK-repo-reviewer-8d3a
agent "$plugin/agents/tester.md" tester BODYMARK-plugin-tester-9e4b
printf 'You are unattended.\n' >"$S/unattended.md"
common=$(cd "$wt" && cd "$(git rev-parse --git-common-dir)" && pwd -P)
own=$(cd "$(git -C "$wt" rev-parse --absolute-git-dir)" && pwd -P)
wtp=$(cd "$wt" && pwd -P)
ck "S36-AC-2: setup: the scratch worktree is a linked one (its git directory is not the common one)" test -n "$own" -a "$own" != "$common"

# st <tag> <request.json text or "-" for none>: a fresh state folder $d with its scratch folder tmp/
st() {
	d=$S/state-$1; rm -rf "$d"; mkdir -p "$d/tmp"; cp "$S/unattended.md" "$d/unattended.md"
	[ "$2" = - ] || printf '%s\n' "$2" >"$d/request.json"
}
# req <agent> <guard>: a request.json as roles.py start writes it
req() { printf '{"id": 1, "role": "%s", "rung": 0, "agent": "%s", "guard": "%s"}' "$2" "$1" "$2"; }
# run <tag>: exec-start in the state folder $S/state-<tag> over the fake codex; $rc its exit code, $a the recorded argv, one
# word per line (the words hold no newline: the developer instructions are one JSON string)
run() {
	d=$S/state-$1; cl=$S/clog-$1; rm -rf "$cl"; mkdir -p "$cl"; a=$cl/argv.txt
	env -u SCHED_PROFILE SCHED_HARNESS=codex HOME="$home" CODEX_HOME="$ch" FAKE_CODEX_LOG="$cl" FAKE_CODEX_OUTPUT="$fx/normal.jsonl" \
		PATH="$fx:$PATH" python3 -I "$src/harness.py" exec-start "$S/pid-$1" "$wt" "$d" PROMPT-S36 "$d/unattended.md" "$plugin" \
		>"$S/o-$1" 2>"$S/e-$1"
	rc=$?
	tr '\0' '\n' <"$cl/argv" >"$a" 2>/dev/null || : >"$a"
}
# pair <argv file> <option> <value>: the option is immediately followed by the value somewhere in the argv
pair() { awk -v o="$2" -v v="$3" 'p && $0 == v { f = 1 } { p = ($0 == o) } END { exit !f }' "$1" || { echo "no '$2 $3' pair in the argv"; return 1; }; }
nopair() { ! pair "$1" "$2" "$3" >/dev/null 2>&1 || { echo "'$2 $3' is in the argv"; return 1; }; }
noword() { ! grep -qxF -- "$2" "$1" || { echo "'$2' is a word of the argv"; return 1; }; }
nosub() { ! grep -qF -- "$2" "$1" || { echo "'$2' occurs in the argv"; return 1; }; }
ran() { [ -s "$1" ] || { echo "codex was not run (no argv recorded); exit $rc: $(head -n 2 "$S/e-$tag")"; return 1; }; }
# addirs <argv file>: the --add-dir values, realpath-ed, sorted, one per line
addirs() { awk 'p { print; p = 0 } $0 == "--add-dir" { p = 1 }' "$1" | while IFS= read -r p; do realpath -m -- "$p"; done | LC_ALL=C sort; }
# devins <argv file>: the developer_instructions string, decoded, to stdout
devins() {
	python3 -I -c '
import json, sys
for w in open(sys.argv[1], encoding="utf-8").read().split("\n"):
    if w.startswith("developer_instructions="):
        sys.stdout.write(json.loads(w[len("developer_instructions="):]))
        sys.exit(0)
sys.exit("no developer_instructions in the argv")' "$1"
}
# insfind <argv file> <marker>: the developer instructions hold the marker, and no fence line of the frontmatter
insfind() {
	devins "$1" >"$S/ins.txt" || return 1
	grep -qF -- "$2" "$S/ins.txt" || { echo "the developer instructions lack $2"; return 1; }
	! grep -qx -- '---' "$S/ins.txt" || { echo "the developer instructions hold the frontmatter fence"; return 1; }
}
lastis() { [ "$(tail -n 1 "$1")" = "$2" ] || { echo "last word is '$(tail -n 1 "$1")', expected $2"; return 1; }; }
cwdis() { [ "$(cat "$1")" = "$wtp" ] || { echo "cwd '$(cat "$1")', expected $wtp"; return 1; }; }
writable_roots() {
	want=$(printf '%s\n%s\n%s\n' "$common" "$own" "$(realpath -m -- "$d/tmp")" | LC_ALL=C sort)
	got=$(addirs "$a")
	[ "$got" = "$want" ] || { printf 'add-dir roots:\n%s\nexpected:\n%s\n' "$got" "$want"; return 1; }
}

# the tester and the implementer: workspace-write limited to the roots, /tmp and TMPDIR excluded, network off
for spec in "tester noodlebot-tester BODYMARK-repo-tester-6b1f" "implementer noodlebot-implementer BODYMARK-repo-implementer-7c2e" \
	"tester noodlebot:tester BODYMARK-plugin-tester-9e4b"; do
	set -- $spec
	g=$1 ag=$2 mark=$3
	tag=w-$g-$(printf %s "$ag" | tr ':' '_')
	st "$tag" "$(req "$ag" "$g")"; run "$tag"
	L="S36-AC-2: $g role start (agent $ag)"
	ck "$L: codex ran once with the fake's argv" ran "$a"
	ck "$L: --sandbox workspace-write" pair "$a" --sandbox workspace-write
	ck "$L: no read-only sandbox" noword "$a" read-only
	ck "$L: -c sandbox_workspace_write.network_access=false" pair "$a" -c sandbox_workspace_write.network_access=false
	ck "$L: the network is never turned on" nosub "$a" network_access=true
	ck "$L: -c sandbox_workspace_write.exclude_slash_tmp=true" pair "$a" -c sandbox_workspace_write.exclude_slash_tmp=true
	ck "$L: -c sandbox_workspace_write.exclude_tmpdir_env_var=true" pair "$a" -c sandbox_workspace_write.exclude_tmpdir_env_var=true
	ck "$L: the --add-dir roots are the git common dir, the worktree's own git dir and <state>/tmp, no other" writable_roots
	ck "$L: the state folder itself, /tmp and the worktree are not named by --add-dir" sh -c "
		! grep -qxF -e '$d' -e /tmp -e '$S/tmp' -e '$wt' '$a'"
	ck "$L: the cwd is the worktree" cwdis "$cl/cwd"
	ck "$L: developer_instructions carry the agent definition's body, without its frontmatter fence" insfind "$a" "$mark"
	ck "$L: the prompt is the last argv word" lastis "$a" PROMPT-S36
done

# the reviewer: read-only, no writable root at all
tag=w-reviewer
st "$tag" "$(req noodlebot-reviewer reviewer)"; run "$tag"
L="S36-AC-2: reviewer role start"
ck "$L: codex ran once with the fake's argv" ran "$a"
ck "$L: --sandbox read-only" pair "$a" --sandbox read-only
ck "$L: workspace-write is nowhere in the argv" nosub "$a" workspace-write
ck "$L: no --add-dir at all" noword "$a" --add-dir
ck "$L: -c sandbox_workspace_write.network_access=false" pair "$a" -c sandbox_workspace_write.network_access=false
ck "$L: the network is never turned on" nosub "$a" network_access=true
ck "$L: the cwd is the worktree" cwdis "$cl/cwd"
ck "$L: developer_instructions carry the agent definition's body, without its frontmatter fence" insfind "$a" BODYMARK-repo-reviewer-8d3a
ck "$L: the prompt is the last argv word" lastis "$a" PROMPT-S36

# the route's model and effort, as S25 passes them
tag=route
st "$tag" "$(req noodlebot-implementer implementer)"
printf '{"name": "cat-gpt-s36", "pool": "gptpool", "harness": "codex", "model": "gpt-s36-model", "tier": "sonnet", "effort": "high", "rung": 0}\n' >"$d/route.json"
run "$tag"
ck "S36-AC-2: role start with a route.json: codex ran" ran "$a"
ck "S36-AC-2: role start with a route.json: --model <the route's model id>" pair "$a" --model gpt-s36-model
ck "S36-AC-2: role start with a route.json: -c model_reasoning_effort=high" pair "$a" -c model_reasoning_effort=high
ck "S36-AC-2: role start with a route.json: still workspace-write with the network off" pair "$a" -c sandbox_workspace_write.network_access=false

# an ordinary Codex start is unchanged
tag=ordinary
st "$tag" -; run "$tag"
ck "S36-AC-2: ordinary start (no request.json): codex ran" ran "$a"
ck "S36-AC-2: ordinary start: --sandbox workspace-write" pair "$a" --sandbox workspace-write
ck "S36-AC-2: ordinary start: -c sandbox_workspace_write.network_access=true" pair "$a" -c sandbox_workspace_write.network_access=true
ck "S36-AC-2: ordinary start: --add-dir <state folder>" pair "$a" --add-dir "$d"
ck "S36-AC-2: ordinary start: no exclude_slash_tmp" nosub "$a" exclude_slash_tmp
ck "S36-AC-2: ordinary start: no exclude_tmpdir_env_var" nosub "$a" exclude_tmpdir_env_var
ck "S36-AC-2: ordinary start: the prompt is the last argv word" lastis "$a" PROMPT-S36

# a request that names no agent or no guard role runs nothing and exits 2
refused() { ran_not=$([ -e "$cl/argv" ] && echo 1); [ "$rc" = 2 ] || { echo "exit $rc, expected 2"; return 1; }; [ -z "$ran_not" ] || { echo "codex ran"; return 1; }; }
tag=bad-noagent
st "$tag" '{"id": 1, "role": "tester", "rung": 0, "guard": "tester"}'; run "$tag"
ck "S36-AC-2: a request.json naming no agent exits 2 and codex does not run" refused
tag=bad-guard
st "$tag" '{"id": 1, "role": "planner", "rung": 0, "agent": "noodlebot-tester", "guard": "planner"}'; run "$tag"
ck "S36-AC-2: a request.json naming an unknown guard role exits 2 and codex does not run" refused

# --- the README --------------------------------------------------------------------------------------------------------------
echo "--- S36-AC-1: the harness README's Codex role sessions section and the README's pointer"
hl=$(grep -n '^### Codex role sessions[[:space:]]*$' "$hr" | head -n 1 | cut -d: -f1)
sl=$(grep -n '^### Roles and session kinds under Codex[[:space:]]*$' "$hr" | head -n 1 | cut -d: -f1)
ck "S36-AC-1: scheduler/harnesses/README.md has the level-3 heading Codex role sessions" test -n "$hl"
ck "S36-AC-1: the heading comes after S29's section Roles and session kinds under Codex" test -n "$hl" -a -n "$sl" -a "${hl:-0}" -gt "${sl:-0}"
sec=$S/section.md; tab=$S/table.txt; sbody=$S/s29.txt
: >"$sec"; : >"$tab"; : >"$sbody"
# the section: from its heading to the next heading of level 1 to 3
[ -z "$hl" ] || awk -v s="$hl" 'NR > s && /^(#|##|###)[ \t]/ { exit } NR > s { print }' "$hr" >"$sec"
[ -z "$sl" ] || awk -v s="$sl" 'NR > s && /^(#|##|###)[ \t]/ { exit } NR > s { print }' "$hr" >"$sbody"
grep '^|' "$sec" >"$tab"
ck "S36-AC-1: the section's table has a header, a separator and six body rows (8 lines starting with |)" \
	sh -c "[ \"\$(wc -l <'$tab')\" = 8 ]"
# cell <row number of the table> <cell number 1..>: the trimmed cell
cell() { sed -n "${1}p" "$tab" | awk -F'|' -v n="$(($2 + 1))" '{ c = $n; gsub(/^[ \t]+|[ \t]+$/, "", c); print c }'; }
hdrok() { [ "$(cell 1 1);$(cell 1 2);$(cell 1 3);$(cell 1 4);$(cell 1 5)" = 'Role;Rule;Codex enforces;Result check;Status' ]; }
ck "S36-AC-1: the table's columns are Role, Rule, Codex enforces, Result check, Status" hdrok
rowhas() { sed -n "${1}p" "$tab" >"$S/row.txt"; grep -qiF -- "$2" "$S/row.txt"; }
n=2
for r in reviewer reviewer tester tester implementer 'every role'; do
	n=$((n + 1))
	c1=$(cell "$n" 1); st5=$(cell "$n" 5)
	ck "S36-AC-1: body row $((n - 2)) is for $r" test "$c1" = "$r"
	case $st5 in
	enforced*) ok=1 ;;
	'not enforced: '?*) ok=1 ;;
	*) ok= ;;
	esac
	ck "S36-AC-1: body row $((n - 2)) ($r): Status starts with enforced, or not enforced: and a reason (it is '$st5')" test -n "$ok"
	case $n in
	3 | 4) ck "S36-AC-1: reviewer row $((n - 2)) names the read-only sandbox" rowhas "$n" read-only ;;
	5 | 7) ck "S36-AC-1: row $((n - 2)) ($r) names the writable roots" rowhas "$n" "writable roots" ;;
	8) ck "S36-AC-1: the every-role row names .noodlebot/roles.yaml" rowhas "$n" .noodlebot/roles.yaml ;;
	esac
done
ck "S36-AC-1: the section states that the network is off for every role session" \
	sh -c "grep -i 'network' '$sec' | grep -i 'off' | grep -qi 'every role session'"
# every role named in codex-roles runs under Codex in S29's section and every row of the table for it is enforced
croles_ok() {
	[ -f "$croles" ] || { echo "no codex-roles file"; return 1; }
	for role in $(cat "$croles"); do
		grep -qiE "^- $role: runs under Codex" "$sbody" || { echo "S29's section does not mark $role as runs under Codex"; return 1; }
		i=3
		while [ "$i" -le 8 ]; do
			if [ "$(cell "$i" 1)" = "$role" ] || [ "$(cell "$i" 1)" = "every role" ]; then
				case $(cell "$i" 5) in enforced*) : ;; *) echo "table row $((i - 2)) for $role is not enforced"; return 1 ;; esac
			fi
			i=$((i + 1))
		done
	done
}
ck "S36-AC-1: each role named in scheduler/harnesses/codex-roles runs under Codex in S29's section and is enforced in every table row" croles_ok

rd=$root/README.md
ck "S36-AC-1: README.md links scheduler/harnesses/README.md#codex-role-sessions on a Codex line" \
	sh -c "grep -F 'scheduler/harnesses/README.md#codex-role-sessions' '$rd' | grep -qi codex"
ck "S36-AC-1: README.md says, in a line about role sessions, that every role session's result is checked" \
	sh -c "grep -i 'role session' '$rd' | grep -qiE 'every role session.{1,3}s result is checked'"

[ "$fails" = 0 ] && exit 0
echo "$fails check(s) failed"
exit 1

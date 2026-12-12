# Shared by scheduler/loop-s36-kill.test.sh (bash; source it after loop-s23.sh, loop-s23-model.sh, loop-s32.sh, loop-s33.sh, loop-s36.sh and
# loop-s36-end.sh): the fixture of the S36 runs whose role session is not ended by run-session.sh itself (it is killed, or its unit's session ends).
# It replaces the fake claude of loop-s36-end.sh by one whose ROLE call (--agent) does not end at once:
#   a ROLE call   first writes the path that rec/role.write lists for its agent (s36end_write's file), then writes rec/<n>/wrote, then stays alive
#                 until the test releases the role calls (rec/release.role, rec/release), then prints its result and exits 0
#   a NODE call   loop-s33.sh's (requests from rec/roles.todo), and once rec/end.node exists (s36k_endnode) it ends the way a node session asks a
#                 question: it writes its unit's QUESTION.md, prints a result event and exits 0 (the unit's session has ended)
#   s36k_wrote <tag> <n>        role call <n> has written its path and is alive
#   s36k_kill <tag> <id>        SIGKILL to the process group of roles/<id>/session.pid (run-session.sh, its harness stage and the fake claude) and to
#                               that pid, by kill-own.sh's rules (a pid whose command line names the run's folder only): no session.rc is written
#   s36k_endnode <tag>          the live node call ends (rc 0, QUESTION.md)
#   s36k_norc <tag> <id>        roles/<id>/ holds no session.rc
#   s36k_viol_ok <tag> <id> <reason text>   roles/<id>/violation holds the reason, one line
#   s36k_stopped_ok <tag> <id>  roles/<id>/result.json: outcome stopped
#   s36k_line_ok <tag> <id> <reason text>   exactly one status-log line says `role violation`; it holds A01, `role request <id>` and the reason
. "$src/testdata/lib/kill-own.sh"
cat >"$S23/bin/claude" <<'EOT'
#!/bin/sh
rec=${S23_REC:?S23_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0 prev= agent=
for a in "$@"; do
	i=$((i + 1)); printf '%s' "$a" >"$d/arg.$i"
	[ "$prev" = --agent ] && agent=$a
	prev=$a
done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '{"type":"system","subtype":"init","session_id":"sid-s33-%s"}\n' "$n"
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
t=0
if [ -n "$agent" ]; then   # a role session: it writes the path listed for its agent, then stays alive until the test releases it
	if [ -s "$rec/role.write" ]; then
		while read -r ag p; do
			if [ "$ag" = "$agent" ] && [ -n "$p" ]; then mkdir -p "$(dirname "$p")" && printf 'x\n' >"$p"; fi
		done <"$rec/role.write"
	fi
	: >"$d/wrote"
	while [ ! -e "$rec/release.role" ] && [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do sleep 0.1; t=$((t + 1)); done
	printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}\n' "S33-REPORT-MARKER-5150"
	exit 0
fi
[ -n "${NOODLEBOT_ROLES:-}" ] || : >"$d/no-roles"
while [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do
	if [ -e "$rec/end.node" ] && mv "$rec/end.node" "$d/end.node" 2>/dev/null; then   # the node session ends by a question
		tag=$(basename "$(dirname "$rec")")
		echo "# Which colour?" >"$rec/../data/state/$tag/node/A01/QUESTION.md"
		printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"asked"}'
		exit 0
	fi
	if [ -s "$rec/roles.todo" ] && [ -n "${NOODLEBOT_ROLES:-}" ] && mv "$rec/roles.todo" "$d/roles.todo" 2>/dev/null; then
		k=0
		while read -r role rung ag; do
			k=$((k + 1))
			printf 'S33-PROMPT-MARKER %s %s\n' "$role" "$k" >"$d/prompt.$k"
			id=$($NOODLEBOT_ROLES start --role "$role" --rung "$rung" --agent "$ag" --prompt-file "$d/prompt.$k" 2>"$d/roles.err.$k" </dev/null) &&
				printf '%s\n' "$id" >>"$d/role.ids"
		done <"$d/roles.todo"
	fi
	sleep 0.1; t=$((t + 1))
done
exit 0
EOT
chmod +x "$S23/bin/claude"

s36k_wrote() { [ -e "$S23/$1/rec/$2/wrote" ] && [ -s "$S23/$1/rec/$2/pid" ]; }
s36k_kill() { kill_own "$S23/$1" "$(s33rdir "$1" "$2")/session.pid"; }
s36k_endnode() { : >"$S23/$1/rec/end.node"; }
s36k_norc() { [ -d "$(s33rdir "$1" "$2")" ] && [ ! -e "$(s33rdir "$1" "$2")/session.rc" ]; }
s36k_viol_ok() {
	local f; f=$(s33rdir "$1" "$2")/violation
	[ -s "$f" ] && [ "$(grep -c . "$f")" = 1 ] && grep -qF -- "$3" "$f"
}
s36k_stopped_ok() {
	python3 -I -c 'import json, sys
v = json.load(open(sys.argv[1]))
sys.exit(0 if v.get("outcome") == "stopped" else 1)' "$(s33rdir "$1" "$2")/result.json" 2>/dev/null
}
s36k_line_ok() {
	local t=$1 id=$2 l
	[ "$(grep -cF 'role violation' "$(s23log "$t")" 2>/dev/null)" = 1 ] || return 1
	l=$(grep -F 'role violation' "$(s23log "$t")" | sed 's/^[^ ]* //')
	s23has "$l" A01 && s23has "$l" "$3" && printf '%s\n' "$l" | grep -qE "role request $id([^0-9A-Za-z]|\$)"
}

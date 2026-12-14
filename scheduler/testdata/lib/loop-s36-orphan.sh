# Shared by scheduler/loop-s36-orphan.test.sh (bash; source it after loop-s36-kill.sh and the files that one needs): the fixture of the S36 run whose
# role session loses only run-session.sh (SIGKILL to its pid alone): its role call stays alive in the old process group and writes later.
# It replaces the fake claude of loop-s36-kill.sh by one whose ROLE call (--agent) does not write at once:
#   a ROLE call   writes rec/<n>/alive, waits until the test creates rec/late (or rec/release), only then writes the path that rec/role.write lists
#                 for its agent, writes rec/<n>/wrote, waits for rec/release(.role), prints its result and exits 0
#   a NODE call   loop-s33.sh's, as in loop-s36-kill.sh
#   s36o_alive <tag> <n>        role call <n> is alive and has not written yet
#   s36o_kill_rs <tag> <id>     SIGKILL to the pid of roles/<id>/session.pid ONLY (run-session.sh; never its group), by kill-own.sh's rules; the pid is
#                               first saved in roles/<id>/pgid.test (the old group's id: run-session.sh's pid, as session.pid is removed by the loop)
#   s36o_late <tag>             the role call may write now (rec/late)
#   s36o_group_alive <tag> <id> some process of the old group is alive (not a zombie)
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
if [ -n "$agent" ]; then   # a role session: alive, writes only once the test says so
	: >"$d/alive"
	while [ ! -e "$rec/late" ] && [ ! -e "$rec/release.role" ] && [ ! -e "$rec/release" ] && [ "$t" -lt 1200 ]; do sleep 0.1; t=$((t + 1)); done
	if [ -e "$rec/late" ] && [ -s "$rec/role.write" ]; then
		while read -r ag p; do
			if [ "$ag" = "$agent" ] && [ -n "$p" ]; then mkdir -p "$(dirname "$p")" && printf 'x\n' >"$p"; fi
		done <"$rec/role.write"
	fi
	: >"$d/wrote"
	t=0
	while [ ! -e "$rec/release.role" ] && [ ! -e "$rec/release" ] && [ "$t" -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}\n' "S33-REPORT-MARKER-5150"
	exit 0
fi
[ -n "${NOODLEBOT_ROLES:-}" ] || : >"$d/no-roles"
while [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do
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

s36o_alive() { [ -e "$S23/$1/rec/$2/alive" ] && [ ! -e "$S23/$1/rec/$2/wrote" ] && [ -s "$S23/$1/rec/$2/pid" ]; }
s36o_kill_rs() {
	local f p
	f=$(s33rdir "$1" "$2")/session.pid
	p=$(cat "$f" 2>/dev/null)
	kill_own_ok "$S23/$1" "$p" || return 1
	printf '%s\n' "$p" >"$(s33rdir "$1" "$2")/pgid.test"
	kill -s KILL "$p" 2>/dev/null
	return 0
}
s36o_late() { : >"$S23/$1/rec/late"; }
s36o_group_alive() {
	local g; g=$(cat "$(s33rdir "$1" "$2")/pgid.test" 2>/dev/null)
	case $g in '' | *[!0-9]*) return 1 ;; esac
	ps -eo pgid=,stat= 2>/dev/null | awk -v g="$g" '$1 == g && $2 !~ /^Z/ { f = 1 } END { exit f ? 0 : 1 }'
}

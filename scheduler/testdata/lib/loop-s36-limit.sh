# Shared by scheduler/loop-s36-limit.test.sh (bash; source it after loop-s23.sh, loop-s23-model.sh, loop-s32.sh, loop-s33.sh, loop-s36.sh and
# loop-s36-end.sh): it replaces the fake claude of loop-s36-end.sh by one whose ROLE call (--agent) first writes the path that rec/role.write lists
# for its agent (as loop-s36-end.sh's), then ends by the plan's usage limit: a rejected usage reading (its reset past), the limit result event and
# exit 1 (loop-s33-limits.sh's `limit` end). A node call is loop-s36-end.sh's.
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
if [ -n "$agent" ]; then   # a role session: it writes the path listed for its agent, and ends well
	if [ -s "$rec/role.write" ]; then
		while read -r ag p; do
			if [ "$ag" = "$agent" ] && [ -n "$p" ]; then mkdir -p "$(dirname "$p")" && printf 'x\n' >"$p"; fi
		done <"$rec/role.write"
	fi
	r=$(($(date +%s) - 300))   # the provider's usage limit: a rejected reading, a limit result, rc 1 (loop-s33-limits.sh's)
	printf '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s,"rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":1.0,"resetsAt":%s,"status":"rejected"}}},"session_id":"sid-s33-%s"}\n' "$r" "$r" "$n"
	printf '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Claude AI usage limit reached"}\n'
	exit 1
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

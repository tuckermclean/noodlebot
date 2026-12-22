# Shared by scheduler/loop-s33-limits.test.sh (bash; source it after loop-s23.sh, loop-s23-model.sh, loop-s32.sh, loop-s33.sh and
# loop-s33-end.sh): the fixture of the S33 provider error / hard limit run. It replaces the fake claude of loop-s33-end.sh by one whose
# FIRST role call of a role can end the way the test says; a node call and every other role call behave as loop-s33-end.sh's:
#   a ROLE call   (--agent noodlebot-<role> in its argv) while it lives takes rec/fail.<role> (s33lim_fail <tag> <role> <perr|limit>): the
#                 first call of that role that finds the file (it makes rec/failed.<role> first) ends by
#                   perr   the provider's error: the result event "API Error: 529 overloaded_error" (is_error), exit 1
#                   limit  a usage reading `rejected` whose reset is 300 s past and the result event of the plan's usage limit (is_error),
#                          exit 1 (a hard limit: the end the loop reads with limit_exit; a reset already past holds no profile)
#                 a later call of that role (the restart) is alive until rec/release.call.<n> (s33end_release) as loop-s33-end.sh's.
#   s33lim_fail <tag> <role> <perr|limit>   the first role call of the role ends that way
#   s33lim_nth <tag> <text> <k>             the number of the k-th call with an argument that holds the text (empty when none)
#   s33lim_result_ok <tag> <n> <a> <b> <first>   roles/<n>/result.json: outcome ended, a report that is an absolute path to a file holding
#                 S33_REPORT, and routes: exactly two, the first the route of call <a> (name, pool, model, effort of its argv, outcome
#                 <first>), the second the route of call <b> (the same, outcome ended), the two models different
cat >"$S23/bin/claude" <<'EOT'
#!/bin/sh
rec=${S23_REC:?S23_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0 prev= agent= id=
for a in "$@"; do
	i=$((i + 1)); printf '%s' "$a" >"$d/arg.$i"
	[ "$prev" = --agent ] && agent=$a
	[ "$prev" = --model ] && id=$a
	prev=$a
done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '{"type":"system","subtype":"init","session_id":"sid-s33-%s"}\n' "$n"
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
t=0
if [ -n "$agent" ]; then   # a role session: alive until the test releases it (or everything); its first call of a role may fail on request
	role=${agent#noodlebot-}
	while [ ! -e "$rec/release.role" ] && [ ! -e "$rec/release" ] && [ ! -e "$rec/release.call.$n" ] && [ "$t" -lt 3000 ]; do
		if [ -s "$rec/fail.$role" ] && mkdir "$rec/failed.$role" 2>/dev/null; then
			case $(cat "$rec/fail.$role") in
			perr)
				printf '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"API Error: 529 overloaded_error"}\n'
				exit 1 ;;
			limit)
				r=$(($(date +%s) - 300))
				printf '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s,"rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":1.0,"resetsAt":%s,"status":"rejected"}}},"session_id":"sid-s33-%s"}\n' "$r" "$r" "$n"
				printf '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Claude AI usage limit reached"}\n'
				exit 1 ;;
			esac
		fi
		sleep 0.1; t=$((t + 1))
	done
	printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}\n' "S33-REPORT-MARKER-5150"
	exit 0
fi
[ -n "${NOODLEBOT_ROLES:-}" ] || : >"$d/no-roles"
while [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do
	if [ -s "$rec/roles.todo" ] && [ -n "${NOODLEBOT_ROLES:-}" ] && mv "$rec/roles.todo" "$d/roles.todo.$t" 2>/dev/null; then
		k=0
		while read -r role rung ag; do
			k=$((k + 1))
			printf 'S33-PROMPT-MARKER %s %s\n' "$role" "$k" >"$d/prompt.$t.$k"
			rid=$($NOODLEBOT_ROLES start --role "$role" --rung "$rung" --agent "$ag" --prompt-file "$d/prompt.$t.$k" 2>"$d/roles.err.$t.$k" </dev/null) &&
				printf '%s\n' "$rid" >>"$d/role.ids"
		done <"$d/roles.todo.$t"
	fi
	sleep 0.1; t=$((t + 1))
done
exit 0
EOT
chmod +x "$S23/bin/claude"

s33lim_fail() { printf '%s\n' "$3" >"$S23/$1/rec/fail.$2.tmp" && mv -f "$S23/$1/rec/fail.$2.tmp" "$S23/$1/rec/fail.$2"; }
s33lim_nth() { s33end_calls_with "$1" "$2" | tr ' ' '\n' | sed -n "${3}p"; }
s33lim_result_ok() {
	local t=$1 r e1 e2
	r=$(s33rdir "$t" "$2"); e1=$(s33end_expect "$t" "$3") && e2=$(s33end_expect "$t" "$4") || return 1
	python3 -I -c 'import json, os, sys
f, marker, first, e1, e2 = sys.argv[1:]
v = json.load(open(f))
rep = v["report"]
ok = v["outcome"] == "ended" and os.path.isabs(rep) and marker in open(rep).read()
r = v["routes"]
def route(x, e, outcome):
    n, p, m, ef = e.split()
    return x["name"] == n and x["pool"] == p and x["model"] == m and x["effort"] == ef and x["outcome"] == outcome
ok = ok and len(r) == 2 and route(r[0], e1, first) and route(r[1], e2, "ended") and r[0]["model"] != r[1]["model"]
sys.exit(0 if ok else 1)' "$r/result.json" "$S33_REPORT" "$5" "$e1" "$e2" 2>/dev/null
}

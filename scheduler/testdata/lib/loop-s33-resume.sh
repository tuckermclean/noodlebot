# Shared by scheduler/loop-s33-resume.test.sh (bash; source it after loop-s33.sh): the fake claude of the S33 resume run. It replaces
# loop-s33.sh's. Every call records itself as loop-s23.sh's does (rec/<n>/arg.<i>, argc, env, pwd, pid). The FIRST call prints the
# init line and then a usage reading that is `rejected` with a reset 300 s past (a session idle by the usage limit, which the loop
# resumes after the reset's 120 s), and stays alive; a LATER call (the resume, argv has --resume) prints init and a result and
# stays alive until rec/release.
#   s33rs_resumed <tag>     call 2 is recorded and its argv holds --resume
cat >"$S23/bin/claude" <<'EOT'
#!/bin/sh
rec=${S23_REC:?S23_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0
for a in "$@"; do i=$((i + 1)); printf '%s' "$a" >"$d/arg.$i"; done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '{"type":"system","subtype":"init","session_id":"sid-s33rs-1"}\n'
if [ "$n" = 1 ]; then
	r=$(($(date +%s) - 300))
	printf '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s,"rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":1.0,"resetsAt":%s,"status":"rejected"}}},"session_id":"sid-s33rs-1"}\n' "$r" "$r"
else
	printf '{"type":"result","subtype":"success","is_error":false,"result":"resumed"}\n'
fi
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
t=0
while [ ! -e "$rec/release" ] && [ "$t" -lt 1500 ]; do sleep 0.1; t=$((t + 1)); done
exit 0
EOT
chmod +x "$S23/bin/claude"
s33rs_resumed() { s23called "$1" 2 && s23has "$(cat "$S23/$1/rec/2/arg.1" "$S23/$1/rec/2/arg.2" "$S23/$1/rec/2/arg.3" "$S23/$1/rec/2/arg.4" "$S23/$1/rec/2/arg.5" "$S23/$1/rec/2/arg.6" 2>/dev/null | tr '\n' ' ')" '--resume'; }

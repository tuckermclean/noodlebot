#!/bin/bash
# M06-AC-4, the disk hold has no priority exception: with ~/.config/noodlebot/housekeeping present and the free space of the
# runtime root below SCHED_DISK_MIN_GB, no node starts, also not a ready node whose issue is a priority issue while the usage
# throttle holds for a soft reason (T05: the 7-day pace, hold true, hard false) and the start queue is on (SCHED_RAMP=1): no
# session of it, no "priority start" line. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh,
# the T05 loop h7 with a fake df and a HOME that has the housekeeping file). Every wait is for loop ticks, with a give-up bound.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
# The settings and runtime variables of a session (or a caller's shell) do not reach the loop.
unset TMUX USAGE_7D_MARGIN USAGE_7D_PACE USAGE_5H_LIMIT NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_FORGE_TOKEN_SCRIPT \
	NOODLEBOT_VERSION SCHED_HARNESS SCHED_PROFILE SCHED_UNITS SCHED_SITE SCHED_THROTTLE SCHED_DISK_MIN_GB SCHED_HOUSEKEEP_EVERY \
	SCHED_BUILD_TMP SCHED_MAX SCHED_MACHINE_MAX SCHED_SCOPE_ISSUES SCHED_START_GAP SCHED_STARVE
. "$src/testdata/lib/loop-t05.sh"

t5new dp "P01:11 N01:20"
t5issue dp 11 noodlebot-priority 2026-11-30T09:00:00Z
t5issue dp 20 ""
t5soft7 dp
# the loop's HOME: fake token files and the housekeeping file; its df says about 1 GB free (5 GB threshold)
h=$T5/dp/home
mkdir -p "$h/.config/noodlebot" && printf '#!/bin/sh\necho fake-token\n' >"$h/.config/noodlebot/token" && chmod +x "$h/.config/noodlebot/token" &&
	echo fake-oauth >"$h/.config/noodlebot/oauth-token" && : >"$h/.config/noodlebot/housekeeping" || exit 1
cat >"$T5/dp/bin/df" <<'EOF2'
#!/bin/sh
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf 'fake-fs 100000000 50000000 1048576 50%% %s\n' "$2"
exit 0
EOF2
chmod +x "$T5/dp/bin/df"
# slice 3's background housekeeping run prunes and lists images: a fake podman (every call recorded), never the real one
sed "s|@C@|$T5/dp|" >"$T5/dp/bin/podman" <<'EOF2'
#!/bin/sh
echo "$*" >>"@C@/podman.log"
case "$*" in "images --format json"*) echo '[]' ;; esac
exit 0
EOF2
chmod +x "$T5/dp/bin/podman"
# slice 3's background housekeeping run clears old buildah folders: keep it off the real /var/tmp
mkdir -p "$T5/dp/buildtmp" && export SCHED_BUILD_TMP=$T5/dp/buildtmp || exit 1
t5loop dp HOME="$h" SCHED_DISK_MIN_GB=5

logged() { grep -q -- "$1" "$(t5log dp)" 2>/dev/null; }   # the status log (not there before the first tick) has a line matching
t5ok dp "M06-AC-4 setup: the throttle engages for the 7-day window (soft hold, the priority exception of T05-AC-4 applies)" wait_until 15 logged 'throttle engaged.*7-day window'
t5ok dp "M06-AC-4 setup: the disk hold engages (a status line says so)" wait_until 15 logged 'disk hold engaged'
t5ok dp "M06-AC-4 setup: the loop knows #11 is a priority issue (priority.json lists it)" wait_until 15 t5state_has dp '"number": 11'
# 5 more ticks, counted by the fake gh's tick file (give-up bound 60 s)
n0=$(t5ticks dp)
ticked() { [ "$(t5ticks dp)" -ge $((n0 + 5)) ]; }
t5ok dp "M06-AC-4 setup: the loop goes on for 5 more ticks" wait_until 60 ticked
t5ok dp "M06-AC-4: the ready node whose issue is priority does not start under the disk hold (no session of P01)" t5notran dp P01
t5ok dp "M06-AC-4: nor is it logged as started" test -z "$(t5sline dp P01)"
t5ok dp "M06-AC-4: the status log has no priority start line" t5noprio dp
t5ok dp "M06-AC-4: the ready node whose issue is not priority does not start either (no session of N01)" t5notran dp N01
t5ok dp "M06-AC-4: no session of any kind started (starts.log is empty)" test ! -s "$T5/dp/starts.log"

loop_end

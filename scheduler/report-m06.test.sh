#!/bin/sh
# Tests scheduler/report.py: the Disk line of the status issue, the disk hold in a waiting unit's start clause and the
# disk hold's event comments (M06-AC-7).
#   sh scheduler/report-m06.test.sh   (make test)
# Interface these cases pin (the words and numbers; the exact layout is the implementation's):
#   - <root>/state/disk.json (disk.py check: path, size, free, threshold, hold, reason, time, since) sits beside usage.json.
#     The status issue's table has a line "- **Disk:** ..." (the lines up to the next "- **" item belong to it) with the free
#     space, the size (GB of 10^9 bytes) and the path; while hold is true it says "holding new sessions" and the reason.
#   - <root>/state/housekeeping.json (disk.py housekeep: latest, complete, removed; each run's start, free_before/free_after,
#     removed, removed_folders, kept (with size), failed) adds to that line: the last complete run's local time
#     (YYYY-MM-DD HH:MM) and the space it freed (free_after - free_before, in GB), "N folders" when N > 0 folders failed,
#     "kept N images built here, X GB" when it kept any; and, when the last run that removed something started after the
#     complete one, that run's local time and the space it freed.
#   - the start clause (`--clause`, as status.sh runs it) of a waiting unit says "disk hold" (any case) and the hold's reason.
#   - the status log's "disk hold engaged", "disk hold released" and "housekeeping:" lines are among the day's event comments
#     (the housekeeping summary has "; " in it: the comment still starts "housekeeping:").
#   - with no disk.json the body is byte-for-byte what it is with neither file.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
fakegh_lib=$src/testdata/lib
. "$fakegh_lib/report-fakegh.sh"
top=$(mktemp -d) && [ -d "$top" ] || exit 1
trap 'rm -rf "$top"' EXIT
tmp=$top/M06
mkdir -p "$tmp" || exit 1
unset SCHED_SCOPE_ISSUES SCHED_PROFILE NOODLEBOT_DATA
TZ=UTC NOODLEBOT_NOW=2027-01-10T12:00:00
export TZ NOODLEBOT_NOW
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
pyc_setup
. "$fakegh_lib/report-units.sh"
ustatus_init

# mk <case>: a runtime root of its own ($root), its state/repo ($st) and clone repos/repo; the throttle open.
mk() {
	root=$tmp/c-$1 st=$tmp/c-$1/state/repo
	mkdir -p "$st/node" "$root/repos" "$root/worktrees/repo"
	cp -R "$uclone" "$root/repos/repo"
	: >"$st/status.log"
	printf 'nodes:\n  - {id: T02, name: one-issue, deps: []}\n' >"$st/graph.yaml"
	usagejson "$root/state/usage.json"
}
usagejson() { # <file> [<hold> <reason>]
	printf '{"updated": 1800000000, "windows": {"five_hour": {"utilization": 0.62, "resetsAt": 1800000000, "status": "allowed"}, "seven_day": {"utilization": 0.4, "resetsAt": 1800500000, "status": "allowed"}}, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": %s, "reason": "%s", "summary": "x", "limits": {"five_hour": 0.9}}\n' "${2:-false}" "${3:-}" >"$1"
}
# diskjson <free bytes> <hold true|false> <reason>: disk.py check's disk.json (100 GB, threshold 5 GB, path = the root)
diskjson() {
	if [ "$2" = true ]; then since=1799565000 why="\"$3\""; else since=null why=null; fi
	printf '{"path": "%s", "size": 100000000000, "free": %s, "threshold": 5000000000, "hold": %s, "reason": %s, "time": 1799565000, "since": %s}\n' \
		"$root" "$1" "$2" "$why" "$since" >"$root/state/disk.json"
}
# run <start> <end> <complete> <free before> <free after> <removed images> <removed folders> <kept images> <failed folders>:
# one run as disk.py housekeep records it
hkrun() {
	rm_i=''; n=0; while [ $n -lt $6 ]; do rm_i="$rm_i${rm_i:+, }{\"id\": \"aa$n\", \"names\": [], \"digests\": [\"quay.io/x@sha256:aa$n\"]}"; n=$((n + 1)); done
	rm_f=''; n=0; while [ $n -lt $7 ]; do rm_f="$rm_f${rm_f:+, }\"/var/tmp/buildah$n\""; n=$((n + 1)); done
	kept=''; n=0; while [ $n -lt $8 ]; do kept="$kept${kept:+, }{\"id\": \"kk$n\", \"names\": [\"localhost/m:$n\"], \"digests\": [], \"size\": $((1500000000 / (n + 1))), \"why\": \"built here\"}"; n=$((n + 1)); done
	bad=''; n=0; while [ $n -lt $9 ]; do bad="$bad${bad:+, }{\"path\": \"/var/tmp/buildahx$n\", \"why\": \"rm failed\"}"; n=$((n + 1)); done
	printf '{"start": %s, "end": %s, "build": "/var/tmp", "complete": %s, "free_before": %s, "free_after": %s, "removed": [%s], "removed_folders": [%s], "kept": [%s], "skipped": [], "failed": [%s], "notes": []}' \
		"$1" "$2" "$3" "$4" "$5" "$rm_i" "$rm_f" "$kept" "$bad"
}
# hkjson <latest> <complete> <removed>: housekeeping.json ("null" for no such run)
hkjson() { printf '{"latest": %s, "complete": %s, "removed": %s}\n' "$1" "$2" "$3" >"$root/state/housekeeping.json"; }
run() { env PATH="$ubin:$PATH" python3 -I "$src/report.py" --repo owner/repo --state "$st" --worktrees "$root/worktrees/repo" --clone "$root/repos/repo" --owner owner 2>"$tmp/err"; }
body() { run; uq "db['issues']['$ustatus']['body']" >"$tmp/body-$1"; }
# diskblock <body file>: the "- **Disk" line and the lines after it up to the next "- **" item or section
diskblock() { awk '/^- \*\*Disk/ {f=1; print; next} f && (/^- \*\*/ || /^#/ || /^$/) {exit} f' "$1"; }
clause() { env PATH="$ubin:$PATH" python3 -I "$src/report.py" --repo owner/repo --state "$st" --clause "$1" 2>>"$tmp/err" | head -n 1; }
has() { grep -qE "$2" "$1"; }
hasnot() { ! grep -qiE "$2" "$1"; }
# evcount <regex>: the comments of any issue matching the regex
evcount() { P="$1" pyc "
import json, os, re
db = json.load(open('$udb'))
print(len([c for c in db['comments'] if re.search(os.environ['P'], c['body'])]))"; }

HK_COMPLETE=$(hkrun 1799465400 1799465460 true 2000000000 7500000000 4 1 2 3)   # 2027-01-09 03:30 UTC, freed 5.5 GB
HK_NEWER=$(hkrun 1799561700 1799561730 false 6000000000 6800000000 1 0 0 0)      # 2027-01-10 06:15 UTC, freed 0.8 GB
HK_OLDER=$(hkrun 1799370000 1799370030 false 6000000000 6800000000 1 0 0 0)      # 2027-01-08 01:00 UTC, older than the complete one
HK_CLEAN=$(hkrun 1799465400 1799465460 true 7000000000 7000000000 0 0 0 0)

echo "== M06-AC-7: the Disk line of the status table"
mk base; body base
ok "M06-AC-7 (as before): setup: with neither file the status issue has no Disk line" hasnot "$tmp/body-base" '^- \*\*Disk'
mk open; diskjson 12500000000 false ''; body open; diskblock "$tmp/body-open" >"$tmp/dl-open"
ok "M06-AC-7: with disk.json open the status table has a '- **Disk' line" test -s "$tmp/dl-open"
ok "M06-AC-7: the Disk line gives the free space (12.5 GB)" has "$tmp/dl-open" '(^|[^0-9.])12\.5(0)? GB'
ok "M06-AC-7: the Disk line gives the size (100 GB)" has "$tmp/dl-open" '(^|[^0-9.])100(\.0+)? GB'
ok "M06-AC-7: the Disk line gives the path" grep -qF "$root" "$tmp/dl-open"
ok "M06-AC-7: an open disk does not say it holds new sessions" hasnot "$tmp/dl-open" 'holding new sessions'
ok "M06-AC-7: the Disk line is in the Usage section, once in the body" sh -c "[ \"\$(grep -c '^- \*\*Disk' '$tmp/body-open')\" = 1 ]"
ok "M06-AC-7: with no housekeeping.json the Disk line has no housekeeping (no 'kept', no 'freed')" hasnot "$tmp/dl-open" 'kept|freed'
mk hold; diskjson 1500000000 true "1.50 GB free on $root, below 5 GB"; body hold; diskblock "$tmp/body-hold" >"$tmp/dl-hold"
ok "M06-AC-7: holding: the Disk line says 'holding new sessions'" has "$tmp/dl-hold" 'holding new sessions'
ok "M06-AC-7: holding: the Disk line gives the reason" grep -qF "1.50 GB free on $root, below 5 GB" "$tmp/dl-hold"
ok "M06-AC-7: holding: the Disk line gives the free space and the size" sh -c "grep -qE '(^|[^0-9.])1\.5(0)? GB' '$tmp/dl-hold' && grep -qE '(^|[^0-9.])100(\.0+)? GB' '$tmp/dl-hold'"

echo "== M06-AC-7: the last housekeeping runs on the Disk line"
mk hk; diskjson 12500000000 false ''; hkjson "$HK_COMPLETE" "$HK_COMPLETE" null; body hk; diskblock "$tmp/body-hk" >"$tmp/dl-hk"
ok "M06-AC-7: the Disk line gives the last complete run's local time (2027-01-09 03:30)" has "$tmp/dl-hk" '2027-01-09 03:30'
ok "M06-AC-7: and the space it freed (5.5 GB)" has "$tmp/dl-hk" '(^|[^0-9.])5\.5(0)? GB'
ok "M06-AC-7: and the folders it could not remove (3 folders)" has "$tmp/dl-hk" '(^|[^0-9.])3 [a-z ]*folders?'
ok "M06-AC-7: and 'kept 2 images built here, 2.25 GB'" has "$tmp/dl-hk" 'kept 2 images built here, 2\.25(0)? GB'
ok "M06-AC-7: it still gives the free space and size" sh -c "grep -qE '(^|[^0-9.])12\.5(0)? GB' '$tmp/dl-hk' && grep -qE '(^|[^0-9.])100(\.0+)? GB' '$tmp/dl-hk'"
ok "M06-AC-7: a removed run that is the complete run adds no second time" sh -c "[ \"\$(grep -o '2027-01-[0-9][0-9] [0-9][0-9]:[0-9][0-9]' '$tmp/dl-hk' | sort -u | wc -l)\" = 1 ]"
mk hkclean; diskjson 12500000000 false ''; hkjson "$HK_CLEAN" "$HK_CLEAN" null; body hkclean; diskblock "$tmp/body-hkclean" >"$tmp/dl-hkclean"
ok "M06-AC-7: a complete run that failed no folder says nothing of failed folders" hasnot "$tmp/dl-hkclean" 'fail|could not'
ok "M06-AC-7: a complete run that kept no image says nothing of kept images" hasnot "$tmp/dl-hkclean" 'kept'
ok "M06-AC-7: that run is still there: its local time (2027-01-09 03:30)" has "$tmp/dl-hkclean" '2027-01-09 03:30'
mk hknew; diskjson 12500000000 false ''; hkjson "$HK_NEWER" "$HK_COMPLETE" "$HK_NEWER"; body hknew; diskblock "$tmp/body-hknew" >"$tmp/dl-hknew"
ok "M06-AC-7: a newer run that removed something: its local time (2027-01-10 06:15) is on the Disk line" has "$tmp/dl-hknew" '2027-01-10 06:15'
ok "M06-AC-7: and the space it freed (0.8 GB)" has "$tmp/dl-hknew" '(^|[^0-9.])0\.8(0)? GB'
ok "M06-AC-7: the complete run is still there (2027-01-09 03:30, 5.5 GB, kept 2 images built here)" sh -c "grep -q '2027-01-09 03:30' '$tmp/dl-hknew' && grep -qE '(^|[^0-9.])5\.5(0)? GB' '$tmp/dl-hknew' && grep -q 'kept 2 images built here' '$tmp/dl-hknew'"
mk hkold; diskjson 12500000000 false ''; hkjson "$HK_OLDER" "$HK_COMPLETE" "$HK_OLDER"; body hkold; diskblock "$tmp/body-hkold" >"$tmp/dl-hkold"
ok "M06-AC-7: a run that removed something but is older than the complete run is not on the line (2027-01-08 01:00)" hasnot "$tmp/dl-hkold" '2027-01-08 01:00'
ok "M06-AC-7: nor is its freed space (0.8 GB)" hasnot "$tmp/dl-hkold" '(^|[^0-9.])0\.8(0)? GB'
mk hkonly; diskjson 12500000000 false ''; hkjson "$HK_NEWER" null "$HK_NEWER"; body hkonly; diskblock "$tmp/body-hkonly" >"$tmp/dl-hkonly"
ok "M06-AC-7: with no complete run yet, the newer run that removed something is on the line (2027-01-10 06:15, 0.8 GB)" sh -c "grep -q '2027-01-10 06:15' '$tmp/dl-hkonly' && grep -qE '(^|[^0-9.])0\.8(0)? GB' '$tmp/dl-hkonly'"
mk hkhold; diskjson 1500000000 true "1.50 GB free on $root, below 5 GB"; hkjson "$HK_COMPLETE" "$HK_COMPLETE" null; body hkhold; diskblock "$tmp/body-hkhold" >"$tmp/dl-hkhold"
ok "M06-AC-7: holding with a housekeeping run: the reason, 'holding new sessions' and the run's time are all on the line" sh -c "grep -q 'holding new sessions' '$tmp/dl-hkhold' && grep -qF 'below 5 GB' '$tmp/dl-hkhold' && grep -q '2027-01-09 03:30' '$tmp/dl-hkhold'"
mk hktz; diskjson 12500000000 false ''; hkjson "$HK_COMPLETE" "$HK_COMPLETE" null
TZ=Etc/GMT-3; export TZ; body hktz; TZ=UTC; export TZ
diskblock "$tmp/body-hktz" >"$tmp/dl-hktz"
ok "M06-AC-7: the run's time is local: 2027-01-09 06:30 at UTC+3" has "$tmp/dl-hktz" '2027-01-09 06:30'

echo "== M06-AC-7: with no disk.json the body is as before"
mk nodisk; hkjson "$HK_COMPLETE" "$HK_COMPLETE" "$HK_NEWER"; body nodisk
ok "M06-AC-7 (as before): with no disk.json (and a housekeeping.json) the body equals the body with neither file" cmp -s "$tmp/body-nodisk" "$tmp/body-base"
ok "M06-AC-7 (as before): with no disk.json nothing in the body speaks of a disk" hasnot "$tmp/body-nodisk" '^- \*\*Disk|kept [0-9]+ images? built here'

echo "== M06-AC-7: a waiting unit's start clause (--clause, as status.sh runs it)"
mk cl; mkdir -p "$st/issue/42"
hold_why="1.50 GB free on $root, below 5 GB"
: >"$st/merged-prs.txt"
mkdir -p "$st/node/T02"; printf 'Q1: which?\n' >"$st/node/T02/QUESTION.md"
printf 'this one\n' >"$st/node/T02/ANSWER.md"
before_t02=$(clause T02); before_42=$(clause '#42')
diskjson 1500000000 true "$hold_why"
for k in T02 '#42'; do
	got=$(clause "$k")
	case $got in *[Dd]isk\ hold*) pass "M06-AC-7: the clause of $k names the disk hold" ;; *) fail "M06-AC-7: the clause of $k is '$got': it does not name the disk hold" ;; esac
	case $got in *"$hold_why"*) pass "M06-AC-7: the clause of $k gives the hold's reason" ;; *) fail "M06-AC-7: the clause of $k is '$got': it lacks the reason '$hold_why'" ;; esac
done
diskjson 12500000000 false ''
for p in "T02:$before_t02" "#42:$before_42"; do
	k=${p%%:*} want=${p#*:} got=$(clause "${p%%:*}")
	if [ -n "$got" ] && [ "$got" = "$want" ]; then pass "M06-AC-7 (as before): an open disk leaves the clause of $k as it was"; else fail "M06-AC-7 (as before): the clause of $k is '$got' with an open disk, was '$want'"; fi
done
rm "$root/state/disk.json"
for p in "T02:$before_t02" "#42:$before_42"; do
	k=${p%%:*} want=${p#*:} got=$(clause "$k")
	if [ -n "$got" ] && [ "$got" = "$want" ]; then pass "M06-AC-7 (as before): with no disk.json the clause of $k is as it was"; else fail "M06-AC-7 (as before): the clause of $k is '$got' with no disk.json, was '$want'"; fi
done
diskjson 1500000000 true "$hold_why"; usagejson "$root/state/usage.json" true "5-hour window rejected"
got=$(clause T02)
case $got in *"5-hour window rejected"*) pass "M06-AC-7: throttle and disk hold: the clause still gives the throttle's reason" ;; *) fail "M06-AC-7: throttle and disk hold: the clause is '$got'" ;; esac
case $got in *[Dd]isk\ hold*"$hold_why"*|*"$hold_why"*[Dd]isk\ hold*) pass "M06-AC-7: throttle and disk hold: the clause also names the disk hold and its reason" ;; *) fail "M06-AC-7: throttle and disk hold: the clause is '$got'" ;; esac

echo "== M06-AC-7: the disk hold's lines are event comments of the day's log"
mk ev; diskjson 1500000000 true "$hold_why"
hold_why="1.50 GB free on $root, below 5 GB"
run
printf '%s\n' \
	"2027-01-10T08:00:00Z open=[T02] merged-prs=[]; disk hold engaged, no new sessions: m06-evt $hold_why" \
	"2027-01-10T09:00:00Z open=[T02] merged-prs=[]; disk hold released: 12.50 GB free" \
	"2027-01-10T09:05:00Z housekeeping: removed 4 images and 1 folder; kept 2 images built here, 2.25 GB; free 2.00 GB -> 7.50 GB" \
	"2027-01-10T09:10:00Z housekeeping: podman process 4242 runs, the run stops" >>"$st/status.log"
run
ok "M06-AC-7: the disk hold's engaging line is one event comment, with its reason" test "$(evcount "disk hold engaged, no new sessions: m06-evt $hold_why")" = 1
ok "M06-AC-7: the release line is an event comment" test "$(evcount 'disk hold released: 12\.50 GB free')" = 1
ok "M06-AC-7: a housekeeping summary line is an event comment, with its 'housekeeping:' prefix" test "$(evcount 'housekeeping: removed 4 images and 1 folder')" = 1
ok "M06-AC-7: a housekeeping waiting line is an event comment" test "$(evcount 'housekeeping: podman process 4242 runs')" = 1
run
ok "M06-AC-7: another run posts none of them again" test "$(evcount 'm06-evt')" = 1
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi

#!/bin/sh
# Tests the local profile's qualification line (S21-AC-7): scheduler/report.py's Usage section and scheduler/status.sh.
# Every missing behaviour is a FAIL line of its own; the file runs to its end.
#   sh scheduler/report-s21.test.sh   (make test)
#
# The interface this file fixes (the spec leaves the format open; the implementer follows it):
#   source    the file $HOME/.config/noodlebot/profiles/local (no need to be in SCHED_PROFILES or in the capacity record).
#   present   the Usage section has one bullet line "- **Local inference:** local: unqualified ..." when the file has no line
#             exactly QUALIFIED=1 (also when it is unreadable), "local: qualified ..." when it has one. The unqualified text
#             says it is infrastructure support and not the independence baseline. The line repeats no text of the file.
#   absent    no such file: the Usage section is as it was (with or without a capacity record and usage.json), no "local:".
#   status.sh prints a line "local: qualified" or "local: unqualified" in the same cases, and nothing without the file.
# Scratch: $tmp/S21 (every HOME is a folder of it; the real one is never read).
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
fakegh_lib=$src/testdata/lib
. "$fakegh_lib/report-fakegh.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
pyc_setup
. "$fakegh_lib/report-units.sh"
. "$fakegh_lib/report-sessions.sh"
. "$fakegh_lib/capacity-t06.sh"
TZ=UTC; export TZ
# the report's Deployed line shows HEAD's subject of $NOODLEBOT_LIVE (else of the real checkout): a folder that is no checkout, so it reads unknown
NOODLEBOT_LIVE=$tmp/nolive; export NOODLEBOT_LIVE
ustatus_init
s21=$tmp/S21
mkdir -p "$s21"
T=$(date +%s)
usagejson() {
	printf '{"updated": %s, "windows": {"five_hour": {"utilization": 0.62, "resetsAt": %s, "status": "allowed", "observed": %s}, "seven_day": {"utilization": 0.4, "resetsAt": %s, "status": "allowed", "observed": %s}}, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": false, "reason": "", "summary": "x", "limits": {"five_hour": 0.9, "seven_day_margin": 0.1}}\n' \
		"$T" "$((T + 14400))" "$((T - 7200))" "$((T + 259200))" "$((T - 600))" >"$1"
}
# body <case> <home> [<state case>]: one report.py run under HOME=<home>; the status issue's body and its Usage section.
body() {
	env HOME="$2" PATH="$ubin:$PATH" python3 -I "$src/report.py" --repo owner/repo --state "$s21/${3:-$1}/state/proj" --worktrees "$tmp/worktrees/repo" --clone "$uclone" --owner owner 2>"$s21/err-$1"
	uq "db['issues']['$ustatus']['body']" >"$s21/body-$1"
	awk '/^## Usage$/ {f=1; print; next} f && /^## / {exit} f' "$s21/body-$1" >"$s21/sec-$1"
}
mk() { mkdir -p "$s21/$1/state/proj"; usagejson "$s21/$1/state/usage.json"; }
# home <name> [<QUALIFIED line>...]: a HOME with the local profile (the endpoint, token path and model are the secrets of (e))
home() {
	_h=$s21/home-$1
	shift
	mkdir -p "$_h/.config/noodlebot/profiles"
	{
		printf 'BASE_URL=http://127.0.0.1:18080\nAUTH=none\nTOKEN_FILE=%s/secret-token-path-S21\nMODEL=secret-local-model-S21\nMETERED=0\n' "$s21"
		for _l in "$@"; do printf '%s\n' "$_l"; done
	} >"$_h/.config/noodlebot/profiles/local"
	echo "$_h"
}
nohome() { mkdir -p "$s21/home-$1"; echo "$s21/home-$1"; }
SECRETS='127[.]0[.]0[.]1|18080|secret-token-path-S21|secret-local-model-S21'
# L <case> <regex>: the Usage section has a line matching the regex (case-insensitive)
L() { grep -qiE -- "$2" "$s21/sec-$1"; }
NL() { ! grep -qiE -- "$2" "$s21/sec-$1"; }
# unq <case> <label>: the case reports local: unqualified, as infrastructure support, not the baseline; qual: the opposite
unq() {
	ok "S21-AC-7 ($2): the Usage section has a Local inference line saying local: unqualified" L "$1" 'Local inference.*local: unqualified'
	ok "S21-AC-7 ($2): it does not say local: qualified" NL "$1" 'local: qualified'
	ok "S21-AC-7 ($2): the unqualified line says infrastructure support, not the independence baseline" L "$1" 'local: unqualified.*infrastructure.*independence|local: unqualified.*independence.*infrastructure'
	ok "S21-AC-7 ($2): the line repeats no endpoint, token path or model of the profile file" sh -c "grep -qi 'local: unqualified' '$s21/sec-$1' && ! grep -qiE '$SECRETS' '$s21/body-$1'"
}
qual() {
	ok "S21-AC-7 ($2): the Usage section has a Local inference line saying local: qualified" L "$1" 'Local inference.*local: qualified'
	ok "S21-AC-7 ($2): it does not say local: unqualified" NL "$1" 'local: unqualified'
	ok "S21-AC-7 ($2): the line repeats no endpoint, token path or model of the profile file" sh -c "grep -qi 'local: qualified' '$s21/sec-$1' && ! grep -qiE '$SECRETS' '$s21/body-$1'"
}

# (a) the profile file without QUALIFIED: unqualified
mk a; body a "$(home a)"
ok "S21-AC-7 setup: the report ran and has its Usage section" test -s "$s21/sec-a"
unq a "no QUALIFIED line"
# (b) QUALIFIED=1: qualified
mk b; body b "$(home b QUALIFIED=1)"
qual b "QUALIFIED=1"
# (c) QUALIFIED=0, QUALIFIED=yes and a commented QUALIFIED=1 are not QUALIFIED=1
mk c0; body c0 "$(home c0 QUALIFIED=0)"
unq c0 "QUALIFIED=0"
mk cy; body cy "$(home cy QUALIFIED=yes)"
unq cy "QUALIFIED=yes"
mk cc; body cc "$(home cc '#QUALIFIED=1')"
unq cc "a commented #QUALIFIED=1"
# (d) no profile file: the Usage section is as it was
mk d; body d "$(nohome d)"
ok "S21-AC-7 (no profile file): the report ran and has its Usage section" test -s "$s21/sec-d"
ok "S21-AC-7 (no profile file): the report has no local: line and no Local inference line" sh -c "[ -s '$s21/sec-d' ] && ! grep -qiE 'local:|Local inference' '$s21/body-d'"
ok "S21-AC-7 (no profile file): the Usage section is the one of the run with a profile file, less its Local inference line" sh -c "[ -s '$s21/sec-d' ] && grep -qi 'Local inference' '$s21/sec-a' && grep -vi 'Local inference' '$s21/sec-a' | cmp -s - '$s21/sec-d'"
# no usage.json: the profile file's line is there all the same; without the file nothing is
mkdir -p "$s21/n/state/proj"; body n "$(home n)"
ok "S21-AC-7 (no usage.json): the Usage section still says local: unqualified" L n 'Local inference.*local: unqualified'
mkdir -p "$s21/nn/state/proj"; body nn "$(nohome nn)"
ok "S21-AC-7 (no usage.json, no profile file): the report has no local: line and no Local inference line" sh -c "! grep -qiE 'local:|Local inference' '$s21/body-nn'"
# with a capacity record: the profile lines of the record stay, the local line is added only with the file
mk r
t06_ledger "$src" "$s21/r" "$s21/r-w" "$T"
cp -R "$s21/r" "$s21/rl"
body r "$s21/r-w/home"
ok "S21-AC-7 setup: the capacity record's Usage section has its profile lines" sh -c "grep -qi 'Profile alpha' '$s21/sec-r' && grep -qi 'Profile paid' '$s21/sec-r'"
ok "S21-AC-7 (capacity record, no profile file): no local: line and no Local inference line" sh -c "[ -s '$s21/sec-r' ] && ! grep -qiE 'local:|Local inference' '$s21/body-r'"
mkdir -p "$s21/r-w/home2" && cp -R "$s21/r-w/home/.config" "$s21/r-w/home2/" &&
	printf 'BASE_URL=http://127.0.0.1:18080\nAUTH=none\nMODEL=secret-local-model-S21\nMETERED=0\n' >"$s21/r-w/home2/.config/noodlebot/profiles/local"
body rl "$s21/r-w/home2"
ok "S21-AC-7 (capacity record): the local profile adds one Local inference line, local: unqualified, and the record's lines stay as they were" sh -c "grep -qi 'Local inference.*local: unqualified' '$s21/sec-rl' && grep -vi 'Local inference' '$s21/sec-rl' | cmp -s - '$s21/sec-r'"

# (f) status.sh: local: qualified / local: unqualified, nothing without the file
sh_status() {   # <case> <home>: the runtime root of the case is $s21/<case>/ (state/<repo>/ is empty); output in $s21/status-<case>
	mkdir -p "$s21/$1/state/repo"
	env -i PATH="$ubin:$PATH" HOME="$2" NOODLEBOT_DATA="$s21/$1" TZ=UTC bash "$src/status.sh" owner/repo >"$s21/status-$1" 2>&1
}
SL() { grep -qE -- "$2" "$s21/status-$1"; }
sh_status a "$s21/home-a"; sh_status b "$s21/home-b"; sh_status c0 "$s21/home-c0"; sh_status cy "$s21/home-cy"; sh_status d "$s21/home-d"
ok "S21-AC-7 setup: status.sh ran (it prints its loop line)" grep -q '^loop:' "$s21/status-a"
ok "S21-AC-7 (status.sh, no QUALIFIED line): it prints local: unqualified" SL a '(^|[[:space:]])local: unqualified'
ok "S21-AC-7 (status.sh, no QUALIFIED line): it does not print local: qualified" sh -c "! grep -qE 'local: qualified' '$s21/status-a'"
ok "S21-AC-7 (status.sh, QUALIFIED=1): it prints local: qualified" SL b '(^|[[:space:]])local: qualified'
ok "S21-AC-7 (status.sh, QUALIFIED=1): it does not print local: unqualified" sh -c "grep -q '^loop:' '$s21/status-b' && ! grep -qE 'local: unqualified' '$s21/status-b'"
ok "S21-AC-7 (status.sh, QUALIFIED=0): it prints local: unqualified" SL c0 '(^|[[:space:]])local: unqualified'
ok "S21-AC-7 (status.sh, QUALIFIED=yes): it prints local: unqualified" SL cy '(^|[[:space:]])local: unqualified'
ok "S21-AC-7 (status.sh, no profile file): it prints no local: line" sh -c "grep -q '^loop:' '$s21/status-d' && ! grep -qE 'local: (un)?qualified' '$s21/status-d'"
ok "S21-AC-7 (status.sh): its local line repeats no endpoint, token path or model of the profile file" sh -c "grep -qE 'local: (un)?qualified' '$s21/status-a' && ! grep -qiE '$SECRETS' '$s21/status-a' '$s21/status-b'"

# (g) the Deployed line carries the live checkout's HEAD subject: even one saying "local:" and "Local inference" is no Local inference bullet
live=$tmp/livegit
git init -q "$live" && git -C "$live" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m 'S99 local: Local inference demo'
mk g; saved_live=$NOODLEBOT_LIVE; NOODLEBOT_LIVE=$live; export NOODLEBOT_LIVE
body g "$(nohome g)"
NOODLEBOT_LIVE=$saved_live; export NOODLEBOT_LIVE
ok "S21-AC-7 (live subject): the report ran and its Deployed line carries the live checkout's subject" sh -c "[ -s '$s21/sec-g' ] && grep -q 'S99 local: Local inference demo' '$s21/body-g'"
ok "S21-AC-7 (live subject, no profile file): the Usage section has no Local inference bullet" NL g 'Local inference'
ok "S21-AC-7 (live subject, no profile file): the issue body has no Local inference bullet" sh -c "[ -s '$s21/body-g' ] && ! grep -q '[*][*]Local inference:[*][*]' '$s21/body-g'"

# (h) a profile path that cannot be read as a file (a folder; no chmod, so root too): unqualified in the report and in status.sh
mk h; hh=$(nohome h); mkdir -p "$hh/.config/noodlebot/profiles/local"
body h "$hh"
unq h "the profile path is a folder"
sh_status h "$hh"
ok "S21-AC-7 (status.sh, the profile path is a folder): it prints local: unqualified" SL h '(^|[[:space:]])local: unqualified'

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S21 report checks"

#!/bin/sh
# Tests scheduler/report.py: the work scope in the status issue and in a held unit's start clause (S20-AC-7).
#   sh scheduler/report-s20.test.sh   (make test)
# Interface these cases pin:
#   - the loop records its effective setting in <state>/scope (state/<name>/scope), one line as `scope.py parse` prints
#     it: "scope <n> <n> ..." or "hold"; no file with SCHED_SCOPE_ISSUES unset (status-s20.test.sh checks that the real
#     loop writes and removes it). report.py reads that file, not the environment: SCHED_SCOPE_ISSUES is unset here.
#   - the Usage section of the status issue gets one line "- ..." naming SCHED_SCOPE_ISSUES and each listed issue as
#     #<n>; with "hold" it names SCHED_SCOPE_ISSUES and says "every start is held". The line is there with no usage.json
#     too. With no <state>/scope the section is exactly as before.
#   - a unit the scope holds has exactly "waits for the work scope" as its start clause (`--clause`, run as status.sh
#     runs it, with no --clone: the clone is <root>/repos/<name> beside <root>/state/<name>; the queued-triage and the
#     spec-merged milestones), and the status issue does not list it as FAILED or under "Waiting on you".
#   - the mapping is scope.py's: a node's first Resolves issue (not the recorded issue), a Build issue is out.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
fakegh_lib=$src/testdata/lib
. "$fakegh_lib/report-fakegh.sh"
top=$(mktemp -d) && [ -d "$top" ] || exit 1
trap 'rm -rf "$top"' EXIT
tmp=$top/S20
mkdir -p "$tmp" || exit 1
unset SCHED_SCOPE_ISSUES SCHED_PROFILE NOODLEBOT_DATA
# TZ=UTC and a fixed day for every run, the first one included: resets are printed in local time, and a run on another
# local date than the first would roll the status issue over (the trap of report-t04.test.sh).
TZ=UTC NOODLEBOT_NOW=2027-01-10T12:00:00
export TZ NOODLEBOT_NOW
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
pyc_setup
. "$fakegh_lib/report-units.sh"
ustatus_init
held='waits for the work scope'

# mk <case> [<scope file line>]: a runtime root of its own ($root), its state/repo ($st) and clone repos/repo (the
# fixture's specs: T01 and T05 no Resolves, T02 #41, T03 #42 #43, T06 #46, T07 #47, T08 #48, T09 #50).
mk() {
	root=$tmp/c-$1 st=$tmp/c-$1/state/repo
	mkdir -p "$st/node" "$root/repos" "$root/worktrees/repo"
	cp -R "$uclone" "$root/repos/repo"
	: >"$st/status.log"
	{
		echo 'nodes:'
		for n in T01:zero-issues T02:one-issue T03:two-issues T05:zero-again T06:six-one T07:seven-one T08:eight-one T09:nine-one; do
			echo "  - {id: ${n%%:*}, name: ${n#*:}, deps: []}"
		done
	} >"$st/graph.yaml"
	[ $# -lt 2 ] || printf '%s\n' "$2" >"$st/scope"
}
unit() { mkdir -p "$st/node/$1"; }
answered() { unit "$1"; printf 'Q1: which?\n' >"$st/node/$1/QUESTION.md"; printf 'this one\n' >"$st/node/$1/ANSWER.md"; }
merged_spec() { unit "$1"; echo "$2" >"$st/node/$1/WAITING-PR"; echo "$2" >>"$st/merged-prs.txt"; }
run() { env PATH="$ubin:$PATH" python3 -I "$src/report.py" --repo owner/repo --state "$st" --worktrees "$root/worktrees/repo" --clone "$root/repos/repo" --owner owner 2>"$tmp/err"; }
body() { run; uq "db['issues']['$ustatus']['body']" >"$tmp/body-$1"; }
section() { awk '/^## Usage$/ {f=1; print; next} f && /^## / {exit} f' "$1" | sed '$d'; }
waitsec() { awk '/^## Waiting on you$/ {f=1; next} f && /^## / {exit} f' "$1"; }
clause() { env PATH="$ubin:$PATH" python3 -I "$src/report.py" --repo owner/repo --state "$st" --clause "$1" 2>>"$tmp/err" | head -n 1; }
usagejson() { # <file> [<hold> <reason>]
	printf '{"updated": 1800000000, "windows": {"five_hour": {"utilization": 0.62, "resetsAt": 1800000000, "status": "allowed"}, "seven_day": {"utilization": 0.4, "resetsAt": 1800500000, "status": "allowed"}}, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": %s, "reason": "%s", "summary": "x", "limits": {"five_hour": 0.9}}\n' "${2:-false}" "${3:-}" >"$1"
}
cat >"$tmp/base-section" <<'BASE'
## Usage

- **5-hour** `████████████░░░░░░░░` 62%, resets 2027-01-15 08:00 UTC (projected 50% at the reset)
- **7-day** `████████░░░░░░░░░░░░` 40%, resets 2027-01-21 02:53 UTC (50% of the week gone)
- **Throttle:** open (new sessions start)
BASE
scopelines() { grep -c 'SCHED_SCOPE_ISSUES' "$1"; }
# only_adds <section>: the section is the base's with its one scope line added
only_adds() { grep -v 'SCHED_SCOPE_ISSUES' "$1" | cmp -s - "$tmp/base-section"; }

echo "== S20-AC-7: the status issue's table"
mk none; usagejson "$root/state/usage.json"; body none
section "$tmp/body-none" >"$tmp/sec-none"
ok "S20-AC-7 (unchanged): with no <state>/scope the Usage section is exactly as before" cmp -s "$tmp/sec-none" "$tmp/base-section"
ok "S20-AC-7 (unchanged): with no <state>/scope nothing in the status issue speaks of a scope" sh -c "! grep -qiE 'SCHED_SCOPE|work scope' '$tmp/body-none'"
mk on 'scope 319 42'; usagejson "$root/state/usage.json"; body on
section "$tmp/body-on" >"$tmp/sec-on"
ok "S20-AC-7: with a scope the Usage section has one line naming SCHED_SCOPE_ISSUES" test "$(scopelines "$tmp/sec-on")" = 1
ok "S20-AC-7: that line is a table item naming the issues #319 and #42" sh -c "grep 'SCHED_SCOPE_ISSUES' '$tmp/sec-on' | grep '^- ' | grep -E '#319([^0-9]|$)' | grep -qE '#42([^0-9]|$)'"
ok "S20-AC-7: the rest of the Usage section is unchanged" only_adds "$tmp/sec-on"
ok "S20-AC-7: the scope is said once in the whole status issue" test "$(scopelines "$tmp/body-on")" = 1
ok "S20-AC-7: a scope with issues does not say that every start is held" sh -c "! grep -qi 'every start is held' '$tmp/body-on'"
mk hold hold; usagejson "$root/state/usage.json"; body hold
section "$tmp/body-hold" >"$tmp/sec-hold"
ok "S20-AC-7: a hold setting: one SCHED_SCOPE_ISSUES line saying every start is held" sh -c "[ \"\$(grep -c SCHED_SCOPE_ISSUES '$tmp/sec-hold')\" = 1 ] && grep SCHED_SCOPE_ISSUES '$tmp/sec-hold' | grep -qi 'every start is held'"
ok "S20-AC-7: a hold setting: the rest of the Usage section is unchanged" only_adds "$tmp/sec-hold"
mk nousage 'scope 319'; body nousage
ok "S20-AC-7: with no usage readings the status issue still names the scope and its issue" sh -c "grep SCHED_SCOPE_ISSUES '$tmp/body-nousage' | grep -qE '#319([^0-9]|$)'"

echo "== S20-AC-7: a held unit's start clause (--clause, as status.sh runs it)"
mk clause 'scope 41'
usagejson "$root/state/usage.json"
for n in T01 T02 T05 T06 T07; do answered "$n"; done
echo 41 >"$st/node/T05/issue"   # T05 has no Resolves line: #41 is its Build issue, listed but out
echo 41 >"$st/node/T07/issue"   # T07 resolves #47: the recorded issue does not make it #41's
printf '9 spec/triage-42-x aaa true MERGEABLE\n8 spec/triage-41-x bbb true MERGEABLE\n' >"$st/open-prs.tsv"
mkdir -p "$st/pr/9" "$st/pr/8" "$st/adopt/scaffold" "$st/issue/42" "$st/issue/41"
echo 44 >"$st/adopt/scaffold/issue"
cp -R "$tmp/c-clause" "$tmp/c-noscope"
rm "$tmp/c-noscope/state/repo/scope"
# held_is <key> <why>
held_is() { got=$(clause "$1"); if [ "$got" = "$held" ]; then pass "S20-AC-7: $2: the clause of $1 is '$held'"; else fail "S20-AC-7: $2: the clause of $1 is '$got', want '$held'"; fi; }
# same <key> <why>: the in-scope unit's clause is the one with no scope
same() {
	got=$(clause "$1"); keep=$st; st=$tmp/c-noscope/state/repo; want=$(clause "$1"); st=$keep
	if [ -n "$got" ] && [ "$got" = "$want" ]; then pass "S20-AC-7: $2: the clause of $1 is as with no scope"; else fail "S20-AC-7: $2: the clause of $1 is '$got', with no scope '$want'"; fi
}
held_is T06 "a node resolving an unlisted issue"
held_is T01 "a node with no Resolves line and no issue"
held_is T05 "a node whose listed issue is only its Build issue"
held_is T07 "a node resolving an unlisted issue, whatever issue is recorded"
held_is '#42' "an unlisted triage"
held_is 'PR #9' "a spec PR of an unlisted issue"
held_is adopt/scaffold "an adoption of an unlisted issue"
same T02 "a node resolving a listed issue"
same '#41' "a listed triage"
same 'PR #8' "a spec PR of a listed issue"
echo 41 >"$st/adopt/scaffold/issue"; echo 41 >"$tmp/c-noscope/state/repo/adopt/scaffold/issue"
same adopt/scaffold "an adoption of a listed issue"
echo 'scope 43' >"$st/scope"
held_is T03 "only the first Resolves issue is the home (#42, #43 with #43 listed)"
echo hold >"$st/scope"
held_is T02 "a hold setting holds every unit"
held_is '#41' "a hold setting holds every triage"
echo 'scope 41' >"$st/scope"
usagejson "$root/state/usage.json" true "5-hour window rejected"
got=$(clause T06)
case $got in *"$held"*) pass "S20-AC-7: while the throttle holds too, a held unit's clause still says '$held'" ;; *) fail "S20-AC-7: throttle and scope: the clause of T06 is '$got'" ;; esac

echo "== S20-AC-7: the milestones and Waiting on you"
mk units 'scope 41 50'
usagejson "$root/state/usage.json"
printf '{"issues": [{"number": 42, "labelled": true}, {"number": 41, "labelled": true}]}\n' >"$st/issues.json"
merged_spec T06 77
merged_spec T09 78
answered T07
answered T02
body units
waitsec "$tmp/body-units" >"$tmp/wait-units"
ok "S20-AC-7: a held queued triage's milestone: 'The triage is queued: $held.'" test "$(ucount 42 "The triage is queued: $held\\.")" = 1
ok "S20-AC-7: it is posted once, on the queued stage" test "$(ucount 42 '\A\*\*Stage:\*\* queued for triage')" = 1
ok "S20-AC-7: a listed queued triage gets its milestone without the scope's clause" sh -c "[ '$(ucount 41 '\A\*\*Stage:\*\* queued for triage')' = 1 ] && [ '$(ucount 41 'work scope')' = 0 ]"
ok "S20-AC-7: a held node's spec-merged milestone: 'spec PR #77 merged; $held'" test "$(ucount 46 "spec PR #77 merged; $held")" = 1
ok "S20-AC-7: a listed node's spec-merged milestone has no scope clause" sh -c "[ '$(ucount 50 'spec PR #78 merged; ')' = 1 ] && [ '$(ucount 50 'work scope')' = 0 ]"
ok "S20-AC-7: setup: a listed node's answered question is under Waiting on you as before" grep -q '^- T02: ' "$tmp/wait-units"
ok "S20-AC-7: a held node with an answered question is not under Waiting on you" sh -c "! grep -q 'T07' '$tmp/wait-units'"
ok "S20-AC-7: a held node with a merged spec PR is not under Waiting on you" sh -c "! grep -q 'T06' '$tmp/wait-units'"
ok "S20-AC-7: a held queued triage is not under Waiting on you" sh -c "! grep -q '#42' '$tmp/wait-units'"
ok "S20-AC-7: no held unit is listed as FAILED, and none is given a FAILED file" sh -c "! grep -q 'FAILED' '$tmp/body-units' && [ -z \"\$(find '$st' -name FAILED)\" ] && [ '$(ucount 46 'FAILED')$(ucount 47 'FAILED')$(ucount 42 'FAILED')' = 000 ]"
mk holdunits hold
usagejson "$root/state/usage.json"
printf '{"issues": [{"number": 45, "labelled": true}]}\n' >"$st/issues.json"
merged_spec T08 79
run
ok "S20-AC-7: a hold setting: the queued triage waits for the work scope" test "$(ucount 45 "The triage is queued: $held\\.")" = 1
ok "S20-AC-7: a hold setting: the spec-merged node waits for the work scope" test "$(ucount 48 "spec PR #79 merged; $held")" = 1

echo "== S20-AC-7 (owner approval 3): a spec PR on a branch naming no issue, and the adoption's PRs"
# 11 (spec/misc) and 13 (a feedback unit, its branch only in FEEDBACK.md) have a waiting node resolving #41 (T02); 12's
# (T06) resolves #46; 14 has none; 15 is spec/adopt-plan, the adoption's issue.
mk prs 'scope 41'
usagejson "$root/state/usage.json"
for n in T02:11 T06:12 T09:13; do unit "${n%:*}"; echo "${n#*:}" >"$st/node/${n%:*}/WAITING-PR"; done
echo 'scope 41 50' >"$st/scope"
printf '%s bbb true MERGEABLE\n' '11 spec/misc' '12 spec/other' '14 spec/none' '15 spec/adopt-plan' >"$st/open-prs.tsv"
mkdir -p "$st/pr/11" "$st/pr/12" "$st/pr/13" "$st/pr/14" "$st/pr/15" "$st/adopt/scaffold"
printf 'PR: 13\nBranch: spec/fb\nkind: conversation\nbody: x\n' >"$st/pr/13/FEEDBACK.md"
echo 41 >"$st/adopt/scaffold/issue"
cp -R "$root" "$tmp/c-prsnone"
rm "$tmp/c-prsnone/state/repo/scope"
prsame() {
	got=$(clause "$1"); keep=$st; st=$tmp/c-prsnone/state/repo; want=$(clause "$1"); st=$keep
	if [ -n "$got" ] && [ "$got" = "$want" ]; then pass "S20-AC-7: $2: the clause of $1 is as with no scope"; else fail "S20-AC-7: $2: the clause of $1 is '$got', with no scope '$want'"; fi
}
prsame 'PR #11' "a spec PR whose waiting node's issue is listed"
prsame 'PR #13' "a feedback unit whose waiting node's issue is listed"
prsame 'PR #15' "an adoption PR whose adoption issue is listed"
held_is 'PR #12' "a spec PR whose waiting node's issue is not listed"
held_is 'PR #14' "a spec PR with no node waiting on it"
echo 44 >"$st/adopt/scaffold/issue"
held_is 'PR #15' "an adoption PR whose adoption issue is not listed"
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi

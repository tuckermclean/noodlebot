#!/bin/bash
# Tests scheduler/status.sh: the terse status shows the work scope (S20-AC-7), and the loop records the setting it reads.
#   sh scheduler/status-s20.test.sh   (make test)
# Interface these cases pin (the one report-s20.test.sh's header states):
#   - the loop writes its effective setting to <root>/state/<name>/scope, one line as `scope.py parse` prints it
#     ("scope <n> <n> ..." or "hold"), and removes the file when it starts with SCHED_SCOPE_ISSUES unset.
#   - status.sh, run by hand outside the loop's environment, reads that file: one line starting "scope:" naming each
#     issue as #<n>, or saying "every start is held"; with no file its output is exactly as before. A held answered
#     unit's line keeps its form, with "waits for the work scope" as the clause.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S20_)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s20.sh"

# ---- status.sh over a hand-made state (TZ=UTC: it prints the windows' resets in local time) ----
sc=$S20/screen
snb=$sc/nb root=$sc/root
mkdir -p "$snb/scheduler/harnesses" "$snb/scheduler/forges" "$sc/bin" "$root/state/proj" "$root/repos"
cp_scheduler "$snb/scheduler"
cp "$src"/harnesses/*.py "$snb/scheduler/harnesses/"
cp "$src"/forges/*.py "$snb/scheduler/forges/"
printf '#!/bin/sh\necho "[]"\nexit 0\n' >"$sc/bin/gh"
chmod +x "$sc/bin/gh"
printf '{"updated": 1800000000, "windows": {"five_hour": {"utilization": 0.62, "resetsAt": 1800000000, "status": "allowed"}, "seven_day": {"utilization": 0.4, "resetsAt": 1800500000, "status": "allowed"}}, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": false, "reason": "", "summary": "x", "limits": {"five_hour": 0.9}}\n' >"$root/state/usage.json"
screen() {
	env -u GH_TOKEN -u SCHED_SCOPE_ISSUES TZ=UTC PATH="$sc/bin:$PATH" NOODLEBOT_DATA="$root" \
		bash "$snb/scheduler/status.sh" o/proj 2>&1 | sed '1d' | sed "s|$snb|\$NB|g" >"$sc/screen-$1"
}
# today's screen, without its clock line ("last change:" ends in a space)
printf '%s\n' 'loop:    NOT running; start with: tmux new -d -s sched-proj $NB/scheduler/loop.sh o/proj' 'last GitHub check: never' \
	'usage:   5-hour 62% (resets Fri 08:00), projected 50%, 7-day 40% (resets Thu 02:53); throttle open' 'last change: ' \
	'sessions: none running (last started: )' '-- waiting on you:' '   nothing' '-- open PRs:' '[]' >"$sc/base"
same_but_scope() { grep -v '^scope:' "$sc/screen-$1" | cmp -s - "$sc/base"; }
one_scope() { [ "$(grep -c '^scope:' "$sc/screen-$1")" = 1 ]; }
sline() { grep '^scope:' "$sc/screen-$1" | grep -qE -- "$2"; }

NOODLEBOT_NOW=2027-01-10T12:00:00; export NOODLEBOT_NOW   # S57: the clock, before the fixed usage.json's resets (from 2027-01-15): a window past its reset shows no reading
screen none
echo 'scope 319 42' >"$root/state/proj/scope"; screen on
echo hold >"$root/state/proj/scope"; screen hold
ok "S20-AC-7 (unchanged): with no scope file the screen is today's, line for line" cmp -s "$sc/screen-none" "$sc/base"
ok "S20-AC-7: with a scope there is one 'scope:' line" one_scope on
ok "S20-AC-7: it names #319" sline on '#319([^0-9]|$)'
ok "S20-AC-7: it names #42" sline on '#42([^0-9]|$)'
ok "S20-AC-7: the rest of the screen is today's" same_but_scope on
ok "S20-AC-7: a hold setting: one 'scope:' line saying every start is held" sline hold '[Ee]very start is held'
ok "S20-AC-7: a hold setting: the rest of the screen is today's" same_but_scope hold

# an answered node: H06 resolves #46
git init -q -b main "$root/repos/proj"
mkdir -p "$root/repos/proj/nodes" "$root/state/proj/node/H06"
printf '# H06 - h\n\n**Resolves:** #46\n' >"$root/repos/proj/nodes/H06-h.md"
git -C "$root/repos/proj" add nodes && git -C "$root/repos/proj" -c user.name=t -c user.email=t@t commit -q -m specs &&
	git -C "$root/repos/proj" update-ref refs/remotes/origin/main HEAD
printf 'nodes:\n  - {id: H06, name: h, deps: []}\n' >"$root/state/proj/graph.yaml"
echo 'Q1: which?' >"$root/state/proj/node/H06/QUESTION.md"
echo this >"$root/state/proj/node/H06/ANSWER.md"
echo 'scope 41' >"$root/state/proj/scope"; screen held
echo 'scope 46' >"$root/state/proj/scope"; screen listed
rm "$root/state/proj/scope"; screen answered
ok "S20-AC-7: an answered node the scope holds: 'H06 answered: waits for the work scope'" grep -qx '   H06 answered: waits for the work scope' "$sc/screen-held"
ok "S20-AC-7: it is not shown as FAILED" sh -c "! grep -q FAILED '$sc/screen-held'"
ok "S20-AC-7: a listed answered node's line is the one with no scope" test "$(grep 'H06 answered' "$sc/screen-listed")" = "$(grep 'H06 answered' "$sc/screen-answered")"
ok "S20-AC-7 (unchanged): with no scope file the answered node's line does not speak of the scope" sh -c "grep -q 'H06 answered: ' '$sc/screen-answered' && ! grep -qi scope '$sc/screen-answered'"

unset NOODLEBOT_NOW   # S57: the loops below run on the real clock
# ---- the real loop writes and removes the file ----
for t in w e u; do s20new "$t"; s20repo "$t" "I01:500"; done
mkdir -p "$(s20state u)"
echo 'scope 7' >"$(s20state u)/scope"   # left by an earlier loop that had a setting
s20loop w 'SCHED_SCOPE_ISSUES=#319, 42 junk'
wpid=${pids[${#pids[@]} - 1]}
s20loop e SCHED_SCOPE_ISSUES=
s20loop u
has_scope() { [ "$(cat "$(s20state "$1")/scope" 2>/dev/null)" = "$2" ]; }
ticked() { [ -s "$(s20state "$1")/heartbeat" ]; }
DL=$(($(date +%s) + 12))
dl() { local left=$((DL - $(date +%s))); [ "$left" -ge 0 ] || left=0; wait_until "$left" "$@"; }
ok "S20-AC-7: setup: the three loops tick" wait_until 20 eval 'ticked w && ticked e && ticked u'
ok "S20-AC-7: the loop records its effective setting: 'scope 319 42'" dl has_scope w 'scope 319 42'
ok "S20-AC-7: a loop with an empty setting records 'hold'" dl has_scope e hold
ok "S20-AC-7: a loop with the setting unset removes an earlier loop's file" dl test ! -e "$(s20state u)/scope"
env -u SCHED_SCOPE_ISSUES -u NOODLEBOT_FORGE NOODLEBOT_DATA="$S20/w/data" PATH="$S20/w/bin:$PATH" \
	bash "$S20/w/nb/scheduler/status.sh" "fake:$S20/w/forge" >"$sc/screen-live" 2>&1
ok "S20-AC-7: status.sh run by hand on that loop's runtime shows its scope (#319, #42)" sh -c "grep '^scope:' '$sc/screen-live' | grep -E '#319([^0-9]|$)' | grep -qE '#42([^0-9]|$)'"
kill "$wpid" 2>/dev/null
wait "$wpid" 2>/dev/null
ok "S20-AC-7: setup: the scoped loop is stopped" wait_until 10 flock -n "$(s20state w)/loop.lock" true
echo 'scope 319 42' >"$(s20state w)/scope"
s20loop w
DL=$(($(date +%s) + 8))
ok "S20-AC-7: restarted with the setting unset, the loop removes the file" dl test ! -e "$(s20state w)/scope"
loop_end

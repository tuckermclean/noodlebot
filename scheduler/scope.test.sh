#!/bin/sh
# Tests scheduler/scope.py and scheduler/issues.py's scope filter (S20 slice 1: S20-AC-1, S20-AC-2, S20-AC-4, S20-AC-6).
#
# The interface these tests pin (the implementer builds it):
#
#   python3 -I scheduler/scope.py parse [--value VALUE]
#     --value absent: the setting is unset and "unset" is printed; only unset means no scope.
#     Otherwise VALUE is the raw SCHED_SCOPE_ISSUES: comma- or space-separated positive numbers, each with an
#     optional '#'. With at least one valid number it prints "scope <n> <n> ..." (the numbers in the order given);
#     with no valid number it prints "hold". A malformed token is ignored when a valid number remains and, like a
#     hold, gets one line on stderr naming SCHED_SCOPE_ISSUES.
#
#   python3 -I scheduler/scope.py home --kind KIND [flags] --clone DIR --state DIR
#     prints the unit's U01 home issue number, or nothing when it has none. KIND and its flags:
#       triage   --issue N                  the issue
#       node     --node ID                  the first **Resolves:** issue on origin/main, else the recorded Build
#                                           issue in state/node/ID/issue, else none
#       spec-pr  --branch BR [--node ID]    the spec/triage-<N>-* issue, else the node's home, else none
#       node-pr  --node ID                  the node's home
#       feedback --branch BR [--node ID]    a node feedback PR -> the node's home; a spec PR -> the branch's
#       adopt                               state/adopt/scaffold/issue
#       review   --pr N --branch BR         the PR's unit's home: a node/<ID>-* PR -> the node's, a
#                                           spec/triage-<N>-* PR -> N, else none
#
#   python3 -I scheduler/scope.py decide --value VALUE --kind KIND [same flags]
#     prints "in" when the unit's home issue is one of VALUE's numbers, "out" otherwise. A node whose home is its
#     Build issue (no **Resolves:** line) and a unit with no home are always out; VALUE with no valid number
#     ("hold") is out for every unit.
#
#   scheduler/issues.py next ... --scope VALUE
#     VALUE is the raw SCHED_SCOPE_ISSUES; the loop passes the option only when the variable is set, so an absent
#     option is today's path. The present option is fail-closed per the parse rules above. next skips an
#     out-of-scope issue, which stays open and labelled for a later scope, and still writes issues.json as today.
#
#   sh scheduler/scope.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

work=$tmp/S20
mkdir -p "$work/bin" "$work/clone/nodes"
state=$work/state
mkdir -p "$state/node/S01" "$state/node/S03" "$state/adopt/scaffold"
printf '999\n' >"$state/node/S01/issue"          # recorded, but the Resolves line on origin/main wins
printf '700\n' >"$state/node/S03/issue"          # the recorded Build issue of a node with no Resolves line
printf '322\n' >"$state/adopt/scaffold/issue"
clone=$work/clone
mkspec() { # <ID> <name> <Resolves text or empty>
	{
		printf '# %s - %s\n\n| Track | Deps | Unlocks | Size |\n|---|---|---|---|\n| now | none | none | S |\n\n**Owns:** nothing\n' "$1" "$2"
		if [ -n "$3" ]; then printf '**Resolves:** %s\n' "$3"; fi
		printf '\n## Purpose\nx\n'
	} >"$clone/nodes/$1-$2.md"
}
mkspec S01 alpha '#319, #320'
mkspec S02 beta '#320'
mkspec S03 gamma ''
git -C "$clone" init -q -b main && git -C "$clone" add nodes &&
	git -C "$clone" -c user.name=t -c user.email=t@t commit -q -m specs &&
	git -C "$clone" update-ref refs/remotes/origin/main HEAD

# sc <scope.py args>: stdout to $work/out, stderr to $work/err, exit status to $rc.
sc() { python3 -I "$src/scope.py" "$@" >"$work/out" 2>"$work/err"; rc=$?; }
# eq <name> <expected>: the last sc call exited 0 and printed exactly <expected>.
eq() {
	if [ "$rc" -eq 0 ] && [ "$(cat "$work/out")" = "$2" ]; then pass "$1"; else fail "$1"; fi
}
# clean <name>: the last sc call exited 0 and wrote nothing on stderr.
clean() { if [ "$rc" -eq 0 ] && [ ! -s "$work/err" ]; then pass "$1"; else fail "$1"; fi; }
# warn1 <name>: the last sc call exited 0 with exactly one stderr line naming SCHED_SCOPE_ISSUES.
warn1() {
	if [ "$rc" -eq 0 ] && [ "$(wc -l <"$work/err")" -eq 1 ] && grep -q SCHED_SCOPE_ISSUES "$work/err"; then
		pass "$1"
	else
		fail "$1"
	fi
}

# --- S20-AC-1: the allowlist parses a comma- or space-separated list of positive numbers with optional '#' ---
sc parse
eq "S20-AC-1: unset (no --value) is no scope" unset
clean "S20-AC-1: unset parses silently"
sc parse --value '319,320'
eq "S20-AC-1: a comma-separated list parses to its numbers" 'scope 319 320'
clean "S20-AC-1: a valid comma-separated list prints no warning"
sc parse --value '319 320'
eq "S20-AC-1: a space-separated list parses to its numbers" 'scope 319 320'
clean "S20-AC-1: a valid space-separated list prints no warning"
sc parse --value '#319 #320'
eq "S20-AC-1: '#' before each number is optional" 'scope 319 320'
clean "S20-AC-1: a valid list with '#' prints no warning"
sc parse --value ' #319, 320 '
eq "S20-AC-1: commas, spaces and surrounding blanks mix" 'scope 319 320'
clean "S20-AC-1: a mixed valid list prints no warning"
sc parse --value ''
eq "S20-AC-1: a setting present but empty holds every start" hold
warn1 "S20-AC-1: a setting present but empty says so in one line naming SCHED_SCOPE_ISSUES"
sc parse --value '   '
eq "S20-AC-1: a whitespace-only setting holds every start" hold
warn1 "S20-AC-1: a whitespace-only setting says so in one line naming SCHED_SCOPE_ISSUES"
sc parse --value 'abc'
eq "S20-AC-1: a malformed setting with no valid number holds every start" hold
warn1 "S20-AC-1: a malformed setting with no valid number says so in one line naming SCHED_SCOPE_ISSUES"
sc parse --value '0'
eq "S20-AC-1: zero is not a positive number: it alone holds every start" hold
warn1 "S20-AC-1: zero alone says so in one line naming SCHED_SCOPE_ISSUES"
sc parse --value 'abc 0'
eq "S20-AC-1: several malformed tokens with no valid number hold every start" hold
warn1 "S20-AC-1: several malformed tokens with no valid number say so in one line naming SCHED_SCOPE_ISSUES"
sc parse --value '319,abc'
eq "S20-AC-1: a malformed token is ignored when a valid number remains" 'scope 319'
warn1 "S20-AC-1: an ignored malformed token says so in one line naming SCHED_SCOPE_ISSUES"
sc parse --value '319 0'
eq "S20-AC-1: zero is ignored when a valid number remains" 'scope 319'
warn1 "S20-AC-1: an ignored zero says so in one line naming SCHED_SCOPE_ISSUES"
sc parse --value '#319,abc'
eq "S20-AC-1: the valid '#' number remains when a malformed token is ignored" 'scope 319'
warn1 "S20-AC-1: the ignored token after a '#' number says so in one line naming SCHED_SCOPE_ISSUES"

# --- S20-AC-2: a unit's U01 home issue ---
sc home --kind triage --issue 319 --clone "$clone" --state "$state"
eq "S20-AC-2: a triage's home issue is its issue" 319
sc home --kind node --node S01 --clone "$clone" --state "$state"
eq "S20-AC-2: a node's home issue is the first issue on its spec's Resolves line (not the recorded 999 or #320)" 319
sc home --kind node --node S02 --clone "$clone" --state "$state"
eq "S20-AC-2: a node with one Resolves issue uses it" 320
sc home --kind spec-pr --branch spec/triage-320-x --clone "$clone" --state "$state"
eq "S20-AC-2: a spec PR's home issue is its spec/triage-<N>-* branch's issue" 320
sc home --kind spec-pr --branch spec/misc --node S02 --clone "$clone" --state "$state"
eq "S20-AC-2: a spec PR whose branch names no issue uses its node's home" 320
sc home --kind node-pr --node S01 --clone "$clone" --state "$state"
eq "S20-AC-2: a node PR's home issue is its node's" 319
sc home --kind feedback --node S01 --clone "$clone" --state "$state"
eq "S20-AC-2: a node feedback PR's home issue is its unit's (the node's)" 319
sc home --kind feedback --branch spec/triage-320-y --clone "$clone" --state "$state"
eq "S20-AC-2: a spec feedback PR's home issue is its branch's unit's" 320
sc home --kind adopt --clone "$clone" --state "$state"
eq "S20-AC-2: an adoption unit's home issue is the scaffold's issue" 322
sc home --kind node --node S03 --clone "$clone" --state "$state"
eq "S20-AC-2: a node with no Resolves line gets its recorded Build issue as home" 700
sc home --kind node --node Z99 --clone "$clone" --state "$state"
eq "S20-AC-2: a node with no Resolves line and no recorded Build issue has no home" ''
sc home --kind spec-pr --branch spec/misc --clone "$clone" --state "$state"
eq "S20-AC-2: a unit with no home issue has none" ''

sc decide --value 319 --kind triage --issue 319 --clone "$clone" --state "$state"
eq "S20-AC-2: a triage whose issue is in the allowlist is in scope" in
sc decide --value 320 --kind triage --issue 319 --clone "$clone" --state "$state"
eq "S20-AC-2: a triage whose issue is not in the allowlist is out of scope" out
sc decide --value 319 --kind node --node S01 --clone "$clone" --state "$state"
eq "S20-AC-2: a node whose first Resolves issue is in the allowlist is in scope" in
sc decide --value 320 --kind node --node S01 --clone "$clone" --state "$state"
eq "S20-AC-2: a node whose first Resolves issue is not in the allowlist is out of scope" out
sc decide --value '#320' --kind spec-pr --branch spec/triage-320-x --clone "$clone" --state "$state"
eq "S20-AC-2: a spec PR whose branch's issue is in the allowlist is in scope" in
sc decide --value 319 --kind spec-pr --branch spec/triage-320-x --clone "$clone" --state "$state"
eq "S20-AC-2: a spec PR whose branch's issue is not in the allowlist is out of scope" out
sc decide --value 319 --kind node-pr --node S01 --clone "$clone" --state "$state"
eq "S20-AC-2: a node PR follows its node's decision" in
sc decide --value 319 --kind feedback --node S01 --clone "$clone" --state "$state"
eq "S20-AC-2: a node feedback PR follows its unit's decision" in
sc decide --value 320 --kind feedback --branch spec/triage-320-y --clone "$clone" --state "$state"
eq "S20-AC-2: a spec feedback PR follows its unit's decision" in
sc decide --value 322 --kind adopt --clone "$clone" --state "$state"
eq "S20-AC-2: an adoption unit whose issue is in the allowlist is in scope" in
sc decide --value 319 --kind adopt --clone "$clone" --state "$state"
eq "S20-AC-2: an adoption unit whose issue is not in the allowlist is out of scope" out
sc decide --value 700 --kind node --node S03 --clone "$clone" --state "$state"
eq "S20-AC-2: a node whose home is its Build issue is out of scope even when the Build issue is listed" out
sc decide --value 319 --kind spec-pr --branch spec/misc --clone "$clone" --state "$state"
eq "S20-AC-2: a unit with no home issue is out of scope" out
sc decide --value '' --kind triage --issue 319 --clone "$clone" --state "$state"
eq "S20-AC-1: a setting present but empty holds even an issue that would be in scope" out
sc decide --value '   ' --kind triage --issue 319 --clone "$clone" --state "$state"
eq "S20-AC-1: a whitespace-only setting holds every unit" out
sc decide --value 'abc' --kind node --node S01 --clone "$clone" --state "$state"
eq "S20-AC-1: a setting with no valid number holds every unit" out
sc decide --value '#319' --kind triage --issue 319 --clone "$clone" --state "$state"
eq "S20-AC-1: the '#' form decides like the plain number" in

# --- S20-AC-3 (fail closed, not sticky): git itself failing is an error, not "no home"; a missing spec is not ---
mkdir -p "$work/norepo"
# errs <name>: the last sc call exited non-zero and printed no decision.
errs() { if [ "$rc" -ne 0 ] && [ ! -s "$work/out" ]; then pass "$1"; else fail "$1"; fi; }
sc home --kind node --node S01 --clone "$work/norepo" --state "$state"
errs "S20-AC-3: home of a node exits non-zero when git fails (the clone is not a repository), not its recorded Build issue"
sc decide --value 319 --kind node --node S01 --clone "$work/norepo" --state "$state"
errs "S20-AC-3: decide for a node exits non-zero when git fails, not out"
sc decide --value 319 --kind node-pr --node S02 --clone "$work/norepo" --state "$state"
errs "S20-AC-3: decide for a node PR exits non-zero when git fails, not out"
sc decide --value 319 --kind node --node Z99 --clone "$clone" --state "$state"
eq "S20-AC-3: decide for a node with no spec on origin/main (git works) stays exit 0 and out" out
sc home --kind node --node Z99 --clone "$clone" --state "$state"
clean "S20-AC-3: home of a node with no spec on origin/main stays exit 0 and silent"

# --- S20-AC-6: a review unit maps like its PR's unit ---
sc home --kind review --pr 12 --branch node/S01-fix --clone "$clone" --state "$state"
eq "S20-AC-6: a review of a node PR gets the node's home issue" 319
sc decide --value 319 --kind review --pr 12 --branch node/S01-fix --clone "$clone" --state "$state"
eq "S20-AC-6: a review of a node PR whose home is in the allowlist is in scope" in
sc decide --value 320 --kind review --pr 12 --branch node/S01-fix --clone "$clone" --state "$state"
eq "S20-AC-6: a review of a node PR whose home is not in the allowlist is out of scope" out
sc home --kind review --pr 13 --branch spec/triage-320-y --clone "$clone" --state "$state"
eq "S20-AC-6: a review of a spec PR gets its branch's home issue" 320
sc decide --value 320 --kind review --pr 13 --branch spec/triage-320-y --clone "$clone" --state "$state"
eq "S20-AC-6: a review of a spec PR whose home is in the allowlist is in scope" in
sc decide --value 319 --kind review --pr 13 --branch spec/triage-320-y --clone "$clone" --state "$state"
eq "S20-AC-6: a review of a spec PR whose home is not in the allowlist is out of scope" out
sc home --kind review --pr 14 --branch spec/misc --clone "$clone" --state "$state"
eq "S20-AC-6: a review of a PR whose branch names no issue has no home" ''
sc decide --value 319 --kind review --pr 14 --branch spec/misc --clone "$clone" --state "$state"
eq "S20-AC-6: a review of a PR whose branch names no issue is out of scope" out

# --- S20-AC-4: issues.py next takes the allowlist and skips out-of-scope candidates (a fake `gh`, as issues.test.sh) ---
ghdb=$work/gh.json
cat >"$ghdb" <<'EOF'
{"issues": [{"number": 10, "title": "Older out of scope", "state": "open", "labels": ["noodlebot"]},
            {"number": 11, "title": "In scope", "state": "open", "labels": ["noodlebot"]}],
 "events": {"10": [{"event": "labeled", "label": {"name": "noodlebot"}, "actor": {"login": "owner"}}],
            "11": [{"event": "labeled", "label": {"name": "noodlebot"}, "actor": {"login": "owner"}}]},
 "calls": []}
EOF
cat >"$work/bin/gh" <<EOF
#!/usr/bin/env python3
import json, re, sys
db = json.load(open("$ghdb"))
method, path = sys.argv[3], sys.argv[4]
body = json.load(sys.stdin) if "--input" in sys.argv else None
db["calls"].append("%s %s" % (method, path.split("?")[0]))
if method == "GET" and "/issues?labels=noodlebot" in path:
    out = db["issues"]
elif method == "GET" and re.search(r"/issues/\d+/events", path):
    out = db["events"][path.split("/")[-2]]
else:
    print("unexpected", method, path, file=sys.stderr); sys.exit(1)
json.dump(db, open("$ghdb", "w"))
print(json.dumps(out))
EOF
chmod +x "$work/bin/gh"
export PATH=$work/bin:$PATH
iss=$work/state-issues
mkdir -p "$iss"
nextrun() { python3 -I "$src/issues.py" next --repo owner/repo --state "$iss" "$@" >"$work/iout" 2>"$work/ierr"; irc=$?; }

nextrun
ok "S20-AC-4: with no --scope (the setting unset) next keeps today's answer: the older issue 10" test "$(cat "$work/iout")" = 10 -a "$irc" = 0
nextrun --scope 11
ok "S20-AC-4: with --scope 11 next returns the in-scope issue 11, skipping the older out-of-scope issue 10" test "$(cat "$work/iout")" = 11 -a "$irc" = 0
ok "S20-AC-4: the skipped issue 10 stays open and labelled noodlebot for a later scope" python3 -I -c "
import json, sys
db = json.load(open('$ghdb'))
i = next(x for x in db['issues'] if x['number'] == 10)
sys.exit(0 if i['state'] == 'open' and 'noodlebot' in i['labels'] else 1)"
nextrun --scope 10
ok "S20-AC-4: a later scope of 10 returns the issue that stayed queued" test "$(cat "$work/iout")" = 10 -a "$irc" = 0
nextrun --scope ''
ok "S20-AC-4: --scope '' (present but empty) holds every candidate: next prints nothing" test -z "$(cat "$work/iout")" -a "$irc" = 0
nextrun --scope '   '
ok "S20-AC-4: --scope '   ' (whitespace-only) holds every candidate" test -z "$(cat "$work/iout")" -a "$irc" = 0
nextrun --scope 'abc'
ok "S20-AC-4: --scope abc (no valid number) holds every candidate" test -z "$(cat "$work/iout")" -a "$irc" = 0
nextrun --scope '0'
ok "S20-AC-4: --scope 0 (not a positive number) holds every candidate" test -z "$(cat "$work/iout")" -a "$irc" = 0
nextrun --scope '11,abc'
ok "S20-AC-4: --scope with a valid number and a malformed token uses the valid number" test "$(cat "$work/iout")" = 11 -a "$irc" = 0
nextrun --scope '#11'
ok "S20-AC-4: --scope accepts the '#' form" test "$(cat "$work/iout")" = 11 -a "$irc" = 0
nextrun --scope '11 99'
ok "S20-AC-4: --scope accepts a space-separated list and skips the unlisted issue" test "$(cat "$work/iout")" = 11 -a "$irc" = 0
nextrun --scope '99'
ok "S20-AC-4: --scope with only out-of-scope issues prints nothing" test -z "$(cat "$work/iout")" -a "$irc" = 0
# a fresh state: the issues.json checked next is written by the scope call itself, not by an earlier one
iss=$work/state-issues-cache
mkdir -p "$iss"
nextrun --scope '99'
ok "S20-AC-4: next with --scope still writes issues.json as today, listing every open issue it read" python3 -I -c "
import json, sys
d = json.load(open('$iss/issues.json'))
want = [(10, 'Older out of scope', True), (11, 'In scope', True)]
sys.exit(0 if [(i['number'], i['title'], i['labelled']) for i in d['issues']] == want else 1)"
iss=$work/state-issues-cache-empty
mkdir -p "$iss"
nextrun --scope ''
ok "S20-AC-4: --scope '' (fail closed) still writes issues.json as today" python3 -I -c "
import json, sys
d = json.load(open('$iss/issues.json'))
sys.exit(0 if [i['number'] for i in d['issues']] == [10, 11] else 1)"
iss=$work/state-issues
nextrun
ok "S20-AC-4: with no --scope again, today's next still answers the older issue 10" test "$(cat "$work/iout")" = 10 -a "$irc" = 0

# --- S20-AC-2 (owner approval 3): a spec PR whose branch names no issue, and the adoption's PRs ---
# The interface: `home`/`decide` of kind spec-pr, feedback and review take the PR's number as --pr N (with --branch BR).
# A spec/triage-<N>-* branch still names N. A spec/adopt or spec/adopt-* branch uses state/adopt/scaffold/issue. Any
# other spec branch uses the home of the node waiting on the PR: the state/node/<ID>/WAITING-PR that holds N (the number
# alone), resolved as that node's own home (its Build issue stays out). With neither, no home.
ws=$work/state-wait
mkdir -p "$ws/node/S01" "$ws/node/S02" "$ws/node/S03" "$ws/adopt/scaffold"
printf '5\n' >"$ws/node/S01/WAITING-PR"
printf '51\n' >"$ws/node/S02/WAITING-PR"
printf '53\n' >"$ws/node/S03/WAITING-PR"
printf '700\n' >"$ws/node/S03/issue"
printf '322\n' >"$ws/adopt/scaffold/issue"
# pr <home|decide> <kind> <branch> <pr> [more flags]
pr() { c=$1 k=$2 b=$3 n=$4; shift 4; sc "$c" --kind "$k" --branch "$b" --pr "$n" --clone "$clone" --state "$ws" "$@"; }
for k in spec-pr feedback review; do
	pr home "$k" spec/misc 51
	eq "S20-AC-2: $k: a branch naming no issue gets the home of the node whose WAITING-PR holds the PR number" 320
	pr decide "$k" spec/misc 51 --value 320
	eq "S20-AC-2: $k: it is in scope when the waiting node's issue is listed" in
	pr decide "$k" spec/misc 51 --value 319
	eq "S20-AC-2 (control): $k: it is out of scope when the waiting node's issue is not listed" out
	pr home "$k" spec/misc 99
	eq "S20-AC-2 (control): $k: with no node waiting on the PR it has no home" ''
	for br in spec/adopt spec/adopt-plan; do
		pr home "$k" "$br" 60
		eq "S20-AC-2: $k: a $br PR's home is the adoption's issue" 322
		pr decide "$k" "$br" 60 --value 322
		eq "S20-AC-2: $k: a $br PR is in scope when the adoption's issue is listed" in
		pr decide "$k" "$br" 60 --value 319
		eq "S20-AC-2 (control): $k: a $br PR is out of scope when the adoption's issue is not listed" out
	done
	pr home "$k" spec/triage-319-x 51
	eq "S20-AC-2 (control): $k: a spec/triage-<N>-* branch keeps its own issue, whichever node waits on the PR" 319
done
pr home spec-pr spec/misc 5
eq "S20-AC-2: PR #5 is the node waiting on 5, not the one waiting on 51" 319
pr home spec-pr spec/misc 1
eq "S20-AC-2 (control): a PR number that is only part of a recorded one matches no node" ''
pr home spec-pr spec/adopt 51
eq "S20-AC-2: an adoption PR uses the adoption's issue, not a node's" 322
pr home spec-pr spec/misc 53
eq "S20-AC-2: a waiting node with no Resolves line gives its Build issue as home" 700
pr decide spec-pr spec/misc 53 --value 700
eq "S20-AC-2 (control): and that Build home is out of scope even when listed" out
pr home spec-pr spec/adoption-x 60
eq "S20-AC-2 (control): spec/adoption-x is not an adoption branch" ''
sc decide --value 319 --kind spec-pr --branch spec/misc --pr 51 --clone "$work/norepo" --state "$ws"
errs "S20-AC-3: decide for a spec PR with a waiting node exits non-zero when git fails, not out"
rm "$ws/adopt/scaffold/issue"
pr home spec-pr spec/adopt 60
eq "S20-AC-2 (control): an adoption PR with no recorded adoption issue has no home" ''

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all scope checks"

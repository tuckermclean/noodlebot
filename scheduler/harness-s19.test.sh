#!/bin/sh
# S19 failover recovery (slice A): the harness half. The Claude Code backend turns a failed API call or connection into
# ONE `provider_error` event, live and rebuilt alike. Covers the harness half of S19-AC-3 (a recorded 401, 403, 429 with a
# Retry-After, 500 and connection reset) and of S19-AC-11 (an insufficient balance, a request timeout, an error that
# appears only on session.stderr). The loop half is loop-s19-wait.test.sh.
#
# THE INTERFACE PINNED HERE
#   event:   {"t": <raw line's timestamp or null>, "type": "provider_error", "kind": <kind>, "retry": <seconds or null>}
#            kind is one of auth (401, 403, a missing or rejected credential), balance (402, "credit balance is too
#            low"), rate (429), network (a connection reset or failure), server (5xx), timeout (a request timed out);
#            retry is the stream's retry hint in seconds (a number) when it carries one, else null. The key is present.
#   source:  a Claude Code stream (assistant line with an "API Error: ..." text, then the result line with is_error true
#            and the same text) gives exactly one event, not one per line; the Retry-After value is read from the text
#            ("retry-after: 37", any case). A failure with no line in the stream gives the event from session.stderr.
#   reading: `harness.py events <state-dir>` (and `--no-write`) over a folder holding session.jsonl, session.stderr and
#            session.rc gives the event; so does the live events.jsonl run-session.sh leaves; a rebuild equals the live
#            file. A failure text no kind matches ("API Error: 418 teapot", unrelated stderr) gives no event.
#   exit code only: a bare non-zero exit with an empty stream and empty stderr names no kind, so it gives no event here
#            (the loop treats the unclassified failure as an ordinary failed start, S19-AC-12); the exit-code half of
#            S19-AC-11 is tested at the loop (a fake harness exits with its chosen code) in loop-s19-wait.test.sh.
# The fixtures are testdata/harness/perr-*.jsonl (raw) and perr-*.events (the expected provider_error events only; the
# other events of a log are free). Every missing piece is a FAIL line of its own; the file runs to its end.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/harness
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE SCHED_HARNESS SCHED_PROFILE FAKE_HARNESS_SCRIPT \
	FAKE_HARNESS_RESUME_SCRIPT FAKE_HARNESS_RC FAKE_HARNESS_RESUME_RC FAKE_HARNESS_CAPS FAKE_HARNESS_PREFLIGHT \
	FAKE_HARNESS_LOG FAKE_CLAUDE_REC FAKE_CLAUDE_STREAM FAKE_CLAUDE_STDERR FAKE_CLAUDE_RC

home=$tmp/home
mkdir -p "$home/.config/noodlebot" "$tmp/wt" "$tmp/bin"
printf '%s\n' tok-S19-SECRET >"$home/.config/noodlebot/oauth-token"
ln -s "$src/testdata/lib/fake-claude.sh" "$tmp/bin/claude"

ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; head -n 4 "$tmp/ck.out" | sed 's/^/    /'; fi; }
hcli() { HOME=$home python3 -I "$src/harness.py" "$@"; }
sub() { python3 -I "$fx/subset.py" "$1" "$2"; }
eqout() {
	want=$1; shift
	got=$("$@" 2>&1) || { printf 'command failed:\n%s\n' "$got"; return 1; }
	[ "$got" = "$want" ] && return 0
	printf 'got:  %s\nwant: %s\n' "$got" "$want"
	return 1
}
# perrs <events file>: one "kind=<kind> retry=<retry>" line per provider_error event (a missing file gives none).
perrs() {
	python3 -I -c '
import json, sys
try:
    ev = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
except (OSError, ValueError):
    ev = []
for e in ev:
    if e.get("type") == "provider_error":
        print("kind=%s retry=%s" % (e.get("kind"), e.get("retry", "MISSING")))' "$1"
}
# pfilter <events file> <out>: only the provider_error events, one per line.
pfilter() {
	python3 -I -c '
import json, sys
try:
    ev = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
except (OSError, ValueError):
    ev = []
with open(sys.argv[2], "w") as o:
    for e in ev:
        if e.get("type") == "provider_error":
            o.write(json.dumps(e) + "\n")' "$1" "$2"
}
# sess <state dir> <stream file> <fake claude rc> [<stderr file>]: run-session.sh as the loop runs
# it (stdout to session.jsonl, stderr to session.stderr), over the fake claude.
sess() {
	d=$1 stream=$2 rc=$3 errf=${4:-}
	mkdir -p "$d" "$tmp/rec"
	echo "the system prompt" >"$d/unattended.md"; echo "the resume prompt" >"$d/resume-prompt.md"
	env HOME="$home" PATH="$tmp/bin:$PATH" FAKE_CLAUDE_REC="$tmp/rec" FAKE_CLAUDE_STREAM="$stream" \
		FAKE_CLAUDE_STDERR="$errf" FAKE_CLAUDE_RC="$rc" GH_TOKEN=ghx ANTHROPIC_API_KEY=ak \
		timeout -k 1 10 bash "$src/run-session.sh" "$tmp/wt" "$d" "/node B03" >>"$d/session.jsonl" 2>>"$d/session.stderr"
	SESS_RC=$?
}
# rebuilt <state dir> <out dir>: copy the raw log, stderr and rc into a fresh folder and rebuild its events there.
rebuilt() {
	mkdir -p "$2"
	for rf in session.jsonl session.stderr session.rc; do [ ! -e "$1/$rf" ] || cp "$1/$rf" "$2/"; done
	hcli events "$2" >/dev/null 2>"$2/rb.err"
}

echo "== S19-AC-3: each recorded raw failure gives one provider_error event with its kind and retry hint, live and rebuilt"
# <fixture> <kind> <retry as printed: None or seconds>
for row in "401 auth None" "403 auth None" "429 rate 37" "500 server None" "reset network None" "balance balance None" \
	"timeout timeout None"; do
	set -- $row
	f=$1 kind=$2 retry=$3
	case $f in 401|403|429|500|reset) ac=S19-AC-3 ;; *) ac=S19-AC-11 ;; esac
	d=$tmp/live-$f
	sess "$d" "$fx/perr-$f.jsonl" 1
	ck "$ac: $f: the session ended with the fake claude's exit code 1" test "$SESS_RC" = 1
	ck "$ac: $f: exactly one provider_error event, kind $kind, retry $retry (live)" \
		eqout "kind=$kind retry=$retry" perrs "$d/events.jsonl"
	pfilter "$d/events.jsonl" "$tmp/pf-$f.jsonl"
	ck "$ac: $f: the provider_error event has the fixture's fields (perr-$f.events)" sub "$fx/perr-$f.events" "$tmp/pf-$f.jsonl"
	rebuilt "$d" "$tmp/rb-$f"
	ck "$ac: $f: events rebuilt from the raw log hold the same provider_error event" \
		eqout "kind=$kind retry=$retry" perrs "$tmp/rb-$f/events.jsonl"
	ck "$ac: $f: the rebuilt events.jsonl equals the live one" cmp "$d/events.jsonl" "$tmp/rb-$f/events.jsonl"
	hcli events --no-write "$d" >"$tmp/nw-$f.out" 2>&1
	ck "$ac: $f: events --no-write gives the same provider_error event" eqout "kind=$kind retry=$retry" perrs "$tmp/nw-$f.out"
done

echo "== S19-AC-11: a failure only on session.stderr gives the event (live and rebuilt); a bare exit code names no kind"
# <name> <stderr text> <kind>
while IFS="|" read -r sn text kind; do
	[ -n "$sn" ] || continue
	printf '%s\n' "$text" >"$tmp/err-$sn"
	d=$tmp/se-$sn
	sess "$d" /dev/null 1 "$tmp/err-$sn"
	ck "S19-AC-11: $sn: an empty stream and the text on stderr alone: one provider_error of kind $kind (live)" \
		eqout "kind=$kind retry=None" perrs "$d/events.jsonl"
	rebuilt "$d" "$tmp/se-rb-$sn"
	ck "S19-AC-11: $sn: the rebuild from session.jsonl, session.stderr and session.rc gives it too" \
		eqout "kind=$kind retry=None" perrs "$tmp/se-rb-$sn/events.jsonl"
	ck "S19-AC-11: $sn: the rebuilt events.jsonl equals the live one" cmp "$d/events.jsonl" "$tmp/se-rb-$sn/events.jsonl"
done <<'EOF'
401|API Error: 401 {"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}|auth
reset|Error: read ECONNRESET|network
timeout|API Error: Request timed out.|timeout
402|API Error: 402 Payment Required|balance
503|API Error: 503 Service Unavailable|server
EOF
# a folder written by hand: only a start line in the raw log, the failure on stderr, a non-zero session.rc
d=$tmp/hand
mkdir -p "$d"
printf '%s\n' '{"type":"system","subtype":"init","session_id":"sess-hand","timestamp":"2026-12-09T11:00:00Z"}' >"$d/session.jsonl"
printf '%s\n' 'API Error: 403 {"type":"error","error":{"type":"permission_error","message":"Request not allowed"}}' >"$d/session.stderr"
echo 1 >"$d/session.rc"
hcli events "$d" >"$tmp/hand.out" 2>&1
ck "S19-AC-11: a raw log with only a start and the failure on stderr: one provider_error of kind auth (events <state-dir>)" \
	eqout "kind=auth retry=None" perrs "$d/events.jsonl"
ck "S19-AC-11: events <state-dir> prints the provider_error event too" eqout "kind=auth retry=None" perrs "$tmp/hand.out"
hcli events --no-write "$d" >"$tmp/hand-nw.out" 2>&1
ck "S19-AC-11: events --no-write of that folder gives it as well" eqout "kind=auth retry=None" perrs "$tmp/hand-nw.out"
# a bare non-zero exit: nothing in the stream, nothing on stderr
d=$tmp/bare
sess "$d" /dev/null 7
ck "S19-AC-11: a bare non-zero exit with nothing else gives no provider_error" eqout "" perrs "$d/events.jsonl"

echo "== S19-AC-12: a failure no provider kind matches gives no provider_error event"
d=$tmp/unk-stream
sess "$d" "$fx/perr-unknown.jsonl" 1
ck "S19-AC-12: an \"API Error: 418\" stream gives no provider_error event" eqout "" perrs "$d/events.jsonl"
printf '%s\n' 'API Error: 418 teapot' >"$tmp/err-418"
d=$tmp/unk-err
sess "$d" /dev/null 1 "$tmp/err-418"
ck "S19-AC-12: \"API Error: 418 teapot\" on stderr alone gives no provider_error event" eqout "" perrs "$d/events.jsonl"
printf '%s\n' 'bash: line 3: some tool crashed' >"$tmp/err-plain"
d=$tmp/unk-plain
sess "$d" /dev/null 1 "$tmp/err-plain"
ck "S19-AC-12: unrelated stderr and a non-zero exit gives no provider_error event" eqout "" perrs "$d/events.jsonl"
d=$tmp/ok
sess "$d" "$fx/normal.jsonl" 0
ck "S19-AC-3: a normal session gives no provider_error event" eqout "" perrs "$d/events.jsonl"

echo "== S19-AC-3: the fake harness can emit the event"
# The fake replays a script's lines as its events: a provider_error line passes through unchanged (true before S19 too).
d=$tmp/fake
export SCHED_HARNESS=fake FAKE_HARNESS_SCRIPT=$fx/perr-fake.events
sess "$d" /dev/null 0
unset SCHED_HARNESS FAKE_HARNESS_SCRIPT
ck "S19-AC-3: the fake harness script's provider_error event is in events.jsonl, kind and retry intact" \
	eqout "kind=server retry=None" perrs "$d/events.jsonl"
ck "S19-AC-3: the fake harness wrote its provider_error line to the raw log too" sh -c "grep -q '\"type\":\"provider_error\"' '$d/session.jsonl'"

echo "== S19-AC-3: a session that then does real work has no provider_error among its last events"
d=$tmp/recovered
sess "$d" "$fx/perr-recovered.jsonl" 0
recovered() {
	python3 -I -c '
import json, sys
ev = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
starts = [i for i, e in enumerate(ev) if e.get("type") == "start"]
perr = [i for i, e in enumerate(ev) if e.get("type") == "provider_error"]
assert len(perr) == 1, "want the recorded failure once, found %d provider_error events" % len(perr)
assert len(starts) == 2 and perr[0] < starts[-1], "the failure must lie before the last start"
assert ev[-1].get("type") == "result", "the last event is %r" % ev[-1].get("type")' "$1"
}
ck "S19-AC-3: a 500 then a resumed start with text, a tool and a successful result: the failure is recorded once and none is after the last start" \
	recovered "$d/events.jsonl"
ck "S19-AC-3: the recovered session's recorded failure has kind server" eqout "kind=server retry=None" perrs "$d/events.jsonl"
rebuilt "$d" "$tmp/rb-recovered"
ck "S19-AC-3: the recovered session's rebuilt events equal the live ones" cmp "$d/events.jsonl" "$tmp/rb-recovered/events.jsonl"
ck "S19-AC-3: the recovered session's rebuilt events record the failure before the last start only" recovered "$tmp/rb-recovered/events.jsonl"

echo "== S19-AC-3, S19-AC-11: the stderr fallback reads the latest attempt only (a resume appends to session.jsonl and session.stderr)"
# Slice A rework. loop.sh appends a resumed attempt's stdout and stderr to the same two files, so the fallback must not
# read an earlier attempt's text as the latest one's failure, nor let an earlier attempt's result hide the latest one's.
# THE CONVENTION IS NOT PINNED, only what a reader sees: these cases make the state folder by running run-session.sh twice
# (attempt 1 a start, attempt 2 a resume with the fake claude, stdout and stderr appended as the loop does), and whatever
# record of each attempt's stderr start the implementation keeps (run-session.sh writes profiles.pos, the raw log's size at
# each attempt's start, today; a stderr counterpart is the natural one) is copied with the rest of the folder to the rebuild.
# sess2 <state dir> <stream file> <fake claude rc> [<stderr file>]: the resumed attempt, appended to the same files.
sess2() {
	d=$1 stream=$2 rc=$3 errf=${4:-}
	env HOME="$home" PATH="$tmp/bin:$PATH" FAKE_CLAUDE_REC="$tmp/rec" FAKE_CLAUDE_STREAM="$stream" \
		FAKE_CLAUDE_STDERR="$errf" FAKE_CLAUDE_RC="$rc" GH_TOKEN=ghx ANTHROPIC_API_KEY=ak \
		timeout -k 1 10 bash "$src/run-session.sh" "$tmp/wt" "$d" "/node B03" sess-att >>"$d/session.jsonl" 2>>"$d/session.stderr"
	SESS_RC=$?
}
# rebuilt_all <state dir> <out dir>: every file of the folder but the events files, then events rebuilt there.
rebuilt_all() {
	mkdir -p "$2"
	for rf in "$1"/*; do
		case ${rf##*/} in events.*|tmp) ;; *) [ ! -f "$rf" ] || cp "$rf" "$2/" ;; esac
	done
	hcli events "$2" >/dev/null 2>"$2/rb.err"
}
# seq <events file>: the start, result and provider_error events in order, one line: "start result start provider_error:network".
seq() {
	python3 -I -c '
import json, sys
out = []
for l in open(sys.argv[1], errors="replace"):
    try:
        e = json.loads(l)
    except ValueError:
        continue
    t = e.get("type")
    if t == "provider_error":
        out.append("provider_error:%s" % e.get("kind"))
    elif t in ("start", "result"):
        out.append(t)
print(" ".join(out))' "$1" 2>/dev/null
}
# attempts <name> <want sequence> <state dir>: live events.jsonl, the rebuild and events --no-write all give the sequence.
attempts() {
	an_name=$1 an_want=$2 d=$3
	ck "S19-AC-11: $an_name: the live events are: $an_want" eqout "$an_want" seq "$d/events.jsonl"
	rebuilt_all "$d" "$d.rb"
	ck "S19-AC-11: $an_name: the rebuild gives the same sequence" eqout "$an_want" seq "$d.rb/events.jsonl"
	ck "S19-AC-11: $an_name: the rebuild equals the live events.jsonl" cmp "$d/events.jsonl" "$d.rb/events.jsonl"
	hcli events --no-write "$d" >"$d.nw" 2>/dev/null
	ck "S19-AC-11: $an_name: events --no-write gives the same sequence" eqout "$an_want" seq "$d.nw"
	hcli events "$d" >"$d.ev" 2>/dev/null
	ck "S19-AC-11: $an_name: events <state-dir> gives the same sequence" eqout "$an_want" seq "$d.ev"
}
# (a) false negative: attempt 1 ended on a limit result; the resume has a start and, on stderr, the connection reset
for row in "reset|Error: read ECONNRESET|network" "401|API Error: 401 invalid x-api-key|auth"; do
	IFS="|" read -r an text kind <<EOF2
$row
EOF2
	printf '%s\n' "$text" >"$tmp/att-err-$an"
	d=$tmp/att-a-$an
	sess "$d" "$fx/perr-att-lim.jsonl" 0
	sess2 "$d" "$fx/perr-att-start.jsonl" 1 "$tmp/att-err-$an"
	attempts "a limit result, then a resume with only a start and $an on stderr" "start result start provider_error:$kind" "$d"
done
# (b) false positive: attempt 1 left the failure on stderr; the resume's stderr gave nothing new
d=$tmp/att-b
printf '%s\n' 'Error: read ECONNRESET' >"$tmp/att-err-b"
sess "$d" "$fx/perr-att-text.jsonl" 1 "$tmp/att-err-b"
sess2 "$d" "$fx/perr-att-text.jsonl" 1
ck "S19-AC-11: the resumed attempt left session.stderr as it was (the case's premise)" test "$(grep -c ECONNRESET "$d/session.stderr")" = 1
attempts "attempt 1's stale stderr is not attempt 2's failure" "start provider_error:network start" "$d"

echo "== S19-AC-3: only a result that STARTS with \"API Error\" is a provider failure"
d=$tmp/mid
sess "$d" "$fx/perr-mid.jsonl" 1
ck "S19-AC-3: an is_error result that mentions \"API Error: 500\" mid-sentence gives no provider_error (live)" \
	eqout "" perrs "$d/events.jsonl"
hcli events --no-write "$d" >"$d.nw" 2>/dev/null
ck "S19-AC-3: the same text gives none with events --no-write" eqout "" perrs "$d.nw"
d=$tmp/r500
sess "$d" "$fx/perr-500-result.jsonl" 1
ck "S19-AC-3: control: an is_error result that starts with \"API Error: 500\" gives one provider_error of kind server" \
	eqout "kind=server retry=None" perrs "$d/events.jsonl"

echo "== S19-AC-11 (slice D): the exit code alone: 124, timeout(1)'s, is one provider_error timeout; any other code alone gives none"
# DECISION: a session whose stream and stderr say nothing and whose exit code (session.rc) is 124 gives ONE provider_error of kind
# timeout (retry null); a bare exit code of any other value names no kind and gives none; a session that has a normal result
# in its log is not a timeout whatever its exit code. Read through `harness.py events <state-dir>` (a folder written by hand,
# and one run-session.sh left), as the stderr-only cases above are; the rebuild and --no-write equal it.
# rcdir <name> <raw log text> <rc>: a folder with that raw log (as printed), an empty session.stderr and that session.rc.
rcdir() {
	d=$tmp/$1
	mkdir -p "$d"
	printf '%s' "$2" >"$d/session.jsonl"
	: >"$d/session.stderr"
	echo "$3" >"$d/session.rc"
}
rcstart='{"type":"system","subtype":"init","session_id":"sess-rc","timestamp":"2026-12-09T11:00:00Z"}
'
rcdir rc124-empty "" 124
rcdir rc124-start "$rcstart" 124
rcdir rc7-start "$rcstart" 7
rcdir rc7-empty "" 7
rcdir rc124-done "$(cat "$fx/normal.jsonl")
" 124
for rn in rc124-empty rc124-start; do
	d=$tmp/$rn
	hcli events "$d" >"$d.out" 2>&1
	ck "S19-AC-11: $rn: an exit code of 124 and nothing else: one provider_error of kind timeout (events <state-dir>)" eqout "kind=timeout retry=None" perrs "$d/events.jsonl"
	ck "S19-AC-11: $rn: events <state-dir> prints it too" eqout "kind=timeout retry=None" perrs "$d.out"
	hcli events --no-write "$d" >"$d.nw" 2>&1
	ck "S19-AC-11: $rn: events --no-write gives the same event" eqout "kind=timeout retry=None" perrs "$d.nw"
	rebuilt "$d" "$tmp/rb-$rn"
	ck "S19-AC-11: $rn: the rebuild from the raw log, session.stderr and session.rc equals events.jsonl" cmp "$d/events.jsonl" "$tmp/rb-$rn/events.jsonl"
done
for rn in rc7-start rc7-empty rc124-done; do
	d=$tmp/$rn
	hcli events "$d" >"$d.out" 2>&1
	ck "S19-AC-11: $rn: no provider_error (events <state-dir>)" eqout "" perrs "$d.out"
	hcli events --no-write "$d" >"$d.nw" 2>&1
	ck "S19-AC-11: $rn: no provider_error (events --no-write)" eqout "" perrs "$d.nw"
done
# a session run-session.sh ran: the fake claude exits 124 with nothing on stdout or stderr
d=$tmp/rc124-live
sess "$d" /dev/null 124
ck "S19-AC-11: the fake claude exited 124 (the case's premise)" test "$SESS_RC" = 124
hcli events "$d" >"$d.out" 2>&1
ck "S19-AC-11: a session that ended with exit code 124 and nothing else: one provider_error timeout through events <state-dir>" eqout "kind=timeout retry=None" perrs "$d.out"
ck "S19-AC-11: and in the events.jsonl it leaves" eqout "kind=timeout retry=None" perrs "$d/events.jsonl"
rebuilt "$d" "$tmp/rb-rc124-live"
ck "S19-AC-11: the rebuild from its folder equals the live events.jsonl" cmp "$d/events.jsonl" "$tmp/rb-rc124-live/events.jsonl"
d=$tmp/rc7-live
sess "$d" /dev/null 7
hcli events "$d" >"$d.out" 2>&1
ck "S19-AC-11: a session that ended with exit code 7 and nothing else gives no provider_error through events <state-dir>" eqout "" perrs "$d.out"
d=$tmp/rc124-ok
sess "$d" "$fx/normal.jsonl" 124
hcli events "$d" >"$d.out" 2>&1
ck "S19-AC-11: exit code 124 with a normal result in the log gives no provider_error" eqout "" perrs "$d.out"

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1

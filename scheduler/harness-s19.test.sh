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

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1

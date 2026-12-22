#!/bin/sh
# S44: offline replay of a guarded Codex final_reviewer (role audit, request 2,
# 2026-12-14, exit 0). real/s44-reviewer.jsonl is the recorded excerpt with
# the thread id redacted and two incidental item errors omitted. Its answer is
# one line. All variations below are controlled inputs made in scratch.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
S=$tmp/S44
fx=$here/testdata/harness/codex
capture=$fx/real/s44-reviewer.jsonl
mkdir -p "$S/home" || exit 1
export HOME="$S/home" PATH="$fx:$PATH" SCHED_PROFILE=codex SCHED_HARNESS=codex TZ=UTC

ck() {
	name=$1; shift
	if "$@" >"$S/check.out" 2>&1; then pass "$name"
	else fail "$name"; head -n 4 "$S/check.out" | sed 's/^/    /'; fi
}
hcodex() { python3 -I -B "$here/harness.py" "$@"; }

# Use just the loop's S33 reader, without starting a loop. Compare stdout as
# bytes including the newline hev prints, so shell substitution cannot trim it.
sed -n '/^hev() {$/,/^}$/p' "$here/loop.sh" >"$S/hev.sh"
. "$S/hev.sh"
report() {
	hev report "$S/$1" >"$S/report" && cmp "$S/$1.want" "$S/report"
}

inputs() {
	python3 -I - "$capture" "$S" <<'PY'
import json, sys
from pathlib import Path

fixture, scratch = map(Path, sys.argv[1:])
thread, start, progress, tool, output, final, end = map(json.loads, fixture.read_text().splitlines())
def save(name, *lines):
    (scratch / name).write_text("".join(json.dumps(line) + "\n" for line in lines))

# Change only the final item's text for the controlled multiline replay.
answer = "  Review  complete\n\n\t" + "check passed  " * 40 + "\nEnd — S44  \n"
long_final = dict(final, item=dict(final["item"], text=answer))
(scratch / "recorded.want").write_text("# S42 — codex-hooks\n")
(scratch / "multiline.want").write_text(answer + "\n")
save("multiline.raw", thread, start, progress, tool, output, long_final, end)
save("no-final.raw", thread, start, progress, tool, output, end)

# A final_answer is only a candidate until turn.completed. Follow a failed
# turn with an unanswered turn, then a usage rejection with a resume.
failed = {"type": "turn.failed", "error": {"message": "stream disconnected"}}
limit = {"type": "error", "message": "Usage limit. Try again at Dec 9th, 2026 3:15 PM."}
save("failed.raw", thread, start, final, failed, start, end, start, final, limit)
save("retry.raw", thread, start, end)

# Interrupt one turn with a new turn and another at EOF, then resume the same thread.
save("interrupted.raw", thread, start, final, start, end, start, final)
save("resume.raw", thread, start, progress, end, start, long_final, end, start, end)

# Use the recorded completion with two truncated JSON headers.
(scratch / "damaged-resume.raw").write_text(
    '{"type":"thread.started",\n{"type":"turn.started",\n' + json.dumps(end) + "\n"
)

phrase = "issue with the selected model"
quoted = dict(final, item=dict(final["item"], text=f'The diagnostic was "{phrase}".'))
save("refusal-success.raw", thread, start, quoted, end)
save("refusal-error.raw", thread, start, {"type": "turn.failed", "error": {"message": phrase}})
PY
}

# record <state> <fresh input> [<resumed input>]. Save the live file before
# any reader can rebuild it. Force the normal events path to rebuild from raw.
record() {
	dir=$S/$1
	mkdir -p "$dir" && echo codex >"$dir/harness" && echo codex >"$dir/profile" || return 1
	hcodex record "$dir" fresh <"$2" >"$dir/session.jsonl" || return 1
	if [ "$#" -eq 3 ]; then
		hcodex record "$dir" append <"$3" >>"$dir/session.jsonl" || return 1
	fi
	mv "$dir/events.jsonl" "$dir/live" &&
		hcodex events "$dir" >/dev/null && cmp "$dir/live" "$dir/events.jsonl"
}

events() {
	[ -s "$S/$1/live" ] || return 1
	python3 -I - "$S" "$1" "$2" <<'PY'
import json, sys
from pathlib import Path

scratch, case, what = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
events = [json.loads(line) for line in (scratch / case / "live").read_text().splitlines()]
def success(text=None):
    return ("success", text, False)

if what == "tools":
    got = [(e["type"], e["id"], e.get("name")) for e in events if e["type"] in ("tool", "tool_result")]
    want = [("tool", "item_3", "command_execution"), ("tool_result", "item_3", None)]
elif what == "refusal":
    got = [(e["subtype"], "issue with the selected model" in (e["text"] or ""))
           for e in events if e["type"] == "result"]
    want = [(case.split("-", 1)[1], True)]
elif what == "limit":
    got = [(e["status"], e["reset"], events[i+1]["type"], events[i+1]["limit"])
           for i, e in enumerate(events) if e["type"] == "usage"]
    want = [("rejected", 1796829300, "result", True)]
else:
    got = [(e["subtype"], e["text"], e["limit"]) for e in events if e["type"] == "result"]
    if case in ("recorded", "multiline"):
        want = [success((scratch / (case + ".want")).read_text()[:-1])]
    elif case == "failed":
        want = [("error", "stream disconnected", False), success(),
                ("error", "Usage limit. Try again at Dec 9th, 2026 3:15 PM.", True), success()]
    elif case in ("damaged-resume", "resume-with-offsets"):
        want = [success(), success()]
    elif case == "resumed":
        want = [success(), success(), success((scratch / "multiline.want").read_text()[:-1]), success()]
    else:
        want = [success()]
if got != want:
    sys.exit("got %.120r, expected %.120r" % (got, want))
PY
}

# Mirror run-session.sh's attempt records before each recorder starts.
record_resume() {
	dir=$S/$1
	mkdir -p "$dir" && printf '%s\n' codex >"$dir/harness" &&
		printf '%s\n' codex >"$dir/profile" && printf '0\n' >"$dir/profiles.pos" &&
		printf '%s codex\n' "$(date +%s)" >"$dir/profiles" || return 1
	hcodex record "$dir" fresh <"$S/interrupted.raw" >"$dir/session.jsonl" || return 1
	offset=$(wc -c <"$dir/session.jsonl") &&
		printf '%d\n' "$offset" >>"$dir/profiles.pos" &&
		printf '%s codex\n' "$(date +%s)" >>"$dir/profiles" || return 1
	hcodex record "$dir" append <"$S/$2.raw" >>"$dir/session.jsonl" &&
		mv "$dir/events.jsonl" "$dir/live"
}

rebuild_resume() {
	hcodex events "$S/$1" >/dev/null && cmp "$S/$1/live" "$S/$1/events.jsonl"
}

model_refusal() {
	record "$1" "$S/$1.raw" && events "$1" refusal || return 1
	rc=0
	hev refusal "$S/$1" >"$S/refusal.out" 2>&1 || rc=$?
	if [ "$rc" -ne "$2" ] || [ -s "$S/refusal.out" ]; then
		echo "hev refusal returned $rc, expected $2"
		cat "$S/refusal.out"
		return 1
	fi
}

ck "S44-AC-1: prepare controlled variations of the reviewer excerpt" inputs
ck "S44-AC-2: recorded reviewer events rebuild identically" record recorded "$capture"
ck "S44-AC-3: replay the exact recorded excerpt" cmp "$capture" "$S/recorded/session.jsonl"
ck "S44-AC-1: success contains the recorded one-line final answer" events recorded results
ck "S44-AC-2: the command and its tool result retain their common id" events recorded tools
ck "S44-AC-3: S33 report returns the recorded reviewer answer verbatim" report recorded

ck "S44-AC-2: controlled multiline events rebuild identically" record multiline "$S/multiline.raw"
ck "S44-AC-1: success preserves whitespace and text beyond 400 characters" events multiline results
ck "S44-AC-3: S33 report returns the controlled multiline answer verbatim" report multiline
ck "S44-AC-2: events without a final answer rebuild identically" record no-final "$S/no-final.raw"
ck "S44-AC-1: commentary and tool output alone leave success text null" events no-final results

ck "S44-AC-2: failures and a resumed retry rebuild identically" record failed "$S/failed.raw" "$S/retry.raw"
ck "S44-AC-2: errors keep their messages and leave no answer for the next turn" events failed results
ck "S44-AC-2: usage rejection and reset precede the limit result" events failed limit
ck "S44-AC-2: interrupted turns rebuild identically" record interrupted "$S/interrupted.raw"
ck "S44-AC-2: a new turn drops unfinished text and EOF publishes no result" events interrupted results
ck "S44-AC-2: a resumed attempt rebuilds identically" record resumed "$S/interrupted.raw" "$S/resume.raw"
ck "S44-AC-2: only the answered turn of the resume gets its own final text" events resumed results

ck "S44-AC-2: record an interrupted attempt and garbled resume at their byte offsets" record_resume damaged-resume damaged-resume
ck "S44-AC-2: live completion after garbled headers has null success text" events damaged-resume results
ck "S44-AC-2: garbled resume rebuild matches live recording byte for byte" rebuild_resume damaged-resume
ck "S44-AC-2: record an interrupted attempt and well-formed resume at their byte offsets" record_resume resume-with-offsets retry
ck "S44-AC-2: live completion after well-formed headers has null success text" events resume-with-offsets results
ck "S44-AC-2: well-formed resume rebuild matches live recording byte for byte" rebuild_resume resume-with-offsets
ck "S44-AC-2: a Codex success quoting the model refusal phrase does not trigger a refusal" model_refusal refusal-success 1
ck "S44-AC-2: a Codex error with the model refusal phrase is still a refusal" model_refusal refusal-error 0

foreground_codex() {
	stream=$1; shift
	env -i HOME="$HOME" CODEX_HOME="$S/foreground/codex-home" PATH="$PATH" TZ=UTC \
		SCHED_PROFILE=codex SCHED_HARNESS=codex FAKE_CODEX_LOG="$S/foreground" FAKE_CODEX_OUTPUT="$stream" \
		python3 -I -B "$here/harness.py" "$@"
}

record_foreground_resume() {
	dir=$S/foreground
	mkdir -p "$dir/worktree" && printf '%s\n' codex >"$dir/harness" &&
		printf '%s\n' codex >"$dir/profile" || return 1
	# Stop the fresh stream after its final_answer candidate, before any completion.
	head -n 3 "$S/interrupted.raw" >"$dir/start.raw" || return 1
	sid=$(sed -n '1s/.*"thread_id": "\([^"]*\)".*/\1/p' "$dir/start.raw")
	[ -n "$sid" ] || return 1
	# Both attempts go through the foreground harness, without scheduler offset records.
	foreground_codex "$dir/start.raw" start "$dir/worktree" "$dir" start "$dir/unattended.md" "$dir/plugin" \
		>"$dir/session.jsonl" &&
		foreground_codex "$S/damaged-resume.raw" resume "$dir/worktree" "$dir" "$sid" resume >>"$dir/session.jsonl" &&
		cat "$dir/start.raw" "$S/damaged-resume.raw" >"$dir/expected.raw" &&
		cmp "$dir/expected.raw" "$dir/session.jsonl" &&
		mv "$dir/events.jsonl" "$dir/live"
}

replay_matches_live() {
	replay_dir=$S/$1; shift
	hcodex events "$@" "$replay_dir" >"$replay_dir/replayed" 2>"$replay_dir/replay.err" ||
		{ cat "$replay_dir/replay.err"; return 1; }
	diff "$replay_dir/live" "$replay_dir/replayed"
}

rebuild_with_torn_offset() {
	# The earlier damaged-resume case already verified these offsets against live.
	printf '%s' 'garbled-offset' >>"$S/damaged-resume/profiles.pos" &&
		mv "$S/damaged-resume/events.jsonl" "$S/damaged-resume/before-damage" &&
		replay_matches_live damaged-resume
}

ck "S44-AC-2: foreground harness records the interrupted turn and garbled resume" record_foreground_resume
ck "S44-AC-2: foreground live completion after garbled headers has null success text" events foreground results
ck "S44-AC-2: foreground garbled resume read-only replay matches live recording" replay_matches_live foreground --no-write
ck "S44-AC-2: foreground garbled resume rebuild matches live recording" replay_matches_live foreground
ck "S44-AC-2: rebuild retains the valid resume boundary before a malformed offset" rebuild_with_torn_offset

record_torn_numeric_offset() {
	record_resume torn-numeric-offset damaged-resume &&
		printf '%s' 1 >>"$S/torn-numeric-offset/profiles.pos"
}

ck "S44-AC-2: append an unterminated numeric offset after the valid resume boundary" record_torn_numeric_offset
ck "S44-AC-2: read-only replay retains the valid resume boundary before a torn numeric offset" replay_matches_live torn-numeric-offset --no-write
ck "S44-AC-2: rebuild retains the valid resume boundary before a torn numeric offset" replay_matches_live torn-numeric-offset
[ "$fails" -eq 0 ]

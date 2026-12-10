#!/bin/sh
# S29 codex-roles: the real output of the recorded Codex run translates into S08's events (S29-AC-3), and the Codex
# backend's capabilities agree with the "Roles and session kinds under Codex" section of scheduler/harnesses/README.md and
# the README's SCHED_HARNESS row (S29-AC-2); the node changes no skill, agent definition or hook (S29-AC-4). The real output
# is in testdata/harness/codex/real/ (README there). Every missing piece is a FAIL line of its own; the file runs to its end.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/harness/codex
real=$fx/real
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_HARNESS_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN CODEX_HOME OPENAI_API_KEY CODEX_API_KEY
TZ=UTC; export TZ
home=$tmp/home
mkdir -p "$home"
root=$(cd "$src/.." && pwd)
hr=$src/harnesses/README.md
rr=$root/README.md

ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; head -n 4 "$tmp/ck.out" | sed 's/^/    /'; fi; }
hcodex() { SCHED_HARNESS=codex HOME=$home python3 -I "$src/harness.py" "$@"; }
hclaude() { env -u SCHED_HARNESS HOME="$home" python3 -I "$src/harness.py" "$@"; }
hfake() { SCHED_HARNESS=fake HOME="$home" python3 -I "$src/harness.py" "$@"; }
rc() { "$@" >/dev/null 2>&1; echo $?; }
# rawsame <file> <file>: equal but for trailing newlines.
rawsame() { python3 -I -c '
import sys
a, b = (open(p, "rb").read().rstrip(b"\n") for p in sys.argv[1:3])
sys.exit(0 if a == b else "stdout differs from the raw stream")' "$1" "$2"; }
# rebuilt <dir>: events.jsonl removed, rebuilt by `harness.py events`, byte-identical to the live one (saved as live.jsonl).
rebuilt() {
	cp "$1/events.jsonl" "$1/live.jsonl" || return 1
	rm -f "$1/events.jsonl" "$1/events.pos" "$1/events.lock"
	hcodex events "$1" >/dev/null || return 1
	cmp "$1/live.jsonl" "$1/events.jsonl"
}
newdir() { d=$tmp/$1; mkdir -p "$d"; echo codex >"$d/harness"; echo codex >"$d/profile"; echo "$d"; }
# types <events.jsonl>: the event types, in order, space-separated.
types() { python3 -I -c '
import json, sys
print(" ".join(json.loads(l)["type"] for l in open(sys.argv[1], encoding="utf-8") if l.strip()))' "$1"; }
# typesok <events.jsonl>: every type is one some S25 fixture (<name>.events) gives, and none is garbled.
typesok() { python3 -I -c '
import glob, json, sys
known = set()
for p in glob.glob(sys.argv[2] + "/*.events"):
    known |= {json.loads(l)["type"] for l in open(p, encoding="utf-8") if l.strip()}
got = [json.loads(l)["type"] for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
bad = sorted({t for t in got if t not in known or t == "garbled"})
sys.exit("types S25 gives no event of (or garbled): %s" % bad if bad else 0)' "$1" "$fx"; }
# hasline <raw> <thread.started|turn.completed>: a line of that Codex event type, in a non-empty log.
hasline() { [ -s "$1" ] && grep -q "\"type\": *\"$2\"" "$1"; }

echo "--- S29-AC-3: the real output of the recorded run translates"
# the event types, read from the raw logs: start (thread.started), other (turn.started), then each agent_message as text,
# each command_execution as tool (started) and tool_result (completed), result (turn.completed) last.
nodetypes='start other text tool tool_result tool tool_result tool tool_result tool tool_result text result'
tritypes='start other text tool tool_result tool tool tool tool_result tool_result tool_result tool tool_result tool tool_result tool tool_result tool tool_result text tool tool_result tool tool_result tool tool_result text result'
for c in node-x01-sync triage-1; do
	f=$real/$c.jsonl
	ck "S29-AC-3: $c: the real raw log is not empty and holds a thread.started and a turn.completed line" \
		sh -c 'f=$1; [ -s "$f" ] && grep -q "\"type\": *\"thread.started\"" "$f" && grep -q "\"type\": *\"turn.completed\"" "$f"' sh "$f"
	d=$(newdir "s3-$c")
	hcodex record "$d" fresh <"$f" >"$d/session.jsonl" 2>"$d/err"
	ck "S29-AC-3: $c: the live events.jsonl has no garbled event" sh -c '! grep -q "\"garbled\"" "$1"' sh "$d/events.jsonl"
	ck "S29-AC-3: $c: every event type is one S25's fixtures give" typesok "$d/events.jsonl"
	case $c in node-x01-sync) want=$nodetypes ;; *) want=$tritypes ;; esac
	types "$d/events.jsonl" >"$d/types" 2>&1
	echo "$want" >"$d/want"
	ck "S29-AC-3: $c: the event types in order are start, other, the tool and tool_result pairs and texts, result last" \
		cmp "$d/types" "$d/want"
	ck "S29-AC-3: $c: the recorder passes the raw stream through" rawsame "$d/session.jsonl" "$f"
	ck "S29-AC-3: $c: the rebuilt events.jsonl equals the live one" rebuilt "$d"
	d2=$(newdir "s3r-$c")
	cp "$f" "$d2/session.jsonl"
	hcodex events "$d2" >/dev/null 2>&1
	ck "S29-AC-3: $c: events rebuilt from the raw log alone have no garbled event" \
		sh -c '[ -s "$1" ] && ! grep -q "\"garbled\"" "$1"' sh "$d2/events.jsonl"
done

echo "--- S29-AC-2: the Codex backend's capabilities"
caps() { "$@" capabilities 2>/dev/null | sort | tr '\n' ,; }
ck "S29-AC-2: codex capabilities are exactly resume and usage" sh -c "[ \"$(caps hcodex)\" = resume,usage, ]"
ck "S29-AC-2: harness.py roles exits 1 under codex (the record: no role was dispatched)" sh -c "[ \"$(rc hcodex roles)\" = 1 ]"
ck "S29-AC-2: harness.py small exits 1 under codex" sh -c "[ \"$(rc hcodex small)\" = 1 ]"
for b in hcodex hclaude hfake; do
	$b capabilities >"$tmp/caps-$b" 2>&1
	ck "S29-AC-2: $b: the capabilities run and have no skills line (the triage completed under Codex, none is added)" \
		sh -c '[ -s "$1" ] && ! grep -qi skills "$1"' sh "$tmp/caps-$b"
done

echo "--- S29-AC-2: the section 'Roles and session kinds under Codex' of scheduler/harnesses/README.md"
# secline <README> <name> <runs|not>: in the section (a heading line of that title to the next heading of the same or a higher
# level) a line whose text before its marker names <name> (case-insensitively), holds exactly one of "runs under Codex" and
# "not under Codex", it is <want>, and some text follows the marker (the reason).
secline() { python3 -I -c '
import re, sys
path, name, want = sys.argv[1:4]
lines = open(path, encoding="utf-8").read().split("\n")
start = level = None
for i, l in enumerate(lines):
    m = re.match(r"^(#+)\s+roles and session kinds under codex\s*$", l.lower())
    if m:
        start, level = i, len(m.group(1))
        break
if start is None:
    sys.exit("no heading Roles and session kinds under Codex in " + path)
body = []
for l in lines[start + 1:]:
    m = re.match(r"^(#+)\s", l)
    if m and len(m.group(1)) <= level:
        break
    body.append(l)
name = name.lower()
for l in body:
    lo = l.lower()
    marks = [(m.start(), m.group(0)) for m in re.finditer(r"runs under codex|not under codex", lo)]
    if not marks or name not in lo[:marks[0][0]]:
        continue
    if len(marks) != 1:
        sys.exit("the line for %s holds %d markers, not one: %s" % (name, len(marks), l.strip()))
    kind = "runs" if marks[0][1].startswith("runs") else "not"
    if kind != want:
        sys.exit("%s: the line says %r, expected %r: %s" % (name, marks[0][1], want, l.strip()))
    if not re.search(r"[a-z0-9]", lo[marks[0][0] + len(marks[0][1]):]):
        sys.exit("%s: no reason after the marker: %s" % (name, l.strip()))
    sys.exit(0)
sys.exit("no line in the section names %s with a runs under Codex or not under Codex marker" % name)' "$@"; }
ck "S29-AC-2: scheduler/harnesses/README.md has the section Roles and session kinds under Codex" \
	grep -qiE '^#+[[:space:]]+Roles and session kinds under Codex[[:space:]]*$' "$hr"
# the marker each line must carry follows the capabilities: a role runs iff `harness.py roles` exits 0; the kinds that
# dispatch roles likewise; pickup (a small-model start) iff `harness.py small` exits 0; a skill session (issue triage,
# adoption mapping) iff the harness has no skills capability or has it on.
[ "$(rc hcodex roles)" = 0 ] && rolewant=runs || rolewant=not
[ "$(rc hcodex small)" = 0 ] && smallwant=runs || smallwant=not
if hcodex capabilities 2>/dev/null | grep -qi skills; then skillwant=not; else skillwant=runs; fi
for n in tester implementer reviewer 'resolution review' 'node build and follow-up' 'node-PR update and feedback' \
	'spec- and adoption-PR update and feedback'; do
	ck "S29-AC-2: the section's line for $n says $rolewant under Codex, as harness.py roles, with a reason" secline "$hr" "$n" "$rolewant"
done
for n in 'issue triage' 'adoption mapping'; do
	ck "S29-AC-2: the section's line for $n says $skillwant under Codex, as the skills capability, with a reason" secline "$hr" "$n" "$skillwant"
done
ck "S29-AC-2: the section's line for pickup says $smallwant under Codex, as harness.py small, with a reason" secline "$hr" pickup "$smallwant"

echo "--- S29-AC-2: the README lines"
ck "S29-AC-2: README.md's SCHED_HARNESS row points to the section Roles and session kinds under Codex" \
	sh -c 'grep SCHED_HARNESS "$1" | grep -q "Roles and session kinds under Codex"' sh "$rr"
ck "S29-AC-2: README.md's SCHED_HARNESS row still names codex and says role-dispatching sessions do not run" \
	sh -c 'grep -i SCHED_HARNESS "$1" | grep -i codex | grep -i role-dispatching | grep -qi "do not run"' sh "$rr"
ck "S29-AC-2: scheduler/harnesses/README.md's intro no longer says Codex is not yet run for real" \
	sh -c '! sed -n 1,8p "$1" | grep -q "not yet run for real"' sh "$hr"
ck "S29-AC-2: scheduler/harnesses/README.md's intro points to the section" \
	sh -c 'sed -n 1,8p "$1" | grep -q "Roles and session kinds under Codex"' sh "$hr"
ck "S29-AC-2: scheduler/harnesses/README.md's roles paragraph no longer says roles are off until S29's real run shows otherwise" \
	sh -c '! grep -qF "until S29'"'"'s real run shows otherwise" "$1"' sh "$hr"

echo "--- S29-AC-4: the node changes no skill, agent definition or hook"
if git -C "$root" rev-parse --git-dir >/dev/null 2>&1 && git -C "$root" rev-parse --verify -q origin/main >/dev/null 2>&1 \
	&& git -C "$root" diff --name-only origin/main...HEAD >"$tmp/diff.out" 2>/dev/null; then
	ck "S29-AC-4: git diff origin/main...HEAD lists nothing under plugin/skills/, plugin/agents/, plugin/hooks/, .claude/agents/" \
		sh -c '! grep -E "^(plugin/skills/|plugin/agents/|plugin/hooks/|\.claude/agents/)" "$1"' sh "$tmp/diff.out"
else
	echo "SKIP: S29-AC-4: no git repository or no origin/main to diff against"
fi

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1

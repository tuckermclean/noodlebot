#!/bin/sh
# S25 Codex backend (slice 1): the translation of recorded `codex exec --json` output into S08's events (S25-AC-2) and the
# capabilities (S25-AC-3). The recorded output and its expected events are in testdata/harness/codex/ (README there: built
# from Codex's published schema at rust-v0.175.0, no real run). Later slices append their cases below. Every missing piece
# is a FAIL line of its own; the file runs to its end whatever is missing.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/harness/codex
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_HARNESS_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN CODEX_HOME OPENAI_API_KEY CODEX_API_KEY
TZ=UTC; export TZ
home=$tmp/home
mkdir -p "$home"

ck() { n=$1; shift; if "$@" >"$tmp/ck.out" 2>&1; then pass "$n"; else fail "$n"; head -n 4 "$tmp/ck.out" | sed 's/^/    /'; fi; }
hcodex() { SCHED_HARNESS=codex HOME=$home python3 -I "$src/harness.py" "$@"; }
# evcmp <actual events.jsonl> <expected .events>: the same number of lines, and in each pair every key of the expected
# event is in the actual one with an equal value (a backend may add fields).
evcmp() {
	python3 -I -c '
import json, sys
def load(p):
    try:
        with open(p, encoding="utf-8") as f:
            return [json.loads(l) for l in f if l.strip()]
    except OSError:
        sys.exit("cannot read " + p)
a, e = load(sys.argv[1]), load(sys.argv[2])
if len(a) != len(e):
    sys.exit("%d events, expected %d: %s" % (len(a), len(e), [x.get("type") for x in a]))
for i, (x, y) in enumerate(zip(a, e)):
    for k, v in y.items():
        if k not in x or x[k] != v or type(x[k]) != type(v):
            sys.exit("event %d (%s): %s is %r, expected %r" % (i + 1, y.get("type"), k, x.get(k), v))
' "$1" "$2"
}
# rawsame <file> <file>: equal but for trailing newlines.
rawsame() { python3 -I -c '
import sys
a, b = (open(p, "rb").read().rstrip(b"\n") for p in sys.argv[1:3])
sys.exit(0 if a == b else "stdout differs from the raw stream")' "$1" "$2"; }
# (the recorder writes the raw stream to session.jsonl as the loop redirects it)
# rebuilt <dir>: events.jsonl removed, rebuilt by `harness.py events`, byte-identical to the live one (saved as live.jsonl).
rebuilt() {
	cp "$1/events.jsonl" "$1/live.jsonl" || return 1
	rm -f "$1/events.jsonl" "$1/events.pos" "$1/events.lock"
	hcodex events "$1" >/dev/null || return 1
	cmp "$1/live.jsonl" "$1/events.jsonl"
}
# newdir <name>: a scratch Codex state dir.
newdir() { d=$tmp/$1; mkdir -p "$d"; echo codex >"$d/harness"; echo codex >"$d/profile"; echo "$d"; }

echo "--- S25-AC-2: recorded Codex output gives the events of Changes 3, live and rebuilt"
for c in normal tool-command tool-file tool-mcp tool-web message limit-date limit-time limit-time-next limit-none \
	error-other truncated; do
	d=$(newdir "s2-$c")
	hcodex record "$d" fresh <"$fx/$c.jsonl" >"$d/session.jsonl" 2>"$d/err"
	ck "S25-AC-2: $c: the live events.jsonl is the expected events" evcmp "$d/events.jsonl" "$fx/$c.events"
	ck "S25-AC-2: $c: the recorder passes the raw stream through" rawsame "$d/session.jsonl" "$fx/$c.jsonl"
	ck "S25-AC-2: $c: the rebuilt events.jsonl equals the live one" rebuilt "$d"
done
d=$(newdir s2-resumed)
hcodex record "$d" fresh <"$fx/resumed-1.jsonl" >"$d/session.jsonl" 2>"$d/err"
hcodex record "$d" append <"$fx/resumed-2.jsonl" >>"$d/session.jsonl" 2>>"$d/err"
ck "S25-AC-2: resumed: the live events.jsonl holds both runs' events (two starts of one thread id)" \
	evcmp "$d/events.jsonl" "$fx/resumed.events"
ck "S25-AC-2: resumed: the rebuilt events.jsonl equals the live one" rebuilt "$d"

echo "--- S25-AC-3: capabilities, small, roles"
caps() { hcodex capabilities 2>/dev/null | sort | tr '\n' ,; }
ck "S25-AC-3: codex capabilities are exactly resume and usage (no bg-wait, no roles)" sh -c "[ \"$(caps)\" = resume,usage, ]"
rc() { "$@" >/dev/null 2>&1; echo $?; }
ck "S25-AC-3: harness.py small exits 1 under codex" sh -c "[ \"$(rc hcodex small)\" = 1 ]"
ck "S25-AC-3: harness.py roles exits 1 under codex" sh -c "[ \"$(rc hcodex roles)\" = 1 ]"
hclaude() { env -u SCHED_HARNESS HOME="$home" python3 -I "$src/harness.py" "$@"; }
hfake0() { SCHED_HARNESS=fake FAKE_HARNESS_ROLES=0 HOME="$home" python3 -I "$src/harness.py" "$@"; }
hfake() { SCHED_HARNESS=fake HOME="$home" python3 -I "$src/harness.py" "$@"; }
ck "S25-AC-3: harness.py roles exits 0 under the Claude Code backend" sh -c "[ \"$(rc hclaude roles)\" = 0 ]"
ck "S25-AC-3: harness.py roles exits 0 under the default fake harness" sh -c "[ \"$(rc hfake roles)\" = 0 ]"
ck "S25-AC-3: harness.py roles exits 1 under the fake harness with FAKE_HARNESS_ROLES=0" \
	sh -c "[ \"$(rc hfake0 roles)\" = 1 ]"


echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1

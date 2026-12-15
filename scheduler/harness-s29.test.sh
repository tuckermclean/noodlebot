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
ck "S29-AC-2: codex capabilities are exactly resume, role_session:implementer, role_session:reviewer, role_session:tester, role_sessions and usage" sh -c "[ \"$(caps hcodex)\" = resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage, ]"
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
# the marker each line must carry follows the capabilities (S42): the tester and the implementer follow codex-roles via
# their role_session:<role> capability; the kinds that dispatch roles run iff the routed+hooks condition holds (a scratch
# HOME with a version 2 policy and a catalog, and a fake codex whose features list reports hooks enabled); pickup (a
# small-model start) iff `harness.py small` exits 0; a skill session (issue triage, adoption mapping) iff the harness has no
# skills capability or has it on.
for r in tester implementer; do
	if hcodex capabilities 2>/dev/null | grep -qx "role_session:$r"; then rwant=runs; else rwant=not; fi
	ck "S29-AC-2: the section's line for $r says $rwant under Codex, as the role_session:$r capability, with a reason" \
		secline "$hr" "$r" "$rwant"
done
rh=$tmp/S42
mkdir -p "$rh/home/.config/noodlebot" "$rh/bin"
printf '{"version": 2}\n' >"$rh/home/.config/noodlebot/models.json"
printf '{"version": 1, "models": []}\n' >"$rh/home/.config/noodlebot/catalog.json"
cat >"$rh/bin/codex" <<'EOF'
#!/bin/sh
if [ "${1:-}" = features ] && [ "${2:-}" = list ]; then
	echo "hooks stable true"
	exit 0
fi
exit 1
EOF
chmod +x "$rh/bin/codex"
rhcodex() { HOME="$rh/home" PATH="$rh/bin:$PATH" SCHED_HARNESS=codex python3 -I "$src/harness.py" "$@"; }
[ "$(rc rhcodex roles)" = 0 ] && kindwant=runs || kindwant=not
# rhsecline <README> <name> <runs|not>: secline, and the reason after the marker names the routed+hooks condition
rhsecline() {
	secline "$1" "$2" "$3" || return 1
	python3 -I -c '
import re, sys
path, name = sys.argv[1:3]
lines = open(path, encoding="utf-8").read().split("\n")
start = level = None
for i, l in enumerate(lines):
    m = re.match(r"^(#+)\s+roles and session kinds under codex\s*$", l.lower())
    if m:
        start, level = i, len(m.group(1))
        break
if start is None:
    sys.exit("no heading")
body = []
for l in lines[start + 1:]:
    m = re.match(r"^(#+)\s", l)
    if m and len(m.group(1)) <= level:
        break
    body.append(l)
name = name.lower()
for l in body:
    lo = l.lower()
    marks = list(re.finditer(r"runs under codex|not under codex", lo))
    if not marks or name not in lo[:marks[0].start()]:
        continue
    tail = lo[marks[0].end():]
    if "rout" not in tail or "hook" not in tail:
        sys.exit("the reason for %s does not name the routed+hooks condition: %s" % (name, l.strip()))
    sys.exit(0)
sys.exit("no line names %s" % name)' "$1" "$2"
}
[ "$(rc hcodex small)" = 0 ] && smallwant=runs || smallwant=not
if hcodex capabilities 2>/dev/null | grep -qi skills; then skillwant=not; else skillwant=runs; fi
for n in 'resolution review' 'node build and follow-up' 'node-PR update and feedback' \
	'spec- and adoption-PR update and feedback'; do
	ck "S29-AC-2: the section's line for $n says $kindwant under Codex, as the routed+hooks condition, with a reason" \
		rhsecline "$hr" "$n" "$kindwant"
done
hcodex capabilities 2>/dev/null | grep -qx "role_session:reviewer" && revwant=runs || revwant=not
ck "S29-AC-2: the section's line for reviewer says $revwant under Codex, as the role_session:reviewer capability, with a reason" \
	secline "$hr" reviewer "$revwant"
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
s29=2867e085a0d4d0fcbdcf93405d7648f4026e4387   # S29's squash merge on main (#363)
if git -C "$root" rev-parse --git-dir >/dev/null 2>&1 && git -C "$root" rev-parse --verify -q "$s29^{commit}" >/dev/null 2>&1 \
	&& git -C "$root" diff --name-only "$s29^" "$s29" >"$tmp/diff.out" 2>/dev/null; then
	ck "S29-AC-4: S29's merged commit 2867e08 lists nothing under plugin/skills/, plugin/agents/, plugin/hooks/, .claude/agents/" \
		sh -c '! grep -E "^(plugin/skills/|plugin/agents/|plugin/hooks/|\.claude/agents/)" "$1"' sh "$tmp/diff.out"
else
	echo "SKIP: S29-AC-4: no git repository or S29's commit 2867e08 is not in its history"
fi

echo "--- S29-AC-5: the argv keeps the sandbox and a Codex session commits, merges and fetches in a loop-made linked worktree"
# The scratch for the real-sandbox cases is outside /tmp (a default writable root, which would hide the effect); only that
# one mktemp directory is removed, by the trap, which replaces the one above with a list that still removes $tmp.
s5=
trap 'rm -rf "$tmp" "$s5"' EXIT
cat >"$tmp/dump.py" <<'EOF'
import json, sys
sys.path.insert(0, sys.argv[1] + "/harnesses")
import codex
op, wt, st, out = sys.argv[2:6]
if op == "start":
    argv, env, cwd = codex.command("start", wt, st, "the prompt", st + "/no-system-prompt.md", st + "/no-plugin")
else:
    argv, env, cwd = codex.command("resume", wt, st, "sid-1", "the prompt")
json.dump(argv, open(out, "w"))
EOF
cat >"$tmp/chk.py" <<'EOF'
import json, os, sys
mode, f = sys.argv[1:3]
argv = json.load(open(f))
rp = os.path.realpath
adds = [argv[i + 1] for i, a in enumerate(argv) if a == "--add-dir" and i + 1 < len(argv)]
if mode == "flags":
    i = argv.index("--sandbox")
    assert argv[i + 1] == "workspace-write", argv[i + 1]
    for bad in ("danger-full-access", "--dangerously-bypass-approvals-and-sandbox", "--yolo"):
        assert not any(bad in a for a in argv), bad
elif mode == "order":
    assert argv[-3] == "resume" and argv[-2] == "sid-1", argv[-3:]
    assert adds and all(i < len(argv) - 3 for i, a in enumerate(argv) if a == "--add-dir")
elif mode in ("has", "only"):
    state = rp(sys.argv[3])
    got = set(rp(a) for a in adds) - {state}
    want = set(rp(a) for a in sys.argv[4:])
    assert state in set(rp(a) for a in adds), "the state dir is not an --add-dir"
    if mode == "has":
        assert want <= got, "missing %s; the argv's --add-dir values: %s" % (sorted(want - got), adds)
    else:
        assert got == want, "got %s, want %s" % (sorted(got), sorted(want))
elif mode == "profile":
    state = rp(sys.argv[3])
    paths = []
    for a in adds:
        if rp(a) != state and a not in paths:
            paths.append(a)
    print("{" + ",".join('"%s"="write"' % a for a in paths) + "}")
EOF
g5=$tmp/g5
st5=$tmp/g5state
mkdir -p "$g5" "$st5"
gq() { git -c user.email=t@t -c user.name=t -c init.defaultBranch=main "$@"; }
# a plain clone with one commit, a linked worktree made by git worktree add, a non-git directory
gq init -q "$g5/plain" && : >"$g5/plain/a" && gq -C "$g5/plain" add a && gq -C "$g5/plain" commit -qm one
gq init -q "$g5/clone" && : >"$g5/clone/a" && gq -C "$g5/clone" add a && gq -C "$g5/clone" commit -qm one
gq -C "$g5/clone" worktree add -q -b feat "$g5/wt"
mkdir -p "$g5/nogit"
ck "S29-AC-5: set-up: the linked worktree's own git dir is <clone>/.git/worktrees/wt" test -d "$g5/clone/.git/worktrees/wt"
for op in start resume; do
	j=$tmp/argv-$op.json
	if python3 -I "$tmp/dump.py" "$src" "$op" "$g5/wt" "$st5" "$j" 2>"$tmp/dump.err"; then
		ck "S29-AC-5: a $op's argv keeps --sandbox workspace-write and holds none of danger-full-access, --dangerously-bypass-approvals-and-sandbox, --yolo" \
			python3 -I "$tmp/chk.py" flags "$j"
		ck "S29-AC-5: a $op's argv in a linked worktree adds the clone's git common dir with --add-dir" \
			python3 -I "$tmp/chk.py" has "$j" "$st5" "$g5/clone/.git"
		ck "S29-AC-5: a $op's argv in a linked worktree adds the worktree's own git dir <clone>/.git/worktrees/wt with --add-dir" \
			python3 -I "$tmp/chk.py" has "$j" "$st5" "$g5/clone/.git/worktrees/wt"
	else
		fail "S29-AC-5: could not build a $op's argv with codex.command"; head -n 4 "$tmp/dump.err" | sed 's/^/    /'
	fi
done
ck "S29-AC-5: a resume's --add-dir options come before 'resume <id> <prompt>', which stays last" \
	python3 -I "$tmp/chk.py" order "$tmp/argv-resume.json"
python3 -I "$tmp/dump.py" "$src" start "$g5/plain" "$st5" "$tmp/argv-plain.json" 2>/dev/null
ck "S29-AC-5: in a plain clone the argv keeps --sandbox workspace-write and adds the git dir (the common dir) with --add-dir" \
	sh -c 'python3 -I "$1" flags "$2" && python3 -I "$1" has "$2" "$3" "$4"' sh "$tmp/chk.py" "$tmp/argv-plain.json" "$st5" "$g5/plain/.git"
python3 -I "$tmp/dump.py" "$src" start "$g5/nogit" "$st5" "$tmp/argv-nogit.json" 2>/dev/null
ck "S29-AC-5: in a directory that is no git repository the argv has no --add-dir but the state dir's" \
	sh -c 'python3 -I "$1" flags "$2" && python3 -I "$1" only "$2" "$3"' sh "$tmp/chk.py" "$tmp/argv-nogit.json" "$st5"

# The real sandbox, no model call and no login: codex sandbox with a profile whose writable paths are the argv's git paths.
if command -v codex >/dev/null 2>&1; then
	mkdir -p "$HOME/.cache" || :
	s5=$(mktemp -d "$HOME/.cache/s29-test.XXXXXX") && [ -d "$s5" ] || exit 1
fi
if ! command -v codex >/dev/null 2>&1; then
	echo "SKIP: S29-AC-5: codex is not on PATH; the PR's rerun is its evidence"
elif [ -z "$s5" ]; then
	fail "S29-AC-5: no scratch directory under \$HOME/.cache for the sandbox cases"
else
	gq init -q --bare "$s5/origin.git"
	gq init -q "$s5/clone" && : >"$s5/clone/a" && gq -C "$s5/clone" add a && gq -C "$s5/clone" commit -qm one
	gq -C "$s5/clone" remote add origin "$s5/origin.git" && gq -C "$s5/clone" push -q origin main
	gq -C "$s5/clone" worktree add -q -b feat "$s5/wt"
	gq clone -q "$s5/origin.git" "$s5/other" && : >"$s5/other/b" && gq -C "$s5/other" add b && gq -C "$s5/other" commit -qm two \
		&& gq -C "$s5/other" push -q origin main
	python3 -I "$tmp/dump.py" "$src" start "$s5/wt" "$st5" "$tmp/argv-real.json" 2>/dev/null
	fs5=$(python3 -I "$tmp/chk.py" profile "$tmp/argv-real.json" "$st5" 2>"$tmp/prof.err")
	[ -n "$fs5" ] || fs5='{}'
	sbx() { (cd "$s5/wt" && codex sandbox -P gw -C "$s5/wt" -c 'permissions.gw.extends=":workspace"' -c "permissions.gw.filesystem=$fs5" -- "$@"); }
	denied() { ! sbx "$@"; }
	if ! sbx touch "$s5/wt/probe" >"$tmp/probe.out" 2>&1; then
		echo "SKIP: S29-AC-5: codex sandbox cannot run here; the PR's rerun is its evidence"
		head -n 3 "$tmp/probe.out" | sed 's/^/    /'
	else
		echo "x" >"$s5/wt/f" && gq -C "$s5/wt" add f
		ck "S29-AC-5: git commit exits 0 in the linked worktree under the sandbox the argv sets" sbx git -c user.email=t@t -c user.name=t commit -qm x
		ck "S29-AC-5: git fetch origin exits 0 in the linked worktree under the sandbox the argv sets" sbx git fetch -q origin
		ck "S29-AC-5: git merge --no-edit origin/main exits 0 in the linked worktree under the sandbox the argv sets" \
			sbx git -c user.email=t@t -c user.name=t merge -q --no-edit origin/main
		ck "S29-AC-5: a write outside the paths the argv names (the clone's working tree root) still fails under the sandbox" \
			denied touch "$s5/clone/outside-file"
		ck "S29-AC-5: the file that write tried to make does not exist" test ! -e "$s5/clone/outside-file"
	fi
fi
rm -rf "$s5"
s5=

echo "--- S29-AC-3: the real output of the rerun translates"
# the types, from the raw logs by `harness.py events`: each collab_tool_call item is `other`.
rnodetypes='start other text tool tool_result tool tool tool_result tool_result tool tool_result tool tool_result other other other other tool tool_result text other other other other tool tool_result tool tool_result other other tool tool_result tool tool_result text tool tool_result other other tool tool_result text result'
rtritypes='start other text tool tool_result tool tool tool tool_result tool_result tool_result tool tool_result tool tool_result text tool tool_result tool tool_result tool tool_result tool tool_result tool tool_result text result'
for c in node-x01-rerun triage-1-rerun; do
	f=$real/$c.jsonl
	ck "S29-AC-3: $c: the real raw log is not empty and holds a thread.started and a turn.completed line" \
		sh -c 'f=$1; [ -s "$f" ] && grep -q "\"type\": *\"thread.started\"" "$f" && grep -q "\"type\": *\"turn.completed\"" "$f"' sh "$f"
	d=$(newdir "s3-$c")
	hcodex record "$d" fresh <"$f" >"$d/session.jsonl" 2>"$d/err"
	ck "S29-AC-3: $c: the live events.jsonl has no garbled event" sh -c '! grep -q "\"garbled\"" "$1"' sh "$d/events.jsonl"
	ck "S29-AC-3: $c: every event type is one S25's fixtures give" typesok "$d/events.jsonl"
	case $c in node-x01-rerun) want=$rnodetypes ;; *) want=$rtritypes ;; esac
	types "$d/events.jsonl" >"$d/types" 2>&1
	echo "$want" >"$d/want"
	ck "S29-AC-3: $c: the event types in order are the recorded ones, result last" cmp "$d/types" "$d/want"
	ck "S29-AC-3: $c: the recorder passes the raw stream through" rawsame "$d/session.jsonl" "$f"
	ck "S29-AC-3: $c: the rebuilt events.jsonl equals the live one" rebuilt "$d"
done
ck "S29-AC-3: the real/ README names node-x01-rerun.jsonl and triage-1-rerun.jsonl" \
	sh -c 'grep -q "node-x01-rerun.jsonl" "$1" && grep -q "triage-1-rerun.jsonl" "$1"' sh "$real/README.md"

echo "--- S29-AC-6: the section 'Roles and session kinds under Codex' states the rerun"
# secgrep <README> <regex> [<name>]: exit 0 iff the section body (as secline finds it) matches the regex, case-insensitively;
# with a name, only the lines that start with "- <name>:" are searched.
secgrep() { python3 -I -c '
import re, sys
path, rx = sys.argv[1:3]
name = sys.argv[3] if len(sys.argv) > 3 else None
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
if name:
    body = [l for l in body if l.lower().startswith("- " + name.lower() + ":")]
sys.exit(0 if re.search(rx, "\n".join(body), re.I) else "the section%s has no match for %s" % (" line " + name if name else "", rx))' "$@"; }
secnot() { ! secgrep "$@"; }
for n in tester implementer reviewer; do
	ck "S29-AC-6: the section's line for $n says forked" secgrep "$hr" 'forked' "$n"
done
ck "S29-AC-6: the section names spawn_agent" secgrep "$hr" 'spawn_agent'
ck "S29-AC-6: the section names the model gpt-6.2-sol" secgrep "$hr" 'gpt-6\.2-sol'
ck "S29-AC-6: the section says the node build got past its first .git merge." secgrep "$hr" 'got past its first .git merge.'
ck "S29-AC-6: the section names the fix: the worktree's own git dir" secgrep "$hr" 'own git dir'
ck "S29-AC-6: the section no longer says A later issue changes the sandbox" secnot "$hr" 'A later issue changes the sandbox'
ck "S29-AC-6: the section no longer says the node build stopped at its first .git merge. (see the sandbox finding" \
	secnot "$hr" 'stopped at its first .git merge. \(see the sandbox finding'

echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1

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
ck "S25-AC-3: codex capabilities are exactly resume, role_session:implementer, role_session:reviewer, role_session:tester, role_sessions and usage (no bg-wait)" sh -c "[ \"$(caps)\" = resume,role_session:implementer,role_session:reviewer,role_session:tester,role_sessions,usage, ]"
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

# --- slice 2: the start and the resume of a session, its credentials, the preflight, the model and effort ----------------
# The fixture: a scratch git worktree, a state dir, a scratch CODEX_HOME holding a login marker, the fake codex first on PATH.
echo "--- S25-AC-1, S25-AC-4: run-session.sh starts and resumes a Codex session"
fakebin=$fx
ch=$tmp/codexhome
mkdir -p "$ch" && echo chatgpt >"$ch/fake-login" && echo '{"token":"CODEXLOGIN-S25-MARK"}' >"$ch/auth.json"
wt=$tmp/wt
mkdir -p "$wt" && git -C "$wt" init -q && echo tracked >"$wt/file.txt" && git -C "$wt" add file.txt \
	&& git -C "$wt" -c user.name=t -c user.email=t@t commit -q -m one
st=$tmp/state
mkdir -p "$st"
printf 'You are unattended.\nSYSPROMPT-MARK "quoted" \\ back\n' >"$st/unattended.md"
plugin=$tmp/plugin
mkdir -p "$plugin/skills/node" "$plugin/skills/triage"
echo '# node' >"$plugin/skills/node/SKILL.md"
echo '# triage' >"$plugin/skills/triage/SKILL.md"
# runs <logdir> <output file> <run-session.sh arguments>: one session under the fake codex, the provider variables set.
runs() {
	l=$1 o=$2; shift 2
	mkdir -p "$l"
	( cd "$tmp" && env HOME="$home" PATH="$fakebin:$PATH" SCHED_HARNESS=codex CODEX_HOME="$ch" FAKE_CODEX_LOG="$l" \
		FAKE_CODEX_OUTPUT="$fx/$o" CLAUDE_CODE_OAUTH_TOKEN=MK-oauth ANTHROPIC_API_KEY=MK-apikey ANTHROPIC_AUTH_TOKEN=MK-authtok \
		ANTHROPIC_BASE_URL=MK-baseurl GH_TOKEN=MK-gh GITHUB_TOKEN=MK-github NOODLEBOT_FORGE_TOKEN_SCRIPT=MK-forge \
		OPENAI_API_KEY=MK-openai CODEX_API_KEY=MK-codexkey bash "$src/run-session.sh" "$@" )
}
# argcheck <argv file> <kind> <prompt> <system prompt text> [<session id>]: the argv of a start or of a resume.
argcheck() {
	python3 -I -c '
import sys, tomllib
raw = open(sys.argv[1], "rb").read()
a = [x.decode() for x in raw.split(b"\0")[:-1]]
kind, prompt, sp, sid = sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
def need(c, m):
    if not c:
        sys.exit(m + " in " + repr(a))
need(a[:2] == ["codex", "exec"], "argv[0:2] is not codex exec")
need("--json" in a, "no --json")
need(a[-1] == prompt, "the prompt is not the last argument")
need(any(a[i] == "-c" and a[i + 1] == "approval_policy=\"never\"" for i in range(len(a) - 1)), "approvals are not off")
need(any(a[i] == "--sandbox" and a[i + 1] == "workspace-write" for i in range(len(a) - 1)), "no --sandbox workspace-write")
dv = [a[i + 1][len("developer_instructions="):] for i in range(len(a) - 1) if a[i] == "-c" and a[i + 1].startswith("developer_instructions=")]
need(len(dv) == 1, "not one developer_instructions")
need(tomllib.loads("x=" + dv[0])["x"] == sp, "developer_instructions is not the system prompt: " + dv[0])
if kind == "resume":
    i = a.index("resume") if "resume" in a else -1
    need(i > 1 and a[i + 1] == sid and i + 2 == len(a) - 1, "no adjacent `resume <id> <prompt>` at the end")
    need(all(x < i for x in [a.index("--json"), a.index("--sandbox"), a.index("developer_instructions=" + dv[0])]), "options after resume")
else:
    need("resume" not in a, "resume in a start")
' "$@"
}
cwdis() { [ "$(cat "$1/cwd")" = "$(cd "$2" && pwd -P)" ]; }
skillsok() { [ "$(wc -l <"$1/skills")" -ge 2 ] && for l in $(cat "$1/skills"); do [ -f "$2/$l/SKILL.md" ] || return 1; done; }
clean() { [ -z "$(git -C "$1" status --porcelain)" ] && git -C "$1" diff --quiet HEAD; }
rcis() { [ "$(cat "$1/session.rc" 2>/dev/null)" = "$2" ]; }
sp=$(python3 -I -c 'import sys; print(open(sys.argv[1]).read().rstrip("\n"))' "$st/unattended.md")

l1=$tmp/log1
runs "$l1" normal.jsonl "$wt" "$st" '$node B03' >"$st/session.jsonl" 2>"$st/err"
ck "S25-AC-1: a start ran codex (the fake saw an exec)" test -s "$l1/argv"
ck "S25-AC-1: start: argv is codex exec --json, approvals off, workspace-write, the system prompt as a TOML string, the prompt last" \
	argcheck "$l1/argv" start '$node B03' "$sp" ""
ck "S25-AC-1: start: the cwd is the worktree" cwdis "$l1" "$wt"
ck "S25-AC-1: start: the plugin's skills were reachable (links under .agents/skills to folders with a SKILL.md)" skillsok "$l1" "$wt"
ck "S25-AC-1: start: git status --porcelain is empty and the diff to HEAD is empty" clean "$wt"
ck "S25-AC-1: start: session.rc is 0" rcis "$st" 0
ck "S25-AC-1: start: events.jsonl holds the start event of the thread" grep -q '"type": "start"' "$st/events.jsonl"

# S25-AC-4: no Claude Code, GitHub, forge or OpenAI variable in the child; the login only in Codex's own folder
nomark() {
	if grep -E 'MK-(oauth|apikey|authtok|baseurl|gh|github|forge|openai|codexkey)' "$1/env" "$1/argv" >"$tmp/leak" 2>&1; then
		cat "$tmp/leak"; return 1
	fi
	if grep -E '^(CLAUDE_CODE_OAUTH_TOKEN|ANTHROPIC_API_KEY|ANTHROPIC_AUTH_TOKEN|ANTHROPIC_BASE_URL|GH_TOKEN|GITHUB_TOKEN|NOODLEBOT_FORGE_TOKEN_SCRIPT|OPENAI_API_KEY|CODEX_API_KEY)=' "$1/env" >"$tmp/leak"; then
		cat "$tmp/leak"; return 1
	fi
	return 0
}
ck "S25-AC-4: no provider, forge or API-key variable (name or value) reaches the codex child" nomark "$l1"
ck "S25-AC-4: CODEX_HOME stays in the codex child's environment" grep -qx "CODEX_HOME=$ch" "$l1/env"
ck "S25-AC-4: the login marker is in no argv, no recorded file and no file of the state dir" \
	sh -c '! grep -rq CODEXLOGIN-S25-MARK "$1" "$2"' sh "$l1" "$st"

echo "--- S25-AC-1: the resume"
sid=0197a1b2-c3d4-7e5f-8a6b-7c8d9e0f1a2b
printf 'RESUME-PROMPT line one.\nline two\n' >"$st/resume-prompt.md"
rm -f "$st/session.rc"
l2=$tmp/log2
runs "$l2" resumed-2.jsonl "$wt" "$st" '$node B03' "$sid" >>"$st/session.jsonl" 2>>"$st/err"
ck "S25-AC-1: a resume ran codex" test -s "$l2/argv"
ck "S25-AC-1: resume: codex exec ... resume <thread id> <resume prompt>, the same options before resume" \
	argcheck "$l2/argv" resume "$(cat "$st/resume-prompt.md")" "$sp" "$sid"
ck "S25-AC-1: resume: the cwd is the worktree" cwdis "$l2" "$wt"
ck "S25-AC-1: resume: session.rc is 0" rcis "$st" 0
ck "S25-AC-4: resume: no provider, forge or API-key variable reaches the codex child" nomark "$l2"
ck "S25-AC-4: the login marker is in no file of the logs and the state dir after the resume" \
	sh -c '! grep -rq CODEXLOGIN-S25-MARK "$1" "$2"' sh "$l2" "$st"

echo "--- S25-AC-10: the model and the effort in the argv of command()"
res=$tmp/ac10.res
python3 -I -c '
import importlib.util, sys
wt, st, plugin = sys.argv[1:4]
spec = importlib.util.spec_from_file_location("s25_codex", sys.argv[4])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
out = []
def call(op, **kw):
    if op == "start":
        r = m.command("start", wt, st, "PROMPT", st + "/unattended.md", plugin, **kw)
    else:
        r = m.command("resume", wt, st, "SID-1", "PROMPT", **kw)
    return r[0]
def efforts(a):
    return [a[i + 1] for i in range(len(a) - 1) if a[i] == "-c" and a[i + 1].startswith("model_reasoning_effort=")]
for op in ("start", "resume"):
    for e in ("low", "medium", "high", "xhigh", "max"):
        want = "xhigh" if e == "max" else e
        bad = []
        for mo in ("gpt-mark-haiku", "gpt-mark-sonnet", "gpt-mark-opus"):
            try:
                a = call(op, model=mo, effort=e)
            except Exception as x:
                bad.append("%s: %s" % (mo, type(x).__name__)); continue
            if a is None:
                bad.append(mo + ": no argv"); continue
            ok = any(a[i] == "--model" and a[i + 1] == mo for i in range(len(a) - 1))
            ok = ok and efforts(a) == ["model_reasoning_effort=" + want]
            if op == "resume" and "resume" in a:
                r = a.index("resume")
                ok = ok and a.index("--model") < r and a.index("model_reasoning_effort=" + want) < r
            elif op == "resume":
                ok = False
            if not ok:
                bad.append("%s: %r" % (mo, a))
        out.append("%s %s %s" % (op, e, "ok" if not bad else "FAILED " + "; ".join(bad)))
    try:
        a = call(op)
        ok = a is not None and "--model" not in a and efforts(a) == []
    except Exception as x:
        ok = False
    out.append("%s none %s" % (op, "ok" if ok else "FAILED"))
open(sys.argv[5], "w").write("\n".join(out) + "\n")
' "$wt" "$st" "$plugin" "$src/harnesses/codex.py" "$res" >"$tmp/ac10.err" 2>&1
for op in start resume; do
	for e in low medium high xhigh max; do
		ck "S25-AC-10: $op: effort $e and the model of each marker are in the argv (max is xhigh)" grep -q "^$op $e ok\$" "$res"
	done
	ck "S25-AC-10: $op: with no model and no effort neither --model nor model_reasoning_effort= is passed" grep -q "^$op none ok\$" "$res"
done

echo "--- S25-AC-5: preflight"
# pf [<profile>]: the preflight under SCHED_HARNESS=codex (SCHED_PROFILE only when given); pfout: its stderr.
pf() { env ${1:+SCHED_PROFILE=$1} SCHED_HARNESS=codex HOME="$home" CODEX_HOME="$ch" PATH="$fakebin:$PATH" python3 -I "$src/harness.py" preflight; }
pfout() { pf "$@" 2>&1 >/dev/null; }
notpf() { if pf "$@" >/dev/null 2>&1; then return 1; fi; }
namescodex() { "$@" | grep -qi codex; }
nokey() { ! "$@" | grep -q MARK; }
echo chatgpt >"$ch/fake-login"
ck "S25-AC-5: a ChatGPT login passes the preflight (exit 0)" pf
echo apikey >"$ch/fake-login"
ck "S25-AC-5: an API-key login fails the preflight (non-zero)" notpf
ck "S25-AC-5: the API-key failure names Codex" namescodex pfout
ck "S25-AC-5: the API-key failure does not print the key text" nokey pfout
rm -f "$ch/fake-login"
ck "S25-AC-5: no login fails the preflight (non-zero)" notpf
ck "S25-AC-5: the no-login failure names Codex" namescodex pfout
echo chatgpt >"$ch/fake-login"
ck "S25-AC-5: another profile (SCHED_PROFILE=anthropic) fails the preflight (non-zero)" notpf anthropic
ck "S25-AC-5: the other-profile failure names Codex" namescodex pfout anthropic

echo "--- S25-AC-4: every provider variable of the Claude Code backend, and the token variables, stay out of the codex child"
# The names come from PROVIDER_VARS of harnesses/claude_code.py (loaded by path), so the test follows that list.
python3 -I -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("s25_claude_code", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
names = list(m.PROVIDER_VARS) + ["FAKE_HARNESS_TOKEN", "OPENAI_API_KEY", "CODEX_API_KEY", "GH_TOKEN", "GITHUB_TOKEN", "NOODLEBOT_FORGE_TOKEN_SCRIPT"]
print("\n".join(dict.fromkeys(names)))
' "$src/harnesses/claude_code.py" >"$tmp/allvars" 2>"$tmp/allvars.err"
ck "S25-AC-4: the provider variable names were read from claude_code.py (at least the 10 of PROVIDER_VARS)" \
	sh -c '[ "$(wc -l <"$1")" -ge 10 ]' sh "$tmp/allvars"
allassign=$(sed 's/.*/&=MK-ALL-&/' "$tmp/allvars" | tr '\n' ' ')
# runall <logdir> <output file> <run-session.sh arguments>: one session under the fake codex, every one of those variables set.
runall() {
	l=$1 o=$2; shift 2
	mkdir -p "$l"
	( cd "$tmp" && env $allassign HOME="$home" PATH="$fakebin:$PATH" SCHED_HARNESS=codex CODEX_HOME="$ch" FAKE_CODEX_LOG="$l" \
		FAKE_CODEX_OUTPUT="$fx/$o" bash "$src/run-session.sh" "$@" )
}
# noneall <log dir>: none of the names at a line start of the recorded env, none of the markers in the env or the argv.
noneall() {
	[ -s "$1/env" ] || { echo "no recorded env"; return 1; }
	[ -s "$tmp/allvars" ] || { echo "no names"; return 1; }
	if grep -aE 'MK-ALL-' "$1/env" "$1/argv" >"$tmp/leak" 2>&1; then cat "$tmp/leak"; return 1; fi
	while read -r vn; do
		if grep -aq "^$vn=" "$1/env"; then echo "$vn is in the child env"; return 1; fi
	done <"$tmp/allvars"
	return 0
}
rm -f "$st/session.rc"
la=$tmp/log-all-start
runall "$la" normal.jsonl "$wt" "$st" '$node B03' >"$st/session-all.jsonl" 2>"$st/err-all"
ck "S25-AC-4: all variables set: a start ran codex" test -s "$la/argv"
ck "S25-AC-4: all variables set: no name and no marker in the child env of a start" noneall "$la"
lb=$tmp/log-all-resume
runall "$lb" resumed-2.jsonl "$wt" "$st" '$node B03' "$sid" >>"$st/session-all.jsonl" 2>>"$st/err-all"
ck "S25-AC-4: all variables set: a resume ran codex" test -s "$lb/argv"
ck "S25-AC-4: all variables set: no name and no marker in the child env of a resume" noneall "$lb"

echo "--- S25-AC-1: a tracked skill link of the worktree is left alone"
wt2=$tmp/wt2
st2=$tmp/state2
mkdir -p "$wt2/docs" "$wt2/.agents/skills" "$st2"
echo docs >"$wt2/docs/README.md"
cp "$st/unattended.md" "$st2/unattended.md"
git -C "$wt2" init -q && ln -s ../../docs "$wt2/.agents/skills/noodlebot-node" \
	&& git -C "$wt2" add -A && git -C "$wt2" -c user.name=t -c user.email=t@t commit -q -m tracked-link
lk=$wt2/.agents/skills/noodlebot-node
l3=$tmp/log3
runs "$l3" normal.jsonl "$wt2" "$st2" '$node B03' >"$st2/session.jsonl" 2>"$st2/err"
ck "S25-AC-1: tracked link: a start in that worktree ran codex" test -s "$l3/argv"
ck "S25-AC-1: tracked link: the tracked .agents/skills/noodlebot-node still points to ../../docs" \
	sh -c '[ -L "$1" ] && [ "$(readlink "$1")" = ../../docs ]' sh "$lk"
ck "S25-AC-1: tracked link: git status --porcelain of that worktree is empty after the start" clean "$wt2"

# --- slice 3: the recorded harness, the choice of the backend by it, the README lines ----------------------------------------
echo "--- S25-AC-7: a Codex session records its harness and profile"
ck "S25-AC-7: a start through run-session.sh under SCHED_HARNESS=codex wrote codex to <state>/harness" \
	sh -c '[ "$(cat "$1/harness" 2>/dev/null)" = codex ]' sh "$st"
ck "S25-AC-7: ... and codex to <state>/profile" sh -c '[ "$(cat "$1/profile" 2>/dev/null)" = codex ]' sh "$st"
startsprof() { grep '"type": "start"' "$1/events.jsonl" >"$tmp/starts.ev" && [ -s "$tmp/starts.ev" ] && ! grep -v '"profile": "codex"' "$tmp/starts.ev" | grep -q .; }
ck "S25-AC-7: every start event of that session carries profile codex" startsprof "$st"
rm -f "$st/harness" "$st/session.rc"
l4=$tmp/log4
runs "$l4" resumed-2.jsonl "$wt" "$st" '$node B03' "$sid" >>"$st/session.jsonl" 2>>"$st/err"
ck "S25-AC-7: a resume through run-session.sh writes codex to <state>/harness again" \
	sh -c '[ "$(cat "$1/harness" 2>/dev/null)" = codex ]' sh "$st"

# hany <harness|""> <harness.py arguments>: harness.py with SCHED_HARNESS set to the name (empty: unset).
hany() { s=$1; shift; env -u SCHED_HARNESS ${s:+SCHED_HARNESS=$s} HOME="$home" python3 -I "$src/harness.py" "$@"; }
typesof() { python3 -I -c 'import json, sys
print(" ".join(json.loads(l)["type"] for l in open(sys.argv[1]) if l.strip()))' "$1"; }
# sametypes <harness|""> <state dir> <expected .events>: harness.py events --no-write gives those event types in that order.
sametypes() {
	hany "$1" events --no-write "$2" >"$tmp/ev.out" 2>"$tmp/ev.err" || { cat "$tmp/ev.err"; return 1; }
	a=$(typesof "$tmp/ev.out") e=$(typesof "$3")
	[ -n "$e" ] && [ "$a" = "$e" ] || { echo "types: $a"; echo "expected: $e"; return 1; }
}
# statok <harness|""> <state dir>: log-stat prints JSON with the path <dir>/session.jsonl and its size.
statok() {
	hany "$1" log-stat "$2" >"$tmp/ls.out" 2>"$tmp/ls.err" || { cat "$tmp/ls.err"; return 1; }
	python3 -I -c 'import json, os, sys
d = json.load(open(sys.argv[1]))
p = os.path.join(sys.argv[2], "session.jsonl")
if d.get("path") != p or d.get("size") != os.path.getsize(p):
    sys.exit("log-stat: %r, expected path %s size %d" % (d, p, os.path.getsize(p)))' "$tmp/ls.out" "$2"
}
cdir=$tmp/s7-claude
mkdir -p "$cdir" && cp "$src/testdata/harness/normal.jsonl" "$cdir/session.jsonl" && echo claude-code >"$cdir/harness"
nhdir=$tmp/s7-nofile
mkdir -p "$nhdir" && cp "$src/testdata/harness/normal.jsonl" "$nhdir/session.jsonl"
xdir=$tmp/s7-codex
mkdir -p "$xdir" && cp "$fx/normal.jsonl" "$xdir/session.jsonl" && echo codex >"$xdir/harness"
ck "S25-AC-7: a Claude Code folder (harness file claude-code) read under SCHED_HARNESS=codex gives the Claude Code events" \
	sametypes codex "$cdir" "$src/testdata/harness/normal.events"
ck "S25-AC-7: a folder with no harness file read under SCHED_HARNESS=codex is read as claude-code" \
	sametypes codex "$nhdir" "$src/testdata/harness/normal.events"
ck "S25-AC-7: a Codex folder (harness file codex) read with SCHED_HARNESS unset gives the Codex events" \
	sametypes "" "$xdir" "$fx/normal.events"
ck "S25-AC-7: a Codex folder read under SCHED_HARNESS=fake gives the Codex events" sametypes fake "$xdir" "$fx/normal.events"
ck "S25-AC-7: log-stat of the Claude Code folder under SCHED_HARNESS=codex" statok codex "$cdir"
ck "S25-AC-7: log-stat of the Claude Code folder with SCHED_HARNESS unset" statok "" "$cdir"
ck "S25-AC-7: log-stat of the Codex folder under SCHED_HARNESS=codex" statok codex "$xdir"
ck "S25-AC-7: log-stat of the Codex folder with SCHED_HARNESS unset" statok "" "$xdir"
# D6: the pickup's small-start records the harness it ran under, so its events are read back through the same backend
sd=$tmp/s7-small
mkdir -p "$sd" && echo 'pick one' >"$sd/prompt.md"
SCHED_HARNESS=fake FAKE_HARNESS_SCRIPT="$src/testdata/harness/normal.events" HOME="$home" \
	python3 -I "$src/harness.py" small-start "$sd" "$sd/prompt.md" >"$sd/session.jsonl" 2>"$sd/err"
ck "S25-AC-7: harness.py small-start under SCHED_HARNESS=fake writes fake to <state>/harness" \
	sh -c '[ "$(cat "$1/harness" 2>/dev/null)" = fake ]' sh "$sd"

echo "--- S25-AC-8: the README lines"
hr=$src/harnesses/README.md
# every one of the four harness cells (columns 3 to 6 when a row is split on |) of the op:capabilities row names roles
rolecells() {
	awk -F'|' '/^\| *`op:capabilities`/ { found = 1; for (i = 3; i <= 6; i++) if ($i !~ /roles/) { print "column " i " lacks roles"; bad = 1 } }
		END { exit (found && !bad) ? 0 : 1 }' "$hr"
}
ck "S25-AC-8: the op:capabilities row of scheduler/harnesses/README.md names roles in each of its four harness cells" rolecells
codexline() { grep -i 'SCHED_HARNESS' "$src/../README.md" | grep -i codex | grep -qi role; }
ck "S25-AC-8: README.md has a SCHED_HARNESS line naming codex and saying role-dispatching sessions do not run under it" codexline
claimline() { grep -i 'SCHED_HARNESS' "$src/../README.md" | grep -i codex | grep -i 'role-dispatching' | grep -qi 'do not run'; }
ck "S25-AC-8: README.md's SCHED_HARNESS line says role-dispatching sessions do not run under codex" claimline

echo "--- S25-AC-10: the README's Codex column holds the effort table"
# The format the implementer writes in the Codex cell (column 4) of the op:start row of scheduler/harnesses/README.md: five
# pairs, each a backticked Codex-side name, a space, the arrow (U+2192), a space and a backticked level:
#   `low` → `low`, `medium` → `medium`, `high` → `high`, `xhigh` → `xhigh`, `max` → `xhigh`
codexcell() { awk -F'|' '/^\| *`op:start`/ { print $4 }' "$hr"; }
cellhas() { codexcell | grep -qF -- "$1"; }
for pair in '`low` → `low`' '`medium` → `medium`' '`high` → `high`' '`xhigh` → `xhigh`' '`max` → `xhigh`'; do
	ck "S25-AC-10: the Codex cell of the op:start row holds $pair" cellhas "$pair"
done

echo "--- S25-AC-7: a resume keeps the harness the state folder records"
rst=$tmp/state-rk
mkdir -p "$rst"
cp "$st/unattended.md" "$rst/unattended.md"
printf 'RESUME-PROMPT rk.\n' >"$rst/resume-prompt.md"
echo fake >"$rst/harness"
rklog=$tmp/rk-harness.log
rkcodex=$tmp/log-rk
( export FAKE_HARNESS_LOG="$rklog" FAKE_HARNESS_RESUME_SCRIPT="$src/testdata/harness/normal.events"
	runs "$rkcodex" normal.jsonl "$wt" "$rst" '$node B03' "$sid" >"$rst/session.jsonl" 2>"$rst/err" )
ck "S25-AC-7: a resume under SCHED_HARNESS=codex of a folder recording fake leaves <state>/harness saying fake" 	sh -c '[ "$(cat "$1/harness" 2>/dev/null)" = fake ]' sh "$rst"
ck "S25-AC-7: ... the resume ran through the fake backend (FAKE_HARNESS_LOG has a line starting resume )" 	sh -c 'grep -q "^resume " "$1" 2>/dev/null' sh "$rklog"
ck "S25-AC-7: ... and the fake codex recorded no exec for it" sh -c '[ ! -s "$1/argv" ]' sh "$rkcodex"

echo "--- S25-AC-5: preflight exits 2 on another profile"
echo chatgpt >"$ch/fake-login"
pfrc() { pf "$@" >/dev/null 2>&1; echo $?; }
ck "S25-AC-5: SCHED_HARNESS=codex SCHED_PROFILE=anthropic harness.py preflight exits exactly 2" \
	sh -c "[ \"$(pfrc anthropic)\" = 2 ]"
ck "S25-AC-5: ... and names codex on stderr" namescodex pfout anthropic
fakepfrc() { SCHED_HARNESS=fake FAKE_HARNESS_PREFLIGHT=fail HOME="$home" python3 -I "$src/harness.py" preflight >/dev/null 2>&1; echo $?; }
ck "S25-AC-5: SCHED_HARNESS=fake FAKE_HARNESS_PREFLIGHT=fail harness.py preflight still exits 1" \
	sh -c "[ \"$(fakepfrc)\" = 1 ]"


echo
[ "$fails" = 0 ] && { echo "all passed"; exit 0; }
echo "$fails failed"; exit 1

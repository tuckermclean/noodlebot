# Shared by scheduler/loop-s36-end.test.sh (bash; source it after loop-s23.sh, loop-s23-model.sh, loop-s32.sh, loop-s33.sh and loop-s36.sh): the
# fixture of the S36 end runs (a role session that breaks its rule). A run is loop-s36.sh's (a Codex pool and a Claude pool, a node call that
# makes role requests), with:
#   the fake claude   loop-s33.sh's, and a ROLE call (--agent <name>) first writes the path that rec/role.write lists for that agent
#                     (one "<agent> <path>" a line; the path is relative to its working folder, the unit's worktree), then prints its
#                     result and ends at once with rc 0 (so the violation, not the rc, ends the request failed). An agent that
#                     role.write does not list writes nothing.
#   the fake codex    (testdata/harness/codex/codex): with FAKE_CODEX_WRITE=<path> every exec writes that path (relative to its working
#                     folder, the worktree); with FAKE_CODEX_COUNT=<file> every exec appends a line to the file
#   s36end_loop <tag>      the loop on both pools (s36loop's; the Codex pool's profile has HARNESS=codex alone: a real start), with the fake codex writing src/app.c and counting its execs in codexlog/count
#   s36end_write <tag> <agent> <path>   the fake claude's role calls of that agent write the path
#   s36end_ready <tag>     the node call is alive (its worktree is known)
#   s36end_base <tag>      the worktree as it is now: HEAD, `git status --porcelain --ignored`, every path outside .git, and the cksum of
#                          each file outside .git (the worktree is the working folder of the node call)
#   s36end_same <tag>      the worktree is as s36end_base recorded it
#   s36end_wt <tag>        the worktree's path
#   s36end_has_result <tag> <n>        roles/<n>/result.json exists
#   s36end_rolecalls <tag>            the number of role calls of the fake claude (the calls with --agent)
#   s36end_codex_execs <tag>           the number of execs of the fake codex
#   s36end_result_ok <tag> <n> <name> <reason text>   roles/<n>/result.json: outcome failed, reason `role violation: ` + the text, report the
#                          empty string, one route (name, outcome failed)
#   s36end_noreport <tag> <n>          roles/<n>/ holds no report.md
#   s36end_wait_ok <tag> <n> <reason text>   roles.py wait --id <n> --timeout 5: exit 0, one JSON line: outcome failed, the reason, report
#                          empty, no report path (no report.md, no folder of the request in it)
#   s36end_line_ok <tag> <n> <guard> <name> <reason text>   exactly one status-log line says `role violation`; it holds A01, `role request <n>`,
#                          the guard role, the route's model name and the reason text
#   s36end_violation_ok <tag> <n> <reason text>   roles/<n>/violation holds the reason, one line; session.rc holds 0 (the session's own)
S36E_TESTER_REASON="the tester may write only test and fixture paths; src/app.c is not one"
S36E_IMPLEMENTER_REASON="the implementer may not write test, fixture or spec paths"
S36E_REVIEWER_REASON="the reviewer role is read-only"
cat >"$S23/bin/claude" <<'EOT'
#!/bin/sh
rec=${S23_REC:?S23_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0 prev= agent=
for a in "$@"; do
	i=$((i + 1)); printf '%s' "$a" >"$d/arg.$i"
	[ "$prev" = --agent ] && agent=$a
	prev=$a
done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '{"type":"system","subtype":"init","session_id":"sid-s33-%s"}\n' "$n"
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
t=0
if [ -n "$agent" ]; then   # a role session: it writes the path listed for its agent, and ends well
	if [ -s "$rec/role.write" ]; then
		while read -r ag p; do
			if [ "$ag" = "$agent" ] && [ -n "$p" ]; then mkdir -p "$(dirname "$p")" && printf 'x\n' >"$p"; fi
		done <"$rec/role.write"
	fi
	printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}\n' "S33-REPORT-MARKER-5150"
	exit 0
fi
[ -n "${NOODLEBOT_ROLES:-}" ] || : >"$d/no-roles"
while [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do
	if [ -s "$rec/roles.todo" ] && [ -n "${NOODLEBOT_ROLES:-}" ] && mv "$rec/roles.todo" "$d/roles.todo" 2>/dev/null; then
		k=0
		while read -r role rung ag; do
			k=$((k + 1))
			printf 'S33-PROMPT-MARKER %s %s\n' "$role" "$k" >"$d/prompt.$k"
			id=$($NOODLEBOT_ROLES start --role "$role" --rung "$rung" --agent "$ag" --prompt-file "$d/prompt.$k" 2>"$d/roles.err.$k" </dev/null) &&
				printf '%s\n' "$id" >>"$d/role.ids"
		done <"$d/roles.todo"
	fi
	sleep 0.1; t=$((t + 1))
done
exit 0
EOT
chmod +x "$S23/bin/claude"

s36end_loop() {
	local t=$1; shift
	mkdir -p "$S23/$t/nb/plugin/hooks" && cp "$src/../plugin/hooks/guard.py" "$S23/$t/nb/plugin/hooks/guard.py"   # the guard the result check judges by (<plugin>/hooks/guard.py)
	mkdir -p "$S23/$t/nb/plugin/hooks" && cp "$src/../plugin/hooks/codex.py" "$S23/$t/nb/plugin/hooks/codex.py"   # S42: a guarded roles/<n> start needs the adapter
	s23profile "$t" poolcodex HARNESS=codex   # a codex profile takes no AUTH key (s36new's file, with AUTH=oauth, cannot start a session)
	s23loop "$t" SCHED_PROFILES=poolalpha,poolcodex CODEX_HOME="$S23/$t/codexhome" FAKE_CODEX_LOG="$S23/$t/codexlog" \
		FAKE_CODEX_OUTPUT="$src/testdata/harness/codex/normal.jsonl" FAKE_CODEX_COUNT="$S23/$t/codexlog/count" "$@"
}
s36end_write() { printf '%s %s\n' "$2" "$3" >>"$S23/$1/rec/role.write"; }
s36end_wt() { cat "$S23/$1/rec/1/pwd" 2>/dev/null; }
s36end_ready() { [ -s "$S23/$1/rec/1/pid" ] && [ -d "$(s36end_wt "$1")" ]; }
s36end_snap() {   # <tag>: the worktree's state, on stdout
	local wt; wt=$(s36end_wt "$1")
	[ -d "$wt" ] || return 1
	git -C "$wt" rev-parse HEAD || return 1
	git -C "$wt" status --porcelain --ignored || return 1
	( cd "$wt" && find . -path ./.git -prune -o -print | LC_ALL=C sort && find . -path ./.git -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 cksum )
}
s36end_base() { s36end_snap "$1" >"$S23/$1/wt.before" && [ -s "$S23/$1/wt.before" ]; }
s36end_same() { [ -s "$S23/$1/wt.before" ] && s36end_snap "$1" >"$S23/$1/wt.after" && cmp -s "$S23/$1/wt.before" "$S23/$1/wt.after"; }
s36end_has_result() { [ -s "$(s33rdir "$1" "$2")/result.json" ]; }
s36end_rolecalls() {
	local d n=0
	for d in "$S23/$1/rec"/[0-9]*; do
		[ -s "$d/pid" ] && grep -qxF -- --agent "$d"/arg.* 2>/dev/null && n=$((n + 1))
	done
	echo "$n"
}
s36end_codex_execs() { local n; n=$(grep -c . "$S23/$1/codexlog/count" 2>/dev/null); echo "${n:-0}"; }
s36end_result_ok() {
	python3 -I -c 'import json, sys
f, name, text = sys.argv[1:]
v = json.load(open(f))
r = v.get("routes")
ok = v.get("outcome") == "failed" and str(v.get("reason", "")).startswith("role violation: ")
ok = ok and text in str(v.get("reason", "")) and v.get("report") == ""
ok = ok and isinstance(r, list) and len(r) == 1 and r[0].get("name") == name and r[0].get("outcome") == "failed"
sys.exit(0 if ok else 1)' "$(s33rdir "$1" "$2")/result.json" "$3" "$4" 2>/dev/null
}
s36end_noreport() { [ -d "$(s33rdir "$1" "$2")" ] && [ ! -e "$(s33rdir "$1" "$2")/report.md" ]; }
s36end_wait_ok() {
	local t=$1 id=$2 out rc=0 q
	q=$(s33rdir "$t" "$id")
	out=$(env NOODLEBOT_STATE="$(s33unit "$t")" NOODLEBOT_ROLES_POLL=0.1 python3 -I "$S23/$t/nb/scheduler/roles.py" wait --id "$id" --timeout 5 2>/dev/null) || rc=$?
	[ "$rc" = 0 ] || return 1
	[ "$(printf '%s\n' "$out" | grep -c .)" = 1 ] || return 1
	s23has "$out" '"outcome": "failed"' && s23has "$out" 'role violation: ' && s23has "$out" "$3" || return 1
	s23has "$out" 'report.md' && return 1
	s23has "$out" "$q" && return 1
	printf '%s\n' "$out" | python3 -I -c 'import json, sys
v = json.loads(sys.stdin.read())
sys.exit(0 if v.get("report") == "" else 1)' 2>/dev/null
}
s36end_line_ok() {
	local t=$1 id=$2 l
	[ "$(grep -cF 'role violation' "$(s23log "$t")" 2>/dev/null)" = 1 ] || return 1
	l=$(grep -F 'role violation' "$(s23log "$t")" | sed 's/^[^ ]* //')
	s23has "$l" A01 && s23has "$l" "$3" && s23has "$l" "$4" && s23has "$l" "$5" &&
		printf '%s\n' "$l" | grep -qE "role request $id([^0-9A-Za-z]|\$)"
}
s36end_violation_ok() {
	local f; f=$(s33rdir "$1" "$2")/violation
	[ -s "$f" ] && [ "$(grep -c . "$f")" = 1 ] && grep -qF -- "$3" "$f" && [ "$(cat "$(s33rdir "$1" "$2")/session.rc" 2>/dev/null)" = 0 ]
}

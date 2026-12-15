# Shared by scheduler/loop-s17*.test.sh (bash; source it after loop-prelude.sh): the fixture of the S17 (review-loop) runs.
# Everything lives under $S17 (= $tmp/S17, a folder named after the node); a run is a "tag" whose folders are
# $S17/<tag>/{home,data,rec,s12,forge,nb,work}:
#   home      the run's HOME: token scripts (the fake home's token prints the n00dl3b0t marker, reviewer-token the
#             reviewer's marker), oauth-token, reviewer-login, login (n00dl3b0t[bot]), units (S12 session scope)
#   data      the runtime root (NOODLEBOT_DATA): repos/forge (a clone of forge/repo.git) and state/forge (the loop's state)
#   forge     the fake forge's state folder (testdata/forge): repo.git, prs.json, ci_runs.json, ...
#   rec       what the fake claude records, one folder <n> per call (arg.<i>, argc, env, pwd, pid; draft.rc, draft.out for
#             a review session)
#   s12       the S12 fake systemd-run/systemctl log folder (S12_LOG)
#   nb        the scheduler copy the loop runs from; reviewer.py there is a wrapper around reviewer-real.py that logs
#             every call's argv and environment to $S17/<tag>/reviewer.calls
# The runs are real loops (SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 SCHED_THROTTLE=0 PICKUP=0, the start
# queue off unless a run sets SCHED_RAMP=1) under env -i with the fake gh, the fake claude and the S12 fakes on PATH.
# A review session's fake claude finds its job folder from the prompt, writes draft.json, runs job/draft, and prints a result
# line holding S17-REVIEW-LOG-MARKER (S17_MODE=moved: it first moves the PR's head to S17_NEWSHA on S17_HEAD_BRANCH).
# The functions:
#   s17new <tag>                       the folders, scheduler copy, reviewer wrapper, home files and an empty fake forge of a run
#   s17branch <tag> <br> <file> <text> <msg>   a branch of main with one commit pushed to forge/repo.git; prints its sha
#   s17commit <tag> <br> <file> <text> <msg>   another commit on <br>, pushed; prints its sha
#   s17pr <tag> <n> <branch> <sha> <login> <is_bot 0|1> [draft 0|1] [fork 0|1]   an open PR in the world
#   s17ci <tag> <run> <branch> <sha> [status] [conclusion]   a CI run of the head
#   s17policy <tag> <file>             the run's ~/.config/noodlebot/models.json (written beside it and renamed into place)
#   s17state/s17log <tag>              the run's state folder / status log
#   s17loop <tag> [VAR=value...]       the loop of fake:$S17/<tag>/forge in the background (its pid in <tag>/loop.pid)
#   s17stop <tag>                      the loop goes
#   s17ticks <n> <tag>...              each of those loops has started n more ticks (its heartbeat changed n times), at once
#   s17calls <tag>, s17called <tag> <n>   at least / exactly n calls are recorded
#   s17arg <tag> <n> <i>, s17argc <tag> <n>   argument i / number of arguments of call n
#   s17env <tag> <n> <NAME>, s17set <tag> <n> <NAME>, s17unset <tag> <n> <NAME>
#   s17hasarg <tag> <n> <exact>        call n has an argument exactly <exact>
#   s17nflag <tag> <n> <flag>, s17flagval <tag> <n> <flag>, s17flag_is <tag> <n> <flag> <v>, s17nomodelflags <tag> <n>
#   s17rev_argv <tag> <subcmd> <flag>  the value of <flag> in the first reviewer.py call whose subcommand is <subcmd>
#   s17rev_env <tag> <subcmd> <NAME>   that call's environment variable <NAME>
#   s17rev_n <tag> <subcmd>            how many reviewer.py calls used <subcmd>
#   s17review_n <tag> <pr> [<sha>]     how many reviews the fake forge holds for the PR (at <sha> when given)
#   s17review_one <tag> <pr> <sha> <login> [state]   exactly one review of the PR at <sha> by <login> (and <state>)
#   s17record_outcome <job>            record.json's outcome (empty when there is none)
#   s17ok <tag> <name> <cmd...>        PASS or FAIL (a run's first FAIL shows the end of its status log)
#   s17okw <tag> <name> <s> <cmd...>   a positive wait, PASS when the command succeeds within <s> s; once one wait has failed
#                                      every later wait is 0.2 s, so a run against a missing feature ends quickly
unset SCHED_PROFILE SCHED_HARNESS NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN SCHED_SCOPE_ISSUES
unset SCHED_THROTTLE SCHED_MAX SCHED_MACHINE_MAX SCHED_START_GAP SCHED_STARVE SCHED_UNITS SCHED_MEMORY_MAX
unset SCHED_SWAP_MAX SCHED_MEMINFO SCHED_OOM_ADJ PICKUP
S17=$tmp/S17
mkdir -p "$S17/bin" || exit 1
S17_REV='n00dl3b0t-reviewer[bot]'
S17_BOT='n00dl3b0t[bot]'
S17_REV_MARK='S17-reviewer-token-marker-77a'
S17_BOT_MARK='S17-bot-token-marker-33b'
S17_OAUTH='S17-oauth-marker-55c'

cat >"$S17/bin/gh" <<'EOT'
#!/bin/sh
case " $* " in
*"/issues?labels=noodlebot"*) echo '[]' ;;
*"/events"*) echo '[]' ;;
esac
exit 0
EOT
cp "$src/testdata/s12/systemd-run.sh" "$S17/bin/systemd-run"
cp "$src/testdata/s12/systemctl.sh" "$S17/bin/systemctl"

# The fake claude: one folder per call under $S17_REC, made with mkdir (two calls at once get two folders). A review
# session (the prompt names its job folder) writes draft.json, runs job/draft, and prints a result line holding the log
# marker. S17_MODE=moved: before exiting, move the PR's head to S17_NEWSHA (once).
cat >"$S17/bin/claude" <<'EOT'
#!/bin/sh
rec=${S17_REC:?S17_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0 prev= prompt=
for a in "$@"; do
	i=$((i + 1))
	printf '%s' "$a" >"$d/arg.$i"
	[ "$prev" = "-p" ] && prompt=$a
	prev=$a
done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
job=$(printf '%s\n' "$prompt" | sed -n 's/^.*The job folder is \(.*\)\. Its context folder.*$/\1/p' | head -n 1)
sid="sid-s17-${S17_TAG:-x}-$n"
rf=$(dirname "$rec")/revfail
if [ -n "$job" ] && [ -f "$rf" ] && grep -qx -- "$n" "$rf"; then
	printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$sid"
	printf '{"type":"result","subtype":"success","is_error":false,"result":"S17-REVIEW-FAIL-%s"}\n' "$sid"
	exit 0
fi
rb=$(dirname "$rec")/revbad
if [ -n "$job" ] && [ -f "$rb" ] && grep -qx -- "$n" "$rb"; then
	printf 'not json\n' >"$job/draft.json"
	sh "$job/draft" "$job/draft.json" >"$d/draft.out" 2>&1
	printf '%s\n' "$?" >"$d/draft.rc"
	printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$sid"
	printf '{"type":"result","subtype":"success","is_error":false,"result":"S17-REVIEW-BAD-%s"}\n' "$sid"
	exit 0
fi
rh=$(dirname "$rec")/revhold
if [ -f "$rh" ] && grep -qx -- "$n" "$rh"; then
	rhf=$(dirname "$rec")/hold
	rt=0
	while [ -e "$rhf" ] && [ "$rt" -lt 3000 ]; do sleep 0.1; rt=$((rt + 1)); done
fi
if [ -z "$job" ]; then
	printf '{"type":"result","subtype":"success","is_error":false,"result":"S17-nonreview-%s"}\n' "$sid"
	exit 0
fi
cat >"$job/draft.json" <<'JSON'
{"verdict":"approve","summary":"S17 review summary.","findings":[],"threads":[],"frozen_lines_changed":0,"owner_decision":[],"ci":[]}
JSON
sh "$job/draft" "$job/draft.json" >"$d/draft.out" 2>&1
printf '%s\n' "$?" >"$d/draft.rc"
if [ "${S17_MODE:-}" = moved ] && [ ! -e "$rec/moved.done" ]; then
	: >"$rec/moved.done"
	git -C "$S17_FORGE/repo.git" update-ref "refs/heads/$S17_HEAD_BRANCH" "$S17_NEWSHA" || exit 1
	python3 -I - "$S17_FORGE" "$S17_PR" "$S17_NEWSHA" <<'PY'
import json, os, sys
f, n, sha = sys.argv[1], sys.argv[2], sys.argv[3]
p = os.path.join(f, "prs.json")
prs = json.load(open(p, encoding="utf-8"))
for pr in prs:
    if str(pr.get("number")) == n:
        pr["head_sha"] = sha
open(p + ".tmp", "w", encoding="utf-8").write(json.dumps(prs))
os.replace(p + ".tmp", p)
PY
fi
if [ -n "${S17_HOLD:-}" ]; then
	t=0
	while [ -e "$S17_HOLD" ] && [ "$t" -lt 3000 ]; do sleep 0.1; t=$((t + 1)); done
fi
printf '{"type":"system","subtype":"init","session_id":"%s"}\n' "$sid"
printf '{"type":"result","subtype":"success","is_error":false,"result":"S17-REVIEW-LOG-MARKER-%s"}\n' "$sid"
exit 0
EOT
chmod +x "$S17/bin/gh" "$S17/bin/claude" "$S17/bin/systemd-run" "$S17/bin/systemctl"

s17new() {
	local t=$1 d=$S17/$1 h=$S17/$1/home/.config/noodlebot
	mkdir -p "$h" "$d/data/repos" "$d/rec" "$d/s12" "$d/forge" "$d/nb/scheduler/harnesses" \
		"$d/nb/scheduler/forges" "$d/nb/scheduler/testdata/forge" "$d/nb/plugin" "$d/bin" || exit 1
	cp_scheduler "$d/nb/scheduler"
	cp "$src"/harnesses/*.py "$d/nb/scheduler/harnesses/"
	cp "$src"/forges/*.py "$d/nb/scheduler/forges/"
	cp -R "$src/../plugin/." "$d/nb/plugin/" || exit 1
	cp "$src"/testdata/forge/*.py "$d/nb/scheduler/testdata/forge/"
	cp "$d/nb/scheduler/reviewer.py" "$d/nb/scheduler/reviewer-real.py"
	cat >"$d/nb/scheduler/reviewer.py" <<'PY'
import json, os, subprocess, sys
here = os.path.dirname(os.path.realpath(__file__))
a = sys.argv[1:]
p = subprocess.run([sys.executable, "-I", os.path.join(here, "reviewer-real.py")] + a,
                   stdout=subprocess.PIPE, stderr=subprocess.PIPE)
sys.stdout.buffer.write(p.stdout)
sys.stdout.buffer.flush()
sys.stderr.buffer.write(p.stderr)
sys.stderr.buffer.flush()
q = os.environ.get("S17_REVCALLS")
if q:
    env = {k: v for k, v in os.environ.items() if k.startswith(("NOODLEBOT_FORGE", "S17_"))}
    with open(q, "a", encoding="utf-8") as f:
        f.write(json.dumps({"argv": a, "env": env}) + "\n")
sys.exit(p.returncode)
PY
	printf '#!/bin/sh\necho %s\n' "$S17_BOT_MARK" >"$h/token"
	printf '%s\n' "$S17_OAUTH" >"$h/oauth-token"
	printf '#!/bin/sh\necho %s\n' "$S17_REV_MARK" >"$h/reviewer-token"
	printf '%s\n' "$S17_REV" >"$h/reviewer-login"
	printf '%s\n' "$S17_BOT" >"$h/login"
	: >"$h/units"
	chmod +x "$h/token" "$h/reviewer-token"
	: >"$d/reviewer.calls"
	git init -q -b main "$d/work" || exit 1
	mkdir -p "$d/work/docs"
	printf 'nodes: []\n' >"$d/work/docs/graph.yaml"
	cat >"$d/work/AGENTS.md" <<'EOF'
# AGENTS

## Building a node

In this repository the frozen paths are `scheduler/*.test.sh`.
The **Spec files:** are `SPEC.md` and `nodes/`.
EOF
	printf 'base\n' >"$d/work/README.md"
	git -C "$d/work" add -A && git -C "$d/work" -c user.name=t -c user.email=t@t commit -q -m init || exit 1
	git clone -q --bare "$d/work" "$d/forge/repo.git" || exit 1
	git clone -q "$d/forge/repo.git" "$d/data/repos/forge" || exit 1
	printf '{"owner": "o", "name": "%s", "private": false, "default_branch": "main", "bot": "%s", "capabilities": ["pin", "resolve_threads", "site", "visibility", "ci_logs"]}\n' \
		"$t" "$S17_REV" >"$d/forge/forge.json"
	echo '[]' >"$d/forge/prs.json"
	echo '[]' >"$d/forge/ci_runs.json"
	echo '[]' >"$d/forge/issues.json"
	echo '{}' >"$d/forge/reviews.json"
	echo '{}' >"$d/forge/comments.json"
	echo '{}' >"$d/forge/line_comments.json"
	echo '{}' >"$d/forge/threads.json"
	echo '{}' >"$d/forge/events.json"
}

s17branch() {
	local t=$1 br=$2 f=$3 c=$4 msg=$5 d=$S17/$1 w=$S17/$1/work sha
	git -C "$w" checkout -q main || return 1
	git -C "$w" checkout -q -b "$br" || return 1
	mkdir -p "$(dirname "$w/$f")"
	printf '%s\n' "$c" >"$w/$f"
	git -C "$w" add -A && git -C "$w" -c user.name=t -c user.email=t@t commit -q -m "$msg" || return 1
	sha=$(git -C "$w" rev-parse HEAD) || return 1
	git -C "$w" push -q "$d/forge/repo.git" "$br" || return 1
	git -C "$w" checkout -q main || return 1
	printf '%s\n' "$sha"
}

s17commit() {
	local t=$1 br=$2 f=$3 c=$4 msg=$5 d=$S17/$1 w=$S17/$1/work sha
	git -C "$w" checkout -q "$br" || return 1
	mkdir -p "$(dirname "$w/$f")"
	printf '%s\n' "$c" >"$w/$f"
	git -C "$w" add -A && git -C "$w" -c user.name=t -c user.email=t@t commit -q -m "$msg" || return 1
	sha=$(git -C "$w" rev-parse HEAD) || return 1
	git -C "$w" push -q "$d/forge/repo.git" "$br" || return 1
	git -C "$w" checkout -q main || return 1
	printf '%s\n' "$sha"
}

s17pr() { # tag number branch sha login is_bot [draft] [fork]
	python3 -I - "$S17/$1/forge/prs.json" "$2" "$3" "$4" "$5" "$6" "${7:-0}" "${8:-0}" <<'PY'
import json, sys
path, n, branch, sha, login, bot, draft, fork = sys.argv[1:9]
try:
    prs = json.load(open(path, encoding="utf-8"))
except OSError:
    prs = []
prs = [p for p in prs if str(p.get("number")) != n]
prs.append({"number": int(n), "title": "PR " + n, "body": "x", "state": "open", "head": branch, "head_sha": sha,
            "base": "main", "mergeable": "MERGEABLE", "created_at": "2026-06-01T10:00:00Z", "merged_at": None,
            "closed_at": None, "draft": draft == "1", "fork": fork == "1",
            "author": {"login": login, "is_bot": bot == "1", "is_owner": login == "o"}})
json.dump(prs, open(path, "w", encoding="utf-8"))
PY
}

s17ci() { # tag run branch sha [status] [conclusion]
	python3 -I - "$S17/$1/forge/ci_runs.json" "$2" "$3" "$4" "${5:-completed}" "${6:-success}" <<'PY'
import json, sys
path, run, branch, sha, status, conclusion = sys.argv[1:7]
try:
    runs = json.load(open(path, encoding="utf-8"))
except OSError:
    runs = []
runs = [r for r in runs if str(r.get("id")) != run]
runs.append({"workflow": "ci.yml", "branch": branch, "event": "pull_request", "id": int(run), "status": status,
             "conclusion": conclusion, "head_sha": sha, "created_at": "2026-06-01T11:00:00Z"})
json.dump(runs, open(path, "w", encoding="utf-8"))
PY
}

s17policy() {
	local h=$S17/$1/home/.config/noodlebot
	cp "$2" "$h/models.json.tmp" && mv -fT "$h/models.json.tmp" "$h/models.json"
}

s17state() { echo "$S17/$1/data/state/forge"; }
s17log() { echo "$S17/$1/data/state/forge/status.log"; }

s17loop() {
	local t=$1 d=$S17/$1; shift
	local -a e=(HOME="$d/home" PATH="$S17/bin:$PATH" LANG=C.UTF-8 NOODLEBOT_DATA="$d/data"
		SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 SCHED_RAMP=0 SCHED_THROTTLE=0 PICKUP=0
		S12_LOG="$d/s12" S17_TAG="$t" S17_REC="$d/rec" S17_STATE="$d/data/state/forge"
		S17_FORGE="$d/forge" S17_REVCALLS="$d/reviewer.calls")
	env -i "${e[@]}" "$@" bash "$d/nb/scheduler/loop.sh" "fake:$d/forge" >>"$d/loop.out" 2>&1 &
	echo "$!" >"$d/loop.pid"
	pids+=("$!")
}

s17stop() {
	local p
	p=$(cat "$S17/$1/loop.pid" 2>/dev/null) || return 0
	[ -z "$p" ] || kill "$p" 2>/dev/null
	wait "$p" 2>/dev/null
	return 0
}

s17ticks() {
	local n=$1 l k end
	shift
	local -A last=() left=()
	for l in "$@"; do
		last[$l]=$(cat "$(s17state "$l")/heartbeat" 2>/dev/null)
		left[$l]=$n
	done
	end=$(( $(date +%s) + n * 10 + 10 ))
	while :; do
		k=0
		for l in "$@"; do
			if [ "${left[$l]}" -gt 0 ] && [ "$(cat "$(s17state "$l")/heartbeat" 2>/dev/null)" != "${last[$l]}" ]; then
				last[$l]=$(cat "$(s17state "$l")/heartbeat" 2>/dev/null)
				left[$l]=$(( ${left[$l]} - 1 ))
			fi
			k=$(( k + ${left[$l]} ))
		done
		[ "$k" = 0 ] && return 0
		[ "$(date +%s)" -lt "$end" ] || return 1
		sleep 0.1
	done
}

s17calls() { local d n=0; for d in "$S17/$1/rec"/[0-9]*; do [ -e "$d/pid" ] && n=$((n + 1)); done; echo "$n"; }
s17called() { [ "$(s17calls "$1")" -ge "$2" ]; }
s17arg() { cat "$S17/$1/rec/$2/arg.$3" 2>/dev/null; }
s17argc() { cat "$S17/$1/rec/$2/argc" 2>/dev/null; }
s17env() { sed -n "s/^$3=//p" "$S17/$1/rec/$2/env" 2>/dev/null | head -n 1; }
s17set() { grep -q "^$3=" "$S17/$1/rec/$2/env" 2>/dev/null; }
s17unset() { [ -f "$S17/$1/rec/$2/env" ] && ! s17set "$1" "$2" "$3"; }
s17hasarg() {
	local i c
	c=$(s17argc "$1" "$2") && [ "${c:-0}" -gt 0 ] || return 1
	for ((i = 1; i <= c; i++)); do
		[ "$(s17arg "$1" "$2" "$i")" = "$3" ] && return 0
	done
	return 1
}
s17nflag() {
	local i c n=0
	c=$(s17argc "$1" "$2") || { echo 0; return 1; }
	for ((i = 1; i <= c; i++)); do [ "$(s17arg "$1" "$2" "$i")" = "$3" ] && n=$((n + 1)); done
	echo "$n"
}
s17flagval() {
	local i c
	c=$(s17argc "$1" "$2") || return 1
	for ((i = 1; i <= c; i++)); do
		[ "$(s17arg "$1" "$2" "$i")" = "$3" ] && { s17arg "$1" "$2" $((i + 1)); return 0; }
	done
	return 1
}
s17flag_is() { [ "$(s17nflag "$1" "$2" "$3")" = 1 ] && [ "$(s17flagval "$1" "$2" "$3")" = "$4" ]; }
s17nomodelflags() { [ -n "$(s17argc "$1" "$2")" ] && [ "$(s17nflag "$1" "$2" --model)" = 0 ] && [ "$(s17nflag "$1" "$2" --effort)" = 0 ]; }

s17rev_argv() {
	python3 -I - "$S17/$1/reviewer.calls" "$2" "$3" <<'PY'
import json, sys
path, cmd, flag = sys.argv[1:4]
try:
    lines = open(path, encoding="utf-8").read().splitlines()
except OSError:
    lines = []
for l in lines:
    try:
        r = json.loads(l)
    except ValueError:
        continue
    a = r.get("argv") or []
    if a[:1] == [cmd]:
        for i, x in enumerate(a):
            if x == flag and i + 1 < len(a):
                sys.stdout.write(a[i + 1])
                sys.exit(0)
sys.exit(0)
PY
}
s17rev_env() {
	python3 -I - "$S17/$1/reviewer.calls" "$2" "$3" <<'PY'
import json, sys
path, cmd, var = sys.argv[1:4]
try:
    lines = open(path, encoding="utf-8").read().splitlines()
except OSError:
    lines = []
for l in lines:
    try:
        r = json.loads(l)
    except ValueError:
        continue
    if (r.get("argv") or [])[:1] == [cmd]:
        sys.stdout.write((r.get("env") or {}).get(var, ""))
        sys.exit(0)
sys.exit(0)
PY
}
s17rev_n() {
	python3 -I - "$S17/$1/reviewer.calls" "$2" <<'PY'
import json, sys
path, cmd = sys.argv[1:3]
try:
    lines = open(path, encoding="utf-8").read().splitlines()
except OSError:
    lines = []
n = 0
for l in lines:
    try:
        r = json.loads(l)
    except ValueError:
        continue
    if (r.get("argv") or [])[:1] == [cmd]:
        n += 1
print(n)
PY
}
s17review_n() {
	python3 -I - "$S17/$1/forge/reviews.json" "$2" "${3:-}" <<'PY'
import json, sys
path, n, sha = sys.argv[1:4]
try:
    d = json.load(open(path, encoding="utf-8"))
except OSError:
    d = {}
n = sum(1 for r in d.get(str(n), []) if not sha or r.get("commit") == sha)
print(n)
PY
}
s17review_one() {
	python3 -I - "$S17/$1/forge/reviews.json" "$2" "$3" "$4" "${5:-}" <<'PY'
import json, sys
path, n, sha, login, state = sys.argv[1:6]
try:
    d = json.load(open(path, encoding="utf-8"))
except OSError:
    d = {}
rs = d.get(str(n), [])
ok = (len(rs) == 1 and rs[0].get("commit") == sha and (rs[0].get("author") or {}).get("login") == login
      and (not state or rs[0].get("state") == state))
sys.exit(0 if ok else 1)
PY
}
s17record_outcome() {
	python3 -I - "$1/record.json" <<'PY'
import json, sys
try:
    print(json.load(open(sys.argv[1], encoding="utf-8")).get("outcome", ""))
except (OSError, ValueError):
    print("")
PY
}

declare -A s17shown=()
s17fail() {
	fail "$2"
	[ -z "${s17shown[$1]:-}" ] || return 0
	s17shown[$1]=1
	echo "      $1 status.log (end):"
	tail -n 8 "$(s17log "$1")" 2>/dev/null | cut -c1-220 | sed 's/^/      /'
}
s17ok() {
	local t=$1 name=$2; shift 2
	if "$@"; then pass "$name"; else s17fail "$t" "$name"; fi
}
s17dead=0
s17okw() {
	local t=$1 name=$2 w=$3; shift 3
	if [ "$s17dead" = 0 ]; then
		if wait_until "$w" "$@"; then pass "$name"; return 0; fi
		s17dead=1
		s17fail "$t" "$name"
	else
		if "$@"; then pass "$name"; else s17fail "$t" "$name"; fi
	fi
}
# --- Slice 2 helpers (added) ---
# s17issue <tag> <n>: add open issue n labelled noodlebot by the owner o to the world (a triage unit).
s17issue() {
	python3 -I - "$S17/$1/forge" "$2" <<'PY'
import json, sys
f, n = sys.argv[1], int(sys.argv[2])
def load(name, empty):
    try:
        return json.load(open(f + "/" + name + ".json"))
    except OSError:
        return empty
iss = [i for i in load("issues", []) if i.get("number") != n]
iss.append({"number": n, "title": "issue %d" % n, "body": "x", "state": "open", "labels": ["noodlebot"], "is_pr": False,
            "author": {"login": "o", "is_bot": False, "is_owner": True}, "created_at": "2026-06-01T10:00:00Z"})
ev = load("events", {})
ev[str(n)] = [{"event": "labeled", "label": "noodlebot", "actor": "o", "created_at": "2026-11-30T08:00:00Z"}]
json.dump(iss, open(f + "/issues.json", "w"))
json.dump(ev, open(f + "/events.json", "w"))
PY
}
# s17node <tag> <id> <issue>: a ready node <id> (Resolves #issue) in docs/graph.yaml on main, pushed to the world's forge.
s17node() {
	local t=$1 id=$2 iss=$3 d=$S17/$1 w=$S17/$1/work
	mkdir -p "$w/nodes" || return 1
	printf '# %s - pause-node\n\n| Track | Deps | Unlocks | Size |\n|---|---|---|---|\n| now | none | none | S |\n\n**Owns:** nothing\n\n**Resolves:** #%s\n\n## Purpose\nx\n' "$id" "$iss" >"$w/nodes/$id-pause-node.md" || return 1
	printf 'nodes:\n  - {id: %s, name: pause-node, deps: []}\n' "$id" >"$w/docs/graph.yaml" || return 1
	git -C "$w" add -A && git -C "$w" -c user.name=t -c user.email=t@t commit -q -m "node $id" &&
		git -C "$w" push -q "$d/forge/repo.git" main
}
# s17gate_reviewer <tag>: rename the run's reviewer.py to reviewer-inner.py and write a wrapper that logs every call's
# argv to <tag>/pass.log ("candidates-start", "candidates-end", "prepare N", ...) and holds the first candidates call
# until <tag>/pass.gate exists.
s17gate_reviewer() {
	local d=$S17/$1
	mv "$d/nb/scheduler/reviewer.py" "$d/nb/scheduler/reviewer-inner.py" || return 1
	cat >"$d/nb/scheduler/reviewer.py" <<'PY'
import os, subprocess, sys, time
here = os.path.dirname(os.path.realpath(__file__))
a = sys.argv[1:]
base = os.path.dirname(os.environ.get("S17_FORGE", "")) if os.environ.get("S17_FORGE") else ""
log = os.path.join(base, "pass.log") if base else ""
gate = os.path.join(base, "pass.gate") if base else ""
def rec(s):
    if log:
        with open(log, "a", encoding="utf-8") as f:
            f.write(s + "\n")
if a[:1] == ["candidates"]:
    rec("candidates-start")
    if base:
        try:
            fd = os.open(gate + ".claimed", os.O_CREAT | os.O_EXCL | os.O_WRONLY)
            os.close(fd)
            first = True
        except FileExistsError:
            first = False
        if first:
            t = 0
            while not os.path.exists(gate) and t < 600:
                time.sleep(0.1)
                t += 1
    p = subprocess.run([sys.executable, "-I", os.path.join(here, "reviewer-inner.py")] + a,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    sys.stdout.buffer.write(p.stdout)
    sys.stdout.buffer.flush()
    sys.stderr.buffer.write(p.stderr)
    sys.stderr.buffer.flush()
    rec("candidates-end")
    sys.exit(p.returncode)
rec(" ".join(a[:2]))
p = subprocess.run([sys.executable, "-I", os.path.join(here, "reviewer-inner.py")] + a)
sys.exit(p.returncode)
PY
}
# --- Slice 3 helpers (added) ---
# s17head <tag> <n> <sha>: set PR n's head_sha in the world's fake forge (the branch ref is pushed and set by s17commit).
s17head() {
	python3 -I - "$S17/$1/forge/prs.json" "$2" "$3" <<'PY'
import json, os, sys
p, n, sha = sys.argv[1], sys.argv[2], sys.argv[3]
prs = json.load(open(p, encoding="utf-8"))
for pr in prs:
    if str(pr.get("number")) == str(int(n)):
        pr["head_sha"] = sha
json.dump(prs, open(p + ".tmp", "w", encoding="utf-8"))
os.replace(p + ".tmp", p)
PY
}

# s17review_one TAG PR SHA LOGIN [STATE]: exactly one review of PR at SHA by LOGIN (and STATE), matching the helper's documented meaning
s17review_one() {
	python3 -I - "$S17/$1/forge/reviews.json" "$2" "$3" "$4" "${5:-}" <<'PY'
import json, sys
path, n, sha, login, state = sys.argv[1:6]
try:
    d = json.load(open(path, encoding="utf-8"))
except OSError:
    d = {}
rs = [r for r in d.get(str(n), []) if r.get("commit") == sha]
ok = (len(rs) == 1 and (rs[0].get("author") or {}).get("login") == login
      and (not state or rs[0].get("state") == state))
sys.exit(0 if ok else 1)
PY
}

# --- Slice 4 helpers (added) ---
# s17profile <tag> <name> <line>...: a profile file of the run's HOME (KEY=value lines).
s17profile() {
	local h=$S17/$1/home/.config/noodlebot p=$2
	shift 2
	mkdir -p "$h/profiles" && printf '%s\n' "$@" >"$h/profiles/$p"
}
# s17v2policy <tag>: the run's version 2 models.json (every role: one rung, tiers 4 4, effort high).
s17v2policy() {
	local h=$S17/$1/home/.config/noodlebot
	python3 -I -c 'import json
r = {"ladder": [{"tiers": [4, 4], "effort": "high"}]}
d = {k: r for k in ("orchestrator", "triage", "pickup", "tester", "slice_reviewer", "final_reviewer", "implementer", "difficult")}
print(json.dumps(dict(version=2, **d)))' >"$h/models.json.tmp" &&
		mv -fT "$h/models.json.tmp" "$h/models.json"
}
# s17catalog <tag> [only-codex]: the run's catalog.json: cat-codex on pool poolcodex first (tier 4, effort high), and
# cat-pro on pool poolalpha second unless only-codex is given.
s17catalog() {
	local h=$S17/$1/home/.config/noodlebot extra=''
	if [ "${2:-}" != only-codex ]; then
		extra=', {"name": "cat-pro", "pool": "poolalpha", "model": "fake-id-pro", "efforts": ["medium", "high"], "tier": 4, "cost": "subscription"}'
	fi
	cat >"$h/catalog.json.tmp" <<EOT
{
  "version": 1,
  "token_mix": {"input": 3, "output": 1},
  "models": [
    {"name": "cat-codex", "pool": "poolcodex", "model": "fake-id-codex", "efforts": ["medium", "high"], "tier": 4, "cost": "subscription"}$extra
  ]
}
EOT
	mv -fT "$h/catalog.json.tmp" "$h/catalog.json"
}
# s17route_field <tag> <n> <key>: a key of state/review/<n>/route.json (empty when the file or key is absent).
s17route_field() {
	python3 -I - "$(s17state "$1")/review/$2/route.json" "$3" <<'PY'
import json, sys
try:
    v = json.load(open(sys.argv[1], encoding="utf-8")).get(sys.argv[2], "")
except Exception:
    v = ""
sys.stdout.write(str(v))
PY
}

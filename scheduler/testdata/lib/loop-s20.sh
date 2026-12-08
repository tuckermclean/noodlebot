# Shared by scheduler/loop-s20.test.sh (source after loop-prelude.sh): the fixture of the S20 (work scope) runs.
# Everything lives under $S20 (= $tmp/S20, a folder named after the node); a run is a "tag": its own fake forge
# $S20/<tag>/forge (a bare repo.git and the world files of scheduler/testdata/forge), its own scheduler copy
# $S20/<tag>/nb, runtime root $S20/<tag>/data (repos/forge, state/forge, worktrees/forge), fake harness log
# $S20/<tag>/harness.log and a turn.py wrapper that logs its calls to $S20/<tag>/turn.calls.
#
# The pieces are the ones of the older loop fixtures: the fake harness copy of loop-s08.sh (SCHED_HARNESS=fake,
# testdata/lib/fake-harness-hold.py, FAKE_HARNESS_LOG), the fake forge of loop-g04.sh/loop-a07.sh, the CONFLICTING
# spec PR update and PR feedback of loop-g01.sh/loop-g03.sh, the limit-idle session to resume of loop-s06.sh (replayed
# through the fake harness instead of a fake claude) and the graph-with-Resolves fixture and start-queue conventions of
# loop-t05.sh/loop-s07.sh. Nothing of those fixtures is changed; their scratch folders are not used.
#
#   s20new <tag>                 the folders, the scheduler copy, the fakes and an empty fake forge of a run
#   s20repo <tag> "<ID:issue>..." ["<branch>..."] [nograph]   main: docs/graph.yaml (or no graph for nograph), one node
#                                spec nodes/<ID>-u-<ID>.md per entry with **Resolves:** #<issue> (issue 0: no such line);
#                                <branch>: a branch of main (an update/feedback PR's head); repo.git is the bare clone
#   s20issue <tag> <n> <labels,> [<marked_at>]   open issue n labelled <labels> by o, the forge's owner; noodlebot is
#                                labelled at 08:00, noodlebot-priority at <marked_at> (default 09:00), oldest mark first
#   s20pr <tag> <n> <branch> <mergeable> [bot]   bot's (default) or o's open PR n on <branch>
#   s20feedback <tag> <node> <pr> <branch>   the unit's pending FEEDBACK.md (one item), which starts a feedback session
#   s20idle <tag> node|issue <key>   a live session of the unit idle by the usage limit (S06's state): a run-session.sh
#                                replaying the limit script and staying alive, its pid in session.pid
#   s20loop <tag> [VAR=value...]     starts the loop (SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2,
#                                SCHED_HARNESS=fake) on fake:$S20/<tag>/forge; SCHED_SCOPE_ISSUES, SCHED_PROFILE, the
#                                throttle/queue settings and the pickup settings are unset before VAR=value... is applied
#   s20state/log <tag>            its state folder / status log;  s20waiting <tag>: its waiting.json
#   s20ticks <n> <tag>...         each of those loops has started n more ticks (their heartbeats changed), at once
#   s20started/s20nstarts <tag> <regex>   a start / how many starts of the fake harness log's "<start dir> <prompt>" line
#                                whose tail matches <regex> (the prompt); s20nstartlines <tag>: every start line
#   s20resumed/s20nresumes <tag> <state dir>   the same for "resume <state dir> <sid> <prompt>" lines (the resume
#                                prompt is the session's, so the unit is matched by its state dir)
#   s20own <tag>                  the status log's messages without the "<time> open=[..] merged-prs=[..]; " prefix
#   s20heldn <tag> <regex>        how many status messages match <regex> and say the scope holds the unit
#   s20line <tag> <regex>         a status-log line matches;  s20ownline: its own text matches
#   s20held_ok <tag> <start regex> <key> <dir>   a held unit: no start (fake harness log), no session.pid, no FAILED,
#                                its kept file, not listed in waiting.json, no turn (turn.py call or starts.json record)
#   s20watch_starts <tag>         samples state/starts.json into $S20/<tag>/starts.samples (the shared start record)
#   s20_cleanup                   KILLs the recorded session groups under $S20 (extra_cleanup)
S20=$tmp/S20
mkdir -p "$S20"
S20_RT=forge

s20state() { echo "$S20/$1/data/state/$S20_RT"; }
s20log() { echo "$S20/$1/data/state/$S20_RT/status.log"; }
s20waiting() { echo "$S20/$1/data/state/$S20_RT/waiting.json"; }
s20harness() { echo "$S20/$1/harness.log"; }

# s20limit_events <session id> <file>: a session that starts and then ends idle by a rejected five-hour window that reset
# 300 s ago (S08's s08limit); idle_by_limit sees the last usage line and its session id.
s20limit_events() {
	local r=$(($(date +%s) - 300))
	{
		printf '{"t":null,"type":"start","session":"%s"}\n' "$1"
		printf '{"t":null,"type":"usage","status":"rejected","has_status":true,"info_bad":false,"reset":%s,"window":"five_hour","utilization":1.0,"windows":{"five_hour":{"status":"rejected","has_status":true,"utilization":1.0,"reset":%s}}}\n' "$r" "$r"
	} >"$2"
}
# s20resume_events <session id> <file>: the resumed session's script (S08's s08resumed): init, one text, a result.
s20resume_events() {
	{
		printf '{"t":null,"type":"start","session":"%s"}\n' "$1"
		printf '{"t":null,"type":"text","text":"resumed","subagent":false}\n'
		printf '{"t":null,"type":"result","subtype":"success","text":"done","cost":null,"turns":1,"limit":false}\n'
	} >"$2"
}
s20limit_events sid-idle "$S20/limit.events"
s20resume_events sid-resumed "$S20/resumed.events"
# s20plain_events <file>: a session that starts and ends with a result (the loop's own starts; S08's s08plain).
{
	printf '{"t":null,"type":"start","session":"sid-plain"}\n'
	printf '{"t":null,"type":"result","subtype":"success","text":"done","cost":null,"turns":1,"limit":false}\n'
} >"$S20/plain.events"

# s20wrap_turn <tag>: turn.py in the run's scheduler copy records "took <key>", "giveback <key>" and "granted <key>"
# (the key an ask gave) to <tag>/turn.calls, then runs the real turn.py (turn-real.py) unchanged.
s20wrap_turn() {
	local nb=$S20/$1/nb/scheduler
	cp "$nb/turn.py" "$nb/turn-real.py"
	cat >"$nb/turn.py" <<'PY'
import os, subprocess, sys
here = os.path.dirname(os.path.realpath(__file__))
a = sys.argv[1:]
p = subprocess.run([sys.executable, "-I", os.path.join(here, "turn-real.py")] + a,
                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
sys.stdout.write(p.stdout)
sys.stderr.write(p.stderr)
q = os.environ.get("S20_TURN_LOG")
tag = None
if q and a:
    if a[0] in ("took", "giveback") and len(a) > 1:
        tag = a[0] + " " + a[1]
    elif a[0] == "ask" and p.stdout.strip():
        tag = "granted " + p.stdout.split("\t")[0].strip()
if q and tag:
    with open(q, "a") as f:
        f.write(tag + "\n")
sys.exit(p.returncode)
PY
}

s20new() {
	local tag=$1 d=$S20/$1
	mkdir -p "$d/nb/scheduler/harnesses" "$d/nb/scheduler/forges" "$d/nb/scheduler/testdata/forge" \
		"$d/nb/scheduler/testdata/harness" "$d/nb/plugin" "$d/data/repos" "$d/bin" "$d/forge"
	cp_scheduler "$d/nb/scheduler"
	cp "$src/harness.py" "$d/nb/scheduler/"
	cp "$src"/harnesses/*.py "$d/nb/scheduler/harnesses/"
	cp "$src/forge.py" "$d/nb/scheduler/"
	cp "$src"/forges/*.py "$d/nb/scheduler/forges/"
	cp "$src"/testdata/forge/*.py "$d/nb/scheduler/testdata/forge/"
	cp "$src"/testdata/harness/fake.py "$d/nb/scheduler/testdata/harness/fake_real.py"
	cp "$src"/testdata/lib/fake-harness-hold.py "$d/nb/scheduler/testdata/harness/fake.py"
	[ ! -d "$src/../plugin" ] || cp -R "$src/../plugin/." "$d/nb/plugin/"
	s20wrap_turn "$tag"
	: >"$d/harness.log" "$d/turn.calls"
	# forge.json: the fake forge's owner (issues.py's --owner and an event's actor) and default branch; the runtime
	# name of a fake:<path> forge is the folder's basename, "forge"
	printf '{"owner": "o", "name": "%s", "private": false, "default_branch": "main"}\n' "$tag" >"$d/forge/forge.json"
	echo '[]' >"$d/forge/issues.json"
	echo '[]' >"$d/forge/prs.json"
	echo '{}' >"$d/forge/events.json"
	printf '#!/bin/sh\nexit 0\n' >"$d/bin/gh"
	chmod +x "$d/bin/gh"
}

# s20repo <tag> "<ID:issue> ..." [<branches>] [nograph]
s20repo() {
	local tag=$1 spec=$2 brs=${3:-} extra=${4:-} d=$S20/$1 w=$S20/$1/work id is br
	rm -rf "$w"
	git init -q -b main "$w"
	mkdir -p "$w/nodes"
	if [ "$extra" = nograph ]; then
		:   # no docs/graph.yaml: the adoption's scaffold step
	else
		mkdir -p "$w/docs"
		if [ -z "$spec" ]; then
			echo "nodes: []" >"$w/docs/graph.yaml"
		else
			{ echo "nodes:"; for is in $spec; do echo "  - {id: ${is%%:*}, name: u-${is%%:*}, deps: []}"; done; } >"$w/docs/graph.yaml"
		fi
		for is in $spec; do
			id=${is%%:*}
			{ printf '# %s - u-%s\n\n| Track | Deps | Unlocks | Size |\n|---|---|---|---|\n| now | none | none | S |\n\n**Owns:** nothing\n' "$id" "$id"
			  [ "${is#*:}" = 0 ] || printf '**Resolves:** #%s\n' "${is#*:}"
			  printf '\n## Purpose\nx\n'; } >"$w/nodes/$id-u-$id.md"
		done
	fi
	echo "# $tag" >"$w/README.md"
	git -C "$w" add -A && git -C "$w" -c user.name=t -c user.email=t@t commit -q -m init
	for br in $brs; do git -C "$w" branch "$br" main; done
	git clone -q --bare "$w" "$d/forge/repo.git"
}

# s20issue <tag> <n> <labels,> [<marked_at>]
s20issue() {
	local f=$S20/$1/forge
	python3 -I -c '
import json, sys
f, n, labels, at = sys.argv[1], int(sys.argv[2]), [x for x in sys.argv[3].split(",") if x], sys.argv[4]
def load(name, empty):
    try:
        return json.load(open(f + "/" + name + ".json"))
    except OSError:
        return empty
iss = load("issues", [])
iss.append({"number": n, "title": "issue %d" % n, "body": "x", "state": "open", "labels": labels,
            "is_pr": False, "author": {"login": "o", "is_bot": False, "is_owner": True},
            "created_at": "2026-06-01T10:00:00Z"})
ev = load("events", {})
ev[str(n)] = []
for l in labels:
    when = at if l == "noodlebot-priority" else "2026-11-30T08:00:00Z"
    ev[str(n)].append({"event": "labeled", "label": l, "actor": "o", "created_at": when})
json.dump(iss, open(f + "/issues.json", "w"))
json.dump(ev, open(f + "/events.json", "w"))' "$f" "$2" "$3" "${4:-2026-11-30T09:00:00Z}"
}

# s20pr <tag> <n> <branch> <mergeable> [bot]
s20pr() {
	local f=$S20/$1/forge bot=${5:-bot}
	python3 -I -c '
import json, sys
f, n, br, mg, bot = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5] == "bot"
try:
    prs = json.load(open(f + "/prs.json"))
except OSError:
    prs = []
prs.append({"number": n, "title": br, "body": "", "state": "open", "head": br, "head_sha": "a" * 40,
            "base": "main", "mergeable": mg,
            "author": {"login": "noodlebot[bot]" if bot else "o", "is_bot": bot, "is_owner": not bot},
            "created_at": "2026-06-01T12:00:00Z", "merged_at": None, "closed_at": None})
json.dump(prs, open(f + "/prs.json", "w"))' "$f" "$2" "$3" "$4" "$bot"
}

# s20feedback <tag> <node> <pr> <branch>
s20feedback() {
	local d=$S20/$1/data/state/$S20_RT/node/$2
	mkdir -p "$d"
	printf 'PR: %s\nBranch: %s\nkind: conversation\nurl: https://example.invalid/pull/%s#c1\nbody: please fix it\n' \
		"$3" "$4" "$3" >"$d/FEEDBACK.md"
}

# s20idle <tag> node|issue <key>
s20idle() {
	local tag=$1 kind=$2 key=$3 d=$S20/$1 sd wt prompt
	case $kind in
	node) sd=$d/data/state/$S20_RT/node/$key wt=$d/data/worktrees/$S20_RT/$key prompt="/fake:node $key" ;;
	issue) sd=$d/data/state/$S20_RT/issue/$key wt=$d/data/worktrees/$S20_RT/issue-$key prompt="/fake:triage $key" ;;
	*) return 1 ;;
	esac
	mkdir -p "$sd" "$wt" "$d/idle-$kind-$key"
	( exec env -u SCHED_PROFILE -u FAKE_HARNESS_CAPS SCHED_HARNESS=fake S08_DIR="$d/idle-$kind-$key" S08_IDLE=1 \
		FAKE_HARNESS_SCRIPT="$S20/limit.events" FAKE_HARNESS_RESUME_SCRIPT="$S20/resumed.events" \
		FAKE_HARNESS_LOG="$d/harness.log" \
		sh "$src/testdata/lib/fixture-start.sh" bash "$d/nb/scheduler/run-session.sh" "$wt" "$sd" "$prompt" \
		>>"$sd/session.jsonl" 2>>"$sd/session.stderr" ) &
	echo "$!" >"$sd/session.pid"
	pids+=("$!")
	wait_until 15 s20idle_up "$sd"
}
s20idle_up() {
	local p
	p=$(cat "$1/session.pid" 2>/dev/null) || return 1
	[ -n "$p" ] && kill -0 "$p" 2>/dev/null && grep -q '"type":"usage"' "$1/events.jsonl" 2>/dev/null
}

# s20loop <tag> [VAR=value...]
s20loop() {
	local tag=$1 d=$S20/$1
	shift
	( exec env -u SCHED_SCOPE_ISSUES -u SCHED_PROFILE -u SCHED_MAX -u SCHED_MACHINE_MAX -u SCHED_THROTTLE \
		-u SCHED_START_GAP -u SCHED_STARVE -u USAGE_7D_PACE -u USAGE_7D_MARGIN -u USAGE_5H_LIMIT \
		-u PICKUP -u PICKUP_RUNS -u PICKUP_CEILING -u FAKE_HARNESS_CAPS \
		NOODLEBOT_DATA="$d/data" PATH="$d/bin:$PATH" \
		SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2 S20_TURN_LOG="$d/turn.calls" \
		SCHED_HARNESS=fake FAKE_HARNESS_LOG="$d/harness.log" \
		FAKE_HARNESS_SCRIPT="$S20/plain.events" FAKE_HARNESS_RESUME_SCRIPT="$S20/resumed.events" "$@" \
		sh "$src/testdata/lib/fixture-start.sh" bash "$d/nb/scheduler/loop.sh" "fake:$d/forge" >>"$d/loop.out" 2>&1 ) &
	pids+=("$!")
}

s20ticks() {
	local n=$1 l k end
	shift
	local -A last=() left=()
	for l in "$@"; do
		last[$l]=$(cat "$(s20state "$l")/heartbeat" 2>/dev/null)
		left[$l]=$n
	done
	end=$(( $(date +%s) + n * 10 + 10 ))
	while :; do
		k=0
		for l in "$@"; do
			if [ "${left[$l]}" -gt 0 ] && [ "$(cat "$(s20state "$l")/heartbeat" 2>/dev/null)" != "${last[$l]}" ]; then
				last[$l]=$(cat "$(s20state "$l")/heartbeat" 2>/dev/null)
				left[$l]=$(( ${left[$l]} - 1 ))
			fi
			k=$(( k + ${left[$l]} ))
		done
		[ "$k" = 0 ] && return 0
		[ "$(date +%s)" -lt "$end" ] || return 1
		sleep 0.1
	done
}

s20started() { grep -qE "^start .*($2)" "$(s20harness "$1")" 2>/dev/null; }
s20nstarts() { local n; n=$(grep -cE "^start .*($2)" "$(s20harness "$1")" 2>/dev/null); echo "${n:-0}"; }
# the number of start lines in a run's fake harness log (no start at all when a setting holds everything)
s20nstartlines() { local n; n=$(grep -c '^start ' "$(s20harness "$1")" 2>/dev/null); echo "${n:-0}"; }
# a resume's log line is "resume <state dir> <session id> <the resume prompt>": the unit is its state dir.
s20resumed() { grep -qF -- "resume $2 " "$(s20harness "$1")" 2>/dev/null; }
s20nresumes() { local n; n=$(grep -cF -- "resume $2 " "$(s20harness "$1")" 2>/dev/null); echo "${n:-0}"; }
s20line() { grep -qE -- "$2" "$(s20log "$1")" 2>/dev/null; }
s20own() { sed 's/^[^;]*; //' "$(s20log "$1")" 2>/dev/null; }
s20ownline() { s20own "$1" | grep -qE -- "$2"; }
# s20heldn <tag> <regex>: status messages matching <regex> that say the scope holds the unit.
s20heldn() {
	local n
	n=$(s20own "$1" | grep -E -- "$2" | grep -iE 'scope' | grep -ciE 'hold|held')
	echo "${n:-0}"
}
s20nwaiting() { grep -qF "\"key\": \"$2\"" "$(s20waiting "$1")" 2>/dev/null; }
s20sampled() { grep -qF "\"unit\": \"$2\"" "$S20/$1/starts.samples" 2>/dev/null; }
s20turn() { grep -qxF -- "$2" "$S20/$1/turn.calls" 2>/dev/null; }
# s20held_ok <tag> <start regex> <waiting/starts key> <dir>
s20held_ok() {
	local tag=$1 re=$2 key=$3 dir=$4
	[ "$(s20nstarts "$tag" "$re")" = 0 ] &&
		[ ! -e "$dir/session.pid" ] && [ ! -e "$dir/FAILED" ] && [ -e "$dir/kept" ] &&
		! s20nwaiting "$tag" "$key" && ! s20sampled "$tag" "$key" &&
		! s20turn "$tag" "granted $key" && ! s20turn "$tag" "took $key"
}
# s20untouched <tag> <start regex> <key> <dir> <pid>: a limit-idle session the scope leaves alone: no resume
# (of its state dir) and no second start of it, the same live pid, no session.rc or resumed marker, its kept file, no
# turn, not waiting.
s20untouched() {
	local tag=$1 re=$2 key=$3 dir=$4 pid=$5
	[ "$(s20nresumes "$tag" "$dir")" = 0 ] && [ "$(s20nstarts "$tag" "$re")" = 1 ] &&
		[ "$(cat "$dir/session.pid" 2>/dev/null)" = "$pid" ] && kill -0 "$pid" 2>/dev/null &&
		[ ! -e "$dir/session.rc" ] && [ ! -e "$dir/resumed" ] && [ -e "$dir/kept" ] &&
		! s20nwaiting "$tag" "$key" && ! s20sampled "$tag" "$key" && ! s20turn "$tag" "granted $key"
}
s20watch_starts() {
	local tag=$1 f o
	f=$(s20state "$tag")/starts.json o=$S20/$tag/starts.samples
	: >"$o"
	( while :; do grep -o '"unit": *"[^"]*"' "$f" 2>/dev/null >>"$o"; sleep 0.05; done ) &
	pids+=("$!")
}
s20_cleanup() {
	local f p
	for f in "$S20"/*/data/state/*/{node,issue,pr,adopt}/*/session.pid; do
		[ -e "$f" ] || continue
		p=$(cat "$f" 2>/dev/null)
		case $p in '' | *[!0-9]*) continue ;; esac
		[ "$p" -gt 1 ] || continue
		[ -r "/proc/$p/cmdline" ] || continue
		case $(tr '\0' ' ' <"/proc/$p/cmdline") in
		*"$S20/"*) kill -KILL -- "-$p" 2>/dev/null ;;
		esac
	done
	return 0
}
extra_cleanup() { s20_cleanup; }

# ---- the queue runs (scheduler/loop-s20-queue.test.sh) ----
# s20stay <tag>: every session the run's fake harness starts stays alive after its script, so what runs at once can be
# seen (the loop and s20_cleanup end them).
s20stay() {
	cat >>"$S20/$1/nb/scheduler/testdata/harness/fake.py" <<'PY'


def start(worktree, state_dir, prompt, system_prompt, plugin):
    real.start(worktree, state_dir, prompt, system_prompt, plugin)
    while True:
        time.sleep(0.2)
PY
}
# s20hardhold <tag>: the throttle holds every start (usage.py says hold, usage.json hard true).
s20hardhold() {
	cat >"$S20/$1/nb/scheduler/usage.py" <<'PY'
import json, os, sys
a = sys.argv
try:
    with open(os.path.join(a[a.index("--state-root") + 1], "usage.json"), "w") as f:
        json.dump({"hold": True, "hard": True, "reason": "test holds"}, f)
except OSError:
    pass
print("hold: test holds")
PY
}
# s20flaky <tag> <n> <unit>...: scope.py in the run's scheduler copy exits 1 for the first <n> `decide` calls of each
# <unit> (its --node or --issue value), then runs the real scope.py (scope-real.py). Each failure is one line of
# <tag>/scopefail/<unit>.failed. The loop of the run needs S20_FAIL_DIR=$S20/<tag>/scopefail. Imported (issues.py), it
# is the real module.
s20flaky() {
	local tag=$1 n=$2 nb=$S20/$1/nb/scheduler u
	shift 2
	mkdir -p "$S20/$tag/scopefail"
	for u in "$@"; do echo "$n" >"$S20/$tag/scopefail/$u"; : >"$S20/$tag/scopefail/$u.failed"; done
	cp "$nb/scope.py" "$nb/scope-real.py"
	cat >"$nb/scope.py" <<'PY'
import importlib.util, os, sys
sys.dont_write_bytecode = True
_p = os.path.join(os.path.dirname(os.path.realpath(__file__)), "scope-real.py")
_s = importlib.util.spec_from_file_location("scope_real", _p)
_m = importlib.util.module_from_spec(_s)
_s.loader.exec_module(_m)
globals().update({k: v for k, v in vars(_m).items() if not k.startswith("__")})
if __name__ == "__main__":
    a, d = sys.argv[1:], os.environ.get("S20_FAIL_DIR")
    if d and a[:1] == ["decide"]:
        for flag in ("--node", "--issue"):
            unit = a[a.index(flag) + 1] if flag in a else ""
            path = os.path.join(d, unit) if unit else ""
            if path and os.path.isfile(path):
                with open(path) as f:
                    left = int(f.read())
                if left > 0:
                    with open(path, "w") as f:
                        f.write("%d\n" % (left - 1))
                    with open(path + ".failed", "a") as f:
                        f.write("failed\n")
                    print("scope.py: test: a transient failure", file=sys.stderr)
                    sys.exit(1)
    sys.exit(_m.main())
PY
}
# s20move_between_ticks <tag> <node>...: once <tag>/arm exists, the loop's next wait between two ticks (`sleep` on its
# PATH is wrapped; the wait sleeps SCHED_POLL=0.2) first moves origin's main to the branch `moved` of <tag>/work and
# writes each <node>'s RELEASE marker, then <tag>/arm.done appears. So the next tick finds the markers and the change
# at once: its clone's origin/main is the old one until that tick's own fetch.
s20move_between_ticks() {
	local tag=$1 d=$S20/$1 rgit rsleep
	shift
	rgit=$(command -v git) rsleep=$(command -v sleep)
	cat >"$d/bin/sleep" <<SH
#!/bin/sh
if [ "\$1" = 0.2 ] && [ -e "$d/arm" ]; then
	"$rgit" -C "$d/work" push -q "$d/forge/repo.git" moved:main || exit 1
	for n in $*; do
		mkdir -p "$d/data/state/$S20_RT/node/\$n" && date -u +%FT%TZ >"$d/data/state/$S20_RT/node/\$n/RELEASE"
	done
	mv "$d/arm" "$d/arm.done"
fi
exec "$rsleep" "\$@"
SH
	chmod +x "$d/bin/sleep"
}

# ---- spec PRs whose branch names no issue, and the adoption's PRs (scheduler/loop-s20-queue.test.sh) ----
# s20waitpr <tag> <node> <pr>: the node waits on spec PR <pr> (state/node/<node>/WAITING-PR).
s20waitpr() { mkdir -p "$(s20state "$1")/node/$2" && echo "$3" >"$(s20state "$1")/node/$2/WAITING-PR"; }
# s20adoptissue <tag> <n>: the adoption's recorded issue.
s20adoptissue() { mkdir -p "$(s20state "$1")/adopt/scaffold" && echo "$2" >"$(s20state "$1")/adopt/scaffold/issue"; }
# s20prfeedback <tag> <pr> <branch>: a spec PR's pending FEEDBACK.md (one item).
s20prfeedback() {
	local d
	d=$(s20state "$1")/pr/$2
	mkdir -p "$d"
	printf 'PR: %s\nBranch: %s\nkind: conversation\nurl: https://example.invalid/pull/%s#c1\nbody: please fix it\n' \
		"$2" "$3" "$2" >"$d/FEEDBACK.md"
}
# s20idlepr <tag> <pr> triage|adopt: s20idle for a spec PR's update session (state/pr/<pr>).
s20idlepr() {
	local tag=$1 n=$2 d=$S20/$1 sd wt
	sd=$d/data/state/$S20_RT/pr/$n wt=$d/data/worktrees/$S20_RT/pr-$n
	mkdir -p "$sd" "$wt" "$d/idle-pr-$n"
	echo kept >"$sd/kept"
	( exec env -u SCHED_PROFILE -u FAKE_HARNESS_CAPS SCHED_HARNESS=fake S08_DIR="$d/idle-pr-$n" S08_IDLE=1 \
		FAKE_HARNESS_SCRIPT="$S20/limit.events" FAKE_HARNESS_RESUME_SCRIPT="$S20/resumed.events" \
		FAKE_HARNESS_LOG="$d/harness.log" \
		sh "$src/testdata/lib/fixture-start.sh" bash "$d/nb/scheduler/run-session.sh" "$wt" "$sd" "/fake:$3 --update $n" \
		>>"$sd/session.jsonl" 2>>"$sd/session.stderr" ) &
	echo "$!" >"$sd/session.pid"
	pids+=("$!")
	wait_until 15 s20idle_up "$sd"
}

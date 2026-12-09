# Shared by scheduler/loop-s23*.test.sh (bash; source it after loop-prelude.sh): the fixture of the S23 (model policy) loop
# runs. Everything lives under $S23 (= $tmp/S23, a folder named after the node). A run is a "tag": its repository is
# o/<tag> and its folders are $S23/<tag>/{home,data,rec,nb,work,remote.git}:
#   home         the run's HOME: the token script, the OAuth token, the profiles and the policy file
#                ~/.config/noodlebot/models.json (s23policy writes it, rm removes it)
#   data         the runtime root (NOODLEBOT_DATA): repos/<tag> (a clone of remote.git) and state/<tag>
#   rec          what the fake claude records, one folder <n> per call (see below)
#   nb           the scheduler copy the loop runs from (every scheduler file; the backends and the forges)
#   work, remote.git   the repository: main carries docs/graph.yaml, one node per ID, none with a dependency
# The runs are real loops (SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1 SCHED_POLL=0.2, the start queue off unless a run sets
# SCHED_RAMP=1) with the fake gh (the forge knows nothing) and the fake claude on PATH, under a minimal environment
# (env -i: HOME, PATH, LANG, the runtime root, the SCHED_ settings above and what the test passes), so that nothing of
# the session or shell that runs the test reaches a run. The fake claude records what the loop's session gives it and
# then stays alive until the test releases it (s23release), so a running session is a live process:
#   rec/<n>/arg.<i>   the i-th argument, exactly (no trailing newline added), rec/<n>/argc their number
#   rec/<n>/env       the whole environment, sorted, one NAME=value per line;  rec/<n>/pid  its pid (written last)
#   rec/<n>/pwd       its working folder;  rec/release  the file that lets every call end
# The functions:
#   s23new <tag> [<ID>...]           the folders and fakes of a run; main's graph has these nodes (default A01)
#   s23graph <tag> <ID>...           main's graph becomes these nodes (a commit pushed to the run's remote)
#   s23profile <tag> <name> <line>...  the run's profile file (KEY=value lines), s23policy <tag> <file>  the policy file
#                                    (written beside it and renamed into place: a loop never reads half a file)
#   s23loop <tag> [VAR=value...]     the loop of o/<tag> in the background (its pid in s23pid), with VAR=value... added to
#                                    its environment; <tag>/loop.env is the environment it was given
#   s23stop <pid>                    the loop goes (its sessions do not: s23release, or the test's exit, ends them)
#   s23state/s23log <tag>            the run's state folder / status log;  s23calls <tag>: the calls recorded so far
#   s23ticks <n> <tag>...            each of those loops has started n more ticks (its heartbeat, written once at the start
#                                    of every tick, changed n times), counted together; the wait for something that did
#                                    NOT happen: no clock, the loop's own tick counter
#   s23called <tag> <n>, s23ncalls <tag> <n>   at least / exactly n calls are recorded
#   s23arg <tag> <n> <i>             argument i of call n;  s23env <tag> <n> <NAME>: the variable's value (empty when unset),
#                                    s23set <tag> <n> <NAME>: it is set;  s23release <tag>: the calls end
#   s23base_argv <tag> <n> <ID>      call n is a node build of <ID> with the argv the loop gave it at the node's base
#                                    (S23-AC-1: no --model, no --effort), s23noflag <tag> <n>: no argument is --model or --effort
#   s23added <tag> <n>               the names call n's environment has and the loop's own (loop.env) lacks, one per line,
#                                    sorted (the shell's own PWD, OLDPWD, SHLVL and _ left out)
#   s23nlines <tag> <regex>          how many status-log lines match <regex> (ERE);  s23hasline <tag> <regex>: one does;
#                                    s23polls <tag>: how many say anything of the policy (a line that says models.json or
#                                    "model polic"), s23said <tag>: there is one;  s23nfile <tag>: how many name the policy
#                                    file (say models.json);  s23fileline <tag> <n>: the n-th of those, whole;
#                                    s23nboth <tag> <text> <text>: how many lines hold both texts (fixed strings)
#   s23has <text> <fixed string>     the text holds the string
#   s23ok <tag> <name> <cmd...>      PASS or FAIL (a run's first FAIL shows the end of its status log);  s23okw <tag> <name> <s>
#                                    <cmd...>: a positive wait, PASS when the command succeeds within <s> seconds (a wait
#                                    that succeeds costs nothing); once one wait has failed every later wait is 2 s, so a
#                                    run against a missing feature ends quickly
#   s23first <file> [<tag> <profile>]  the first problem line `models.py check` prints for a policy file (against that
#                                    profile of the run's home when a tag and a profile are given)
#   s23why <file>                    the message `models.py check` prints on stderr for a policy file it cannot read (its
#                                    first line, without the "models.py: " in front of it)
unset SCHED_PROFILE SCHED_HARNESS NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN
S23=$tmp/S23
mkdir -p "$S23/bin" || exit 1
S23_OAUTH=oauth-S23-SECRET-4711
mfx=$src/testdata/models   # the policy fixtures of slice 1

# The fake forge: it knows nothing and answers the loop's calls.
cat >"$S23/bin/gh" <<'EOT'
#!/bin/sh
case " $* " in
*" --state open "* | *" --state merged "* | *" --state closed "*) ;;
*"/issues?labels=noodlebot"*) echo '[]' ;;
*"/events"*) echo '[]' ;;
*"/labels"*) cat >/dev/null; echo '{}' ;;
esac
exit 0
EOT
# The fake claude: one folder per call under $S23_REC, made with mkdir (two calls at once get two folders).
cat >"$S23/bin/claude" <<'EOT'
#!/bin/sh
rec=${S23_REC:?S23_REC}
mkdir -p "$rec" || exit 1
n=1
until mkdir "$rec/$n" 2>/dev/null; do n=$((n + 1)); done
d=$rec/$n
i=0
for a in "$@"; do i=$((i + 1)); printf '%s' "$a" >"$d/arg.$i"; done
printf '%s\n' "$i" >"$d/argc"
env | sort >"$d/env"
pwd -P >"$d/pwd"
printf '{"type":"system","subtype":"init","session_id":"sid-s23-%s"}\n' "$n"
printf '%s\n' "$$" >"$d/pid.tmp" && mv "$d/pid.tmp" "$d/pid"
t=0
while [ ! -e "$rec/release" ] && [ "$t" -lt 3000 ]; do sleep 0.1; t=$((t + 1)); done
exit 0
EOT
chmod +x "$S23/bin/gh" "$S23/bin/claude"

# s23graph_write <work dir> <ID>...: docs/graph.yaml with those nodes, none with a dependency.
s23graph_write() {
	local w=$1 id; shift
	mkdir -p "$w/docs"
	{ echo 'nodes:'; for id in "$@"; do echo "  - {id: $id, name: node-$(echo "$id" | tr 'A-Z' 'a-z'), deps: []}"; done; } >"$w/docs/graph.yaml"
}
s23new() {
	local t=$1 d=$S23/$1 h=$S23/$1/home/.config/noodlebot ids
	shift
	ids=("$@"); [ "${#ids[@]}" -gt 0 ] || ids=(A01)
	mkdir -p "$h" "$d/data/repos" "$d/rec" "$d/nb/scheduler/harnesses" "$d/nb/scheduler/forges" "$d/nb/plugin" || exit 1
	printf '#!/bin/sh\necho fake-token-S23\n' >"$h/token"
	chmod +x "$h/token"
	printf '%s\n' "$S23_OAUTH" >"$h/oauth-token"
	cp_scheduler "$d/nb/scheduler"
	cp "$src"/harnesses/*.py "$d/nb/scheduler/harnesses/"
	cp "$src"/forges/*.py "$d/nb/scheduler/forges/"
	git init -q -b main "$d/work"
	s23graph_write "$d/work" "${ids[@]}"
	git -C "$d/work" add -A && git -C "$d/work" -c user.name=t -c user.email=t@t commit -q -m init
	git clone -q --bare "$d/work" "$d/remote.git"
	git clone -q "$d/remote.git" "$d/data/repos/$t"
}
s23graph() {
	local t=$1 d=$S23/$1; shift
	s23graph_write "$d/work" "$@"
	git -C "$d/work" add -A && git -C "$d/work" -c user.name=t -c user.email=t@t commit -q -m "graph $*" &&
		git -C "$d/work" push -q "$d/remote.git" main
}
s23profile() {
	local h=$S23/$1/home/.config/noodlebot p=$2; shift 2
	mkdir -p "$h/profiles" && printf '%s\n' "$@" >"$h/profiles/$p"
}
# s23policy <tag> <file>: the file becomes the run's models.json. It is written beside it and renamed into place (mv -T: a
# link there is replaced, not entered), so that a loop that reads it at any moment reads a whole file, never half of one,
# and never a moment with no file.
s23policy() {
	local h=$S23/$1/home/.config/noodlebot
	cp "$2" "$h/models.json.tmp" && mv -fT "$h/models.json.tmp" "$h/models.json"
}
s23loop() {
	local t=$1 e marks; shift
	# env -i: the loop's environment is what is given here, so a variable of the session or the shell that runs the test
	# (SCHED_MAX, NOODLEBOT_FORGE, TMPDIR, ...) never reaches a run; the marks the test runner and the fixture library put
	# on a test's processes are passed on (they find what a test leaves behind). <tag>/loop.env is that environment.
	mapfile -t marks < <(env | grep -E '^(NBRT_[0-9]+|NB_FIXTURE_MARK|NB_TEST_SHELL)=')
	e=(HOME="$S23/$t/home" PATH="$S23/bin:$PATH" LANG=C.UTF-8 NOODLEBOT_DATA="$S23/$t/data" SCHED_REPORT=0 SCHED_SITE=0 SCHED_TICK=1
		SCHED_POLL=0.2 SCHED_RAMP=0 S23_REC="$S23/$t/rec" "${marks[@]}")
	env -i "${e[@]}" "$@" env | sort >"$S23/$t/loop.env"
	env -i "${e[@]}" "$@" bash "$S23/$t/nb/scheduler/loop.sh" "o/$t" >>"$S23/$t/loop.out" 2>&1 &
	s23pid=$!; pids+=("$s23pid")
}
s23stop() { kill "$1" 2>/dev/null; wait "$1" 2>/dev/null; return 0; }
s23state() { echo "$S23/$1/data/state/$1"; }
s23log() { echo "$S23/$1/data/state/$1/status.log"; }
# s23ticks <n> <tag>...: each of those runs' loops has started n more ticks (their heartbeats changed n times), counted
# together. A tick that began after the call's own start has begun; the one before it is over.
s23ticks() {
	local n=$1 l k end
	shift
	local -A last=() left=()
	for l in "$@"; do
		last[$l]=$(cat "$(s23state "$l")/heartbeat" 2>/dev/null)
		left[$l]=$n
	done
	end=$(( $(date +%s) + n * 10 + 10 ))
	while :; do
		k=0
		for l in "$@"; do
			if [ "${left[$l]}" -gt 0 ] && [ "$(cat "$(s23state "$l")/heartbeat" 2>/dev/null)" != "${last[$l]}" ]; then
				last[$l]=$(cat "$(s23state "$l")/heartbeat" 2>/dev/null)
				left[$l]=$(( ${left[$l]} - 1 ))
			fi
			k=$(( k + ${left[$l]} ))
		done
		[ "$k" = 0 ] && return 0
		[ "$(date +%s)" -lt "$end" ] || return 1
		sleep 0.1
	done
}
s23calls() { local d n=0; for d in "$S23/$1/rec"/[0-9]*; do [ -e "$d/pid" ] && n=$((n + 1)); done; echo "$n"; }
s23called() { [ "$(s23calls "$1")" -ge "$2" ]; }
s23ncalls() { [ "$(s23calls "$1")" = "$2" ]; }
s23arg() { cat "$S23/$1/rec/$2/arg.$3" 2>/dev/null; }
s23env() { sed -n "s/^$3=//p" "$S23/$1/rec/$2/env" 2>/dev/null | head -n 1; }
s23set() { grep -q "^$3=" "$S23/$1/rec/$2/env" 2>/dev/null; }
s23release() { : >"$S23/$1/rec/release"; }
s23base_argv() {
	local t=$1 n=$2 id=$3 want i plug sp
	plug=$(cd "$S23/$t/nb/plugin" && pwd -P) || return 1
	sp=$(cat "$S23/$t/data/state/$t/node/$id/unattended.md") || return 1
	want=(-p "/noodlebot:node $id" --plugin-dir "$plug" --permission-mode auto --permission-prompts none --output-format stream-json
		--verbose --append-system-prompt "$sp")
	[ "$(cat "$S23/$t/rec/$n/argc" 2>/dev/null)" = "${#want[@]}" ] || return 1
	for i in "${!want[@]}"; do [ "$(s23arg "$t" "$n" $((i + 1)))" = "${want[$i]}" ] || return 1; done
}
s23noflag() {
	local i c
	c=$(cat "$S23/$1/rec/$2/argc" 2>/dev/null) && [ "${c:-0}" -gt 0 ] || return 1
	for ((i = 1; i <= c; i++)); do
		case $(s23arg "$1" "$2" "$i") in --model | --effort) return 1 ;; esac
	done
}
s23added() {
	local t=$1 n=$2
	LC_ALL=C comm -13 <(sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' "$S23/$t/loop.env" | LC_ALL=C sort -u) \
		<(sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' "$S23/$t/rec/$n/env" | LC_ALL=C sort -u) | grep -vxE 'PWD|OLDPWD|SHLVL|_'
}
s23nlines() { local n; n=$(grep -cE -- "$2" "$(s23log "$1")" 2>/dev/null); echo "${n:-0}"; }
s23polls() { s23nlines "$1" 'models\.json|model polic'; }
s23hasline() { grep -qE -- "$2" "$(s23log "$1")" 2>/dev/null; }
s23said() { s23hasline "$1" 'models\.json|model polic'; }
s23nfile() { s23nlines "$1" 'models\.json'; }
s23fileline() { grep -F -- 'models.json' "$(s23log "$1")" 2>/dev/null | sed -n "${2}p"; }
s23nboth() { local n; n=$(grep -F -- "$2" "$(s23log "$1")" 2>/dev/null | grep -cF -- "$3"); echo "${n:-0}"; }
s23has() { case $1 in *"$2"*) return 0 ;; esac; return 1; }
s23first() {
	if [ $# -ge 3 ]; then HOME="$S23/$2/home" python3 -I "$src/models.py" check "$1" --profile "$3" 2>/dev/null | head -n 1
	else python3 -I "$src/models.py" check "$1" 2>/dev/null | head -n 1; fi
}
s23why() { python3 -I "$src/models.py" check "$1" 2>&1 >/dev/null | head -n 1 | sed 's/^models\.py: //'; }
# s23fail <tag> <name>: a FAIL line; the first one of a run shows the end of the run's status log.
declare -A s23shown=()
s23fail() {
	fail "$2"
	[ -z "${s23shown[$1]:-}" ] || return 0
	s23shown[$1]=1
	echo "      $1 status.log (end):"
	tail -n 8 "$(s23log "$1")" 2>/dev/null | cut -c1-220 | sed 's/^/      /'
}
s23ok() {
	local t=$1 name=$2; shift 2
	if "$@"; then pass "$name"; else s23fail "$t" "$name"; fi
}
s23dead=0
s23okw() {
	local t=$1 name=$2 w=$3; shift 3
	[ "$s23dead" = 0 ] || w=2
	if wait_until "$w" "$@"; then pass "$name"; else s23dead=1; s23fail "$t" "$name"; fi
}

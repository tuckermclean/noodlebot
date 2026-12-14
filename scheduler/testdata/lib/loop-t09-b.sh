# Shared by loop-t09-budget.test.sh (bash; source after loop-prelude.sh): the T09 fixture (loop-t09.sh: the fake claude t9claude, t9sd, t9running,
# t9lines ...) and, for the runs that mark several issues and count sessions, three helpers.
#   t9markat <tag> "<n>:<marked_at> ..."   the owner labels each issue noodlebot-priority-no-throttle at once (one write), at its own time
#   t9sample <tag> <out> <ID>...           a background sampler (its pid in pids): every 0.1 s one line "<ticks> <paused> <groups> <pids>" in <out>:
#         the loop's ticks so far (the fake gh's count), the status log's lines saying "paused for no-throttle", the live process groups the fake
#         claude recorded (pg.<ID>, pg2.<ID>) and the live session.pid processes under the tag's runtime root (node/issue/pr/adopt)
#   t9max <out> <col>                      the largest value of a column;   t9pertick <out>   the least number of paused lines the busiest tick must have had
. "$src/testdata/lib/loop-t09.sh"
t9markat() {   # <tag> "<n>:<marked_at> ..."
	python3 -I -c '
import json, sys
f = sys.argv[1]
iss = json.load(open(f + "/issues.json")); ev = json.load(open(f + "/events.json"))
for nat in sys.argv[2].split():
    n, at = nat.split(":", 1)
    for i in iss:
        if str(i["number"]) == n: i["labels"] = ["noodlebot-priority-no-throttle"]
    ev[n] = [{"event": "labeled", "label": {"name": "noodlebot-priority-no-throttle"}, "actor": {"login": "o"}, "created_at": at}]
json.dump(iss, open(f + "/issues.json", "w")); json.dump(ev, open(f + "/events.json", "w"))' "$T5/$1/forge" "$2"
}
t9sample() {   # <tag> <out> <ID>...
	local tag=$1 out=$2; shift 2
	: >"$out"
	(
		ticks=$T5/$tag/forge/ticks log=$(t5log "$tag") root=$(t5state "$tag")
		while :; do
			tk=(); ls=()
			[ -r "$ticks" ] && mapfile -t tk <"$ticks"
			[ -r "$log" ] && mapfile -t ls <"$log"
			np=0; for l in "${ls[@]}"; do case $l in *'paused for no-throttle'*) np=$((np + 1)) ;; esac; done
			g=''; for k in "$@"; do for f in "$T9/pg.$k" "$T9/pg2.$k"; do x=''; { [ -s "$f" ] && read -r x <"$f"; } 2>/dev/null; [ -z "$x" ] || g="$g $x"; done; done
			ng=0; for x in $g; do kill -0 -- "-$x" 2>/dev/null && ng=$((ng + 1)); done   # a live process group (no fork)
			npid=0
			for f in "$root"/node/*/session.pid "$root"/issue/*/session.pid "$root"/pr/*/session.pid "$root"/adopt/*/session.pid; do
				[ -e "$f" ] || continue
				x=''; { read -r x <"$f"; } 2>/dev/null; [[ $x =~ ^[0-9]+$ ]] || continue
				[ -r "/proc/$x/stat" ] || continue
				st=''; { read -r st <"/proc/$x/stat"; } 2>/dev/null || continue; case $st in *') Z'*) continue ;; esac
				npid=$((npid + 1))
			done
			echo "${#tk[@]} $np ${ng:-0} $npid" >>"$out"
			sleep 0.1
		done
	) &
	pids+=("$!")
}
t9max() { awk -v c="$2" '$c + 0 > m { m = $c + 0 } END { print m + 0 }' "$1"; }
t9pertick() {   # the paused lines added from the first sample of one tick to the first of the next, over the ticks that went by, rounded up
	awk '{ if (!($1 in f)) { f[$1] = $2; o[++n] = $1 } last = $2 }
	END { m = 0
		for (i = 1; i < n; i++) { d = f[o[i + 1]] - f[o[i]]; a = o[i + 1] - o[i]; c = int((d + a - 1) / a); if (c > m) m = c }
		d = last - f[o[n]]; if (d > m) m = d
		print m + 0 }' "$1"
}

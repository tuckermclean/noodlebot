# Shared by loop-s38*.test.sh (bash; source it after loop-prelude.sh, loop-t06.sh and loop-s19.sh:
# . "$src/testdata/lib/loop-s38.sh"). The fixture of S38 (hang-end), on loop-s19.sh: a node of s19strand's world (N01, its worktree,
# its open PR #30 and no Fresh review) whose session the loop finds running, as a restarted loop finds it: a stand-in of the real
# command line launched on profile a (s19live), a start event in its raw log, and its pid and logs backdated 300 s, so the hang
# check's SCHED_HANG (a few seconds in the tests) is long past at the loop's first check.
#   s38stuck ROOT NAME KIND          s19strand's node (normal, no review) with its dead session replaced: KIND finished writes a
#                                    start and a final non-error `result` to the raw log (the session had finished; its process
#                                    outlives it), KIND hang writes the start alone (a hang with nothing to say). The stand-in's pid
#                                    is in $s38_live_pid and the unit's state folder in $s38_unit.
s38stuck() {
	local root=$1 n=$2 kind=$3 d now
	s19strand "$root" "$n" normal none
	d=$(s19unit "$root" "$n" N01)
	rm -f "$d/session.rc"
	now=$(date +%s)
	case $kind in
	finished)
		{
			printf '%s\n' '{"t":null,"type":"start","session":"sess-s38"}'
			printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"done","cost":null,"turns":1,"limit":false}'
		} | tee "$d/events.jsonl" >"$d/session.jsonl" ;;
	hang)
		printf '%s\n' '{"t":null,"type":"start","session":"sess-s38","profile":"a"}' | tee "$d/events.jsonl" >"$d/session.jsonl" ;;
	*)
		echo "s38stuck: unknown KIND $kind" >&2
		return 1 ;;
	esac
	s19live "$root" "$n" N01 a
	disown "$t6live_pid" 2>/dev/null
	s38_live_pid=$t6live_pid
	s38_unit=$d
	touch -d "@$((now - 300))" "$d/session.pid" "$d/events.jsonl" "$d/session.jsonl"
}

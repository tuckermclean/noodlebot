#!/bin/sh
# D26-AC-1, D26-AC-2: runtests.sh with TEST_SHARD=k/n runs only the files at positions p with
# (p-1) mod n = k-1 and prints "SHARD k/n: <m> of <N> files" first; a malformed value exits 2 with one
# stderr line naming it and runs no file; unset and empty run every file.
#   sh scheduler/runtests-d26.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
rt=$src/runtests.sh
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

mkdir "$tmp/t" "$tmp/ran"
for i in 1 2 3 4 5 6 7; do
	printf '#!/bin/sh\necho ran >"%s/ran/%s"\n' "$tmp" "$i" >"$tmp/t/f$i.test.sh"
done
files=""
for i in 1 2 3 4 5 6 7; do files="$files $tmp/t/f$i.test.sh"; done

# go <shard-value-or-@unset> <files...>: output in $tmp/out, stderr in $tmp/err, status in $rc.
go() {
	v=$1
	shift
	rm -f "$tmp"/ran/*
	if [ "$v" = @unset ]; then
		env -u TEST_SHARD TEST_JOBS=2 sh "$rt" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
	else
		env TEST_SHARD="$v" TEST_JOBS=2 sh "$rt" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
	fi
	rc=$?
}
ranlist() { (cd "$tmp/ran" && ls 2>/dev/null | sort | tr '\n' ' '); }

for n in 1 2 3 5; do
	all=""
	k=1
	while [ "$k" -le "$n" ]; do
		go "$k/$n" $files
		want=""
		p=1
		while [ "$p" -le 7 ]; do
			[ $(((p - 1) % n)) -ne $((k - 1)) ] || want="$want$p "
			p=$((p + 1))
		done
		m=$(echo $want | wc -w)
		got=$(ranlist)
		if [ "$rc" -eq 0 ] && [ "$got" = "$want" ]; then
			pass "D26-AC-1: $k/$n runs exactly files $want"
		else
			fail "D26-AC-1: $k/$n: exit $rc, ran [$got], want [$want]"
		fi
		first=$(head -n 1 "$tmp/out")
		if [ "$first" = "SHARD $k/$n: $m of 7 files" ]; then
			pass "D26-AC-1: $k/$n first line is the SHARD line"
		else
			fail "D26-AC-1: $k/$n first line is '$first', want 'SHARD $k/$n: $m of 7 files'"
		fi
		all="$all$got"
		k=$((k + 1))
	done
	if [ "$(echo $all | tr ' ' '\n' | sort | tr '\n' ' ')" = "1 2 3 4 5 6 7 " ]; then
		pass "D26-AC-1: n=$n: the union of the shards is all 7 files, each once"
	else
		fail "D26-AC-1: n=$n: the union of the shards is [$all], want each of 1..7 once"
	fi
done

# A failing file inside the shard fails the run; one outside is not run.
printf '#!/bin/sh\necho ran >"%s/ran/2"\nexit 1\n' "$tmp" >"$tmp/t/f2.test.sh"
go 2/3 $files
if [ "$rc" -ne 0 ] && grep -qx "FAILED $tmp/t/f2.test.sh" "$tmp/out"; then
	pass "D26-AC-1: a failing file inside the shard fails the run with its FAILED line"
else
	fail "D26-AC-1: failing file inside shard 2/3: exit $rc, FAILED line missing"
fi
go 1/3 $files
if [ ! -e "$tmp/ran/2" ] && [ "$rc" -eq 0 ] && ! grep -q '^FAILED' "$tmp/out"; then
	pass "D26-AC-1: a failing file outside the shard is not run"
else
	fail "D26-AC-1: failing file outside shard 1/3: exit $rc, ran [$(ranlist)]"
fi

# AC-2
printf '#!/bin/sh\necho ran >"%s/ran/2"\n' "$tmp" >"$tmp/t/f2.test.sh"
for v in 0/3 4/3 a/3 1/0 1-3 1/3/2; do
	go "$v" $files
	lines=$(wc -l <"$tmp/err")
	if [ "$rc" -eq 2 ] && [ "$lines" -eq 1 ] && grep -qF -- "$v" "$tmp/err" && [ -z "$(ranlist)" ]; then
		pass "D26-AC-2: TEST_SHARD=$v exits 2 with one stderr line naming it, no file run"
	else
		fail "D26-AC-2: TEST_SHARD=$v: exit $rc, $lines stderr lines, ran [$(ranlist)]"
	fi
done
for v in @unset ""; do
	go "$v" $files
	if [ "$rc" -eq 0 ] && [ "$(ranlist)" = "1 2 3 4 5 6 7 " ]; then
		pass "D26-AC-2: TEST_SHARD '${v}': every file runs"
	else
		fail "D26-AC-2: TEST_SHARD '${v}': exit $rc, ran [$(ranlist)]"
	fi
	if ! grep -q '^SHARD' "$tmp/out"; then
		pass "D26-AC-2: TEST_SHARD '${v}': no SHARD line"
	else
		fail "D26-AC-2: TEST_SHARD '${v}': unexpected SHARD line"
	fi
done

# D26-AC-1: the files runtests.sh runs get no TEST_SHARD in their environment.
mkdir "$tmp/e"
printf '#!/bin/sh\nif [ "${TEST_SHARD+set}" = set ]; then echo "set:$TEST_SHARD"; else echo unset; fi >"%s/e/env"\n' "$tmp" >"$tmp/e/probe.test.sh"
env TEST_SHARD=1/1 TEST_JOBS=2 sh "$rt" "$tmp/e/probe.test.sh" >"$tmp/out" 2>"$tmp/err" </dev/null
if [ "$(cat "$tmp/e/env" 2>/dev/null)" = unset ]; then
	pass "D26-AC-1: a file run under TEST_SHARD=1/1 has TEST_SHARD unset in its environment"
else
	fail "D26-AC-1: a file run under TEST_SHARD=1/1 sees TEST_SHARD as [$(cat "$tmp/e/env" 2>/dev/null)], want unset"
fi

# D26-AC-1: a nested runtests.sh over stubs, inside a file of an outer 2/3 shard, runs every stub.
mkdir "$tmp/n" "$tmp/nran"
for i in 1 2 3; do
	printf '#!/bin/sh\necho ran >"%s/nran/%s"\n' "$tmp" "$i" >"$tmp/n/s$i.test.sh"
done
printf '#!/bin/sh\nexit 0\n' >"$tmp/n/first.test.sh"
printf '#!/bin/sh\nsh "%s" "%s/n/s1.test.sh" "%s/n/s2.test.sh" "%s/n/s3.test.sh" >/dev/null 2>&1\n' "$rt" "$tmp" "$tmp" "$tmp" >"$tmp/n/outer.test.sh"
env TEST_SHARD=2/3 TEST_JOBS=2 sh "$rt" "$tmp/n/first.test.sh" "$tmp/n/outer.test.sh" "$tmp/n/first.test.sh" >"$tmp/out" 2>"$tmp/err" </dev/null
got=$(cd "$tmp/nran" && ls 2>/dev/null | sort | tr '\n' ' ')
if [ "$got" = "1 2 3 " ]; then
	pass "D26-AC-1: a nested runtests.sh inside an outer TEST_SHARD=2/3 run runs all 3 inner stubs"
else
	fail "D26-AC-1: nested runtests.sh under outer TEST_SHARD=2/3 ran stubs [$got], want [1 2 3 ]"
fi

# D26-AC-1: shard numbers are decimal, whatever their zero padding.
files11=""
for i in 1 2 3 4 5 6 7 8 9 10 11; do
	printf '#!/bin/sh\necho ran >"%s/ran/%s"\n' "$tmp" "$i" >"$tmp/t/g$i.test.sh"
	files11="$files11 $tmp/t/g$i.test.sh"
done
go 1/10 $files11
ref10=$(ranlist)
go 1/010 $files11
if [ "$rc" -eq 0 ] && [ "$(ranlist)" = "1 11 " ] && [ "$(ranlist)" = "$ref10" ]; then
	pass "D26-AC-1: TEST_SHARD=1/010 over 11 files runs exactly positions 1 and 11, as 1/10 does"
else
	fail "D26-AC-1: TEST_SHARD=1/010 over 11 files: exit $rc, ran [$(ranlist)], want [1 11 ]"
fi
go 1/8 $files11
ref8=$(ranlist)
go 01/08 $files11
if [ "$rc" -eq 0 ] && [ -n "$ref8" ] && [ "$(ranlist)" = "$ref8" ]; then
	pass "D26-AC-1: TEST_SHARD=01/08 runs the same files as 1/8, exit 0"
else
	fail "D26-AC-1: TEST_SHARD=01/08: exit $rc, ran [$(ranlist)], 1/8 ran [$ref8]"
fi

[ "$fails" -eq 0 ] || exit 1

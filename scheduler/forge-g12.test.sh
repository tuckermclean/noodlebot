#!/bin/sh
# G12: the reviewer's operations of the forge interface (slice 1: G12-AC-1).
#   sh scheduler/forge-g12.test.sh   (make test)
#
#   G12-AC-1  pr review (one review at the given head with its inline comments; a comment outside the diff fails the call and
#             leaves no review), pr reviews' `commit`, pr dismiss-review, `draft` and `fork` of pr view and pr list, pr head-ref
#             (a ref `git fetch` reads the PR's head from), the README rows of the new operations, and the accepted form of
#             every new argument in forge._CHECKS (BadValue / exit 2 before any call).
# Both backends (the GitHub backend over the gh emulator testdata/forge/fakegh.py, which records each call, and the fake
# forge testdata/forge/fake.py, which records its calls when $FAKE_FORGE_CALLS is set), through the Python interface and the
# CLI. The cases are testdata/forge/g12.py (which documents the fake world's shapes the cases assume). Slice 2 (the reviewer
# profile, G12-AC-2, -3, -5) appends its cases to that file. All scratch files are under $tmp/G12; HOME is scratch: the real
# token script is never run, no GH_TOKEN is set, and a fetch reads a local bare repository (url.<bare>.insteadOf).
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
td=$src/testdata/forge
. "$src/testdata/lib/common.sh"
for v in $(env | sed -n 's/^\(NOODLEBOT_FORGE[A-Za-z_]*\)=.*/\1/p'); do unset "$v"; done
unset GH_TOKEN USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION FAKE_FORGE_CALLS FAKE_GH_DIR
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
G=$tmp/G12
mkdir -p "$G/home" "$G/w/bin"
real_git=$(command -v git)
export HOME=$G/home XDG_CONFIG_HOME=$G/home GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test
W=$G/w
printf '#!/bin/sh\nexec python3 "%s/fakegh.py" "$@"\n' "$td" >"$W/bin/gh"
chmod +x "$W/bin/gh"
# a checkout with three commits the cases use as heads: main (one), feat/x (two) and patch-1 (three, a fork's branch)
"$real_git" init -q -b main "$W/checkout"
echo one >"$W/checkout/f" && "$real_git" -C "$W/checkout" add f && "$real_git" -C "$W/checkout" commit -q -m one
"$real_git" -C "$W/checkout" checkout -q -b feat/x
echo two >"$W/checkout/f" && "$real_git" -C "$W/checkout" commit -q -a -m two
"$real_git" -C "$W/checkout" checkout -q main
"$real_git" -C "$W/checkout" checkout -q -b patch-1
echo three >"$W/checkout/f" && "$real_git" -C "$W/checkout" commit -q -a -m three
"$real_git" -C "$W/checkout" checkout -q main

# slice 2 (the reviewer profile: G12-AC-2, -3, -5): testdata/forge/g12p.py in two groups, each in a work folder of its own, in the
# background while g12.py runs
for g in a b; do
	mkdir -p "$G/p$g"
	cp -R "$W/bin" "$W/checkout" "$G/p$g/"
	python3 -I "$td/g12p.py" "$G/p$g" "$real_git" $g >"$G/pout$g" 2>"$G/perr$g" &
done
# group c: the thread read in GitHub's shape, the reviewer's own later reply, fail-closed refusals, two profiles in one process
mkdir -p "$G/pc"
cp -R "$W/bin" "$W/checkout" "$G/pc/"
python3 -I "$td/g12q.py" "$G/pc" "$real_git" >"$G/poutc" 2>"$G/perrc" &

python3 -I "$td/g12.py" "$W" "$real_git" >"$G/out" 2>"$G/err"
cat "$G/out"
fails=$((fails + $(grep -c '^FAIL: ' "$G/out")))
grep -q '^DONE$' "$G/out" || { echo "FAIL: G12: the cases did not run to their end: $(tail -n 3 "$G/err" | tr '\n' ' ')"; fails=$((fails + 1)); }
wait
for g in a b; do
	cat "$G/pout$g"
	fails=$((fails + $(grep -c '^FAIL: ' "$G/pout$g")))
	grep -q '^DONE$' "$G/pout$g" || { echo "FAIL: G12: the reviewer profile's cases (group $g) did not run to their end: $(tail -n 3 "$G/perr$g" | tr '\n' ' ')"; fails=$((fails + 1)); }
done
cat "$G/poutc"
fails=$((fails + $(grep -c '^FAIL: ' "$G/poutc")))
grep -q '^DONE$' "$G/poutc" || { echo "FAIL: G12: the reviewer profile's cases (group c) did not run to their end: $(tail -n 3 "$G/perrc" | tr '\n' ' ')"; fails=$((fails + 1)); }
[ "$fails" -eq 0 ] || { echo "forge-g12: $fails check(s) failed"; exit 1; }
echo "forge-g12: all checks passed"

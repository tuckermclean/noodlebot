#!/bin/sh
# S23 model policy (slice 3c, N1): models.py's problem lines name the key path and the kind of problem, and never echo the
# version or the effort value of the policy file. A policy file may be edited by hand, and the loop copies the first line of
# models.py's output into its status log, which site.py publishes (SPEC principle 4: nothing that may be a credential is
# printed or logged). An effort that is no level and a version that is no 1 are such values. For a file holding them
# models.py check exits 1 (as before), each problem line still starts with its key path and a colon, and no part of the
# version or the effort value is on stdout or on stderr (of check and of resolve). Model values are NOT covered here: a raw
# model id is named in its problem line (S23-AC-7's test, scheduler/loop-s23-unmapped.test.sh, requires the line for
# claude-opus-5-5 to name the id), so the model values below are only there to give the key paths model problems.
#   sh scheduler/models-s23-echo.test.sh
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
unset USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE SCHED_MODEL_ROLE
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
home=$tmp/home
mkdir -p "$home" || exit 1

# the distinctive values and parts of them (the models m1 and m2 only give model problems; they are not forbidden)
m1=sk-ant-SECRET-4711   # the orchestrator's model
m2=claude-opus-5-5      # the triage model (a raw id)
e1=zz-effort-SECRET-93  # an effort that is no level
v1=ver-SECRET-77        # a version that is no 1
pieces="$e1 effort-SECRET $v1 ver-SECRET"

mp() {
	: >"$tmp/out"; : >"$tmp/err"
	if [ ! -f "$src/models.py" ]; then rc=127; echo "no $src/models.py" >"$tmp/err"; return 0; fi
	env HOME="$home" python3 -I "$src/models.py" "$@" >"$tmp/out" 2>"$tmp/err"
	rc=$?
}
why() { printf 'exit %s; stdout: %s; stderr: %s' "$rc" "$(tr '\n' '|' <"$tmp/out")" "$(tr '\n' '|' <"$tmp/err")" | cut -c1-300; }
leaks() {   # leaks <file>: the first piece of a value that is in the file, if any
	for _p in $pieces; do if grep -qF -- "$_p" "$1"; then echo "$_p"; return 0; fi; done
	return 1
}
starts_with_key() {   # every line of $tmp/out starts with a key path and a colon: no blank before the first ':'
	[ -s "$tmp/out" ] || return 1
	! grep -qvE '^[A-Za-z_(][^ :]*:' "$tmp/out"
}
has_line() { grep -q "^$1:" "$tmp/out"; }

cat >"$tmp/bad.json" <<EOT
{
  "version": "$v1",
  "orchestrator": {"model": "$m1", "effort": "$e1"},
  "triage": {"model": "$m2", "effort": "medium"},
  "tester": {"model": "haiku", "effort": "xhigh"},
  "slice_reviewer": {"model": "sonnet", "effort": "high"},
  "final_reviewer": {"model": "opus", "effort": "max"},
  "pickup": {"model": "haiku", "effort": "low"},
  "implementer": {"ladder": [{"model": "haiku", "effort": "medium"}, {"model": "$m1", "effort": "$e1"}]}
}
EOT
echo "== S23-AC-2 (N1): models.py check names the key path and the kind of problem and never echoes the version or effort value of the file"
mp check "$tmp/bad.json"
if [ "$rc" -eq 1 ] && [ ! -s "$tmp/err" ]; then pass "S23-AC-2: a file with bad version, model and effort values: exit 1, nothing on stderr"
else fail "S23-AC-2: a file with bad version, model and effort values: exit 1, nothing on stderr ($(why))"; fi
for k in version orchestrator.model orchestrator.effort triage.model 'implementer.ladder\[1\].model' 'implementer.ladder\[1\].effort'; do
	if has_line "$k"; then pass "S23-AC-2: a problem line still starts with its key path $k"
	else fail "S23-AC-2: a problem line still starts with its key path $k ($(why))"; fi
done
if starts_with_key; then pass "S23-AC-2: every problem line starts with a key path and a colon"
else fail "S23-AC-2: every problem line starts with a key path and a colon ($(why))"; fi
if l=$(leaks "$tmp/out"); then fail "S23-AC-2: no version or effort value of the file is on stdout (found: $l; $(why))"
else pass "S23-AC-2: no version or effort value of the file is on stdout"; fi
if l=$(leaks "$tmp/err"); then fail "S23-AC-2: no version or effort value of the file is on stderr (found: $l)"
else pass "S23-AC-2: no version or effort value of the file is on stderr"; fi

# each fault alone, so that one line's leak is not hidden by another's
for f in 'version|"version": "'$v1'"' 'model|"orchestrator": {"model": "'$m1'", "effort": "high"}' 'effort|"orchestrator": {"model": "opus", "effort": "'$e1'"}'; do
	what=${f%%|*} repl=${f#*|}
	python3 -I - "$src/testdata/models/valid.json" "$tmp/one-$what.json" "$repl" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d.update(json.loads("{" + sys.argv[3] + "}"))
json.dump(d, open(sys.argv[2], "w"))
PY
	mp check "$tmp/one-$what.json"
	if [ "$rc" -eq 1 ] && [ "$(wc -l <"$tmp/out")" -eq 1 ] && starts_with_key && ! leaks "$tmp/out" >/dev/null && ! leaks "$tmp/err" >/dev/null; then
		pass "S23-AC-2: a file whose only fault is a bad $what: one problem line, with its key path and none of the value (a model: its key path)"
	else fail "S23-AC-2: a file whose only fault is a bad $what: one problem line, with its key path and none of the value (a model: its key path) ($(why))"; fi
done

# resolve and --profile read the same checks: the stderr of resolve (the loop's own use) never echoes a value either
mp resolve "$tmp/bad.json" orchestrator
if [ "$rc" -eq 1 ] && ! leaks "$tmp/out" >/dev/null && ! leaks "$tmp/err" >/dev/null; then pass "S23-AC-2: resolve of the bad file exits 1 and echoes no value on stdout or stderr"
else fail "S23-AC-2: resolve of the bad file exits 1 and echoes no value on stdout or stderr ($(why))"; fi

[ "$fails" -eq 0 ] || { echo "FAIL: $fails check(s) failed"; exit 1; }

#!/bin/bash
# G16: a spec PR's feedback session that starts with an answered question carries the answer in its prompt (every ANSWER.md line verbatim, the answered/<ts>-QUESTION.md it answers); a start with no answer to release has no answer line and no leftover @...@ placeholder. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-g03.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-g03.sh"

rl6 0.01 $(($(date +%s) + 7200))
loop6
ok "G16 setup: the first tick records the open PRs' feedback" g03_first
p=$state/pr/13
# run 1: new owner feedback on spec PR 13, no answered question yet; the session ends with a QUESTION.md
touch "$GD/question.fbspec.13.1"
fbadd 13 conversation 141 'first point'
ok "G16 setup: the feedback starts the spec PR's session" waitf 12 runsis fbspec.13 1
ok "G16 setup: run 1 ends with a QUESTION.md" waitf 10 sh -c "[ -e '$p/QUESTION.md' ] && [ ! -e '$p/session.pid' ]"

# G16-AC-2: a start with no answered question to release
s1=$GD/sys.fbspec.13.1
ok "G16-AC-2 setup: the first start's prompt was rendered" test -s "$s1"
ok "G16-AC-2: the prompt has no leftover @...@ placeholder" sh -c "! grep -qE '@[A-Z_]+@' '$s1'"
ok "G16-AC-2: and no answer line (no answered/<ts>-QUESTION.md or -ANSWER.md named)" sh -c "! grep -qE 'answered/[0-9][^ ]*-(QUESTION|ANSWER)\\.md|-QUESTION\\.md|-ANSWER\\.md' '$s1'"
ok "G16-AC-2: the start released nothing (no status-log line for it)" sh -c "! grep -qF \"released the owner's answer\" '$state/status.log'"

# G16-AC-1: the owner answers (two lines with & | \ and a placeholder-like token)
l1='Q1: take A & B | not C @N@'
l2='path a\b \1 done @REPO@'
printf '%s\n%s\n' "$l1" "$l2" >"$p/ANSWER.md"
ok "G16-AC-1 setup: the answered start follows the answer, as a feedback session" waitf 10 runsis fbspec.13 2
s2=$GD/sys.fbspec.13.2
ok "G16-AC-1: the start moved QUESTION.md and ANSWER.md out of pr/13" sh -c "[ ! -e '$p/QUESTION.md' ] && [ ! -e '$p/ANSWER.md' ]"
q=$(ls "$p"/answered/*-QUESTION.md 2>/dev/null | head -n 1)
a=$(ls "$p"/answered/*-ANSWER.md 2>/dev/null | head -n 1)
ts=$(basename "${q:-x}" -QUESTION.md)
ok "G16-AC-1: answered/<ts>-QUESTION.md and answered/<ts>-ANSWER.md exist, with the same <ts>" sh -c "[ -n '$q' ] && [ -n '$a' ] && [ '$p/answered/$ts-ANSWER.md' = '$a' ]"
ok "G16-AC-1: answered/<ts>-ANSWER.md holds the answer as written" sh -c "[ -n '$a' ] && grep -qxF '$l1' '$a' && grep -qxF '$l2' '$a'"
ok "G16-AC-1: one status-log line says the answer was released for PR #13" sh -c "[ \"\$(grep -E 'PR #13([^0-9]|\$)' '$state/status.log' | grep -cF \"released the owner's answer\")\" = 1 ]"
ok "G16-AC-1: the prompt holds ANSWER.md's first line verbatim" sh -c "grep -qF -- '$l1' '$s2'"
ok "G16-AC-1: the prompt holds ANSWER.md's second line verbatim" sh -c "grep -qF -- '$l2' '$s2'"
ok "G16-AC-1: the prompt names the answered/$ts-QUESTION.md it answers" sh -c "[ -n '$ts' ] && grep -qF -- 'answered/$ts-QUESTION.md' '$s2'"
g03_stop
loop_end

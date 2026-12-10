# D29 — g01-log-order

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | G01, D03 | none | S |

**Owns:** in the fixture `scheduler/testdata/lib/loop-g01.sh`: the order of the fake `claude`'s two writes (the
`runs.<key>` count and the `claude.log` line, lines 246 and 247 at this spec's base) and the fake's comment (lines 14
to 16) where it states that order; `scheduler/loop-d29.test.sh` (new) and its line in the `Makefile`'s `TESTS`; the
record of the runs in the node's PR. The check lines of `scheduler/loop-g01*.test.sh` stay unchanged, as do
`scheduler/testdata/lib/loop-prelude.sh` and `scheduler/testdata/lib/loop-fakes.sh`. As D13, D17 and D20 did for
theirs, this spec allows changing these frozen fixture lines' order, never what a check expects (Change 2), and the
PR lists each changed frozen line for the owner's approval.
**Resolves:** #308

## Purpose
After this node the G01-AC-5 checks that read `claude.log` once the run count has moved pass on a loaded runner. The
check "its prompt is /noodlebot:triage --update 101" (`scheduler/loop-g01.test.sh` line 13 at this spec's base)
failed in CI with `grep: .../g01/claude.log: No such file or directory`: in shard 1 of spec-only PR #281's CI at
f4e4074, and on `main` in run 48566821328 at 345775c, whose tree passed CI as a PR head, where it held a deploy until
a rerun passed. The cause is in the fixture: the fake `claude` of `loop-g01.sh` writes `runs.<key>` (line 246) and
only then appends its line to `claude.log` (line 247), while the checks wait on `runsis` (the `runs.<key>` count,
line 12's `waitf 8 runsis 101 1`) and then grep `claude.log` at once (lines 13 and 14, and line 43 after line 42's
`waitf 8 runsis 106 1`). On a loaded runner the grep runs between the two writes. The node makes the fake append its
`claude.log` line first, so whenever a check sees the count, the line is there; every check stays as it is. The A07
fixture's fake already writes in this order (`scheduler/testdata/lib/loop-a07.sh` lines 42 and 43).

## Tests
- `scheduler/loop-d29.test.sh` (new): a unit case of the fixture's fake `claude`. It sources
  `scheduler/testdata/lib/loop-prelude.sh` and `scheduler/testdata/lib/loop-g01.sh` as the G01 files do, starts no
  loop, and runs the fake (`$tmp/bin6/claude`) directly with an update prompt, its `GD` pointed at a scratch folder.
  It shows that the fake's `claude.log` line is written before its `runs.<key>` count: for example, with both
  `claude.log` and `runs.<key>` made FIFOs, so that the fake blocks at whichever it writes first, the case feeds the
  count the fake reads (`0`), then reads `claude.log` under a bound (`timeout`) and expects the fake's line, and only
  then reads `runs.<key>` and expects `1`. At the base it fails (the fake blocks writing the count, so the read of
  `claude.log` times out); at the head it passes with no wait beyond its reads. It needs no fixed sleep and runs in a
  few seconds. This is the node's only new case; no end-to-end case is added, because the checks that flaked are the
  existing ones and the order is a property of the fake alone.
- Every test file that sources `loop-g01.sh`, directly or through `scheduler/testdata/lib/loop-g03.sh` (at this
  spec's base: `scheduler/loop-g01*.test.sh`, `scheduler/loop-u03*.test.sh` and the files that source
  `loop-g03.sh`), passes with the same `PASS:` lines at the head as at the base.
- CI on the PR, whose run URL the PR records.

## Changes
1. **Log first, then count.** The fake `claude` of `loop-g01.sh` computes its run number from `runs.<key>` as now,
   appends its line (`<kind> <key> run <n> <prompt> | <pwd> | <branch>`, unchanged) to `$GD/claude.log`, and only
   then writes `<n>` to `$GD/runs.<key>`. The fixture's comment on the fake says that a run's `claude.log` line is
   written before its count. Nothing else of the fake changes: its hold, its triage question, its usage-limit run and
   its exit code stay as they are. *D29-AC-1.*
2. **No check changed.** No line of `scheduler/loop-g01*.test.sh` changes: the checks of lines 13, 14 and 43 still
   grep `claude.log` for the same text right after the same `runsis` waits, and every negative check of
   `claude.log` (`! grep -qE '^update 10[2345] '`) still reads it as now. No expected value, pattern, order, count,
   event text or check name changes in any file. *D29-AC-2.*
3. **Ask for the frozen lines.** The PR lists every frozen fixture line the node changes (file, line at the base, the
   line before and after) with the cause above, and asks the owner to approve them, as U05's frozen-line record of the
   final review names them. *D29-AC-2.*
4. **Show it holds.** The quick gate (the files of the second Tests item and `scheduler/loop-d29.test.sh`) passes;
   CI passes on the PR. *D29-AC-3.*

## Gate
- **D29-AC-1** — The fixture's fake `claude` (`scheduler/testdata/lib/loop-g01.sh`) appends a run's `claude.log` line before it writes that run's `runs.<key>` count, so a reader that sees the count finds the line; the fake's line text, hold, triage question, usage-limit run and exit code are unchanged. *Verify:* `sh scheduler/loop-d29.test.sh`, which runs the fake with no loop and fails at the base (Tests), passes at the head.
- **D29-AC-2** — The node changes the tests only as Changes 1 to 3 allow: no line of `scheduler/loop-g01*.test.sh` changes; in `loop-g01.sh` only the order of the fake's two writes and its comment change; no file outside **Owns** changes; every `PASS:` line of each test file that sources `loop-g01.sh` (directly or through `loop-g03.sh`) in a passing base run is the same `PASS:` line at the head; the PR lists each changed frozen line (file, base line, before and after, cause) for the owner's approval. *Verify:* the fresh reviewer's check of `git diff <base>..HEAD` against the PR's list of changed frozen lines, recorded in the PR with the sorted `PASS:` lines of a passing base run and a head run of those files and their diff.
- **D29-AC-3** — The quick gate (`scheduler/loop-d29.test.sh` and every test file that sources `loop-g01.sh`) passes at the head, and CI passes on the PR. *Verify:* the quick gate's output and the CI run URL, in the PR.

## Risks
- Other fixtures' fakes may write a count before their log line; a check elsewhere that reads such a log after a
  count wait can flake the same way. They are not this node's: each is its own issue, as #303 and #305 are for other
  G01 checks with other causes.
- Swapping the writes lets a negative check of `claude.log` see a run's line a moment before its count; no check
  pairs a negative `claude.log` read with a count it expects to be lower, which Change 2's `PASS:` comparison
  confirms.
- CI on a PR also enforces the total (`test.yml`'s `TEST_BUDGET`), which slow runners exceed with no test change; a CI
  run that fails only on other files' `SLOW` lines, the total, or another file's timing failure this node does not
  touch is rerun, both run URLs recorded.

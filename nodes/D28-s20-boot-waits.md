# D28 — s20-boot-waits

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S20 | D31, S41 | S |

**Owns:** in the end-to-end loop test `scheduler/loop-s20-bootstrap.test.sh`: the deadline its start checks wait
under (`DL` and `dl`, lines 99 and 100 at this spec's base) and how the S20-AC-10 start checks of B01 and B02 (line
103) and the control's start checks (lines 111 to 115) wait; in `scheduler/loop-s20.test.sh`: the waits before the
S20-AC-3 status-line checks (lines 145, 146 and 155 at this spec's base), only where Change 3 names one as the cause;
in the fixture `scheduler/testdata/lib/loop-s20.sh`: new helpers, and an existing helper only where Change 3 names
it as the cause; the record of the diagnosis and of the runs, in the node's PR and under `out/node/D28/`.
`scheduler/testdata/lib/loop-prelude.sh` and `scheduler/testdata/lib/loop-fakes.sh` stay unchanged. As D13, D17 and
D20 did for theirs, this spec allows changing these frozen test lines' waits and time bounds, never what a check
expects (Change 4), and the PR lists each changed frozen line for the owner's approval.
**Resolves:** #343

## Purpose
After this node S20-AC-10's checks of B02 in `loop-s20-bootstrap.test.sh` ("the #319 node B02 starts, past the
persisted Claude rejection and pace hold" and the B02 session checks after it) pass on a loaded runner. They failed in
CI on main at 22053a4, 8183281 and 9c1dc82 (twice, the second time all four B02 checks) and on spec-only PRs that
touch no test file. The owner's diagnosis on issue #343: B01 and B02 share one 20-second deadline (line 99), the loop
runs with the start queue on (`SCHED_RAMP=1`), so B02 starts one start gap after B01, and in the failing rerun of run
48464285425 B01 was found at 05:04:07.157 and B02 failed 50 ms later: B01 started at the deadline and left B02 no
time. The same issue reports one failure of S20-AC-3's status-line check of PR #21 in `loop-s20.test.sh` (run
48384645763, main at f210eb8), whose cause is not known; this node diagnoses it and fixes it only where the cause is
the test's wait.

## Tests
- `scheduler/loop-s20-bootstrap.test.sh`, changed only as Change 4 allows: every `PASS:` line of the base is a
  `PASS:` line at the head, word for word.
- `scheduler/loop-s20.test.sh`, changed only if Change 3 names a wait of it as the cause, and then only as Change 4
  allows; with a change to an existing helper of `loop-s20.sh`, every `scheduler/loop-s20*.test.sh` keeps its
  `PASS:` lines.
- The recorded runs in the PR (Changes 1, 3 and 5), at the node's base and at its head. No new end-to-end case is
  added: the existing cases are the ones that flake.

## Changes
1. **Measure the starts under load.** On the scheduler's machine, with the load kept to half its CPUs (at least one)
   so that other sessions keep the rest, each run under one `taskset -c <those CPUs>` beside one CPU-bound process per
   pinned CPU, each bounded so that it cannot outlive its run (for example `timeout 900 yes >/dev/null`, killed when
   the run ends): at the node's base, ten runs of `sh scheduler/loop-s20-bootstrap.test.sh`, each log under
   `out/node/D28/`. For each run the PR records the seconds from the `boot` loop's start to B01's and to B02's
   recorded `/noodlebot:node` call (the fake `claude`'s call folders under `$S20/boot/rec`, read in a scratch copy
   where the test removes them), and the slowest of the control's start checks measured the same way, and whether
   any check failed. The CI log of the failing attempt of run 48464285425 is saved under `out/node/D28/` with the forge
   CLI's `ci logs --run 48464285425` (G08); a log the session cannot fetch (a rerun replaces the failed attempt's
   log) is recorded as such, and the PR quotes issue #343's diagnosis in its place. *D28-AC-1.*
2. **Room for each start.** Each start check of `loop-s20-bootstrap.test.sh` waits for the recorded call it checks
   with a bound that one late start does not use up for the next: B02's wait is not ended by the time B01 took. The
   node either gives each node's start check its own bound, counted from the previous node's start, or keeps one
   deadline long enough for every start it covers; either bound is at least the largest time Change 1 measured for
   that start plus the room it leaves, and at least 60 s for the deadline that covers both of B01's and B02's starts
   (the owner's proposed figure). The control's start checks (lines 111 to 115) keep a bound at least as long as
   before. A passing run waits no longer than it does now: the bound matters only when a start is late. The file
   stays under `test.yml`'s `TEST_FILE_BUDGET` (105 s at this spec's base) in CI and under 30 s in an unloaded run
   (15 s at this spec's base on the scheduler's machine); the unloaded run's time is recorded at the base and at the
   head. *D28-AC-2.*
3. **Diagnose the S20-AC-3 status-line flake.** The check of `loop-s20.test.sh` line 166 ("one status line says the
   scope holds the update of the out-of-scope PR #21") counts the `main` loop's status lines for PR #21 that say the
   scope holds it (`s20heldn`, `loop-s20.sh` line 276) after `s20ticks 2` (line 155), and expects exactly 1. The PR
   records the failing CI log of run 48384645763's job `test (3)` if it can still be fetched (a rerun has replaced
   it; then that is recorded), and up to ten runs of `sh scheduler/loop-s20.test.sh` at the node's base under Change
   1's load until one fails. For a failure it records the count the check read (0: the held line was not yet logged;
   2 or more: it was logged again) and the `main` loop's status log of that run. If the cause is the test's wait (the
   check reads the log before the held line can have been written, say), the wait is changed as Change 4 allows and
   ten more loaded runs pass. If the cause is in `scheduler/loop.sh` (the held line logged more than once, S20-AC-3's
   own behaviour), the node changes no scheduler file: it records the cause with its evidence in the PR, as a question
   to the owner. If no run fails and the log cannot be fetched, the node records the ten runs and leaves
   `loop-s20.test.sh` unchanged. *D28-AC-3.*
4. **No check loosened.** No expected value, pattern, order, count, event text or check name changes; every check
   still waits for, and requires, the call or line it reads now: B01 and B02 each still have to start, on the deepseek
   profile, with the profile's endpoint, model and key and no Claude OAuth token, and record the profile; the scoped
   loop still calls `claude` for the two #319 nodes and nothing else; the status-line checks still expect exactly 1.
   A fixed sleep or a wall-clock bound stays only where no condition can be observed, with a comment saying why.
   *D28-AC-4.*
5. **Show it holds.** At the head, ten consecutive runs of `sh scheduler/loop-s20-bootstrap.test.sh` under Change 1's
   load pass with no `FAIL:` line, each log under `out/node/D28/`; if Change 3 changed `loop-s20.test.sh`, ten
   consecutive loaded runs of it pass too; the quick gate passes; CI passes on the PR. *D28-AC-2, D28-AC-3.*
6. **Ask for the frozen lines.** The PR lists every frozen test or fixture line the node changes (file, line at the
   base, the line before and after, and the cause from Change 1 or 3 it answers) and asks the owner to approve them,
   as U05's frozen-line record of the final review names them. *D28-AC-4.*

## Gate
- **D28-AC-1** — The PR records, for ten loaded runs of `loop-s20-bootstrap.test.sh` at the node's base (Change 1's load), the seconds from the `boot` loop's start to B01's and B02's recorded `/noodlebot:node` calls, the slowest control start and any `FAIL:` line, and the CI log of run 48464285425's failing attempt saved under `out/node/D28/` or the record that it could not be fetched with issue #343's diagnosis quoted in its place. *Verify:* the recorded runs and the saved log (or its record) in the PR, checked by the fresh reviewer.
- **D28-AC-2** — At the node's head, B02's start check in `loop-s20-bootstrap.test.sh` waits with a bound that B01's start does not use up (its own bound from B01's start, or one deadline of at least 60 s for both, as Change 2 says), ten consecutive runs under Change 1's load pass with no `FAIL:` line, the file runs under 30 s unloaded and under `test.yml`'s `TEST_FILE_BUDGET` in CI, and CI passes on the PR. *Verify:* the diff of `loop-s20-bootstrap.test.sh`, the ten recorded runs (their `FAIL:` count), the unloaded run's time at base and head and the file's `TIME` line in the CI run, whose URL the PR records.
- **D28-AC-3** — The PR records the diagnosis of S20-AC-3's PR #21 status-line check (`loop-s20.test.sh` line 166 at this spec's base): the CI log of run 48384645763's `test (3)` or the record that it could not be fetched, up to ten loaded base runs of `loop-s20.test.sh` (Change 1's load) until one fails, and for a failure the count read and the `main` loop's status log; then one of: the wait changed as Change 4 allows with ten consecutive loaded runs of `loop-s20.test.sh` passing at the head, a cause in `scheduler/loop.sh` recorded with its evidence as a question to the owner and no scheduler file changed, or, with no failure seen and no log, the ten runs recorded and `loop-s20.test.sh` unchanged. *Verify:* the recorded runs and diagnosis in the PR, checked by the fresh reviewer.
- **D28-AC-4** — The node changes the tests only as Change 4 allows: every `PASS:` line of `loop-s20-bootstrap.test.sh`, and of every `scheduler/loop-s20*.test.sh` when a fixture helper changed or `loop-s20.test.sh` changed, in a passing base run is the same `PASS:` line at the head; no expected value, pattern, order, count, event text or check name changes; no file outside **Owns** changes; each fixed sleep or wall-clock bound left in the waits the node touched has a comment saying why no condition can be observed; the PR lists each changed frozen line (file, base line, before and after, cause) for the owner's approval. *Verify:* the fresh reviewer's check of `git diff <base>..HEAD` against the PR's list of changed frozen lines, recorded in the PR with the sorted `PASS:` lines of a passing base run and a head run and their diff.

## Risks
- The load a test can survive is not unlimited: a runner far busier than Change 1's load can still delay a start
  past its bound. The recorded runs say what load was shown.
- A longer bound turns a loop that never starts B02 into a failure at the bound, so a failing run takes longer than
  a passing one, within the file budget.
- The loaded runs on the scheduler's machine may not reproduce the S20-AC-3 flake seen once in CI; Change 3's way out
  records that rather than guessing a fix.
- A cause of either flake in the scheduler itself (the start queue holding B02 for longer than one start gap, or the
  scope's held line logged twice) is not this node's to fix: it is recorded with its evidence and put to the owner as
  a question.
- CI on a PR also enforces the total (`test.yml`'s `TEST_BUDGET`), which slow runners exceed with no test change; a CI
  run that fails only on other files' `SLOW` lines, the total, or another file's timing failure this node does not
  touch is rerun, both run URLs recorded.

# D31 — s19-start-waits

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S19, S20, M06, D28 | none | M |

**Owns:** in the end-to-end loop tests `scheduler/loop-s19-wait.test.sh` and `scheduler/loop-s19-restart.test.sh`: the
deadlines (`DL`, set at lines 41 and 120 of the first and 124, 220 and 247 of the second at this spec's base) and how
each "the unit starts" check waits (S19-AC-6 and S19-AC-7 and S19-AC-10 of the first; S19-AC-2 and S19-AC-4 of the
second), and when the r9 check of S19-AC-2 reads the session it checks (`alone9`, called at line 277 at this spec's base: Change 1 shows it fails in every loaded base run, because the file outlives the 120 s grace of S06 that the check's premise is inside); in `scheduler/loop-s19-failover.test.sh`, `scheduler/loop-s19-stranded.test.sh`, `scheduler/loop-s19-error.test.sh` and
`scheduler/loop-s19-error2.test.sh`: the same waits, only where the diagnosis (Change 1) names one as a cause; in
`scheduler/loop-m06-hold.test.sh`: the wait of the M06-AC-6 start check (`wait_until 12 m6_ran`, line 187); in
`scheduler/loop-s20.test.sh`: the waits of the four S20-AC-3 start checks (lines 149 to 152) and the deadline they use
(line 145); in the fixtures `scheduler/testdata/lib/loop-s19.sh`, `loop-s19-error.sh` and `loop-s19-restart.sh`: new
helpers, and an existing helper only where Change 1 names it as a cause. `scheduler/testdata/lib/loop-t06.sh`,
`loop-prelude.sh` and `loop-fakes.sh` stay unchanged. As D13, D17, D20 and D28 did for theirs, this spec allows
changing these frozen test lines' waits and time bounds, never what a check expects (Change 3), and the PR lists each
changed frozen line for the owner's approval; the record of the diagnosis and of the runs is in the node's PR and
under `out/node/D31/`.
**Resolves:** #380

## Purpose
After this node the "once X, the unit starts" checks of S19's end-to-end tests, and the two like checks of M06 and S20
that failed beside them, pass on a loaded runner. They fail in CI on spec and node PRs that touch no S19 code path
(S24's PR #350, S27's PR #370) and on `main`: runs 48659089797, 48633463093, 48709678450, 48746967030 and
48765862514 fail on S19-AC-2 (r3), S19-AC-3, S19-AC-4 (r2), S19-AC-6 (wt), S19-AC-7 (rs) and S19-AC-10 (au) and, in
the same runs, M06-AC-6's "without the file the nodes start as before" and S20-AC-3. Four `main` runs in a row failed
since 8eba549, which holds the deploy of every node merged after it. The owner's reading on issue #380: each check
waits for a start after a state change (a profile freed, a credential made, a session ended) under a bound that a
loaded runner runs out before the start queue (`SCHED_RAMP=1`, one `SCHED_START_GAP`) grants the turn. In
`loop-s19-wait.test.sh` that bound is one absolute deadline (`DL`, 40 s, line 41) set before the setup's five-tick
waits (`t6quiet`, `hbwait`) and shared by every check after them, so what those waits use is what the start checks
lose; M06's check has a fixed 12 s bound. The same shape as S20-AC-10 (D28), S20-AC-3, G01 (D29) and the S07 and G02
waits (D13, D17, D20).

## Tests
- Each changed test file, changed only as Change 3 allows: every `PASS:` line of the base is a `PASS:` line at the
  head, word for word.
- The recorded runs in the PR (Changes 1 and 4), at the node's base and at its head. No new end-to-end case is added:
  the existing cases are the ones that flake.

## Changes
1. **Diagnose from the failures and loaded runs.** The PR saves, under `out/node/D31/`, the CI log of each run named
   in Purpose (the forge CLI's `ci logs --run <id>`, G08); a log the session cannot fetch is recorded as such, and the
   PR quotes issue #380's line for that run in its place. On the scheduler's machine, with the load kept to half its
   CPUs (at least one), each run under one `taskset -c <those CPUs>` beside one CPU-bound process per pinned CPU, each
   bounded so that it cannot outlive its run (for example `timeout 900 yes >/dev/null`, killed when the run ends): at
   the node's base, ten runs each of `sh scheduler/loop-s19-wait.test.sh` and `sh scheduler/loop-s19-restart.test.sh`,
   and up to ten of `loop-m06-hold.test.sh` and `loop-s20.test.sh` until one fails, each log under `out/node/D31/`.
   For each failed check the PR records the seconds from its loop's start to the call it waits for, the seconds left
   on its deadline when its wait began, and the start queue's grant of that start (the loop's status log and
   `turn.log`). It names each check's cause as one of: the wait's bound spent before the check began (the shared `DL`),
   the bound shorter than a start under load (M06's 12 s), or the start queue granting the turn later than
   `SCHED_START_GAP` allows. *D31-AC-1.*
2. **Room for each start.** Each start check named in **Owns** waits for the recorded call or file it checks under a
   bound that the checks before it do not use up: the bound is counted from the moment of the state change the check
   follows (the freed profile, the made credential, the ended session) or from the previous check's end, or one
   deadline is long enough for all the starts it covers; the bound is at least the largest time Change 1 measured for
   that start plus the room it leaves, and at least 60 s for a start that follows a state change under
   `SCHED_RAMP=1`. A passing run waits no longer than it does now: the bound matters only when a start is late. Each
   file stays under `test.yml`'s `TEST_FILE_BUDGET` in CI and under 30 s in an unloaded run (the unloaded time of each
   changed file at the base and at the head is recorded). *D31-AC-2.*
3. **No check loosened.** No expected value, pattern, order, count, event text or check name changes; every check
   still waits for, and requires, the call or line it reads now (the unit starts on b, on nu1, once, with its profile
   and its start counted; the S20-AC-3 starts are of the in-scope units only). A fixed sleep or a wall-clock bound
   stays only where no condition can be observed, with a comment saying why. *D31-AC-3.*
4. **Show it holds.** At the head, ten consecutive runs of each changed file under Change 1's load pass with no
   `FAIL:` line, each log under `out/node/D31/`; the quick gate passes; CI passes on the PR. *D31-AC-2.*
5. **A cause in the scheduler is a question.** If Change 1 shows that the start queue grants a turn later than
   `SCHED_START_GAP` allows, or that `scheduler/loop.sh` starts the unit late for another reason, the node changes no
   scheduler file: it changes only the waits whose cause is the test's, records the scheduler's cause with its
   evidence in the PR, as a question to the owner, and says which checks still flake. *D31-AC-1.*
6. **Ask for the frozen lines.** The PR lists every frozen test or fixture line the node changes (file, line at the
   base, the line before and after, and the cause from Change 1 it answers) and asks the owner to approve them, as
   U05's frozen-line record of the final review names them. *D31-AC-3.*

## Gate
- **D31-AC-1** — The PR records the diagnosis: the CI log of each run of Purpose saved under `out/node/D31/` (or the record that it could not be fetched, with issue #380's line quoted), the ten loaded base runs of each S19 file and the loaded base runs of the M06 and S20 files, and for each failed check the seconds to its call, the seconds left on its deadline and the start queue's grant, with its cause named as Change 1 says; a cause in the scheduler is recorded with its evidence as a question to the owner and no scheduler file changed, and if no run, log or loaded run shows a failure, that record, with the waits of Change 2 still widened and the issue left open as not reproduced. *Verify:* the recorded runs, logs and causes in the PR, checked by the fresh reviewer.
- **D31-AC-2** — At the node's head, each start check named in **Owns** waits under a bound the checks before it do not use up (counted from its state change or the previous check's end, or one deadline for all the starts it covers, at least 60 s for a start after a state change under `SCHED_RAMP=1`), ten consecutive runs of each changed file under Change 1's load pass with no `FAIL:` line, each file runs under 30 s unloaded and under `test.yml`'s `TEST_FILE_BUDGET` in CI, and CI passes on the PR. *Verify:* the diff of each changed file, the recorded runs (their `FAIL:` count), the unloaded times at base and head and the files' `TIME` lines in the CI run, whose URL the PR records.
- **D31-AC-3** — The node changes the tests only as Change 3 allows: every `PASS:` line of each changed file in a passing base run is the same `PASS:` line at the head; no expected value, pattern, order, count, event text or check name changes; no file outside **Owns** changes; each fixed sleep or wall-clock bound left in the waits the node touched has a comment saying why no condition can be observed; the PR lists each changed frozen line (file, base line, before and after, cause) for the owner's approval. *Verify:* the fresh reviewer's check of `git diff <base>..HEAD` against the PR's list of changed frozen lines, recorded in the PR with the sorted `PASS:` lines of a passing base run and a head run of each changed file and their diff.

## Risks
- The load a test can survive is not unlimited: a runner far busier than Change 1's load can still delay a start past
  its bound. The recorded runs say what load was shown.
- A longer bound turns a loop that never starts the unit into a failure at the bound, so a failing run takes longer
  than a passing one, within the file budget.
- Loaded runs on the scheduler's machine may not reproduce a flake seen only in CI; the way out of D31-AC-1 records
  that rather than guessing a fix.
- A cause in the scheduler itself (the start queue holding a unit for longer than one start gap) is not this node's to
  fix: it is recorded with its evidence and put to the owner as a question.
- The M06 and S20 checks belong to nodes that did not flake alone; their waits are changed only for the starts named
  in Owns, and a flake of another check of those files is a new issue.
- CI on a PR also enforces the total (`test.yml`'s `TEST_BUDGET`), which slow runners exceed with no test change; a CI
  run that fails only on other files' `SLOW` lines, the total, or another file's timing failure this node does not
  touch is rerun, both run URLs recorded.

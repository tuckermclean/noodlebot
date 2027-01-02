# D41 — local-gate-comparison

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D40 | none | M |

**Owns:** `scheduler/gate-compare.py` (new), `scheduler/gate-compare.test.sh` (new) and its line in the `Makefile`'s `TESTS`, their fixtures `scheduler/testdata/gate-compare/` (new); the tool's paragraph in `README.md`; the comparison record, kept in the PR.
**Resolves:** #515

## Purpose
After this node there is a repeatable measurement of what overlapping local gates cost on this machine, and one recorded comparison of two large runs at once against one at a time (D40's slot). The record says whether contention or scratch capacity explains the failures seen, and gives the owner what is needed to decide whether to turn the slot on. No default changes.

## Tests
- `scheduler/gate-compare.test.sh` (new): the tool on a scratch repository with two revisions whose stub test files pass, fail, sleep, print an out-of-space error and remove a tracked file: both arms, the records, the deadline, an interrupted run, what is removed and signalled, and the report. No end-to-end loop case.
- The recorded comparison (Change 4). For this node's comparison alone the tool runs two test runners at once from one session, an exception to AGENTS.md's one runner at a time that the owner grants by merging this spec. Each runner keeps two workers.

## Changes
1. **The tool: a round.** `gate-compare.py run` takes a repository, two revisions, each with its list of test files, an arm (`together` or `slot`), a work folder and a deadline. It makes a disposable clone of each revision in the work folder and starts `TEST_JOBS=2 make test TESTS="<list>"` in both at once, without a slot (`together`) or with `SCHED_TEST_SLOT` on a file in the work folder (`slot`), each with its own `TMPDIR` under a folder the caller gives. It appends one record per run, so rounds are separate commands. *D41-AC-1.*
2. **What it samples.** While the runs go on it samples their process trees, the other test runners on the machine (from the process list only: command lines and parentage), the load and the free space of the filesystem that holds `TMPDIR`. It reads no other session's environment or files, works only in the folders the caller gives, which lie in scratch the session may already write, and changes no sandbox setting. A run past the deadline, or a tool stopped by `INT` or `TERM`, stops the processes it started and records what completed. It removes only what it created. *D41-AC-2.*
3. **The report.** `gate-compare.py report` compares the records by arm and revision. A result belongs to the tree and run that produced it: nothing is carried to another. *D41-AC-3.*
4. **The comparison.** Two revisions with different trees that both have the slot, each with its `loop.sh` quick gate as the list, in four rounds in the order together, slot, slot, together. Failures seen only inside a sandbox are listed apart and left to issue #497's node. One queued gate is also started by a real session, to see whether the wait costs a model request. *D41-AC-4, D41-AC-6.*
5. **The disposition.** The record judges contention and scratch capacity, goes through the slowest files' repeated setup, and recommends the setting. *D41-AC-5.*

## Gate
- **D41-AC-1** — A round runs the two revisions' lists in disposable clones at once with two workers each, with or without the slot as the arm says, and records for each run its revision, tree, arm, file list, waiting time, run time, wall time with the wait, CPU time of its process tree, exit status, each file's time and failure, the first failed event with its time, the `LOST` and out-of-space line counts, peak concurrent test files, processes and `loop.sh` processes, the other test runners seen, the load, the least free space of `TMPDIR`'s filesystem and the peak size of its `TMPDIR`. *Verify:* `sh scheduler/gate-compare.test.sh`.
- **D41-AC-2** — A run stopped by the deadline or by `INT` or `TERM` is recorded as unfinished with the files that completed; no process the tool started is left, no other process is signalled, nothing it did not create is removed, and no environment or file of another session is read. *Verify:* `sh scheduler/gate-compare.test.sh`.
- **D41-AC-3** — The report gives the two lists' shared paths and how many have identical source, and for each arm the wall time with queueing, CPU time, files completed with passing evidence, the failures of each revision and those common to both, the first failed events and the scratch figures; an unfinished or missing file is never counted as passed, and no result of one run or tree counts for another. *Verify:* `sh scheduler/gate-compare.test.sh`.
- **D41-AC-4** — The PR records four rounds (together, slot, slot, together) on the same two revisions with their records, report, commands, harness and sandbox mode, sandbox-only failures listed apart; or, where a run cannot finish within its deadline or the machine cannot hold a round, a record of what ran, what completed and why the rest did not. *Verify:* review the PR's records against the report and the revisions' file lists.
- **D41-AC-5** — The PR's record says whether contention explains failures (supported, not supported or inconclusive, with the figures), whether scratch space ran short, which setup the ten slowest files repeat and for each whether it must run for every tree and every independent reviewer or could be shared, and recommends whether to set `SCHED_TEST_SLOT` and at what threshold. *Verify:* review the disposition against the report.
- **D41-AC-6** — The PR records a gate a real session started once while the slot was held: its command, the runner's `SLOT` lines, its final status and the model requests made during the wait as the session's log shows them; or what ended it early, or that the log could not be read. *Verify:* review the recorded lines and log extract.

## Risks
- Four rounds of two gates of about 300 files take hours on a shared machine, and other sessions' load differs between rounds. The order together, slot, slot, together and the recorded load make this visible but do not remove it, so a small difference is inconclusive.
- The comparison itself loads the machine and fills scratch space that other sessions use. It runs at most two gates of two workers and stops at its deadline.
- Loop tests fail under a long `TMPDIR`, so the folders given to the tool must have short paths.
- A sandbox may hide other sessions' processes, so the count of other runners can be low; the record says where the tool ran.
- Failures that do not recur in four rounds stay undiagnosed; the record says so rather than blaming load.

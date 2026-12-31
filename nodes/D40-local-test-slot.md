# D40 — local-test-slot

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D03, D09, D11 | D41 | M |

**Owns:** in `scheduler/runtests.sh`, the slot for large runs (`SCHED_TEST_SLOT`, `SCHED_TEST_SLOT_FILES`), its `SLOT` lines and their lines in the header comment; `scheduler/runtests-d40.test.sh` (new) and its line in the `Makefile`'s `TESTS`; in `AGENTS.md`, the sentences on the slot in the **Tests:** line of "Building a node"; in `README.md`, the rows of the two settings in the settings table.
**Resolves:** #515

## Purpose
After this node the owner can have the large local test runs of all sessions on the machine take turns. Today each session keeps to two workers, but several sessions run gates of about 300 files at once on a 4-CPU host (load 20 and more, missed test conditions, a full temporary filesystem). The slot is off by default and holds only test runs: coding, review and small test runs go on beside it.

## Tests
- `scheduler/runtests-d40.test.sh` (new): `runtests.sh` on stub test files that append their start and end to a shared log, with a slot file in the test's scratch folder and a small `SCHED_TEST_SLOT_FILES`: off and below the threshold; three runs at once; a small run beside a held slot; the holder ended by exit, `INT`, `TERM`, `HUP` and `KILL`, also with a process a stub left behind; a waiting run stopped; a nested run inside a holder; the `LOST`, `FAILED`, `SHARD` and budget behaviour under the slot; a read-only and an unopenable slot path; and the sentences of `AGENTS.md` and `README.md`. No end-to-end loop case: the slot is the runner's alone.

## Changes
1. **The slot (`runtests.sh`).** With `SCHED_TEST_SLOT` set to a path, a run of at least `SCHED_TEST_SLOT_FILES` files (default 50, also when the value is not a positive whole number; counted after `TEST_SHARD`) holds an exclusive lock on that file from before its first test file until the run ends. The file is opened for reading, so a sandboxed session that cannot write it can still lock it; a missing file is created when the run can. The setting names a lock only: nothing is read from or written into the file. Unset, empty or below the threshold, the run is as it is without the setting. *D40-AC-1.*
2. **Waiting.** A run that finds the slot held prints `SLOT waiting <path>`, waits in the same process, prints `SLOT taken after <seconds>s` and runs its files. `TOTAL`, the file and total budgets measure the run without the wait. *D40-AC-2.*
3. **Release.** The lock is the kernel's, so it ends with its holder however the holder ends. No test file's process inherits it, and a waiting run that is stopped leaves the queue with no process behind. *D40-AC-3.*
4. **Nested runs and checks.** Both settings are removed from the environment of the test files, as `TEST_SHARD` is, so a run a test starts never waits for its own parent. Nothing else about a run changes. *D40-AC-4.*
5. **A slot that cannot be opened.** The run prints `SLOT unavailable <path>` and runs without it: a machine setting never fails or blocks a gate by itself. *D40-AC-5.*
6. **Settings and sessions.** The owner turns the slot on by starting the loops with `SCHED_TEST_SLOT` (`scheduler/loops.sh start` already passes `SCHED_*` on; `deploy.sh` already clears them, so a self-deploy never waits). `AGENTS.md` says that a large gate under the slot is started once, with the harness's background run and a time limit that covers the wait and the run, and is not started again while it says it is waiting. *D40-AC-6.*

## Gate
- **D40-AC-1** — With `SCHED_TEST_SLOT` unset or empty, or with fewer files than `SCHED_TEST_SLOT_FILES` (default 50, counted after `TEST_SHARD`), `runtests.sh` takes and waits for no slot and its output and exit status are those of a run without the setting. *Verify:* `sh scheduler/runtests-d40.test.sh`.
- **D40-AC-2** — Large runs started together on one slot run their files one run at a time and each ends with its own files' status; a waiting run prints `SLOT waiting` and then `SLOT taken after`, runs without being started again, and counts no waiting time in `TOTAL` or against a budget; a run below the threshold started while the slot is held runs at once. *Verify:* `sh scheduler/runtests-d40.test.sh`.
- **D40-AC-3** — A waiting run gets the slot within 10 seconds after the holder exits (passing or failing) or is stopped by `INT`, `TERM`, `HUP` or `KILL`, also when a test file left a process behind; a waiting run stopped by `INT` or `TERM` exits non-zero, starts no file, leaves no process and does not take the slot. *Verify:* `sh scheduler/runtests-d40.test.sh`.
- **D40-AC-4** — Test files see neither setting, so a large run nested in a holding run does not wait; the `FAILED`, `LOST`, `SHARD` and `SLOW` lines and the exit statuses under the slot are those without it, and no check, threshold, worker bound, skip or retry changes. *Verify:* `sh scheduler/runtests-d40.test.sh`.
- **D40-AC-5** — A slot file the run can only read is locked like any other; a path that can be neither opened nor created gives one `SLOT unavailable` line and a run without the slot, with its files' exit status. *Verify:* `sh scheduler/runtests-d40.test.sh`.
- **D40-AC-6** — `AGENTS.md`'s **Tests:** line says how a session starts a large gate under the slot and that it is not started again while it waits, and `README.md`'s settings table gives `SCHED_TEST_SLOT` (off by default) and `SCHED_TEST_SLOT_FILES` (50). *Verify:* `sh scheduler/runtests-d40.test.sh`.

## Risks
- A harness may end a command or a session before a long queue is through. The run then leaves the queue and has to be started again, which costs a model request; D41 records whether this happens.
- The kernel does not promise that waiting runs get the lock in the order they came. Each gets it once the holders before it end, but one can be passed by a later one.
- A hung large run holds the slot until it is stopped, and every large run queues behind it.
- A waiting session keeps its place in `SCHED_MAX` and the machine budget while it does nothing.
- Only this repository's runner takes the slot: other repositories' tests, image builds and direct `sh <test file>` runs are not held.
- One large gate at a time makes the last queued gate later than when all run at once; whether that pays is what D41 measures.

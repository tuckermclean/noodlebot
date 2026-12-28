# D36 — root-file-loss

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D06, D26 | none | M |

**Owns:** in `scheduler/runtests.sh`, the check of the top folder's files and its `LOST` line; `scheduler/runtests-d36.test.sh` (new) and its entry in the Makefile's `TESTS`; in `AGENTS.md`, the sentence on this check in the `make test` bullet; and only the script or test code the diagnosis shows removes the files, with its regression case.
**Resolves:** #471

## Purpose
A test run that removes a file from the top folder of its checkout fails and names the test files that could have done it. The removal of `.containerignore` and `.gitignore` during a run is traced to its cause and corrected there, or recorded as not reproduced.

## Tests
- `scheduler/runtests-d36.test.sh` (new): `runtests.sh` in scratch Git checkouts with stub test files, some of which remove a tracked file or the `.git` file of the top folder, and in a folder that is no checkout.
- The regression case of the cause, when one is found, beside the test file of the script it concerns.

## Changes
1. **The check (`runtests.sh`).** A run started in the top folder of a Git checkout notes at its start which of the files Git tracks directly in that folder, and `.git`, exist, and checks that they still exist each time a test file ends. A loss is reported on a line beginning `LOST ` that names the missing entries, the file that ended and the files started and not yet reported. *D36-AC-1.*
2. **Diagnosis.** The evidence at the start:
   - `test (3)` of CI runs 52167643334 (`main` at 2672afc) and 52171717136 (PR #377 at 90f3137c): `container/container.test.sh`, the shard's last file, found both files gone. Two of the five `test.yml` runs of 2026-12-27 from 20:34 to 21:08 UTC failed this way.
   - Node sessions saw the same loss in local `make test` runs on 2026-11-16, 2026-12-08 and 2026-12-09: the worktree lost its `.git` file, `.gitignore` and `.containerignore` and kept its hidden folders. The cause is therefore older than W07, whose new test file only changed which files share a shard. Files running on 2026-12-08 included `loop-t05-triage`, `loop-t05-triage2` and `loop-t06-claims`, which shard 3 at 2672afc also holds.
   - Losing hidden files and no hidden folder fits a non-recursive `rm -f .*` in the top folder. The only shell forms found that expand to `.*` when a variable is empty are the six `rm -f "$…_pre".*` lines of `scheduler/loop.sh` (the priority sync, the feedback run and the housekeeping run). As read, each follows the assignment of its prefix, so they are a lead, not a diagnosis.

   A reproducing run is: in a disposable clone of the node's head (never the node's worktree), with the Change 1 check, the files that shard 3 of 3 of commit 2672afc held, `TEST_JOBS=4`, pinned to four CPUs with `taskset`, under `timeout`, in a clean environment as `deploy.sh` gives `make test`, one run at a time. This bounded run goes beyond the quick gate. Tracing the file removals of a run (`strace -f` on `unlink`, `unlinkat` and the renames) names the process directly. Correct the demonstrated cause at its source. Ask the owner before changing an existing test line. *D36-AC-2, D36-AC-3.*
3. **Docs.** The `make test` bullet of `AGENTS.md` says that a run fails with a `LOST` line when a tracked file of the top folder disappears. *D36-AC-1.*

## Gate
- **D36-AC-1** — A run of `runtests.sh` started in the top folder of a Git checkout, in which a test file removes a file Git tracks directly in that folder, or a `.git` that is a file, exits non-zero although every test file passed, and prints one line beginning `LOST ` that names the removed entry, the file that ended and the files started and not yet reported. It restores nothing, runs the remaining files and prints no `FAILED` line for the loss. With nothing removed, or in a folder that is no Git checkout, it prints no `LOST` line and its exit status is that of the base commit. *Verify:* `sh scheduler/runtests-d36.test.sh`.
- **D36-AC-2** — The PR records the diagnosis with one of two outcomes. Found: it names the script or test code that removes or hides the files and the condition under which it does, that code is corrected, and a regression case fails at the base commit and passes at the head. Not reproduced: ten consecutive reproducing runs (Change 2) print no `LOST` line, the record holds their results and the removals examined, and the check of Change 1 stays; the issue is then closed as not reproduced. *Verify:* review of the PR's record; for a found cause, the regression case run at the base and the head.
- **D36-AC-3** — The D06 checks are not loosened: the node changes no line of `container/container.test.sh`, `.containerignore` or `.gitignore`, and nothing puts a removed file back. The PR's CI run passes all three shards with no `LOST` line. *Verify:* the PR diff and the CI run, its URL recorded.

## Risks
- The loss is intermittent, so a green run does not show that it is gone. The check stays and names suspects at the next occurrence.
- The check sees only what is missing when a test file ends: a file removed and put back within one test file's run goes unseen, as does a loss in a subfolder.
- A loss now fails a run whichever shard it is in, so CI and `deploy.sh`, which rejects a commit whose run names no `FAILED` file, can fail where they passed before.
- A file a person removes from the top folder while a run goes on fails that run too.

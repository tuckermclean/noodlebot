# D42 — advisory-shard-total

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D26 | none | S |

**Owns:** in `scheduler/runtests.sh`, `TEST_TOTAL_ADVISORY` and its header comment; in `.github/workflows/test.yml`, the pull-request step's `TEST_TOTAL_ADVISORY` and the comment on the `make test` steps; in `scheduler/check-ci-workflow.py`, the check of that setting and its header comment; `scheduler/runtests-d42.test.sh` (new) and its entry at the end of the Makefile's `TESTS`; in `AGENTS.md`, the sentences on the test runner's settings; and the two lines of frozen test fixtures shown in change 5.
**Resolves:** #529

## Purpose
After this node a pull-request shard that takes longer than `TEST_BUDGET` (630 s) in total warns and passes when every test passes. Time still fails a run for a single file over `TEST_FILE_BUDGET`, and every other failure fails it as before. The timing lines stay, so the growth of the suite stays visible while its runtime is worked on separately (#515, #495).

## Tests
- `scheduler/runtests-d42.test.sh` (new): `runtests.sh` over stub test files with a small `TEST_BUDGET`, and `check-ci-workflow.py` on the repository's `test.yml` and on fixture workflows it writes into a scratch folder. It clears the `TEST_*` variables it inherits before each run. No end-to-end case.
- The existing `scheduler/runtests*.test.sh` and `scheduler/check-ci-workflow*.test.sh`, changed only by change 5.

## Changes
1. **The runner (`runtests.sh`).** With `TEST_TOTAL_ADVISORY=1`, a total over `TEST_BUDGET` does not by itself make the exit status non-zero, also with `TEST_BUDGET_ENFORCE=1`. The run prints the `SLOW: total took <s>s, budget <n>s` line as before and then one line beginning `::warning::` that holds `total took <s>s, budget <n>s`, which a GitHub Actions run shows as a warning on the run. `TOTAL` stays the last line. Unset, empty or any other value: as before. The test files run without `TEST_TOTAL_ADVISORY` in their environment, so that a test that runs `runtests.sh` itself is not changed by the outer run. *D42-AC-1, D42-AC-2.*
2. **CI (`test.yml`).** The `make test (pull_request)` step gets `TEST_TOTAL_ADVISORY: 1`. `TEST_BUDGET` stays 630, as the threshold that is reported. `TEST_BUDGET_ENFORCE`, `TEST_FILE_BUDGET`, `TEST_SHARD`, `TEST_JOBS`, `SITE_TESTS`, the job's `timeout-minutes` and the push step do not change. The comment on the steps says that on pull requests a file over its budget fails the run and the total is advisory. *D42-AC-3.*
3. **The check (`check-ci-workflow.py`).** The effective `env` of the step that runs on `pull_request` must hold `TEST_TOTAL_ADVISORY` as `1`, judged and reported as the other expected values are (a value holding `${{` cannot be read). It is not judged on `push`. *D42-AC-3.*
4. **Documentation.** `AGENTS.md`'s `make test` bullet names `TEST_TOTAL_ADVISORY` and says that in CI on a pull request a file over its budget fails the run and the total over its budget only warns. *D42-AC-4.*
5. **Frozen lines.** The passing fixtures of the two checker tests gain the new setting, so that each failing fixture stays the passing one with exactly one change. This spec allows, for this node only, exactly the diff below (line numbers as of `main` at `0ffa3aa`); merging this spec is the owner's approval of it. No other frozen line changes: no check, compared value, pattern or other fixture. *D42-AC-4.*

```diff
--- a/scheduler/check-ci-workflow.test.sh
+++ b/scheduler/check-ci-workflow.test.sh
@@ -46,4 +46,5 @@
         env:
           TEST_BUDGET_ENFORCE: $PR_ENFORCE
+          TEST_TOTAL_ADVISORY: 1
       - name: make test (push)
         if: $PUSH_IF
--- a/scheduler/check-ci-workflow-d26.test.sh
+++ b/scheduler/check-ci-workflow-d26.test.sh
@@ -45,4 +45,5 @@
         env:
           TEST_BUDGET_ENFORCE: 1
+          TEST_TOTAL_ADVISORY: 1
 $3
       - name: make test (push)
```

## Gate
- **D42-AC-1** — With `TEST_BUDGET_ENFORCE=1` and `TEST_TOTAL_ADVISORY=1`, a run whose files all pass within `TEST_FILE_BUDGET` and whose total is over `TEST_BUDGET` exits 0 and prints each `TIME` line, the `SLOW: total` line, one `::warning::` line with the total and the budget, and `TOTAL` last; a run within `TEST_BUDGET` prints no `::warning::` line; and with `TEST_TOTAL_ADVISORY` unset or `0` the over-total run exits non-zero. *Verify:* `sh scheduler/runtests-d42.test.sh`.
- **D42-AC-2** — With `TEST_BUDGET_ENFORCE=1`, `TEST_TOTAL_ADVISORY=1` and a total over `TEST_BUDGET`, the run still exits non-zero for each of: a file that exits non-zero, a file ended by a signal (both with their `FAILED` line), a file over `TEST_FILE_BUDGET`, and a file that removes a tracked file from the top folder of a scratch checkout (the `LOST` line); and a test file of such a run sees no `TEST_TOTAL_ADVISORY`. *Verify:* `sh scheduler/runtests-d42.test.sh`.
- **D42-AC-3** — `check-ci-workflow.py` prints `PROBLEMS 0` for the repository's `test.yml`, whose pull-request step sets `TEST_TOTAL_ADVISORY: 1`, and one problem line naming the job, the step and `TEST_TOTAL_ADVISORY` for a pull-request step without it, with `0` and with an expression; in `test.yml` nothing but that setting and comments changes. *Verify:* `sh scheduler/runtests-d42.test.sh`, and the fresh reviewer's check of `git diff origin/main...HEAD -- .github/workflows/test.yml`.
- **D42-AC-4** — The frozen test paths that existed at the base differ from it only by change 5's diff, every `PASS:` line of `scheduler/runtests*.test.sh` and `scheduler/check-ci-workflow*.test.sh` at the base is at the head with none failing, `AGENTS.md` states change 4's policy, and the node PR's CI run has three passing `test` jobs, each with its `SHARD`, `TIME` and `TOTAL` lines and the site tests run, their files together the Makefile's `TESTS`. *Verify:* the diff and the files run at base and head, checked by the fresh reviewer, and the PR's recorded run (job URLs, `SHARD` and `TOTAL` lines, any `::warning::` line).

## Risks
- A shard's total can now grow without failing a run. Only the job's 15-minute timeout bounds it; the `SLOW` and `::warning::` lines are the signal.
- A pull request takes the new setting only in a run on a merge commit that holds it: an open branch needs `main` merged, or a new push, after this node is on `main`. Re-running an old run uses its old merge commit.
- A file over `TEST_FILE_BUDGET` still fails a shard. Files near 105 s can do that on a slow runner (`loop-s25` took 105.02 s on PR #495).
- D38-AC-2 asks for shard totals within the budget as its own evidence; this node does not change D38.

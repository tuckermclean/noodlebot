# D26 — ci-shards

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D08, D10, D15 | D36, D42 | M |

**Owns:** in `scheduler/runtests.sh`, `TEST_SHARD` and its summary line; in `.github/workflows/test.yml`, the `test` job's `strategy` (matrix and `fail-fast`), its `TEST_SHARD` and `TEST_JOBS` settings and the comment on them; in `scheduler/check-ci-workflow.py`, the check of a sharded `make test` step; `scheduler/runtests-d26.test.sh` (new), `scheduler/check-ci-workflow-d26.test.sh` (new); in `AGENTS.md`, the sentence naming the test runner's settings (it gains `TEST_SHARD`); the Makefile's `TESTS` entries for the new test files. In `scheduler/loop-g01-list.test.sh`, added lines only: a wait between the PR list failing and the new PR row (#305).
**Resolves:** #302, #303, #305

## Purpose
CI runs the whole `make test` suite in one job on a 4-CPU runner, `TEST_JOBS` defaulting to twice the CPUs: about eight test files at once, many of them end-to-end loop tests whose loops tick every second. Under that load the loop tests' real-time bounds fail at random (#255, #302, #303: `loop-g03-bg`, `loop-s03`, `loop-g01-throttle`, a different one each run), and the suite's total now passes the pull request budget (`TEST_BUDGET` 630 s, enforced on pull requests): PR #299's run took 697 s. After this node CI splits the suite into three shards that run as parallel jobs, each running one file per CPU, so each runner carries a third of the files at half the concurrency, and the time budgets apply per shard. Nothing changes for a local `make test`.

## Tests
- `scheduler/runtests-d26.test.sh` (new): `runtests.sh` with `TEST_SHARD` over stub test files, as the other `runtests-*.test.sh` do.
- `scheduler/check-ci-workflow-d26.test.sh` (new): `check-ci-workflow.py` on fixture workflows with and without a matrix, as `check-ci-workflow.test.sh` does.
- `scheduler/loop-g01-list.test.sh` (existing, G01): added lines only, so that G01-AC-5's "when the PR list fails, no update starts" holds at the faster ticks of a sharded run (#305): the case adds PR 108 only after the loop has logged the failing list.
- The existing `scheduler/runtests*.test.sh` and `scheduler/check-ci-workflow*.test.sh`, unchanged, at the node's base and head; `check-ci-workflow.py` on the repository's own `test.yml` prints `PROBLEMS 0`.

## Changes
1. **`TEST_SHARD` (`runtests.sh`).** With `TEST_SHARD=k/n` (integers, 1 ≤ k ≤ n), `runtests.sh` runs only the files at positions p (1-based, in the order given) with (p − 1) mod n = k − 1, and prints first a line `SHARD k/n: <m> of <N> files`. Every other behaviour (the `TIME`, `FAILED`, `SLOW` and `TOTAL` lines, the budgets, the exit status) applies to the files it runs. A malformed value (not `k/n`, k or n not a positive integer, k > n) is an error: one line on stderr naming the value, exit 2, no file run. Unset or empty: every file, as before. The union of the shards k = 1..n is every file given, each exactly once. The test files run with no `TEST_SHARD` value in their environment (unset, or empty when it was given empty), so a test that runs `runtests.sh` itself (the runner's own tests) is not sharded by the outer run, as D16 keeps the outer make's flags from the files.
2. **Shards in CI (`test.yml`).** The `test` job gets `strategy: {fail-fast: false, matrix: {shard: [1, 2, 3]}}`, and both `make test` steps get `TEST_SHARD: ${{ matrix.shard }}/3` and `TEST_JOBS: 4`. The budgets stay as D15 set them (`TEST_FILE_BUDGET` 105, `TEST_BUDGET` 630, enforced on pull requests), now per shard. The workflow's name, its triggers and the job id `test` are unchanged, so D07's gate on the push run's conclusion reads the same run (a matrix run concludes `failure` when any shard fails).
3. **The check (`check-ci-workflow.py`).** A `make test` step whose `TEST_SHARD` is set must be in a job whose `strategy.matrix` gives the shard numbers 1..n exactly, once each, with the same n (at least 1) as the step's `/n`, after the matrix's `exclude` entries naming that key are taken away; otherwise one problem line: `<job> / <step>: TEST_SHARD <value> does not cover shards 1..<n>` (a shard left out would leave its files untested while the run passes). `strategy.fail-fast` may be true or false. A `TEST_SHARD` is read only in the form `${{ matrix.<key> }}/<n>`; any other form, a literal `k/n` included, is a problem line `<job> / <step>: TEST_SHARD <value> cannot be read`. Everything D10 and D15 check is unchanged.

## Gate
- **D26-AC-1** — `TEST_SHARD=k/n` runs exactly the files at positions ≡ k (mod n), for n = 1, 2, 3 and 5 over 7 stub files; the union over k is all 7, each once; the first line is `SHARD k/n: <m> of 7 files`; a failing file in the shard fails the run with its `FAILED` line, and a failing file outside it is not run. A test file under a shard runs with `TEST_SHARD` unset, and a `runtests.sh` it starts runs all its files. *Verify:* `sh scheduler/runtests-d26.test.sh`.
- **D26-AC-2** — `TEST_SHARD` of `0/3`, `4/3`, `a/3`, `1/0`, `1-3` and `1/3/2` each exits 2 with one stderr line naming the value and runs no file; unset and empty run every file as before. *Verify:* `sh scheduler/runtests-d26.test.sh`.
- **D26-AC-3** — `check-ci-workflow.py` prints `PROBLEMS 0` for a fixture with a `[1, 2, 3]` matrix and `TEST_SHARD: ${{ matrix.shard }}/3`, and one line each for a matrix `[1, 2, 3]` whose `exclude` takes away shard 2, a matrix `[]` with `/0`, a literal `TEST_SHARD: 1/3`, a matrix `[1, 2]` with `/3`, a matrix `[1, 2, 2, 3]` with `/3`, a missing matrix with `/3`, and `TEST_SHARD: ${{ matrix.other }}x`; the fixtures of D10 and D15 keep their results. *Verify:* `sh scheduler/check-ci-workflow-d26.test.sh` and `sh scheduler/check-ci-workflow.test.sh`.
- **D26-AC-4** — The repository's `test.yml` has the three-shard matrix, `fail-fast: false`, `TEST_SHARD` and `TEST_JOBS: 4` in both `make test` steps, and `check-ci-workflow.py` prints `PROBLEMS 0` for it. *Verify:* `python3 -I scheduler/check-ci-workflow.py` and `sh scheduler/check-ci-workflow-d26.test.sh`.
- **D26-AC-5** — The node's own PR run has three `test` jobs that each print a `SHARD k/3` line, and their files together are the Makefile's `TESTS`, each once. *Verify:* the PR's CI run, recorded in the PR (job URLs and the three `SHARD` lines).
- **D26-AC-6** — The existing runner and checker tests keep their results: every `PASS:` line of `scheduler/runtests*.test.sh` and `scheduler/check-ci-workflow*.test.sh` at the base is at the head, and none fails. *Verify:* those files, run at the base and the head.

## Risks
- Three runners per CI run instead of one: about three times the runner minutes, at about a third of the wall time per runner. The repository is public, so runner minutes are not billed.
- Sharding by position balances by count, not by time; a shard can be slower than the others. The per-shard budgets show it (`SLOW`), and a later node can balance by recorded times.
- A failing test is reported in the shard that ran it; a reader looks at the failed job.
- This does not make a real-time loop test robust; it removes most of the load that broke them. The tests' own fixes (D22–D25, open) still apply.

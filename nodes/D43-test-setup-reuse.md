# D43 — test-setup-reuse

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D03, D42 | none | M |

**Owns:** in `scheduler/loop-s19-error.test.sh`, `scheduler/router.test.sh`, `scheduler/loop-s20-bootstrap.test.sh`, `scheduler/loop-s20.test.sh`, `scheduler/loop-s19-stranded.test.sh` and the shared helpers under `scheduler/testdata/lib/` that they source, how their fixtures are built (never what a case checks); `scheduler/fixture-reuse-d43.test.sh` (new) and its line at the end of the `Makefile`'s `TESTS`; a comment in `.github/workflows/image.yml` that makes the image job run on the node's PR; the measurement record, kept in the PR.
**Resolves:** #531

## Purpose
After this node it is known what the five slowest scheduler test files spend on building fixtures, on waiting and on the code under test, and what a CI shard job spends before and during `make test`. Fixture work that a file repeats on inputs that do not change is done once and each case gets its own copy, with a measured fall in CPU time and no check lost. If no such work can be shared safely, the record says so and nothing changes.

## Tests
- `scheduler/fixture-reuse-d43.test.sh` (new, only when a shared input ships): builds the shared input with the helper the test files use, takes two copies, changes the first one's repository, forge files, credentials and state, and checks that the second and the shared input are unchanged and that cleanup removes all of them. A unit test of the helper, with no end-to-end loop case.
- The files whose fixtures change keep their cases and their normal entry point; their `PASS:` lines are compared with the base's.
- The recorded paired runs and CI figures, in the PR.

## Changes
1. **The profile.** For each of the five files at the node's base, record where the time and the external processes go, by caller (the helper or function that starts them): building fixtures, waiting and polling, and the code under test. Repeated interpreter startup and fake repository setup are looked at first. The repeated setup is ranked by cost, with whether its inputs change between cases. *D43-AC-1.*
2. **Less repeated setup.** Where a fixture repeats work on inputs that do not change within a file's run, the helper does it once and gives each case independent state. A shared input is built from the tree under test by the run that uses it and removed at that run's end: nothing is kept across files, runs, revisions or reviewers. Each file keeps its entry point, its cleanup, its own credentials and its repository boundaries. *D43-AC-2, D43-AC-3.*
3. **What stays frozen.** This spec allows changes to existing lines of the setup code in the files under **Owns**. No line that states an expected value, pattern, count, file content, time bound, retry or deadline changes; no case or file is skipped, merged or removed; `TESTS` gains only the new file at its end; worker counts, shard count and budgets stay as they are; no production file changes. *D43-AC-4.*
4. **CI time.** Figures come from the CI runs the repository makes anyway: the node's PR runs and runs of `main` near its base. No run is requested or repeated for benchmarking. *D43-AC-5.*
5. **What is left.** The record lists the slow setup that remains and why, and describes any change to production behaviour that would help, for the owner to take up as its own issue; this node makes none. *D43-AC-1.*

## Gate
- **D43-AC-1** — The PR records, for each of the five files at the node's base: wall time, user plus system CPU, `PASS:` and `FAIL:` line counts, peak disk use of its `TMPDIR`, and the external processes started (`git`, `python3`, `cp` and others) split by caller into fixture building, waiting and code under test; then the repeated setup ranked by cost, the setup that remains slow and any proposed production change; where a figure cannot be attributed or measured, the record says which and why. *Verify:* review the PR's record, its commands and its method against the five files.
- **D43-AC-2** — On one host with `TEST_JOBS=2`, five alternating pairs of base and head runs of the files whose fixtures change give, in every pair, less user plus system CPU for the head, and fixture building starts fewer processes at head than at base; or, where the profile shows no setup that can be shared while keeping per-case state, entry points, cleanup, credentials, repository boundaries and every check, or no tried change passes both measures, the record says so with the figures of what was tried, no fixture change ships and the node is complete on that record. *Verify:* review the recorded pairs, each with revision, order, wall time, CPU, test names, `PASS:` and `FAIL:` counts, peak disk use and process counts, taken by the same method for both, and the median difference.
- **D43-AC-3** — A change that a case makes to its copy of a shared input (repository, forge files, credentials, state) is not seen by another case or by the shared input, and the file's cleanup removes the shared input and every copy, also when a case fails; where no shared input ships, no test file is added and AC-2's record stands for this criterion. *Verify:* `sh scheduler/fixture-reuse-d43.test.sh`.
- **D43-AC-4** — Every `PASS:` line of the changed files at the base is a `PASS:` line at the head, neither has a `FAIL:` line, the whole suite passes on the node's PR in CI and, when a fixture changes, so does the image job; the diff changes no file outside **Owns** (besides this spec), no line that Change 3 keeps frozen and no production file. *Verify:* the recorded sorted `PASS:` lines and their diff, the recorded CI run URLs, and the fresh reviewer's check of `git diff <base>..HEAD`.
- **D43-AC-5** — The PR records, from ordinary CI runs, each shard job's time before `make test` starts, its `TOTAL` and the `TIME` of the five files, for the node's head and for runs of `main` near its base, with each run's URL, shard membership and worker count; a difference in CI is reported as measured, is not a pass condition and no run is added to obtain it. *Verify:* review the recorded figures against the job logs they cite.

## Risks
- Much of these files' time may be waiting and the loop's own calls, not fixture building; then the gain is small or none and AC-2's second branch applies.
- CPU time counted from a test's parent misses processes it does not reap (a loop killed at cleanup, a detached fixture); the record states what its method counts, and uses the same one for base and head.
- Other sessions load the machine. Alternating pairs and CPU time reduce the effect; wall time is reported but not judged.
- A shared repository cloned with hard links shares object files; a case that rewrites one in place would reach the others. AC-3's copies must be safe against what the cases do.
- A helper under `scheduler/testdata/lib/` is sourced by many test files besides these five; a change there is shown by the whole suite in CI, not by the paired runs alone.
- D38 (in flight) also changes `scheduler/router.test.sh` and other test files; whichever merges second keeps both and takes its base figures again.
- D41's record also goes through the slowest files' repeated setup; this node may cite it and neither waits for the other.
- A new entry at the end of `TESTS` adds one file to one shard; the CI figures name each shard's files so that totals are compared like with like.

## Execution plan for issue #531

Planning only. Implementation is blocked pending owner approval and an applicable workflow. Preserve RED ab66ad4 and its recorded exit 1 for the missing scheduler/testdata/lib/fixture-reuse.sh. The guard rejected the tester's Makefile edit and restored it.

A prerequisite test-only slice would put the tester's helper and scoped setup before the consumer RED, with an independent review of the fixture diff before that RED. The consumer RED already exists. Step 2 requires a failing target and freezes fixtures across slices. Step 3 assigns GREEN to an implementer whose guard excludes these test paths. A new slice cannot supply the missing helper before ab66ad4.

For owner review, the smallest proposed workflow change is a D43-only tester handoff during GREEN for the new helper and Change 3 setup alone. Require separate owner approval of the exact frozen setup lines before editing, keep the RED test frozen and require independent fixture review against the base and RED before integration. The implementer alone handles Makefile and the image workflow and runs GREEN against the reviewed fixtures. Any fixture correction requires renewed review and applicable approval. Keep the guard enforced throughout. This proposal grants no exception.

All five criteria apply in full, including isolation and failure cleanup, every assertion, coverage and deadline, the paired benchmark conditions and the existing budget. A blocked handoff supplies no measurement for AC-2.

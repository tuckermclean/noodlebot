# D35 — scheduler-suite-diagnosis

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S07, S17, S23, T09, M06, D34, S45 | D37, D38 | M |

**Owns:** the comment documenting the in-image test sequence in `.github/workflows/image.yml`, the failing scheduler cases below, their directly implicated fixtures and helpers, and only scheduler paths shown defective by diagnosis.
Issue #451 is finished by D38, which takes over what this node does not correct.

## Purpose
The demonstrated causes of the suite failures are corrected with all checks intact, and the three test shards pass. Each reported failure has a traceable investigation that distinguishes scheduling delays from image-specific behavior. The load flakes still open, and the shard time budget, are D38's.

## Tests
Use the existing end-to-end files because the failures involve actual session ordering, subprocesses and logs under concurrent load. Add focused unit coverage for any deterministic defect found. Run affected files through the quick gate and leave full suites to CI.

## Changes
1. Before edits, inventory failed checks by SHA, job and attempt from main runs 51249460980 and 51249461112, both image attempts including 51259283201 and the first sharded attempt on PR #448, plus later relevant runs. Cover scheduler/loop-*.test.sh cases s07-resume (8 s gaps), s23-refuse (second exit log), s17-fail (new head retries), s17 (profile selection, isolation and posting), t09-s32 (B01 setup), m06-housekeep (prune and heartbeats), t09-budget and every additional failed file in the reported attempts. Include S45-AC-3 replacement-control fixture wait for a live Codex preemption candidate (main 8b79df0, run 51679942280), S45-AC-3 limit-idle routed fallback resumes and claims its original pool (PR #457), and S23-AC-7 status line and T09-AC-4 setup (main 96020fe, run 51679877444). Include S45-AC-3 all pools held leaves the original PID running at SCHED_MAX (main 64ca968, run 52357880252, and main c6e164f, run 52357965248), and S38-AC-4 after the process runs again its silence window starts over (s38stop) and the S17-AC-4 new-head retry checks in loop-s17-fail (both main c6e164f, run 52357965248). Include failures recorded by D34 on issue #451. *D35-AC-1.*
2. Compare observed state under shard load and in the workflow image. Correct demonstrated causes at their source, using bounded condition waits where needed. Obtain owner approval for concrete frozen-line edits before changing them. *D35-AC-2.*
3. Document the full suite, smoke and manifest sequence beside the test step in `.github/workflows/image.yml`. Include this comment in the PR diff through the final head so the existing workflow path triggers image CI. Preserve all triggers and checks. Record both workflow results. *D35-AC-3.*

## Gate
- **D35-AC-1** — Each failure has a log reference, expected and observed behavior and a supported diagnosis, or a record of unavailable evidence and ten consecutive non-reproductions in the relevant environment. A failure that D38 lists needs here only its log reference and its expected and observed behavior. *Verify:* review the PR inventory, commands, load, image and captured results against each attempt.
- **D35-AC-2** — Each of these defects is corrected with every assertion, threshold and failure exit preserved: a loop whose tick is longer than three `SCHED_TICK` looks dead to its own start queue; the image suite runs eight test jobs on four CPUs; the S17 give-up wait bounds of `loop-s17` and `loop-s17-fail` are too short under load; and `loop-s33-limits` counts a new session's startup time in its one-tick check. The failures D38 lists and the loss of top-folder files (D37) are not part of this criterion. *Verify:* compare base and head checks and owner approvals, record regression results, and record ten consecutive CI runs of both workflows on one tree in which no check corrected here fails.
- **D35-AC-3** — All three test shards pass on the PR head. The image job's result on the PR head is recorded with its run URL: a passing run is followed by passing smoke and manifest steps, and a failing run is accepted when its failing files are recorded with the URL. *Verify:* verify the workflow comment diff and step conclusions, record both CI URLs and check the combined shard and image file lists against Makefile TESTS for complete coverage.

## Risks
- One missed start can cascade through later assertions. Capture the first divergent event before attributing a cause.
- A green retry can hide intermittent failures. Retain failed attempts alongside successful evidence.

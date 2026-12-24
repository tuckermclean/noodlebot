# D35 — scheduler-suite-diagnosis

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S07, S17, S23, T09, M06 | none | M |

**Owns:** the failing scheduler cases below, their directly implicated fixtures and helpers, and only scheduler paths shown defective by diagnosis.
**Resolves:** #451

## Purpose
The sharded suite and full suite inside the built image pass with all checks intact. Each reported failure has a traceable investigation that distinguishes scheduling delays from image-specific behavior.

## Tests
Use the existing end-to-end files because the failures involve actual session ordering, subprocesses and logs under concurrent load. Add focused unit coverage for any deterministic defect found. Run affected files through the quick gate and leave full suites to CI.

## Changes
1. Before edits, inventory failed checks by SHA, job and attempt from main runs 51249460980 and 51249461112, both image attempts including 51259283201 and the first sharded attempt on PR #448, plus later relevant runs. Cover scheduler/loop-*.test.sh cases s07-resume (8 s gaps), s23-refuse (second exit log), s17-fail (new head retries), s17 (profile selection, isolation and posting), t09-s32 (B01 setup), m06-housekeep (prune and heartbeats), t09-budget and every additional failed file in the reported attempts. *D35-AC-1.*
2. Compare observed state under shard load and in the workflow image. Correct demonstrated causes at their source, using bounded condition waits where needed. Obtain owner approval for concrete frozen-line edits before changing them. *D35-AC-2.*
3. Record both workflow results and follow the merge through main. *D35-AC-3.*

## Gate
- **D35-AC-1** — Each failure has a log reference, expected and observed behavior and a supported diagnosis, or a record of unavailable evidence and ten consecutive non-reproductions in the relevant environment. *Verify:* review the PR inventory, commands, load, image and captured results against each attempt.
- **D35-AC-2** — Each evidenced defect is corrected with every assertion, threshold and failure exit preserved. *Verify:* compare base and head checks and owner approvals, record regression results and ten consecutive passing targeted runs under the implicated conditions for each affected file.
- **D35-AC-3** — All test shards and the full in-image suite pass on the PR head. *Verify:* record both CI URLs and check the combined shard and image file lists against Makefile TESTS for complete coverage. After merge the owner verifies both passing runs at the same main SHA on issue #451.

## Risks
- One missed start can cascade through later assertions. Capture the first divergent event before attributing a cause.
- A green retry can hide intermittent failures. Retain failed attempts alongside successful evidence.

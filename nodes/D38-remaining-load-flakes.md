# D38 — remaining-load-flakes

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D35 | none | M |

**Owns:** the order of TESTS in Makefile, the test files of Change 1 and any later file that fails the same way, their directly implicated fixtures and helpers, scheduler paths the diagnosis shows defective, and a comment in `.github/workflows/image.yml` that makes the image job run on the node's PR.
**Resolves:** #451

## Purpose
Both suites pass reliably: the test shards within their time budget, and the full suite inside the built image followed by the smoke and manifest steps, so that a main commit can be published.

## Tests
Use the existing end-to-end files. Add focused unit coverage for any deterministic defect found. A frozen test line changes only with the owner's approval. Run affected files through the quick gate and leave full suites to CI.

## Changes
1. **Inventory.** What was still failing in ten CI rounds of D35 (PR #474, heads `4142b68` to `f0472a8`, one tree). The diagnoses are from the logs and none is reproduced. *D38-AC-1.*

   | File in `scheduler/` | Run | Failure | What the log suggests |
   |---|---|---|---|
   | `loop-s23-refuse` | 52651121509 (shards) | S23-AC-8 | the status log is read once, as soon as `FAILED` exists, and `loop.sh` writes that file before the log line |
   | `loop-t05-bgsync` | 52651121481 (image) | T05-AC-4 | 3 ticks where the check needs 4 |
   | `loop-m06-housekeep` | 52651225994 (image) | M06-AC-5 | housekeeping saw a `podman` process of another test in the process list (not proven) |
   | `review-u08` | 52651328636 (image) | U08-AC-1 | the 10 s wait for two review passes ran out |
   | `loop-s17-fail` | 52651328636, re-run (image) | first timeout at line 115 | the 15 s wait ran out and five later checks followed it |

2. **Time budget.** The `TEST_BUDGET` of 630 s per shard failed two of the ten rounds with no failing test (runs 52650802161 and 52650916440: 691, 634 and 686 s). Raising the budget needs the owner's approval. *D38-AC-2.*
3. **Correction.** Compare observed state under shard load and in the workflow image, and correct demonstrated causes at their source, using bounded condition waits where needed. Obtain owner approval for concrete frozen-line edits before changing them. *D38-AC-2.*
4. **Both workflows.** The image job runs on a PR only when the PR changes one of its paths, so the node's PR holds a comment change in `image.yml`. *D38-AC-3.*

## Gate
- **D38-AC-1** — Each failure of Change 1, and each later one the node records, has a log reference, expected and observed behavior and a supported diagnosis, or a record of unavailable evidence and ten consecutive non-reproductions in the relevant environment. *Verify:* review the PR inventory, commands, load, image and captured results against each attempt.
- **D38-AC-2** — Each evidenced defect is corrected with every assertion, threshold and failure exit preserved, and the three shards finish within their time budget. *Verify:* compare base and head checks and owner approvals, record regression results, ten consecutive passing targeted runs under the implicated conditions for each affected file, and the shard totals of ten consecutive CI runs.
- **D38-AC-3** — All test shards and the full in-image suite pass on the PR head, followed by passing smoke and manifest steps in the image job. *Verify:* verify the workflow comment diff and step conclusions, record both CI URLs and check the combined shard and image file lists against Makefile TESTS for complete coverage. After merge the owner verifies both passing runs at the same main SHA on issue #451.

## Risks
- Each round of CI has turned up files that had not failed before; fixing one wait at a time may not converge.
- One missed start can cascade through later assertions. Capture the first divergent event before attributing a cause.
- A green retry can hide intermittent failures. Retain failed attempts alongside successful evidence.
- While the image job is red on main, no image is published (D34).

# D39 — sandbox-tests

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D32, S29, G04, R02, P01 | none | M |

**Owns:** sandbox-related setup in failing Makefile TESTS files, their directly implicated fixtures and shared test helpers, and the PR run record.
**Resolves:** #497

## Purpose
A noodlebot Codex session can run every file in the normal test suite under its existing workspace-write policy. Session setup failures like those blocking the C06 update are visible at the first failing operation.

## Tests
Use the existing suite and reproduce individual failures with the session's inherited environment. Exercise any changed helper directly with representative inherited settings and clean settings. Keep the normal quick gate and PR CI. For D39 alone the owner authorizes the full candidate run in Change 3 as an exception to AGENTS.md (issue #497, comment 8214593552).

## Changes
1. Trace the reports from PR #489 against clean main in a noodlebot Codex session. Cover scheduler/harness-s29.test.sh (scratch under $HOME/.cache), forge and harness session checks, loop-R02-node, loop-a07-late-scaffold, loop-g03-own, loop-t05-machine, loop-a07-origin and the P01/P05 filesystem socket reports. Compare inherited settings with isolated fixtures as in D32. Include additional failures from Change 3. *D39-AC-1.*
2. Correct demonstrated test setup defects using writable scratch and isolated fixture settings where indicated. Preserve S29's nested sandbox git operations and denied outside write. Obtain owner approval for each concrete frozen-line edit before changing it. If a required operation is forbidden, stop and ask the owner with the file, case, operation, error and sandbox rule before any widening. *D39-AC-2.*
3. Run `TEST_JOBS=2 make test` on the clean candidate head inside the normal Codex workspace-write session. Retain failed attempts and repeat after corrections. *D39-AC-3.*

## Gate
- **D39-AC-1** — Each report and observed failure has a supported cause or three recorded consecutive targeted runs without recurrence. *Verify:* compare the PR inventory with issue #497 and run logs, including SHA, command, expected result and first divergence or passing outcomes.
- **D39-AC-2** — Affected files pass with the session settings and with inherited scheduler settings cleared. Every assertion, threshold and failure exit is preserved, with the same sandbox mode, writable roots and restrictions, no bypass flags and no new skips. *Verify:* compare base and head checks, approvals and launch arguments, and record both targeted runs and the quick gate.
- **D39-AC-3** — The complete candidate run exits zero inside workspace-write and PR CI passes. *Verify:* record the candidate SHA, sandbox settings, command, per-file results, totals and CI URL in the PR. Reconcile executed files against the complete Makefile TESTS inventory and account for every skip with its existing condition and reason. Any missing file or silent skip fails the gate.

## Risks
- A scratch path writable in the outer session may invalidate the nested sandbox's negative control.
- Session variables can redirect a fake to live state. Keep diagnostics free of credentials and isolate all writes in test scratch.

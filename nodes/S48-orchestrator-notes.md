# S48 — orchestrator-notes

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S34, S36 | none | M |

**Owns:** Node orchestrator note handling during routed role requests in `plugin/skills/node/SKILL.md` and, as needed, the role-request and result-check paths in `scheduler/roles.py`, `scheduler/role_check.py`, `scheduler/run-session.sh` and `scheduler/loop.sh`. The note-handling instructions in `scheduler/harnesses/README.md`. New `scheduler/run-session-s48.test.sh`, `scheduler/loop-s48.test.sh`, `scheduler/run-session-s48-dir.test.sh` and `scheduler/loop-s48-dir.test.sh`, with their `Makefile` entries.
**Resolves:** #436

## Purpose

A node orchestrator can create or append to its notes while a routed role session is active. The scheduler accepts a valid role handoff and preserves the orchestrator's notes even when it restores a role that made a forbidden change. The shared result check enforces the role's path rules, including for ignored files under `out/`, across harnesses.

## Tests

- `scheduler/run-session-s48.test.sh` drives the role runner with an offline harness and a scratch worktree. A tester makes an allowed test-only commit. After the snapshot and before the tester ends, the orchestrator uses the supported workflow to create `implementer-1.md` and append to `brief.md`. The test checks the handoff, the commit and the exact note contents. Separate controls combine the orchestrator's note writes with a tester overwriting a note and with a tester creating an ignored file under `out/`. Each checks the recorded violation, the restored worktree and the surviving notes. Synchronize on the snapshot and the role's completion barrier.
- `scheduler/loop-s48.test.sh` uses one fake-harness end-to-end case for the loop's recovery path. The role runner ends without recording its own result check after a forbidden role write and an orchestrator note write. The test waits for the loop's result and checks the violation and restoration. This needs the loop because the runner's normal completion never calls the fallback.

## Changes

1. Give the orchestrator a supported way to create and update node notes throughout a routed role request. Keep the notes available to the orchestrator and at their expected `out/node/<ID>/` evidence paths by handoff, so existing readers can find them. Document the workflow in the node skill and the harness notes. *S48-AC-1.*

For both the runner and loop fallback, assume only the orchestrator submits note updates and routed roles leave scheduler-managed request state, including snapshots and staged notes but excluding role scratch space, untouched.

2. Distinguish the orchestrator's note writes from role changes in the shared result check and restore. A pathname or marker writable by the role cannot authorize an exemption. Apply the established path rules to role changes under `out/` and keep the orchestrator's exact note contents when restoring around a violation. *S48-AC-2.*
3. Apply the same behavior to the loop's fallback check and restore when the role runner ends without its own check. *S48-AC-3.*

## Gate

- **S48-AC-1** — When the orchestrator creates a next-role brief and appends to the unit brief after the tester's snapshot and before it finishes, the valid tester handoff keeps its test-only commit and records no role violation. Both notes are available at their expected evidence paths with the orchestrator's exact contents by handoff. *Verify:* `sh scheduler/run-session-s48.test.sh` and the workflow sentence in the node skill and harness notes.
- **S48-AC-2** — The harness-independent result check rejects a role's forbidden writes under `out/`, including an ignored file and an attempted overwrite of an orchestrator note. The runner records the violation. Restoration removes the forbidden file, reverts the role's forbidden changes and preserves the orchestrator's creation and append, including when made after the snapshot. *Verify:* `sh scheduler/run-session-s48.test.sh`.
- **S48-AC-3** — When the loop checks a role whose runner ended without a result check, the request ends with a role violation and no report, and restoration reverts the forbidden write while retaining the note the orchestrator wrote after the snapshot. *Verify:* `sh scheduler/loop-s48.test.sh`.

## Risks

- A routed role request can transition between waiting, running and a sideways restart before it has a final result. Note handling needs to preserve edits through those transitions.
- Ignored files require explicit checking during restoration. Checking the branch and index alone would miss both the original failures and loss of the notes.

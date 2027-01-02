# S62 — fixture-readiness

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S52 | S63 | M |

**Owns:** fixture requirements and readiness evidence in scheduler/harness.py, scheduler/harnesses/ and scheduler/readiness.py (new), scheduler/readiness.test.sh and its Makefile TESTS entry.
**Resolves:** #540

## Purpose
The scheduler can ask whether a runner supports a job's local fixture checks before spending a work attempt. Two targets can share a sandbox constraint even when their models and usage differ.

## Tests
Unit cases in scheduler/readiness.test.sh exercise requirement matching, adapter invocation, physical directory checks and saved evidence. Use isolated roots and controlled operation failures. Record a bounded probe from a real session for each deployed adapter in the implementation PR, with sensitive paths removed.

## Changes
1. Carry required operations alongside session kind through the registry. Evaluate fixture readiness independently of inference configuration and usage. *S62-AC-1.*
2. Probe using the actual harness execution context and the fixture root selection the gate will use. Return a structured result tied to that context. *S62-AC-2.*
3. Persist observations atomically with their scope and freshness. Provide bounded read-only inspection and a way to refresh the observation with the same guarded check. *S62-AC-3.*

## Gate
- **S62-AC-1** — A job can require private executable fixture space independently of its model, quota windows or pool. Changing only those inputs leaves the requirement intact. A job without that requirement can use an otherwise eligible runner lacking it. *Verify:* sh scheduler/readiness.test.sh with two models on one harness and two execution contexts for one model.
- **S62-AC-2** — Before gate work, a bounded check inside the selected harness with the job's effective identity, worktree, environment, mounts and sandbox proves it can create a private directory, write and directly execute a disposable file there and remove its scratch. Physical ancestry through the filesystem root must be inspectable and free of Git working trees, .git files or directories, AGENTS.md and CLAUDE.md. Only a passing root used by the gate qualifies. Each rejected root reports the failed operation and error or offending marker, with secrets redacted. Unknown, timeout and cleanup failure cannot certify readiness. Preserve all confinement and guards. *Verify:* sh scheduler/readiness.test.sh with a writable host and denied harness, read-only, noexec, symlink, marked and unreadable ancestors, multiple roots, timeout and cleanup cases. Check the PR's actual session records for the operation results and unchanged restrictions, including a denied result where applicable.
- **S62-AC-3** — Evidence survives restart and applies only to the same requirement and effective setup. A changed adapter, sandbox configuration, host, worktree context or scratch layout invalidates affected evidence. Bound the age of both outcomes and refresh on expiry or changed evidence. Concurrent publication yields complete records and a late old result cannot replace a newer observation. *Verify:* sh scheduler/readiness.test.sh with a controlled clock, interrupted writes and reordered completions.

## Risks
- A host check can succeed while the harness sees read-only mounts. A generated text answer alone cannot attest execution.
- Mount permissions can change without a config edit. S63 handles a mismatch at launch.

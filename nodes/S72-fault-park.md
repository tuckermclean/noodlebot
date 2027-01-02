# S72 — fault-park

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | U01 | S73 | M |

**Owns:** `scheduler/faults.py` (new: the fault record, its issue and its release); in `scheduler/loop.sh`, a unit parked on a fault; the fault sentences in the session templates (`scheduler/unattended*.md`) and in `plugin/skills/node/SKILL.md`; the parked rows of `scheduler/status.sh` and `scheduler/loops.sh status`; `scheduler/faults.test.sh` and `scheduler/loop-s72.test.sh` (new) and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #498

## Purpose
A fault in the environment or the tooling is not a question. The session reports it, the loop files one issue for it and parks the unit, and the unit resumes once the owner confirms the repair.

## Tests
- `scheduler/faults.test.sh` (new): issue filing, deduplication and release against the fake forge.
- `scheduler/loop-s72.test.sh` (new), the node's one end-to-end case: a fake session reports a fault, the unit parks, and an owner confirmation restarts it. Parking and restarting are the loop's, so it needs a running loop.

## Changes
1. For an environment or tooling failure a session writes `FAULT.md` in its unit folder, not `QUESTION.md`, with a short stable key, what it ran and what happened. That end is no failed start; the unit is parked and listed as parked. *S72-AC-1.*
2. The loop files one issue per key, marked with the key and never labelled `noodlebot`; a later report of an open key adds the unit to it, one comment per unit. The unit's home issue links it. When the forge refuses, the unit stays parked and filing is retried. *S72-AC-2.*
3. A parked unit is released only by the owner's comment on the fault issue whose first line is `Fixed`. Closing the issue, or anyone else's comment, releases nothing. *S72-AC-3.*

## Gate
- **S72-AC-1** — A session ending with `FAULT.md` parks its unit without using a start or writing `FAILED`, the status commands list it with its fault issue, it stays parked across ticks and a restart, and an owner's `Fixed` starts it again. *Verify:* `bash scheduler/loop-s72.test.sh`.
- **S72-AC-2** — Two units and a repeated report of one key make one issue with one comment per further unit, never labelled `noodlebot`, its text redacted; a refused filing is retried while the unit stays parked. *Verify:* `sh scheduler/faults.test.sh`.
- **S72-AC-3** — Only the owner's `Fixed` comment on the fault issue releases its units; a closed issue, another author, the bot's own comment and other text release none. *Verify:* `sh scheduler/faults.test.sh`.

## Risks
- A session may report as a fault what is its own mistake. The issue shows the owner the evidence.
- Two keys for one cause make two issues.
- A session's report is data: the loop runs no command taken from it.

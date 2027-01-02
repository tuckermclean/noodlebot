# S73 — start-checks

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S72 | none | S |

**Owns:** the named start checks in `scheduler/faults.py`; in `scheduler/loop.sh`, their run before a session starts; `scheduler/faults-s73.test.sh` and `scheduler/loop-s73.test.sh` (new) and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #498

## Purpose
A start checks its environment first. A failing check parks the unit on a fault, and it resumes only when the same check passes.

## Tests
- `scheduler/faults-s73.test.sh` (new): each check passing and failing on scratch folders with a fake forge and harness.
- `scheduler/loop-s73.test.sh` (new), the node's one end-to-end case: a start with a failing check parks the unit and starts no session, and the unit starts once the check passes. The checks run in the loop's start path, so it needs a running loop.

## Changes
1. Before a session starts the loop runs named checks with bounded time: the unit's worktree accepts a Git write, the temporary folder accepts a new file, the forge CLI answers, and the harness preflight passes. The first failure parks the unit on a fault whose key is the check's name, as S72 does, and uses no start. *S73-AC-1.*
2. A fault with a check's key, found at a start or reported by a session, is released only when that check passes again; a comment or a closed issue does not release it. A failed recheck keeps the unit parked. *S73-AC-2.*

## Gate
- **S73-AC-1** — Each check's failure parks the unit with that key, starts no session, uses no start and files or reuses the one issue. *Verify:* `sh scheduler/faults-s73.test.sh` and `bash scheduler/loop-s73.test.sh`.
- **S73-AC-2** — A parked unit with a check's key starts again once the check passes, and stays parked while it fails, whatever is said on or done to the issue. *Verify:* `sh scheduler/faults-s73.test.sh`.

## Risks
- These checks run outside the session's sandbox. Readiness of fixtures inside it is S62 and S63; a fault only the sandbox shows has no named check and is released as S72 does.
- With the forge down no issue can be filed: the unit waits and filing is retried.
- Each check adds time to every start.

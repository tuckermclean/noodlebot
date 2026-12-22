# S41 — scope-streak

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S20, D28 | none | S |

**Owns:** the scope-held streak bookkeeping and `scope_tidy` in `scheduler/loop.sh`, and a focused regression case in `scheduler/loop-s20.test.sh` or a new focused test file and its Makefile entry.
**Resolves:** #397

## Purpose
A scope-held unit's continuous hold has one status line even when a tick skips its gate. D28 and D31 recorded that `scope_tidy` forgets such a unit and repeats the line; issue #397 asks for that scheduler cause to be fixed.

## Tests
- A focused regression exercises a held unit, a tick that skips its gate, and its later consultation, and checks one held line; it also checks that ending the hold and beginning a new one produces a new line. This needs an end-to-end loop case because the defect depends on tick scheduling and the real scope gate; retain the existing S20-AC-3 check unchanged.

## Changes
1. Keep the streak across an unconsulted tick while ending it when the hold actually ends. Preserve per-unit independence and existing scope decisions. *S41-AC-1.*
2. Add the regression and run the unchanged S20 case under load. *S41-AC-1.*

## Gate
- **S41-AC-1** — A unit held continuously across a tick in which its scope gate is not consulted emits exactly one held line; a distinct unit has its own line, and after a hold ends a subsequent hold emits a new line. The existing S20-AC-3 check is unchanged and ten consecutive loaded runs of its file pass that check. *Verify:* the focused regression and `sh scheduler/loop-s20.test.sh`; record the loaded runs and CI URL in the PR.

## Risks
- Retaining stale streaks after a hold ends could hide a later hold; the regression covers the transition.

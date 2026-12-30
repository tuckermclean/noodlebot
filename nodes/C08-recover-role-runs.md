# C08 — recover-role-runs

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C07 | none | M |

**Owns:** Offline recovery in `scheduler/recover_role_runs.py`, shared C07 matching and locking in `scheduler/role_runs.py`, the recovery procedure in README.md, `scheduler/recover_role_runs.test.sh`, its fixtures and Makefile entry.
**Resolves:** #296

## Purpose

Let an operator inspect and repair saved repository ledgers without rerunning work. Live recovery is a separate operator action.

## Tests

- Run the command in a temporary runtime with saved Codex and Claude sessions, routes, archived judgments, historical dispatches, mixed billing and colliding unit names. Compare bytes and directory inventories before and after preview.
- Inject competing writers, changed inputs, partial writes and interruptions before and after replacement. Exercise restore and replay offline before any operational use.

## Changes

1. Document an offline command scoped to an exact owner/name and explicit saved evidence root. Default to read-only preview with counts and reasons for recoverable, unchanged, conflicting and unmapped entries. Match using C07 identities or a uniquely proven chain of saved parent, request, launch and judgment evidence. Labels, order, proximity and current configuration alone prove no link. *C08-AC-1.*
2. Explicit apply revalidates the preview against unchanged evidence and ledger under the fill writer's lock. Replace a proven placeholder in place or add a uniquely missing launch using C07 rules. Preserve good, malformed, foreign and ambiguous lines byte for byte and leave source archives and spend records intact. *C08-AC-2.*
3. Require a verified private original backup before atomic replacement. Provide locked rollback tied to the exact applied contents, refusing to overwrite subsequent edits. Document stop conditions, audit counts and recovery after interruption. *C08-AC-3.*

## Gate

- **C08-AC-1** — Preview needs no credentials, writes nothing even under state, and identifies ambiguous, missing and conflicting evidence including duplicate short names. No guessed date, outcome, price or ownership enters the proposed changes *Verify:* sh scheduler/recover_role_runs.test.sh.
- **C08-AC-2** — The preview delta equals the applied change. Duplicate evidence and a second run add nothing. Concurrent fill loses no rows and a stale plan refuses to write *Verify:* sh scheduler/recover_role_runs.test.sh.
- **C08-AC-3** — A failed backup prevents replacement. Interruptions leave the old or complete new file, rerun converges, rollback restores exact bytes and a later append blocks rollback *Verify:* sh scheduler/recover_role_runs.test.sh.

## Risks

- Historical role folders may have been reused. Report evidence gaps even when a plausible model is visible.

# S78 — planning-status

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S77 | none | S |

**Owns:** the planning units' phase, pool and wait reason in `scheduler/status.sh` and `scheduler/report.py`, the record of that reason in `scheduler/loop.sh` and of the finalizing phase in `plugin/skills/triage/finalize.py`, `scheduler/status-s78.test.sh` and `scheduler/report-s78.test.sh` (new), their fixtures and `Makefile` `TESTS` entries.
**Resolves:** #545

## Purpose

The owner can see, for every planning unit, whether it is drafting, waiting or finalizing, which pool runs it, and why it waits.

## Tests

- `scheduler/status-s78.test.sh` and `scheduler/report-s78.test.sh` render fixture state folders holding each phase and each wait reason, with no end-to-end loop case.

## Changes

1. **Phase.** A planning unit (triage, spec-PR update, spec feedback, adoption) is drafting while its session runs, finalizing while `finalize.py` runs for it (waiting for the lock included), and waiting otherwise. *S78-AC-1.*
2. **Reason.** The loop records the one thing that holds each waiting unit: the planning limit, the start queue or gap, `SCHED_MAX`, the machine budget, the throttle or disk hold, a pool hold with the pool's name, an unfinished adoption, or a pending question. Where another record of wait reasons exists, it is used. *S78-AC-2.*
3. **Display.** `status.sh` and the status issue show the phase, the pool of a running unit and the reason. *S78-AC-1, S78-AC-3.*

## Gate

- **S78-AC-1** — `status.sh` shows each running planning unit as drafting with its pool, or as finalizing while `finalize.py` waits for or holds the lock for it, and a record left by a dead process is not shown as finalizing. *Verify:* `sh scheduler/status-s78.test.sh`.
- **S78-AC-2** — `status.sh` shows each waiting planning unit with the one reason that holds it, naming the pool for a pool hold. *Verify:* `sh scheduler/status-s78.test.sh`.
- **S78-AC-3** — The status issue shows the same phase, pool and reason for each planning unit, prints no credential, local path or login detail, and rendering writes nothing to the units' state. *Verify:* `sh scheduler/report-s78.test.sh`.

## Risks

- A status read between two ticks can show a reason that no longer holds.
- S66 (in spec PR #546) records wait reasons too. If it merges first, this node reuses its record; if this node merges first, S66 extends it.

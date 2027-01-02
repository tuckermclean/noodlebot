# S66 — start-wait-view

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S65 | none | M |

**Owns:** `scheduler/waits.py` (new), which records why a unit waits and shows it; its calls in `scheduler/loop.sh`; its section in `scheduler/status.sh`; its text in `README.md`; `scheduler/waits.test.sh` and `scheduler/loop-s66.test.sh` (new), their fixtures under `scheduler/testdata/s66/` and their Makefile `TESTS` entries.
**Resolves:** #543

## Purpose

An operator can tell from one view whether pools are idle because there is no eligible work, because a start is held, or while a compatible pool is free. The view names the control that holds each waiting unit, each pool's own hold, and why the last selection chose its pool.

## Tests

- `scheduler/waits.test.sh` gives `waits.py` fixture facts, hold records, role request statuses, capacity records and route rows with a controlled clock. It covers every control, their precedence and every state of the view.
- `scheduler/loop-s66.test.sh` has one end-to-end case for the wiring: with the machine budget full and a pool free, the loop records the waiting unit's control and `status.sh` shows it.

## Changes

1. Each tick the loop gives `waits.py` what it already decided about each waiting unit, and `waits.py` writes `state/<name>/start-holds.json` by rename: the time, and for each unit one control. The controls are `disk`, `policy`, `scope`, `throttle`, `session-cap` (`SCHED_MAX`), `machine-budget`, `same-kind` (another triage or update of the repository), `queue-order` (with the units ahead, priority included), `start-gap` and `target` (no target could take it, with each candidate's reason). When several apply, the first in that list is recorded. Recording changes no start, claim or queue place. *S66-AC-1.*
2. `python3 -I scheduler/waits.py show --repo <owner/name>` reads that record, the waiting role requests' statuses, the pools of the effective configuration through the admission evaluator without writing, and the route rows. It says `no eligible work` when no unit or role request waits, and otherwise `held start` with each one's control. It lists every pool as free or held with its reason. A free pool with a target for a waiting unit's role and rung is named as an idle compatible pool beside that unit. *S66-AC-2, S66-AC-3.*
3. For each waiting or running unit with a recorded selection, show the chosen pool and the deciding rule and compared values from `comparison`, and each refused candidate's reason. *S66-AC-4.*
4. `status.sh` prints the view when the record exists, and the README names the command and the controls. A record older than three ticks is shown as stale with its age. *S66-AC-5.*

## Gate

- **S66-AC-1** — For each control the fixture facts record that control for the unit, with the first in the listed order when several apply, and a loop with a full machine budget records `machine-budget` for its queued unit without claiming a pool. *Verify:* `sh scheduler/waits.test.sh` and `sh scheduler/loop-s66.test.sh`.
- **S66-AC-2** — With no waiting unit or role request the view says `no eligible work` and lists each pool, one with no record in the ledger included, as free or held with its reason. *Verify:* `sh scheduler/waits.test.sh`.
- **S66-AC-3** — A unit held by a machine, queue or gap control shows `held start` with that control, and names a free compatible pool as idle; a unit that no target can take shows `target` with each candidate's session cap, quota, cooldown, balance, spend or capability reason and names no idle pool. *Verify:* `sh scheduler/waits.test.sh`.
- **S66-AC-4** — A recorded selection shows the chosen pool, the deciding rule, the compared values and claim numbers and the other candidates' refusals. The view writes no file, takes no claim, calls no provider and shows no credential, endpoint or header value. *Verify:* `sh scheduler/waits.test.sh`.
- **S66-AC-5** — `status.sh` shows the view when a hold record exists, marks one older than three ticks stale, and prints what it did before when there is none; the README names the command and each control. *Verify:* `sh scheduler/waits.test.sh`.

## Risks

- The view is a snapshot of the last tick. A unit can start or a pool can fill before it is read.
- T11 reports each pool's quota windows and reading ages. This view shows only free or held and the reason, so that T11 stays the one place for windows.
- S63 adds holds for local gate readiness. They arrive as target reasons unless S63 gives them a control of their own.
- Existing tests read `status.sh` output. The section appears only with a hold record.

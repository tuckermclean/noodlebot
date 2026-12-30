# S60 — exclusive-role-handoff

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S48 | none | M |

**Owns:** Role admission and handoff in `scheduler/loop.sh`, `scheduler/run-session.sh` and `scheduler/roles.py`, dispatch and wait instructions in `plugin/skills/{node,triage,adopt}/SKILL.md` and `scheduler/harnesses/README.md`, new `scheduler/roles-s60.test.sh` and `scheduler/loop-s60.test.sh` and their Makefile entries.
**Resolves:** #436

## Purpose

Each guarded role sees a stable worktree for its entire turn. An independent reviewer sees the completed handoff of the preceding role. Other worktrees can progress while that reviewer runs.

## Tests

- In `scheduler/roles-s60.test.sh`, drive the scheduler's role functions directly with scratch linked worktrees, fake capacity and spend records and offline runners. Use barriers at snapshot, execution, check, restore and note publication. Queue a reviewer while an implementer stages and commits, then another review while the first runs. Inspect starts, snapshots, status, claims and exact file bytes at each barrier. Repeat ticks and reconstruct scheduler state with a live owner, after interrupted launch and during unfinished cleanup. Exercise stop, same-rung restart and capacity return. Check the dispatch and wait sentences in each skill and the harness notes.
- In one `scheduler/loop-s60.test.sh` case, hold a tester after snapshot while the fake orchestrator stages a brief update through the note command and queues another role. Have the tester write an ignored file and overwrite a different existing note directly. Force loop fallback, then inspect the violation, restored files and next role's initial snapshot. Use observable events with bounded waits throughout.

## Changes

1. Admit one request per physical worktree before routing or snapshotting. Keep contenders waiting with a reason and let the tick service completions and other worktrees. *S60-AC-1.*
2. Carry exclusivity through runner and fallback completion, including interrupted turns and sideways moves. Keep S48's staged note workflow and the full shared check. *S60-AC-2, S60-AC-3.*
3. State the orchestrator's obligations at dispatch and throughout wait in all three skills and the harness notes. *S60-AC-4.*

## Gate

- **S60-AC-1** — Across harnesses, only one guarded role per worktree can snapshot, run, check, restore or publish notes at a time, including two readers and requests reaching the same tree through different path spellings. A contender reports waiting, takes no start, attempt, rung change, capacity or spend reservation and makes no snapshot. With capacity available another linked worktree starts before release. The waiting orchestrator still yields its pool slot. *Verify:* `sh scheduler/roles-s60.test.sh`.
- **S60-AC-2** — Repeated ticks and loop restarts respect live owners and finish interrupted handoffs before reuse. After death or cancellation the scheduler drains surviving writers, completes required checks, restoration and staged publication, and releases stale holds. A capacity wait cannot block completion. Each eligible next turn starts once against the resulting tree, including the implementer's allowed commit. Existing refusal, stop, same-rung retry, spending and attempt limits apply without duplicate charges or extra retries. *Verify:* `sh scheduler/roles-s60.test.sh`.
- **S60-AC-3** — On fallback the tester's forbidden writes produce a violation without a report. The next role sees the original overwritten note and the brief with the exact staged append and no forbidden file. Runner and fallback retain S48's existing guard coverage. *Verify:* `sh scheduler/loop-s60.test.sh` and the S48 runner and loop gates.
- **S60-AC-4** — Each dispatch instruction requires finishing gates, logs, edits and background writers before starting a role. Each wait instruction requires waiting through running and waiting until terminal handoff before another same-tree role, gate, edit, commit or direct write including logs under `out/`. It permits S48 staged notes and independent worktrees, preserves fresh independent reviews and requires the existing stop on guard rejection without accepting rejected work or granting another attempt. *Verify:* `sh scheduler/roles-s60.test.sh` checks the operative sentences.

## Risks

- A runner can exit before its process group or fallback finishes. Releasing on PID exit alone exposes a half-restored tree.
- A blocking wait inside the tick can prevent the very cleanup that would release the worktree.

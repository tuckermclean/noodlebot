# C07 — request-evidence

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S34, C06, C04 | C05, C08, C09, S70 | M |

**Owns:** Request and launch evidence in `scheduler/roles.py`, `scheduler/loop.sh`, `scheduler/run-session.sh` and `scheduler/role_runs.py`, the role recording instructions in the node and triage skills and any adopt resolution instructions and their prompt templates, focused fixtures, `scheduler/role-runs-c07.test.sh`, `scheduler/loop-c07.test.sh`, `scheduler/role-runs-c07-evidence.test.sh`, `scheduler/role-runs-c07-gaps.test.sh`, `scheduler/role-runs-c07-resume.test.sh`, `scheduler/role-runs-c07-close.test.sh`, `scheduler/role-runs-c07-identity.test.sh` and their Makefile entries.
**Resolves:** #296

## Purpose

Populate the existing C03 archive and repository ledger for S33/S34 sessions on current pools. This delivers the capture part of C05-AC-1 before P05 or S52. C05 checks the same contract after cutover.

## Tests

- Unit fixtures for Codex and Claude requests, C02 dispatches, repeated waits and results, changed routes, interrupted fills and absent verdicts. Exercise the real fill and ledger reader on temporary state.
- One fake loop case follows a request through refusal and relaunch to archive. Keep existing role, skill, guard, accounting and dispatch tests intact. Use offline fixtures throughout.

## Changes

1. Keep the existing role command, prompt file, waiting semantics and guard checks. Persist the canonical repo, unit kind/key, parent session and request ID at dispatch and carry that identity on the orchestrator's judgment for every C03 path including feedback, update and resolution reviews. Bind node or PR, slice, role, attempt and reviewed work explicitly. Distinguish requested policy role/rung from guard and logical attempt. Retain the difficult marker and original guard. Preserve each start under a distinct durable child identity before mutable request files are reused. *C07-AC-1.*
2. Record each actual launch once with start, end or duration, route, harness, pool, target where present, requested and observed model and effort separately, token buckets and C06 billing evidence. Preserve native matching. Keep missing fields null, historical price basis distinct, fixed rung null and subscription observations separate. Never reprice, admit or settle through statistics. *C07-AC-2.*
3. Record waits and prelaunch refusals separately from launches. Link the C03 verdict and findings only to the evidenced producing launch. Preserve failed routes and launches without judgment even if no role file was written. Use a single logical outcome per judged request and retain slice and node summaries. Keep worktree, archive and locked ledger consistent on retry. *C07-AC-3.*

## Gate

- **C07-AC-1** — Equal local IDs and labels across sessions and repositories stay separate. Two reviews of one attempt survive. A difficult request keeps its guard, slice and fallback status through restart. Old callers and frozen guard checks pass *Verify:* sh scheduler/role-runs-c07.test.sh.
- **C07-AC-2** — Both harnesses retain real launch dates and observed usage. A sideways move preserves each model and cost once through replay and interrupted fill. Historical dispatches still match. Incomplete usage, metered snapshots and subscription windows obey C06 *Verify:* sh scheduler/role-runs-c07.test.sh.
- **C07-AC-3** — A waiting request consumes no attempt. A refused route followed by a different model yields one judged attempt on the latter. Exit zero alone yields no pass or approval. Lost judgment, cancellation, violation, gate failure and reviewer rejection are distinguishable and replay adds no copies *Verify:* sh scheduler/role-runs-c07.test.sh and bash scheduler/loop-c07.test.sh.

## Risks

- A unit can reuse a request number. Persist the parent identity before cleanup and retain evidence for late completion.
- S51 and S52 change routing. Use recorded launch evidence and keep compatibility with target identities and the existing admission, spending and sandbox rules.

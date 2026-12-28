# S51 — target-routing

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S50, S34, T08 | S52 | M |

**Owns:** target selector and admission integration in `scheduler/router.py`, `scheduler/capacity.py` and `scheduler/roles.py`, route records and new test fixtures and Makefile entries.
**Resolves:** #440

## Purpose

The target selector and role request state machine can be exercised before switching the loop. They use the same capacity claims and monthly and pool spend checks that protect the current deployment.

## Tests

- Add deterministic selector, claim and request transition cases for a fixed target, a repeated pool, a mixed rung, hard and soft refusals, a capability hold, terminal failure and one exhausted ladder. Include the difference between a reviewer returning findings and a reviewer failing to deliver a verdict.
- Existing frozen router, roles and capacity regressions stay unchanged pending S52.

## Changes

1. Resolve the requested step of a role from one validated snapshot. A fixed target has one execution attempt and waits for that target when held. For a rung, rank eligible subscriptions by least used usable allowance, then metered targets by configured blended price, with declaration order breaking ties. Claim only the selected pool under the existing atomic constraints. *S51-AC-1.*
2. A capacity, quota or provider refusal tries the remaining eligible targets in the same rung. A whole-pool refusal excludes all targets in that pool until eligible again. A target-scoped refusal excludes only that target. When all candidates are held, persist the same rung and attempt count. Terminal work failure alone advances the affected role. One `difficult` request follows exhausted role attempts using its own binding, prior findings and the original guard. *S51-AC-2.*
3. Record rejected and chosen targets and reasons, the role and rung, actual model and effort where observable, pool, target and harness. Thread route and claim identity through start, release, cancellation and settlement. Retain the existing no-slot accounting for waiting orchestrators and role isolation. *S51-AC-3.*

## Gate

- **S51-AC-1** — The fixture selects within the declared candidates, applies the agreed rank and capability filters, and never admits a candidate whose claim or budget check fails, including conflicting concurrent claims. *Verify:* target selector and capacity tests.
- **S51-AC-2** — Waiting and pool or target refusal leave the attempt count intact, a failed work attempt advances only its role, and final failure schedules one guarded `difficult` request with history. Reviewer findings go to the implementation workflow. *Verify:* request state tests.
- **S51-AC-3** — Route and claim evidence is attributable to every attempt, and completion, cancellation and retries release or settle the correct reservation once. *Verify:* role and capacity state fixtures.

## Risks

- Targets in one rung may share the same pool and endpoint. Claim rejection and model refusal need distinct scope in retry state.

# S63 — gate-routing

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S62 | none | M |

**Owns:** local gate admission, wait reporting and launch settlement in scheduler/loop.sh, scheduler/run-session.sh, scheduler/router.py, scheduler/capacity.py and scheduler/readiness.py, scheduler/router-s63.test.sh, scheduler/loop-s63.test.sh and their Makefile TESTS entries.
**Resolves:** #540

## Purpose
The loop sends a job that needs local fixture checks to a runner that can perform them. A runner that fails preflight leaves the work due with its existing retry history.

## Tests
- scheduler/router-s63.test.sh exercises selection, launch transitions, concurrent claimants, recovery and status rendering with controlled observations and a clock.
- scheduler/loop-s63.test.sh runs one fake node PR update through a late mismatch and a second subscription to the local gate and changed-head CI. Check the launch ledger, checkout, gate commands and CI head.

## Changes
1. Derive requirements from the job's actual local checks, including node PR updates. Apply S62 before expensive work and filter the candidate set before ranking and atomic admission. *S63-AC-1.*
2. Handle a verified pre-work refusal durably across the loop and session boundary. Reconcile each launch and bound same-step fallback. *S63-AC-2.*
3. Explain the wait and reconsider held work automatically. Preserve the ordinary failure and evidence paths. *S63-AC-3, S63-AC-4.*

## Gate
- **S63-AC-1** — In either usage ordering of two subscriptions, only compatible eligible runners compete and the least used eligible subscription wins under normal policy. Missing usage follows SPEC §2 and cannot confer readiness. Fixed bindings, rung, provider restrictions, queue priority, reviewer independence, scope, concurrency, quota, subscription preference and monetary limits still apply on every pick. *Verify:* sh scheduler/router-s63.test.sh with both ready, either alone ready, missing readings, competing claimants for the last slot and each policy exclusion including priority under a hard hold.
- **S63-AC-2** — A confirmed fixture mismatch after selection stops before work. Record each launch, route, reason, usage and costs, release its slot and capacity claim once and settle spend under existing unknown-cost rules even across interruption and duplicate completion. Try each distinct eligible runner setup at most once per selection round within existing budgets, skipping aliases of the failed setup. Preserve prior work, answers, spent starts and rung. An environment refusal consumes no work attempt and triggers no implementation finding or escalation. A different target starts fresh. *Verify:* sh scheduler/router-s63.test.sh with restart around settlement, repeated delivery, exhausted budgets and shared setups, plus sh scheduler/loop-s63.test.sh for the failed and successful launches.
- **S63-AC-3** — With no compatible eligible candidate the unit waits. Status names the required check, each pool's blocking reason or available route and what can change readiness. Repeated ticks, an answer and a restart with unchanged valid negative evidence launch no more work on that setup. Bounded refresh continues while waiting and newly eligible ready work resumes automatically under normal admission. *Verify:* sh scheduler/router-s63.test.sh across ticks, restart, changed settings, expiry, recovered readiness and a compatible pool temporarily at capacity.
- **S63-AC-4** — Only trusted preflight evidence can classify a fixture refusal. A real assertion failure, even one printing the refusal text, stays red and follows ordinary attempt accounting. A successful fallback runs the full required independent local checks with the original assertions and requires ordinary CI on the changed head. *Verify:* sh scheduler/router-s63.test.sh with a failing gate and forged output, sh scheduler/loop-s63.test.sh with recorded local checks and stale versus current CI evidence, and the implementation PR's normal CI run URL.

## Risks
- Two model names can reach one incompatible sandbox. Retrying by model alone can exhaust the queue.
- A crash between reserving capacity and recording the refusal can leak a claim or double charge a retry.

# T10 — subscription-quota-holds

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S46 | S55, S56, T11 | M |

**Owns:** the subscription admission policy in `scheduler/capacity.py` and `scheduler/usage.py`, the pool quota settings, subscription source and probe registration and the quota checks in `scheduler/loop.sh`, the quota settings in `README.md`, and the focused capacity, routing and loop tests and fixtures with their Makefile entries.
**Resolves:** #426, #440

## Purpose

Every subscription pool uses the same quota evaluator for automated starts, including the owner’s converted Claude pool. Each pool can override the limits and controls its own quota hold. When quota is unknown, a bounded Claude probe can obtain a reading and release the hold.

## Tests

- Capacity and router tests with a fake subscription backend and a controlled clock cover limits, priority, unknown quota, per-pool settings, metered pools and fallback. Include a configured monthly meter, account-wide and exact-model scopes, and published model dollar equivalents.
- Focused probe tests exercise the exact-pool claim, probe interval, disabled probes, other blockers and read-only refresh. One end-to-end loop case checks the converted Claude subscription, where a fixed binding must wait and its bounded probe may refresh the same pool.
- Proposed frozen change for owner approval: in `scheduler/loop-t06-probe.test.sh` and `scheduler/loop-t06-held.test.sh`, update the expected admission reason for absent required subscription quota and use the converted pool identity. Keep independent provider and spend blockers and the existing probe bounds. In `scheduler/capacity-s27.test.sh` and the S45 quota fixtures, align the expected common unknown-window reasons while retaining the Codex reserve and refresh checks.

## Changes

1. Evaluate the five-hour projection and weekly pace from the normalized windows in a shared subscription quota policy. Use each pool's `USAGE_5H_LIMIT`, `USAGE_7D_PACE` and `USAGE_7D_MARGIN` overrides independently and inherit the existing global settings for missing keys. Preserve current defaults, including the loop's default of weekly pace on and the standalone commands' existing defaults. Apply the same keys to the converted pools through their pool settings without changing their credential or model selection. Document valid settings and defaults. *T10-AC-1.*
2. Use that evaluator before admitting work through the existing selectors, including fixed and ladder bindings, top-level and separately dispatched role starts, and automated pickup work. Classify required readings with no valid observation as missing, observations beyond their freshness limit as stale, and readings past their reset as expired. Preserve S45's freshness bound and use the existing Claude probe age for log-derived freshness. The converted Claude and OpenAI policies require a fresh five-hour reading. When weekly pace is on, a pool that offers a weekly window also needs a fresh weekly reading, including when the provider omits that window from its last response. A source that cannot supply quota leaves the subscription's quota unknown. Keep current provider rejection holds and quota checks on usable readings, including Claude's soft-hold priority rules and S45's actual-use reserve for Codex. Represent subscription policy differences as data consumed by the shared evaluator. *T10-AC-2, T10-AC-3.*
3. Treat unknown required quota as a hold even on priority starts and with `SCHED_THROTTLE=0`. An explicit `QUOTA_ALLOW_UNKNOWN=1` in the pool's quota policy permits admission on unknown quota subject to the remaining eligibility checks. Preserve metered spend checks, the router's ranking and fallback, and the lifecycle of running sessions. *T10-AC-3.*
4. Allow the existing bounded Claude probe on the held pool when the only blocker is missing, stale or expired quota. Keep its existing enable switch, machine-wide interval, capacity claim and independent stop conditions such as provider rejections, cooldowns, policy holds and session caps. A failed probe leaves the ordinary hold in effect. Codex continues to refresh through the bounded read-only call. The subscription source advertises its refresh operation and mode, and the scheduler applies the same rule for each mode without using harness names. *T10-AC-4, T10-AC-5.*
5. Evaluate additional required windows declared by the subscription, including monthly windows, against their reported utilization, reset and provider status. Apply an account-wide hold to every route sharing the subscription and an exact-model hold only to routes serving that model under the subscription. Published model-specific dollar equivalents are allowance metadata and supply no utilization reading. *T10-AC-6.*

## Gate

- **T10-AC-1** — A new fake subscription backend supplies readings that trigger each of the five-hour projection and weekly pace holds through the shared evaluator. Changing one pool's five-hour limit, weekly pace switch or margin changes its own outcome only. Omitted keys inherit the previous global values and defaults. *Verify:* offline capacity cases and the README's quota settings check.
- **T10-AC-2** — A configured weekly window with a missing, stale or expired reading holds a pool with weekly pace enabled. With pace off, or when the Claude or OpenAI test policy declares no weekly window, a fresh five-hour reading satisfies the freshness requirement. Fresh observations still produce the existing projection, reserve, provider-status and priority results where those apply. *Verify:* clock-controlled quota policy tests over Claude, Codex and fake subscription fixtures.
- **T10-AC-3** — Missing, stale, expired or unsupported required quota refuses an ordinary or a priority claim for that pool, including routed roles and `SCHED_THROTTLE=0`. A fresh reading clears the unknown hold. A pool opt-out clears only its unknown hold, including with throttling disabled. Other candidates follow the existing ranking and fallback, metered candidates still face their spend limits, and a hold leaves running work alone. *Verify:* offline capacity and router tests, including existing S27, S45 and T08 cases.
- **T10-AC-4** — Only the intended Claude pool can claim an automatic probe for an unknown-quota hold, and only when its existing probe checks and independent admission checks pass. Repeated or concurrent attempts respect the existing interval. A failed probe preserves the hold. Codex uses its read-only refresh. *Verify:* focused probe and refresh tests with a fake clock and harness.
- **T10-AC-5** — A loop with a fixed binding to the converted Claude subscription pool holds a queued start when it has no usable reading. Its bounded probe supplies a fresh reading and ordinary admission resumes. *Verify:* one end-to-end case in `scheduler/loop-t10.test.sh`.

- **T10-AC-6** — An exhausted or unknown required monthly meter holds every route drawing from that subscription. An exhausted model-scoped meter holds that model across its routes while an eligible sibling model can start. Published model dollar equivalents alone supply no observed headroom or independent spending pool. *Verify:* controlled-clock capacity and router cases.

## Risks

- A log-only pool with probes disabled may stay held until an operator supplies a usable external session reading or opts that pool out.
- Fresh readings are snapshots. The projection, reserve and rejection holds still govern admission when concurrent work consumes quota after an observation.

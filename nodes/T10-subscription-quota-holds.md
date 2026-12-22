# T10 — subscription-quota-holds

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S46, S33 | T11 | M |

**Owns:** the subscription admission policy in `scheduler/capacity.py` and `scheduler/usage.py`, the pool quota settings read through `scheduler/harness.py`, quota checks and the bounded probe in `scheduler/loop.sh`, the quota settings in `README.md`, and the focused capacity, routing and loop tests and fixtures with their Makefile entries.
**Resolves:** #426

## Purpose

Every subscription pool uses the same quota evaluator for automated starts, including the built-in Claude pool on an existing installation. Each pool can override the limits and controls its own quota hold. When quota is unknown, a bounded Claude probe can obtain a reading and release the hold.

## Tests

- Capacity and router tests with a fake subscription backend and a controlled clock cover limits, priority, unknown quota, per-profile settings, metered pools and fallback.
- Focused probe tests exercise the exact-profile claim, probe interval, disabled probes, other blockers and read-only refresh. One end-to-end loop case checks the default Claude installation, where the legacy path with no explicit profile could bypass the capacity gate.

## Changes

1. Evaluate the five-hour projection and weekly pace from the normalized windows in a shared subscription quota policy. Use each profile's `USAGE_5H_LIMIT`, `USAGE_7D_PACE` and `USAGE_7D_MARGIN` overrides independently and inherit the existing global settings for missing keys. Preserve current defaults, including the loop's default of weekly pace on and the standalone commands' existing defaults. Apply the same keys to the built-in pools through their profile settings without changing their credential or model selection. Document valid settings and defaults. *T10-AC-1.*
2. Use that evaluator before admitting work through the existing selectors, including the legacy built-in path, top-level and separately dispatched role starts, and automated pickup work. Classify required readings with no valid observation as missing, observations beyond their freshness limit as stale, and readings past their reset as expired. Preserve S45's freshness bound and use the existing Claude probe age for log-derived freshness. A fresh five-hour reading is required. When weekly pace is on, a pool that offers a weekly window also needs a fresh weekly reading, including when the provider omits that window from its last response. A backend that cannot supply quota leaves the subscription's quota unknown. Keep current provider rejection holds and quota checks on usable readings, including Claude's soft-hold priority rules and S45's actual-use reserve for Codex. Represent backend differences as data consumed by the shared evaluator. *T10-AC-2, T10-AC-3.*
3. Treat unknown required quota as a hold even on priority starts and with `SCHED_THROTTLE=0`. An explicit `QUOTA_ALLOW_UNKNOWN=1` in that pool's profile permits admission on unknown quota subject to the remaining eligibility checks. Preserve metered spend checks, the router's ranking and fallback, and the lifecycle of running sessions. *T10-AC-3.*
4. Allow the existing bounded Claude probe on the held profile when the only blocker is missing, stale or expired quota. Keep its existing enable switch, machine-wide interval, capacity claim and independent stop conditions such as provider rejections, cooldowns, policy holds and session caps. A failed probe leaves the ordinary hold in effect. Codex continues to refresh through the bounded read-only call. *T10-AC-4, T10-AC-5.*

## Gate

- **T10-AC-1** — A new fake subscription backend supplies readings that trigger each of the five-hour projection and weekly pace holds through the shared evaluator. Changing one pool's five-hour limit, weekly pace switch or margin changes its own outcome only. Omitted keys inherit the previous global values and defaults. *Verify:* offline capacity cases and the README's quota settings check.
- **T10-AC-2** — A configured weekly window with a missing, stale or expired reading holds a pool with weekly pace enabled. With pace off, or when the backend declares the subscription has no weekly window, a fresh five-hour reading satisfies the freshness requirement. Fresh observations still produce the existing projection, reserve, provider-status and priority results where those apply. *Verify:* clock-controlled quota policy tests over Claude, Codex and fake subscription fixtures.
- **T10-AC-3** — Missing, stale, expired or unsupported required quota refuses an ordinary or a priority claim for that pool, including routed roles and `SCHED_THROTTLE=0`. A fresh reading clears the unknown hold. A profile opt-out clears only its unknown hold, including with throttling disabled. Other candidates follow the existing ranking and fallback, metered candidates still face their spend limits, and a hold leaves running work alone. *Verify:* offline capacity and router tests, including existing S27, S45 and T08 cases.
- **T10-AC-4** — Only the intended Claude pool can claim an automatic probe for an unknown-quota hold, and only when its existing probe checks and independent admission checks pass. Repeated or concurrent attempts respect the existing interval. A failed probe preserves the hold. Codex uses its read-only refresh. *Verify:* focused probe and refresh tests with a fake clock and harness.
- **T10-AC-5** — A loop using the built-in Claude pool without profile configuration holds a queued start when it has no usable reading. Its bounded probe supplies a fresh reading and ordinary admission resumes. *Verify:* one end-to-end case in `scheduler/loop-t10.test.sh`.

## Risks

- A log-only pool with probes disabled may stay held until an operator supplies a usable external session reading or opts that pool out.
- Fresh readings are snapshots. The projection, reserve and rejection holds still govern admission when concurrent work consumes quota after an observation.

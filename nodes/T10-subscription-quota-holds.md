# T10 — subscription-quota-holds

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S46 | S55, S56, T11 | M |

**Owns:** the subscription admission policy in `scheduler/capacity.py` and `scheduler/usage.py`, the pool quota settings, subscription source and probe registration and the quota checks in `scheduler/loop.sh`, the quota settings in `README.md`, and the focused capacity, routing and loop tests and fixtures with their Makefile entries.
**Resolves:** #440, #426

## Purpose

Every subscription pool uses the same quota evaluator for automated starts, including the owner’s converted Claude pool. Each pool can override the limits and controls its own quota hold. Unavailable usage information never stops a start (T12): only a reported limit or a provider rejection holds.

## Tests

- Capacity and router tests with a fake subscription backend and a controlled clock cover limits, priority, unknown quota, per-pool settings, metered pools and fallback. Include a configured monthly meter, account-wide and exact-model scopes, and published model dollar equivalents.
- Focused probe and refresh tests show that a missing reading starts no probe, that the soft-hold probe keeps its bounds, and the read-only refresh. One end-to-end loop case checks the converted Claude subscription, where a fixed binding starts without a reading and waits once a reported window is over its limit.
- Proposed frozen change for owner approval: in `scheduler/loop-t06-probe.test.sh`, `scheduler/loop-t06-held.test.sh`, `scheduler/capacity-s27.test.sh` and the S45 quota fixtures, use the converted pool identity. Keep the holds on reported limits, provider rejections and spend, the existing probe bounds and the Codex reserve and refresh checks.

## Changes

1. Evaluate the five-hour projection and weekly pace from the normalized windows in a shared subscription quota policy. Use each pool's `USAGE_5H_LIMIT`, `USAGE_7D_PACE` and `USAGE_7D_MARGIN` overrides independently and inherit the existing global settings for missing keys. Preserve current defaults, including the loop's default of weekly pace on and the standalone commands' existing defaults. Apply the same keys to the converted pools through their pool settings without changing their credential or model selection. Document valid settings and defaults. *T10-AC-1.*
2. Use that evaluator before admitting work through the existing selectors, including fixed and ladder bindings, top-level and separately dispatched role starts, and automated pickup work. Classify required readings with no valid observation as missing, observations beyond their freshness limit as stale, and readings past their reset as expired. Preserve S45's freshness bound and use the existing Claude probe age for log-derived freshness. These classes describe a reading for status; none of them holds. A source that cannot supply quota leaves the subscription's quota unknown. Apply the limits to every reported window whose reset is ahead, whatever the reading's age, and also when a later read fails or omits it. Keep current provider rejection holds, Claude's soft-hold priority rules and S45's actual-use reserve for Codex. Represent subscription policy differences as data consumed by the shared evaluator. *T10-AC-2, T10-AC-3.*
3. Missing, stale, expired, unsupported, timed-out or unreadable quota holds nothing by itself, for every start, and needs no pool setting. Status shows it as such, never as measured free capacity. Preserve metered spend checks, the router's ranking and fallback, and the lifecycle of running sessions. *T10-AC-3.*
4. A missing, stale or expired reading starts no probe of its own. Keep the existing bounded Claude probe of a soft hold, with its enable switch, machine-wide interval, capacity claim and independent stop conditions such as provider rejections, cooldowns, policy holds and session caps. Codex continues to refresh through the bounded read-only call. The subscription source advertises its refresh operation and mode, and the scheduler applies the same rule for each mode without using harness names. *T10-AC-4, T10-AC-5.*
5. Evaluate additional required windows declared by the subscription, including monthly windows, against their reported utilization, reset and provider status. Apply an account-wide hold to every route sharing the subscription and an exact-model hold only to routes serving that model under the subscription. Published model-specific dollar equivalents are allowance metadata and supply no utilization reading. *T10-AC-6.*

## Gate

- **T10-AC-1** — A new fake subscription backend supplies readings that trigger each of the five-hour projection and weekly pace holds through the shared evaluator. Changing one pool's five-hour limit, weekly pace switch or margin changes its own outcome only. Omitted keys inherit the previous global values and defaults. *Verify:* offline capacity cases and the README's quota settings check.
- **T10-AC-2** — A five-hour or weekly window that is not reported, or whose reading is past its reset, holds nothing, with weekly pace on or off. A stale reading whose reset is ahead, and a fresh one, produce the existing projection, pace, reserve, provider-status and priority results. *Verify:* clock-controlled quota policy tests over Claude, Codex and fake subscription fixtures.
- **T10-AC-3** — Missing, stale, expired or unsupported quota admits an ordinary and a priority claim for that pool, including routed roles, and is reported as unavailable. A reported window over its limit keeps holding after a later read fails. Other candidates follow the existing ranking and fallback, metered candidates still face their spend limits, and a hold leaves running work alone. *Verify:* offline capacity and router tests, including existing S27, S45 and T08 cases.
- **T10-AC-4** — A missing, stale or expired reading alone starts no automatic probe. A soft hold's Claude probe keeps its existing checks and interval, and a failed probe preserves that hold. Codex uses its read-only refresh. *Verify:* focused probe and refresh tests with a fake clock and harness.
- **T10-AC-5** — A loop with a fixed binding to the converted Claude subscription pool starts a queued unit when it has no usable reading, and holds the next one once a reported window is over its limit. *Verify:* one end-to-end case in `scheduler/loop-t10.test.sh`.

- **T10-AC-6** — An exhausted reported monthly meter holds every route drawing from that subscription, and an unreported one holds nothing. An exhausted model-scoped meter holds that model across its routes while an eligible sibling model can start. Published model dollar equivalents alone supply no observed headroom or independent spending pool. *Verify:* controlled-clock capacity and router cases.

## Risks

- A pool whose source stops reporting is admitted with no measured headroom until a provider rejects a session.
- Fresh readings are snapshots. The projection, reserve and rejection holds still govern admission when concurrent work consumes quota after an observation.

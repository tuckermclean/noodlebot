# T12 — unreported-limit-admits

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S45 | S43, S46 | S |

**Owns:** the Codex quota window normalization in `scheduler/harnesses/codex.py`, the Codex quota cache in `scheduler/usage.py`, Codex quota admission in `scheduler/capacity.py`, its display in `scheduler/report.py`, the subscription usage rule in `README.md`, the new tests `scheduler/capacity-t12.test.sh`, `scheduler/loop-t12.test.sh` and `scheduler/readme-t12.test.sh` with fixtures under `scheduler/testdata/T12/` and their Makefile entries, and the existing assertions listed under Tests.
**Resolves:** #486

## Purpose

Unavailable usage information never stops a start on a subscription pool, while a reported limit and a provider rejection still hold. A Codex quota reply with the weekly window alone, as codex-cli 0.180.0 gives, is a reading that is applied.

## Tests

- `scheduler/capacity-t12.test.sh` drives the fake app server, a controlled clock, selection and both status views. It uses the reply with `primary` of 10,080 minutes and `secondary` null, five-hour-only and two-window replies, a malformed window beside a valid one, no usable window, a timeout, a remote error, an unreadable cache, a failed lock and a failed refresh, and readings before and after their resets.
- `scheduler/loop-t12.test.sh` has one end-to-end case. `scheduler/readme-t12.test.sh` checks the README's sentences.
- Frozen assertions, approved by the owner's decision on issue #486: an existing assertion that expects a hold because a reading is missing, stale, expired, unreadable or without a five-hour window expects admission instead. The known ones are in the S45 cases under `scheduler/testdata/S45/`. Assertions about a hold on a reported limit, a provider rejection or a spending budget stay, as do those about a missing capacity helper or credential.

## Changes

1. Read each Codex window on its own, by its duration. A reply with at least one usable window is a successful read of the usable ones; a missing, ambiguous or malformed window is not reported. A reply with no usable window is no reading. *T12-AC-1.*
2. The shared Codex observation keeps each reported window with its own observation time until its reset, when a later read fails and when a later reply does not carry that window. A newer value for a window replaces it. *T12-AC-1, T12-AC-3.*
3. In capacity selection, a missing or old reading, a failed quota lock, refresh or cache read and an absent five-hour window refuse nothing. A failed lock still uses the committed cache. The five-hour reserve applies to every retained five-hour reading whose reset is ahead, whatever its age. The projection, weekly pace, provider rejection, session cap, credential and spending rules are unchanged. Diagnostics say the reading is unavailable and claim no hold. *T12-AC-2, T12-AC-3.*
4. The capacity output, the status issue and `status.sh` show each reported window with its age, say which window is not reported and whether the reading is missing, stale or expired, and give a refusal reason only for a hold that selection applies. *T12-AC-1, T12-AC-2.*
5. State the rule in the README in place of the Codex hold on a missing reading, and drop "an unknown reading" from the holds the no-throttle label cannot pass. *T12-AC-5.*

## Gate

- **T12-AC-1** — A Codex reply with only a weekly window admits an ordinary and a priority start and stores that window's usage and reset; status shows the weekly reading with its age and the five-hour window as not reported. Its weekly pace hold applies to that reading (a priority start passes it), and a Codex usage limit still holds through its reset. A reply with one valid and one malformed window applies the valid one. *Verify:* `sh scheduler/capacity-t12.test.sh`.
- **T12-AC-2** — With `SCHED_THROTTLE=1`, a reply with no usable window, a timeout, a remote error, an unavailable CLI, an unreadable or missing cache, a failed quota lock or refresh and a reading past its reset each admit ordinary, priority and role starts. The capacity output, status issue and `status.sh` show the reading as missing or expired, with no percentage presented as current headroom and no refusal reason for it. *Verify:* `sh scheduler/capacity-t12.test.sh`.
- **T12-AC-3** — With `SCHED_THROTTLE=1`, a reported window whose reset is ahead keeps its holds when its reading is over 120 seconds old, when a later read fails and when a later reply omits it: the five-hour reserve refuses every start, and the projection and weekly pace refuse ordinary starts. The holds end at the window's reset. *Verify:* `sh scheduler/capacity-t12.test.sh`.
- **T12-AC-4** — A loop on the `codex` profile starts a queued unit when the quota read gives the weekly window alone. *Verify:* one end-to-end case in `scheduler/loop-t12.test.sh`.
- **T12-AC-5** — The README says that unavailable usage information never stops a start, that a reported window is held to its limit until its reset and a provider rejection through its reset, and says nowhere that a missing or unknown reading holds. *Verify:* `sh scheduler/readme-t12.test.sh`.

## Risks

- An unmeasured pool is admitted until its provider rejects a session, and the rejection hold then applies through its reset.
- The router ranks a pool with no reading as unused, so an unmeasured pool can be preferred to one with measured headroom. The ranking is unchanged here.
- A window the provider stops reporting keeps counting until its recorded reset: at most five hours for the five-hour window and seven days for the weekly one.

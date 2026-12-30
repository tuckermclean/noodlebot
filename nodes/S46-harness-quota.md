# S46 — harness-quota

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S45, S52, T12 | T10 | M |

**Owns:** the new subscription quota source contract in `scheduler/quota.py`, quota collection and observation merging in `scheduler/usage.py`, the existing quota readers in `scheduler/capacity.py`, quota source documentation in `README.md`, the quota reads in routing and read-only status consumers, and focused offline tests and fixtures under `scheduler/` with their Makefile entries.
**Resolves:** #426, #440

## Purpose

Each subscription selects its own quota source. The Claude source reads session logs and the OpenAI source uses S45's bounded Codex refresh. Admission, ranking and status read the same observations per subscription, window and scope. T10 then applies the shared admission policy.

## Tests

- An offline source conformance test uses a standalone fake quota reader to exercise a supported pool, an omitted reading for a supported window, and a source that declares quota unavailable. It also checks malformed readings, independent observations for two subscriptions, and distinct account-wide and model-scoped readings.
- Focused adapter tests cover existing and new Claude session logs, pool attribution, and the Codex refresh and cache using S45's fake app server and clock. Existing usage and capacity tests cover the admission behavior on this node's base.
- Proposed frozen fixture changes for the owner's approval are limited to quota state setup and expected observation source. Move competing current readings in `scheduler/{usage,usage-s18,usage-t06,capacity,capacity-s27,router,router-s32}.test.sh` and `scheduler/testdata/lib/capacity-t06.sh` into a canonical store fixture except for migration inputs. In `scheduler/{api-sessions,site,report-t04,status-t04}.test.sh` move directly seeded current observations to the shared fixture while preserving the output fields and reset checks. Apply the same input change to the quota-state fixtures introduced by S45. Keep historical schema fixtures and admission assertions.

## Changes

1. Define the quota source operation in `quota.py`, selected by subscription identity independently of dispatch. Declare supported window IDs and scope separately from the available readings. Support rolling, weekly and monthly windows with provider reset times, and account-wide or exact-model scope. Each observation carries the window ID and scope, finite utilization from 0 to 1, reset time, observation time and normalized provider status. A source without quota declares that outcome explicitly. Omitted and invalid observations establish no headroom and hold nothing by themselves (T12). *S46-AC-1.*
2. Adapt the Claude Code log reader and S45's Codex read to that contract. Map recorded pools to their subscriptions, using the existing profile identity for historical Claude logs. Preserve the newest applicable observation for each window and scope. Keep S45's bounded read, refresh cadence, cache sharing for the configured account and retention of a still-usable observation after transient failures. Keep provider calls outside the capacity ledger's write lock. *S46-AC-2.*
3. Make `capacities.json` authoritative for current subscription/window/scope observations. Migrate still-applicable observations from both previous sources under the state lock. Prefer the newest valid observation for each subscription, window and scope, preserve its observation timestamp, and treat expired or unattributed readings as unavailable for ranking. An observation's age alone does not stop it counting toward a limit before its reset (T12). Preserve claims, spend and historical samples. Read canonical quota in admission, ranking, CLI and existing report, site and API consumers. Use old quota fields only as import inputs, and keep history readable through the same views. *S46-AC-3, S46-AC-4.*

## Gate

- **S46-AC-1** — A standalone source supplies valid readings for two subscriptions without selecting or starting a harness. Two targets on different provider routes and harnesses see the same account-wide reading. A declared monthly window can be missing while a weekly reading exists. An exact-model reading is isolated from other models and from the account-wide reading for the same window. Unsupported quota is distinguishable from missing observations, and malformed readings supply no headroom. *Verify:* offline quota source conformance test.
- **S46-AC-2** — The Claude and OpenAI quota sources produce the same normalized fields from their respective fixtures. A newer Claude observation updates only its own pool and window. Concurrent Codex consumers share S45's bounded refresh, a transient failure preserves a usable reading, and the refresh starts no model turn. Normalized records and diagnostics carry no credentials or provider account identifiers. *Verify:* usage and fake app-server tests with a controlled clock.
- **S46-AC-3** — Existing admission and status fixtures keep their results when their readings pass through the new interface, including readings from state written on the base. *Verify:* S45 and T06 usage and capacity regressions.

- **S46-AC-4** — A fixture containing a newer usable reading and an old 96% reading yields the same utilization, original observation age and reset for admission, ranking and reporting. A reset or expiry cannot resurrect the stale reading. Re-running an interrupted migration preserves claims, spend and the newest reading. *Verify:* controlled-clock migration and consumer parity fixtures.

## Risks

- Providers can omit a window on a partial response. Treating momentary omissions as a change in supported windows would hide an unknown weekly reading from T10.
- Reading a log again must keep its original observation time. Using the scan time would make old data appear fresh.

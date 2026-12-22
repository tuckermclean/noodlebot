# S46 — harness-quota

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S45, S52 | T10 | M |

**Owns:** the subscription quota operation in `scheduler/harness.py` and its backends in `scheduler/harnesses/`, quota collection and observation merging in `scheduler/usage.py`, the existing quota readers in `scheduler/capacity.py`, the operation in `scheduler/harnesses/README.md`, the quota reads in routing and read-only status consumers, and focused offline tests and fixtures under `scheduler/` with their Makefile entries.
**Resolves:** #426, #440

## Purpose

A harness exposes quota readings for the selected subscription pool through a common operation. Claude Code supplies readings from session logs and Codex supplies readings from S45's bounded read-only refresh. Admission, ranking and status read one persisted observation per pool and window. T10 then applies the shared admission policy.

## Tests

- An offline harness conformance test uses a fake backend to exercise a supported pool, an omitted reading for a supported window, and a backend that declares quota unavailable. It also checks malformed readings and independent observations for two pools.
- Focused adapter tests cover existing and new Claude session logs, pool attribution, and the Codex refresh and cache using S45's fake app server and clock. Existing usage and capacity tests cover the admission behavior on this node's base.
- Proposed frozen fixture changes for the owner's approval are limited to quota state setup and expected observation source. Move competing current readings in `scheduler/{usage,usage-s18,usage-t06,capacity,capacity-s27,router,router-s32}.test.sh` and `scheduler/testdata/lib/capacity-t06.sh` into a canonical store fixture except for migration inputs. In `scheduler/{api-sessions,site,report-t04,status-t04}.test.sh` move directly seeded current observations to the shared fixture while preserving the output fields and reset checks. Apply the same input change to the quota-state fixtures introduced by S45. Keep historical schema fixtures and admission assertions.

## Changes

1. Define one quota operation in `harness.py`. The selected backend identifies supported window durations for the subscription separately from the observations it currently has. Each observation carries a window duration, finite utilization from 0 to 1, reset time, observation time and a normalized provider status. A backend that cannot supply quota declares that outcome explicitly. Omitted and invalid observations establish no headroom. Document the contract in the harness README. *S46-AC-1.*
2. Adapt the Claude Code log reader and S45's Codex read to that contract. Keep attribution to the recorded pool, using the existing profile identity for historical Claude logs, and preserve the newest applicable observation for each pool and window. Keep S45's bounded read, refresh cadence, cache sharing for the configured account and retention of a still-usable observation after transient failures. Keep provider calls outside the capacity ledger's write lock. *S46-AC-2.*
3. Make `capacities.json` authoritative for current pool/window observations. Migrate still-applicable observations from both previous sources under the state lock. Prefer the newest valid observation for each pool and window, preserve its observation timestamp, and treat expired or unattributed readings as unavailable for ranking. Preserve claims, spend and historical samples. Read canonical quota in admission, ranking, CLI and existing report, site and API consumers. Use old quota fields only as import inputs, and keep history readable through the same views. *S46-AC-3, S46-AC-4.*

## Gate

- **S46-AC-1** — A fake backend supplies valid readings for two named pools through the same operation. A weekly window can be known to exist while its reading is missing. Unsupported quota is distinguishable from missing observations, and malformed readings supply no headroom. *Verify:* offline harness conformance test.
- **S46-AC-2** — The Claude and Codex adapters produce the same normalized fields from their respective fixtures. A newer Claude observation updates only its own pool and window. Concurrent Codex consumers share S45's bounded refresh, a transient failure preserves a usable reading, and the refresh starts no model turn. Normalized records and diagnostics carry no credentials or account identifiers. *Verify:* usage and fake app-server tests with a controlled clock.
- **S46-AC-3** — Existing admission and status fixtures keep their results when their readings pass through the new interface, including readings from state written on the base. *Verify:* S45 and T06 usage and capacity regressions.

- **S46-AC-4** — A fixture containing a newer usable reading and an old 96% reading yields the same utilization, original observation age and reset for admission, ranking and reporting. A reset or expiry cannot resurrect the stale reading. Re-running an interrupted migration preserves claims, spend and the newest reading. *Verify:* controlled-clock migration and consumer parity fixtures.

## Risks

- Providers can omit a window on a partial response. Treating momentary omissions as a change in supported windows would hide an unknown weekly reading from T10.
- Reading a log again must keep its original observation time. Using the scan time would make old data appear fresh.

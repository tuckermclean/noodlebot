# S46 — harness-quota

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S45 | T10 | M |

**Owns:** the subscription quota operation in `scheduler/harness.py` and its backends in `scheduler/harnesses/`, quota collection and observation merging in `scheduler/usage.py`, the existing quota readers in `scheduler/capacity.py`, the operation in `scheduler/harnesses/README.md`, Claude window display in scheduler/report.py and scheduler/status.sh, and focused offline tests and fixtures under `scheduler/` with their Makefile entries.
**Resolves:** #426, #452

## Purpose

A harness exposes quota readings for the selected subscription profile through a common operation. Claude Code supplies readings from session logs and Codex supplies readings from S45's bounded read-only refresh. The sources can be exercised through the same interface before T10 applies the shared admission policy.

## Tests

- An offline harness conformance test uses a fake backend to exercise a supported profile, an omitted reading for a supported window, and a backend that declares quota unavailable. It also checks malformed readings and independent observations for two profiles.
- Focused adapter tests cover existing and new Claude session logs, profile attribution, and the Codex refresh and cache using S45's fake app server and clock. Existing usage and capacity tests cover the admission behavior on this node's base.

- Replay sanitized Claude output through collection and the existing five-hour projection and weekly pace checks with a controlled clock. Exercise both status renderers with absent, expired, partial and renewed windows. Record the source investigation in the PR.

## Changes

1. Define one quota operation in `harness.py`. The selected backend identifies supported window durations for the subscription separately from the observations it currently has. Each observation carries a window duration, finite utilization from 0 to 1, reset time, observation time and a normalized provider status. A backend that cannot supply quota declares that outcome explicitly. Omitted and invalid observations establish no headroom. Document the contract in the harness README. *S46-AC-1.*
2. Adapt the Claude Code log reader and S45's Codex read to that contract. Keep attribution to the profile of the recorded attempt, including legacy unprofiled Claude logs, and preserve the newest applicable observation for each pool and window. Keep S45's bounded read, refresh cadence, cache sharing for the configured account and retention of a still-usable observation after transient failures. Keep provider calls outside the capacity ledger's write lock. *S46-AC-2.*
3. Route existing Claude and Codex quota consumers through the shared operation. Preserve their existing admission results until T10 and retain compatibility with stored readings and existing session logs. *S46-AC-3.*

4. Trace Claude output from orchestrator and role logs to the selected pool. Repair any demonstrated collection loss and document the available source or proposed replacement in the harness README. *S46-AC-4, S46-AC-5.*
5. Label each unavailable Claude window in the status issue and local status output, retaining recorded times as history. *S46-AC-6.*

## Gate

- **S46-AC-1** — A fake backend supplies valid readings for two named profiles through the same operation. A weekly window can be known to exist while its reading is missing. Unsupported quota is distinguishable from missing observations, and malformed readings supply no headroom. *Verify:* offline harness conformance test.
- **S46-AC-2** — The Claude and Codex adapters produce the same normalized fields from their respective fixtures. A newer Claude observation updates only its own profile and window. Concurrent Codex consumers share S45's bounded refresh, a transient failure preserves a usable reading, and the refresh starts no model turn. Normalized records and diagnostics carry no credentials or account identifiers. *Verify:* usage and fake app-server tests with a controlled clock.
- **S46-AC-3** — Existing admission and status fixtures keep their results when their readings pass through the new interface, including readings from state written on the base. *Verify:* S45 and T06 usage and capacity regressions.

- **S46-AC-4** — The PR records where Claude readings disappear, comparing the last available event with later sessions and identifying the CLI version where known. Use existing sanitized evidence first, with at most one minimal paid probe if essential. If current output supplies both windows, show their observation and reset times reaching the correct pool through the scheduler reader. If events are unavailable, incomplete or the gap cannot be reproduced, record the evidence, remaining uncertainty and a concrete replacement source or capture plan with its cost and availability before overflow. *Verify:* reviewer checks the redacted trace and probe count in the PR.
- **S46-AC-5** — Replay of the available current format updates both supplied windows for the correct Claude pool before the next admission check. Each window independently triggers its existing hold at high usage and permits admission at low usage with other blockers clear. For a window absent from current output, replay its last supported format for the hold checks and show that the omission supplies no new observation. *Verify:* offline usage and capacity tests with sanitized fixtures and weekly pacing enabled.
- **S46-AC-6** — For built-in and named Claude pools, each missing or past-reset window says “no current reading” in the status issue and status.sh, including when both have expired. A fresh observation restores that window’s percentage and reset independently. *Verify:* focused report and status tests checking the phrase and window values.

## Risks

- Providers can omit a window on a partial response. Treating momentary omissions as a change in supported windows would hide an unknown weekly reading from T10.
- Reading a log again must keep its original observation time. Using the scan time would make old data appear fresh.
- The installed CLI version alone cannot establish what earlier sessions emitted. A replay can verify the reader while live recovery still needs a provider source.

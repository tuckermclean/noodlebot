# S57 — claude-reading

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | T06 | none | S |

**Owns:** scheduler/usage.py and scheduler/harnesses/claude_code.py Claude collection, scheduler/report.py and scheduler/status.sh Claude display, scheduler/harnesses/README.md source notes and focused scheduler tests and fixtures with Makefile entries.
**Resolves:** #452

## Purpose

Operators need current Claude readings to judge headroom before overflow.

## Tests

- Replay sanitized Claude output through collection and the existing five-hour projection and weekly pace checks with a controlled clock. Exercise both status renderers with absent, expired, partial and renewed windows. Record the source investigation in the PR.

## Changes

1. Trace Claude output from orchestrator and role logs to the selected pool. Repair any demonstrated collection loss and document the available source or proposed replacement in the harness README. *S57-AC-1, S57-AC-2.*
2. Label each unavailable Claude window in the status issue and local status output, retaining recorded times as history. *S57-AC-3.*

## Gate

- **S57-AC-1** — The PR records where Claude readings disappear, comparing the last available event with later sessions and identifying the CLI version where known. Use existing sanitized evidence first, with at most one minimal paid probe if essential. If current output supplies both windows, show their observation and reset times reaching the correct pool through the scheduler reader. If events are unavailable, incomplete or the gap cannot be reproduced, record the evidence, remaining uncertainty and a concrete replacement source or capture plan with its cost and availability before overflow. *Verify:* reviewer checks the redacted trace and probe count in the PR.
- **S57-AC-2** — Replay of the available current format updates both supplied windows for the correct Claude pool before the next admission check. Each window independently triggers its existing hold at high usage and permits admission at low usage with other blockers clear. For a window absent from current output, replay its last supported format for the hold checks and show that the omission supplies no new observation. *Verify:* offline usage and capacity tests with sanitized fixtures and weekly pacing enabled.
- **S57-AC-3** — For built-in and named Claude pools, each missing or past-reset window says “no current reading” in the status issue and status.sh, including when both have expired. A fresh observation restores that window’s percentage and reset independently. *Verify:* focused report and status tests checking the phrase and window values.

## Risks

- The installed CLI version alone cannot establish what earlier sessions emitted. A replay can verify the reader while live recovery still needs a provider source.

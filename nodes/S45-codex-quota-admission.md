# S45 — codex-quota-admission

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S27 | D35, S43, S46, S52, T12 | S |

**Owns:** the read-only Codex quota read in `scheduler/harnesses/codex.py` and its harness bridge in `scheduler/harness.py`, its integration with Codex admission and usage reporting in `scheduler/capacity.py` and `scheduler/usage.py`, the Codex quota and weekly pace wiring in `scheduler/loop.sh`, quota freshness rendering in `scheduler/report.py`, its focused offline tests and fixtures, the approved existing regression setup for Codex quota headroom, including only the offline app-server setup in `s17fake_codex` in `scheduler/loop-s17.test.sh`, their Makefile entries, and documentation of the Codex hold in `README.md`.

**Resolves:** #344

## Purpose

Hold automated Codex starts before the five-hour subscription window runs out. S27 records Codex rejections and their resets. The installed Codex app server also answers `account/rateLimits/read` using the configured subscription login. A read on the owner's subscription returned the `codex` limit with 300- and 10,080-minute windows, each with usage percentage and reset time, without starting a model turn.

## Tests

- Use a fake app server and a fixture of the verified response shape. Exercise a valid read, a skipped or unrelated limit, duplicate windows, incomplete and malformed responses, a timeout, and recovery. Verify that the only requests are initialization and the quota read.
- Drive guarded role and top-level admission against the same cached readings. Exercise headroom, actual reserve, missing, stale and expired readings, provider rejections, the soft projection and weekly pace, failover, throttling disabled, and concurrent selectors. Run affected S27 and T06 regressions.

## Changes

1. Read limits using the same Codex CLI and subscription context as the routed profile. Select the named `codex` snapshot when supplied, or the matching default snapshot on versions that omit the named map. Match five-hour and weekly windows by their durations. Normalize a finite `usedPercent` in 0–100 and a future `resetsAt` into the existing usage window fields. Each window is read on its own: a reply with either one is a successful read, and a missing or ambiguous window is not reported (T12). Use a bounded timeout and retain only normalized window fields and the observation time. *S45-AC-1.*
2. Share the observation across loops for the configured Codex account. Reuse an observation up to 60 seconds old, permit at most one refresh attempt per 60 seconds, and report an observation older than 120 seconds or past its reset as expired. Refresh outside the capacity ledger's write lock. A timeout or failure leaves the earlier reading in place, and it counts until its reset (T12). Expose usage, reset, reading age and hold reason through the existing status and capacity outputs. *S45-AC-2.*
3. With `SCHED_THROTTLE=1`, hold new Codex starts when the reported five-hour use of a window whose reset is ahead reaches `USAGE_5H_LIMIT`. This admission hold also applies to priority starts. A missing, stale, expired or failed reading holds nothing (T12). Continue applying the existing soft projection and weekly pace, and preserve S27's provider rejection hold through its reset. This check applies before claiming capacity for both top-level and separately dispatched role starts. Other eligible pools remain available under the existing router. With `SCHED_THROTTLE=0`, the new admission hold is off and S27 hard limits still apply. A hold does not stop a running session. *S45-AC-3.*

## Gate

- **S45-AC-1** — A Codex subscription quota read without a model turn produces validated usage and resets for the supported windows. Unrelated, ambiguous and malformed data establish no five-hour headroom. The retained data and diagnostics contain no credentials or account identifiers. *Verify:* fake app-server protocol test and the recorded response shape.
- **S45-AC-2** — Concurrent routing decisions share the bounded refresh. The capacity output reports the current reading and identifies missing, stale or expired readings without presenting them as free capacity. A transient error preserves the earlier observation, and a valid read makes the reading current again after it expires. *Verify:* fake clock and concurrent capacity checks.
- **S45-AC-3** — A below-reserve reading permits normal Codex admission. Exhausted reserve holds new Codex starts, including priority and role starts; a missing reading holds nothing (T12). Existing projection, weekly pace, provider rejection, fallback, and metered spending behavior stay in force. The hold admits no new Codex session after it engages and leaves running sessions alone. *Verify:* router and scheduler fixtures, S27 and T06 regressions.

## Risks

Usage can increase between reads, including through other clients on the account. The reserve limits admission based on the last reported reading. Its margin must cover work already admitted. The response shape is version-dependent, so record the CLI version alongside the fixture. A window a future version stops providing is unmeasured, shown as such, and held only by a provider rejection.

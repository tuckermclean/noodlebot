# T06 — profile-capacity

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | T01, S18 | S19, S21, S22, S27, S30, S33, S57, S58, S77, T08, W08, W11 | L |

**Owns:** `scheduler/capacity.py` (new: the per-profile record, eligibility, selection and its claim, the spending
reservations and exposure, the `refresh` command and the initialization marker, the held claims of the probe and the pickup and their holders),
`scheduler/capacity.test.sh` (new), `scheduler/loop-t06*.test.sh` (new) and their helpers `scheduler/testdata/lib/loop-t06.sh`
and `scheduler/testdata/lib/fake-harness-t06.py` (new),
`scheduler/report-t06.test.sh` (new), `scheduler/status-t06.test.sh` (new), their fixture `scheduler/testdata/lib/capacity-t06.sh` (new) and their lines in the `Makefile`'s
`TESTS`; in `scheduler/usage.py`, the observation the readings are merged by, the reading's age in `usage.json` and the
projection that follows a refreshed reading (the probe's logs read with the sessions'), and its cases `scheduler/usage-t06.test.sh` (new) and their line in the
`Makefile`'s `TESTS`; in `scheduler/harnesses/claude_code.py` and the fake harness, the `cost_basis` field of the
`result` event; in `scheduler/loop.sh`, the throttle's and each start's capacity call, the settlement of a session's claim at its end, the probe step (with its
record `state/probe.last`, taken under the capacity lock) and the settings `USAGE_PROBE`,
`USAGE_PROBE_AGE` and `USAGE_PROBE_EVERY`, with their lines in the header comment, and the capacity check of S09's
pickup runs; the probe prompt `scheduler/usage-probe.md` (new); in `scheduler/report.py`, the Usage section's
per-profile lines, the reading age, the admission spend against the provider's cap and the throttle from the capacity
record; in `scheduler/status.sh`, the per-profile usage line, the readings' age and the `usage:` line's throttle word from the capacity record; the capacity keys of the profile file (`METERED`,
`SPEND_LIMIT_USD`, `SPEND_UNKNOWN_USD`, `SPEND_RESERVE_USD`, `MAX_SESSIONS`, `COOLDOWN`) and their rows in
`README.md`'s Tuning table; `scheduler/readme-t06.test.sh` (new) and its line in the `Makefile`'s `TESTS`.
**Resolves:** #319, #316

## Purpose
After this node the scheduler stops assuming one AI account and one budget. Every profile from S18 has its own
capacity record: its usage windows and limits, whether it is available, the cooldown a hard limit or provider error
left, the sessions running under it and, for a metered profile, what it has spent and what it cannot account for. The
record is on disk, so a restarted loop keeps it. A profile is eligible only while its credential exists, no hard limit
or cooldown holds it, it is under its session cap and, when metered, under a finite admission policy — a bound on
which sessions may be admitted, not a cap on what a running session may spend; a selection takes the first eligible
profile in the configured order and priority starts may pass only a soft hold. The stale-reading
bug of #316 is fixed: the latest observation wins (so a mid-window reset shows), each reading's age is shown, and a
small probe refreshes a reading that a soft hold has made stale. Without configured profiles the throttle is exactly
today's.

## Tests
- `scheduler/usage-t06.test.sh` (new), with session logs whose mtimes are set:
  - A newer log's lower reading is the current one (the old log's high reading no longer wins); a later reading in the
    same log with a lower utilization and the same reset is the current one (a reset that does not move `resetsAt`
    shows); a reading event with its own time is compared by that time; with equal times the higher utilization wins.
  - `usage.json` keeps each window's observation and age; the projection and the holds are computed from the current
    reading; T01's existing cases, whose logs carry no reset-lowering reading, pass unchanged.
- `scheduler/capacity.test.sh` (new): the capacity record for profiles with and without readings, a rejected window, a
  provider-error cooldown, an elapsed cooldown, a missing credential, `MAX_SESSIONS` (live sessions counted across
  repositories, a pending claim counted, a release), metered spend (known costs, unknown costs charged at the reserve
  and counted separately, the admission limit reached, no limit), selection in order, soft holds with and without `--priority`,
  and a restart that reads the record it wrote. It also covers the spending ceiling end to end:
  - a selection reserves `SPEND_RESERVE_USD` and the admission check counts settled + unknown + reserved + the new
    reserve, so sessions are admitted only while their reservations fit; a started session may still spend more than
    its reservation, and that cost is settled at its result rather than capped;
  - a settled result replaces its reservation with its cost; a session that ends with no result keeps its reservation
    as exposure and it is charged as unknown, never released to zero;
  - a `result` with `cost_basis: unknown` is charged at the unknown reserve and counted in `unknown` even when its
    numeric `cost` is present, and it never settles the spend;
  - a metered profile whose `capacities.json` is unreadable or corrupt, or whose record cannot be written, is
    ineligible with one line; a ledger deleted after its initialization marker was written is the same, while a true
    first use (no ledger and no marker) is initialized and a non-metered profile proceeds;
  - the admission budget (`SPEND_LIMIT_USD`) and a provider-reported cap or balance are recorded separately; a
    provider cap below the admission budget makes the profile ineligible, and the report says which is which;
  - `refresh --profile <name>` clears a `balance` hold and a cooldown without a credential change, and leaves a
    rejected usage window in place.
- `scheduler/loop-t06.test.sh` (new), end to end with the fake harness, a fake `claude` and fake usage readings:
  - With `SCHED_PROFILES` set, the throttle asks `capacity.py` and a start's status line names the selected profile;
    with no setting it reads `usage.json` exactly as today.
  - Under a soft hold with a stale reading, one probe session starts, its usage events refresh the reading and the
    hold releases; a second tick inside `USAGE_PROBE_EVERY` starts no second probe; a hard-held or rejected profile is
    never probed; `USAGE_PROBE=0` starts none; a failed probe keeps the hold, says so once and leaves the age.
  - `SCHED_THROTTLE=0` leaves single-profile behavior as today and, with profiles, still never selects a hard-held
    profile.
  - A probe and an S09 pickup run take the profile's capacity: they count as a running session and as spend exposure,
    and are refused by `MAX_SESSIONS`, the admission budget, a cooldown or a hard-held profile; their start-queue,
    start-count and `SCHED_MAX` exemptions stay as they are.
- `scheduler/report-t06.test.sh` (new): the Usage section per profile (windows, reading age, eligibility or cooldown,
  running/max, settled/unknown/reserved/exposure against the admission budget and the provider's cap), the throttle's
  reason, and the unchanged single-profile section when no capacity record exists.
- `scheduler/status-t06.test.sh` (new): `status.sh`'s usage line per profile and its reading age, and today's line
  without profiles.
- `scheduler/readme-t06.test.sh` (new): the Tuning rows of the capacity keys and the probe settings.

## Changes
1. **The latest observation replaces the maximum (#316).** Every reading carries an observation: the reading event's
   own time when it has one, else its session log's mtime, with the event's position ordering two readings of one log.
   A window's current reading is the latest observation among the readings with that window's latest `resetsAt` (a
   reading with an older reset is a previous window and is ignored); its utilization and status are the latest
   observation's, so a later, lower reading wins over an earlier high one even when its `resetsAt` is unchanged, and
   an old log scanned again cannot re-assert its high reading over a newer one. `usage.json` keeps each window's
   `observed` and the report shows `now - observed` as the reading's age. T01-AC-1's "highest utilization" is
   superseded by this rule; its existing cases still pass, since each one's newer log holds the higher reading.
   *T06-AC-1, T06-AC-2.*
2. **The probe.** When the throttle holds for a soft reason (the 5-hour projection or the 7-day pace) and the newest
   reading is older than `USAGE_PROBE_AGE` (default 900 s), one loop starts one small-model, no-tools, one-turn
   session through S09's `small_start` with the prompt `scheduler/usage-probe.md`, under the held profile, in
   `state/<name>/probe/<UTC stamp>/`; `usage.py` reads the `probe` folders like a session's and merges their events
   on its next run. At most one probe runs
   across the machine per `USAGE_PROBE_EVERY` (default 300 s), recorded under the capacity lock; it takes no start,
   no queue turn and no `SCHED_MAX` slot. It never runs while a window is rejected, while the profile is hard-held or
   in cooldown, when the credential is unreadable, or with `USAGE_PROBE=0`; it takes the profile's capacity like a
   session (its running slot and its spend exposure, T06-AC-14). A failed probe keeps the hold, says so once and
   leaves the age. *T06-AC-3.*
3. **The capacity record.** `capacity.py` keeps `$NOODLEBOT_DATA/state/capacities.json` (and its lock), per profile:
   `windows` and their observations, `hard`, `available`, `cooldown_until`, `running`, `max_sessions`, `metered`,
   `settled_usd`, `reserved_usd`, `unknown_usd`, `exposure_usd`, `admission_limit_usd`, `provider_cap_usd` and
   `balance_usd`. It reads each session's readings and its `profile` (S18), the live sessions under the runtime root
   (as turn.py counts them, with their profile), and the profile file's capacity keys: `METERED` (0 or 1),
   `SPEND_LIMIT_USD`, `SPEND_UNKNOWN_USD` (default 1.00), `SPEND_RESERVE_USD` (default 1.00), `MAX_SESSIONS` and
   `COOLDOWN` (default 300 s). A restart reads the record and continues from it. *T06-AC-4.*
4. **Eligibility and selection.** A profile is eligible when its credential is readable, its windows are not
   rejected and not projected past `USAGE_5H_LIMIT` nor past the 7-day pace (a soft hold), it is not in a cooldown, it
   is under `MAX_SESSIONS` (live sessions plus its pending claim), and, when `METERED=1`, its accounting is readable,
   it has a finite `SPEND_LIMIT_USD`, and its exposure plus a new reservation is within it; a profile with no readings
   is eligible, as no readings is open today. `capacity.py select --profiles <order> [--priority]` prints the first
   eligible profile, or `none` with the reasons; with `--priority` a soft hold does not make a profile ineligible,
   while a rejected window, a cooldown, the session cap and the admission budget still do. A selection claims the
   profile under the lock and records its reservation; a failed turn or start releases the claim and the reservation.
   *T06-AC-4, T06-AC-5, T06-AC-6.*
5. **Admission budgets, not a promise to enforce a provider's cap.** `SPEND_LIMIT_USD` is the owner's **admission
   budget**: the scheduler admits no session whose reservation would take the profile's exposure past it, and that is
   all it enforces. A reservation bounds **admission**, not actual API expenditure: a started session may spend more
   than its reservation, and its actual cost is settled when its result arrives; the scheduler does not cap a running
   session, and the provider's own cap is the only hard one. A provider-reported cap or balance (`provider_cap_usd`,
   `balance_usd`) is recorded alongside the admission budget and, when lower, makes the profile ineligible; the report
   and `status.sh` label which number is the admission budget and which is the provider's own, and the scheduler never
   claims to enforce a cap it cannot see. *T06-AC-5, T06-AC-13.*
6. **Concurrency.** `MAX_SESSIONS` caps the sessions running under one profile across every repository: the live
   `run-session.sh` processes whose state folder's `profile` names it, plus a selection's claim until its session's
   pid appears or the start gap passes. Two loops selecting at once never exceed it. *T06-AC-6.*
7. **The loop.** With `SCHED_PROFILE` or `SCHED_PROFILES` set, the loop gets each start's profile from `capacity.py`
   instead of the single `usage.py` hold; without either it calls `usage.py` as today and never `capacity.py`.
   `SCHED_THROTTLE=0` keeps today's meaning in single-profile mode; with profiles it turns off the soft holds only,
   and a hard-held profile is never selected. The probe step runs after the throttle step, one probe at a time, like
   S09's pickup. *T06-AC-7.*
8. **Visibility.** The status issue's Usage section shows each configured profile with its windows, reading age,
   eligibility or cooldown, running/max and, when metered, settled/unknown/reserved/exposure against the admission
   budget and the provider's own cap or balance, labelled so the two are never confused; `status.sh` prints one such
   line per profile; without a capacity record both show today's section. *T06-AC-8, T06-AC-13.*
9. **Documentation.** The README's Tuning table gains `USAGE_PROBE`, `USAGE_PROBE_AGE`, `USAGE_PROBE_EVERY` and the
   profile capacity keys (`METERED`, `SPEND_LIMIT_USD`, `SPEND_UNKNOWN_USD`, `SPEND_RESERVE_USD`, `MAX_SESSIONS`,
   `COOLDOWN`), the capacity record is documented, and the admission budget is distinguished from a provider's own
   cap; a test checks the rows. *T06-AC-9.*
10. **Reservations and running-session exposure.** A metered selection reserves `SPEND_RESERVE_USD` for the session's
    admitted work; exposure is `settled + unknown + reserved`, and admission requires exposure plus the new reserve to
    stay within the admission budget, so sessions are admitted only while their reservations fit. This bounds
    admissions, **not** what a running session may spend: a started session can spend more than its reservation, and
    its actual cost is settled at its result. A result with a reported, authoritative cost releases the session's
    reservation and adds its cost to `settled`; a session that ends with no result keeps its reservation as exposure
    and is charged as an unknown, never released to zero. The exposure of running sessions is part of every admission
    check. *T06-AC-5, T06-AC-10.*
11. **The cost basis.** The `result` event carries `cost_basis` (`reported` or `unknown`, translated by the backend
    from the stream when it says so). A result whose `cost_basis` is `unknown` is charged at `SPEND_UNKNOWN_USD` and
    counted in `unknown` **even when it carries a numeric `cost`**: it never settles the spend, so an unknown basis is
    never authoritative for the ceiling. *T06-AC-11.*
12. **Fail closed on missing or corrupt accounting.** `capacity.py` writes
    `$NOODLEBOT_DATA/state/capacities.initialized` when it first creates the ledger. A metered profile is ineligible,
    with one status-log line, and starts nothing until the record is readable again, when `capacities.json` cannot be
    read or parsed, when its record cannot be written, or when the ledger is missing but the initialization marker
    exists (a previously initialized ledger was deleted — not a first use). Only when both the ledger and the marker
    are absent is it a first use, which is initialized. A non-metered profile proceeds without a spending record.
    *T06-AC-12.*
13. **Probes and pickup obey capacity.** A probe and an S09 pickup run select their profile through `capacity.py` and
    take the profile's capacity like a session: they count as one running session against `MAX_SESSIONS`, their cost
    reserves against the admission budget, and they are refused by a cooldown, a hard-held profile or an exhausted
    admission budget. Their start-queue, start-count and `SCHED_MAX` exemptions (S09 and change 2) stay as they are;
    the capacity check is additional. *T06-AC-14.*
14. **A capacity refresh.** `capacity.py refresh --profile <name>` clears a `balance` hold and a cooldown for the named
    profile, after the owner replenishes or fixes the account, and makes it eligible again with one status-log line;
    it does not clear a rejected usage window (that waits for its reset) or a missing credential. S19's balance
    recovery uses it (S19-AC-14). *T06-AC-15.*

## Gate
- **T06-AC-1** — `usage.py`'s current reading of a window is its latest observation among the readings with the window's latest `resetsAt`, not its highest utilization: a later lower reading with the same `resetsAt` wins (with its status), a newer log's lower reading beats an older log's high one, a reading of an older reset is ignored, and a re-read old log cannot re-assert its high reading over a newer one. *Verify:* `sh scheduler/usage-t06.test.sh`.
- **T06-AC-2** — `usage.json` keeps each window's observation; the report and `status.sh` show its age; the projection and holds use the current reading; T01's, S09's and A07's existing cases pass unchanged. *Verify:* `sh scheduler/usage-t06.test.sh`, `sh scheduler/usage.test.sh`, `sh scheduler/report-t06.test.sh`, `sh scheduler/status-t06.test.sh` and the PR's CI.
- **T06-AC-3** — Under a soft hold with a reading older than `USAGE_PROBE_AGE`, one probe starts and its events refresh the reading, which can release the hold; at most one probe starts per `USAGE_PROBE_EVERY` across the machine; no probe starts for a rejected window, a hard-held or cooling profile, an unreadable credential or `USAGE_PROBE=0`; a failed probe keeps the hold, says so once and leaves the age. *Verify:* `sh scheduler/loop-t06-probe.test.sh`, `sh scheduler/loop-t06-held.test.sh` and `sh scheduler/loop-t06.test.sh`.
- **T06-AC-4** — `capacities.json` records, per profile, its windows and observations, availability, cooldown, running count and cap, metered spend and unknown count, and a restarted `capacity.py` reads it and reaches the same eligibility. *Verify:* `sh scheduler/capacity.test.sh`.
- **T06-AC-5** — A profile is selected only while eligible: its credential readable, no rejected window, no soft hold (unless `--priority`), no cooldown, under `MAX_SESSIONS`, and, when metered, with readable accounting, a finite `SPEND_LIMIT_USD` and its exposure plus a new reservation within it. A metered result with no authoritative cost is charged `SPEND_UNKNOWN_USD` and counted in `unknown`, never as 0; at the admission budget no session is admitted, so no new API call starts, while a session already running is not cut off and settles its actual cost. *Verify:* `sh scheduler/capacity.test.sh`, `sh scheduler/loop-t06-spend.test.sh`, `sh scheduler/loop-t06-claims.test.sh` and `sh scheduler/loop-t06.test.sh`.
- **T06-AC-6** — With `MAX_SESSIONS`, two loops selecting at once never run more than that many sessions of the profile; a failed turn or start releases the claim; a live session with the profile is counted across every repository. *Verify:* `sh scheduler/capacity.test.sh`.
- **T06-AC-7** — With `SCHED_PROFILE` or `SCHED_PROFILES` set, each start's profile comes from `capacity.py`; with neither, the loop calls `usage.py` as today; `SCHED_THROTTLE=0` keeps today's meaning without profiles and with them turns off soft holds only, never selecting a hard-held profile. *Verify:* `sh scheduler/loop-t06.test.sh`.
- **T06-AC-8** — The status issue's Usage section and `status.sh` show each configured profile's windows, reading age, eligibility or cooldown, running/max and metered settled/unknown/reserved/exposure against the admission budget and the provider's cap, and today's section when no capacity record exists. *Verify:* `sh scheduler/report-t06.test.sh` and `sh scheduler/status-t06.test.sh`.
- **T06-AC-9** — The README's Tuning table has the probe settings and the profile capacity keys, and documents the capacity record and the difference between the admission budget and a provider's cap. *Verify:* `sh scheduler/readme-t06.test.sh`.
- **T06-AC-10** — A metered selection reserves `SPEND_RESERVE_USD`; exposure is settled + unknown + reserved; admission counts it plus the new reservation, so sessions are admitted only while their reservations fit. This bounds admissions, not expenditure: a started session may spend more than its reservation, and a settled result releases the reservation and adds its actual cost; a session ending with no result keeps its reservation as exposure and it is charged as unknown, never released to zero; running sessions' exposure is counted at every admission. *Verify:* `sh scheduler/capacity.test.sh` and `sh scheduler/loop-t06-claims.test.sh`.
- **T06-AC-11** — The `result` event carries `cost_basis`; a result whose basis is `unknown` is charged at `SPEND_UNKNOWN_USD` and counted in `unknown` even when it carries a numeric `cost`, and it never settles the spend. *Verify:* `sh scheduler/capacity.test.sh` and `sh scheduler/usage-t06.test.sh`.
- **T06-AC-12** — A metered profile whose `capacities.json` is unreadable or corrupt, or whose record cannot be written, is ineligible with one status-log line and starts nothing until it is readable again; a ledger deleted after the initialization marker was written is the same, while a true first use (no ledger and no marker) is initialized; a non-metered profile proceeds. *Verify:* `sh scheduler/capacity.test.sh`.
- **T06-AC-13** — The admission budget (`SPEND_LIMIT_USD`) and a provider-reported cap or balance are recorded separately; a provider cap below the admission budget makes the profile ineligible; the report and `status.sh` label which number is which. *Verify:* `sh scheduler/capacity.test.sh`, `sh scheduler/report-t06.test.sh` and `sh scheduler/status-t06.test.sh`.
- **T06-AC-14** — A probe and an S09 pickup run count as one running session and as spend exposure under their profile, and are refused by `MAX_SESSIONS`, the admission budget, a cooldown or a hard-held profile; their start-queue, start-count and `SCHED_MAX` exemptions are unchanged. *Verify:* `sh scheduler/loop-t06-probe.test.sh`, `sh scheduler/loop-t06-held.test.sh`, `sh scheduler/loop-t06-spend.test.sh`, `sh scheduler/loop-t06-pickup.test.sh`, `sh scheduler/loop-t06-claims.test.sh`, `sh scheduler/loop-t06-policy.test.sh`, `sh scheduler/loop-t06-policy2.test.sh` and `sh scheduler/loop-t06-policy3.test.sh`.
- **T06-AC-15** — `capacity.py refresh --profile <name>` clears a `balance` hold and a cooldown and makes the profile eligible again with one status-log line, without a credential change; it does not clear a rejected usage window or a missing credential. *Verify:* `sh scheduler/capacity.test.sh`.

## Risks
- The observation an event with no time gets is its log's mtime, which a later unrelated line moves; a reading can then
  look newer than it is by one tick. The age shown makes that visible, and a reset the owner announced is still read
  from the next session's reading.
- A probe is inference and costs a little: it is limited to a soft hold, a small model, one turn, no tools, and one
  per interval; on a metered profile its cost counts like a session's.
- `capacities.json` is shared by every loop; an unreadable or corrupt file, or one deleted after its initialization
  marker was written, fails closed for metered profiles (they start nothing until it is readable), while non-metered
  profiles proceed on their credential and window rules.
- Reservations bound admission, never expenditure: a reservation is an upper-bound guess on what a session may spend
  and is settled against its result, while a running session is not capped and may spend more than it reserved. An
  unknown basis stays charged as unknown even after the session ends, so the owner sets an admission limit with room
  for the reserve and the unknown charge.
- Counting a profile's live sessions requires reading every live session's `profile` file; a session started before
  S18 has none and counts as `anthropic`.

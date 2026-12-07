# T06 — profile-capacity

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | T01, S18 | S19, S21, S22 | L |

**Owns:** `scheduler/capacity.py` (new: the per-profile record, eligibility, selection and its claim, the probe record),
`scheduler/capacity.test.sh` (new), `scheduler/loop-t06*.test.sh` (new), `scheduler/report-t06.test.sh` (new),
`scheduler/status-t06.test.sh` (new) and their lines in the `Makefile`'s `TESTS`; in `scheduler/usage.py`, the
observation the readings are merged by, the reading's age in `usage.json` and the projection that follows a refreshed
reading, and its cases `scheduler/usage-t06.test.sh` (new) and their line in the `Makefile`'s `TESTS`; in
`scheduler/loop.sh`, the throttle's capacity call, the probe step and the settings `USAGE_PROBE`, `USAGE_PROBE_AGE`
and `USAGE_PROBE_EVERY`, with their lines in the header comment; the probe prompt `scheduler/usage-probe.md` (new); in
`scheduler/report.py`, the Usage section's per-profile lines, the reading age and the throttle from the capacity record;
in `scheduler/status.sh`, the per-profile usage line; the capacity keys of the profile file (`METERED`,
`SPEND_LIMIT_USD`, `SPEND_UNKNOWN_USD`, `MAX_SESSIONS`, `COOLDOWN`) and their rows in `README.md`'s Tuning table;
`scheduler/readme-t06.test.sh` (new) and its line in the `Makefile`'s `TESTS`.
**Resolves:** #319, #316

## Purpose
After this node the scheduler stops assuming one AI account and one budget. Every profile from S18 has its own
capacity record: its usage windows and limits, whether it is available, the cooldown a hard limit or provider error
left, the sessions running under it and, for a metered profile, what it has spent and what it cannot account for. The
record is on disk, so a restarted loop keeps it. A profile is eligible only while its credential exists, no hard limit
or cooldown holds it, it is under its session cap and, when metered, under a finite spending policy; a selection takes
the first eligible profile in the configured order and priority starts may pass only a soft hold. The stale-reading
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
  and counted separately, a limit reached, no limit), selection in order, soft holds with and without `--priority`,
  and a restart that reads the record it wrote.
- `scheduler/loop-t06.test.sh` (new), end to end with the fake harness, a fake `claude` and fake usage readings:
  - With `SCHED_PROFILES` set, the throttle asks `capacity.py` and a start's status line names the selected profile;
    with no setting it reads `usage.json` exactly as today.
  - Under a soft hold with a stale reading, one probe session starts, its usage events refresh the reading and the
    hold releases; a second tick inside `USAGE_PROBE_EVERY` starts no second probe; a hard-held or rejected profile is
    never probed; `USAGE_PROBE=0` starts none; a failed probe keeps the hold, says so once and leaves the age.
  - `SCHED_THROTTLE=0` leaves single-profile behavior as today and, with profiles, still never selects a hard-held
    profile.
- `scheduler/report-t06.test.sh` (new): the Usage section per profile (windows, reading age, eligibility or cooldown,
  running/max, spend/unknown/limit), the throttle's reason, and the unchanged single-profile section when no capacity
  record exists.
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
   in cooldown, when the credential is unreadable, or with `USAGE_PROBE=0`. A failed probe keeps the hold, says so
   once and leaves the age. *T06-AC-3.*
3. **The capacity record.** `capacity.py` keeps `$NOODLEBOT_DATA/state/capacities.json` (and its lock), per profile:
   `windows` and their observations, `hard`, `available`, `cooldown_until`, `running`, `max_sessions`, `metered`,
   `spend_usd`, `unknown`, `charged_usd` and `limit_usd`. It reads each session's readings and its `profile` (S18),
   the live sessions under the runtime root (as turn.py counts them, with their profile), and the profile file's
   capacity keys: `METERED` (0 or 1), `SPEND_LIMIT_USD`, `SPEND_UNKNOWN_USD` (default 1.00), `MAX_SESSIONS` and
   `COOLDOWN` (default 300 s). A restart reads the record and continues from it. *T06-AC-4.*
4. **Eligibility and selection.** A profile is eligible when its credential is readable, its windows are not
   rejected and not projected past `USAGE_5H_LIMIT` nor past the 7-day pace (a soft hold), it is not in a cooldown, it
   is under `MAX_SESSIONS` (live sessions plus its pending claim), and, when `METERED=1`, it has a finite
   `SPEND_LIMIT_USD` and its charged spend is below it; a profile with no readings is eligible, as no readings is open
   today. `capacity.py select --profiles <order> [--priority]` prints the first eligible profile, or `none` with the
   reasons; with `--priority` a soft hold does not make a profile ineligible, while a rejected window, a cooldown, the
   session cap and the spending policy still do. A selection claims the profile under the lock; a failed turn or start
   releases the claim. *T06-AC-4, T06-AC-5, T06-AC-6.*
5. **Metered spending.** For `METERED=1`, each finished session's well-formed result cost adds to `spend_usd`; a result
   with no cost adds `SPEND_UNKNOWN_USD` to `charged_usd` and one to `unknown`, and is never recorded as 0. When
   `charged_usd` reaches `SPEND_LIMIT_USD` the profile is ineligible until the owner raises the limit or the accounting
   is reset; a metered profile with no finite limit is never selected, and a status-log line says why. *T06-AC-5.*
6. **Concurrency.** `MAX_SESSIONS` caps the sessions running under one profile across every repository: the live
   `run-session.sh` processes whose state folder's `profile` names it, plus a selection's claim until its session's
   pid appears or the start gap passes. Two loops selecting at once never exceed it. *T06-AC-6.*
7. **The loop.** With `SCHED_PROFILE` or `SCHED_PROFILES` set, the loop gets each start's profile from `capacity.py`
   instead of the single `usage.py` hold; without either it calls `usage.py` as today and never `capacity.py`.
   `SCHED_THROTTLE=0` keeps today's meaning in single-profile mode; with profiles it turns off the soft holds only,
   and a hard-held profile is never selected. The probe step runs after the throttle step, one probe at a time, like
   S09's pickup. *T06-AC-7.*
8. **Visibility.** The status issue's Usage section shows each configured profile with its windows, reading age,
   eligibility or cooldown, running/max and, when metered, spent/unknown/limit; `status.sh` prints one such line per
   profile; without a capacity record both show today's section. *T06-AC-8.*
9. **Documentation.** The README's Tuning table gains `USAGE_PROBE`, `USAGE_PROBE_AGE`, `USAGE_PROBE_EVERY` and the
   profile capacity keys, and the capacity record is documented; a test checks the rows. *T06-AC-9.*

## Gate
- **T06-AC-1** — `usage.py`'s current reading of a window is its latest observation among the readings with the window's latest `resetsAt`, not its highest utilization: a later lower reading with the same `resetsAt` wins (with its status), a newer log's lower reading beats an older log's high one, a reading of an older reset is ignored, and a re-read old log cannot re-assert its high reading over a newer one. *Verify:* `sh scheduler/usage-t06.test.sh`.
- **T06-AC-2** — `usage.json` keeps each window's observation; the report and `status.sh` show its age; the projection and holds use the current reading; T01's, S09's and A07's existing cases pass unchanged. *Verify:* `sh scheduler/usage-t06.test.sh`, `sh scheduler/usage.test.sh` and the PR's CI.
- **T06-AC-3** — Under a soft hold with a reading older than `USAGE_PROBE_AGE`, one probe starts and its events refresh the reading, which can release the hold; at most one probe starts per `USAGE_PROBE_EVERY` across the machine; no probe starts for a rejected window, a hard-held or cooling profile, an unreadable credential or `USAGE_PROBE=0`; a failed probe keeps the hold, says so once and leaves the age. *Verify:* `sh scheduler/loop-t06.test.sh`.
- **T06-AC-4** — `capacities.json` records, per profile, its windows and observations, availability, cooldown, running count and cap, metered spend and unknown count, and a restarted `capacity.py` reads it and reaches the same eligibility. *Verify:* `sh scheduler/capacity.test.sh`.
- **T06-AC-5** — A profile is selected only while eligible: its credential readable, no rejected window, no soft hold (unless `--priority`), no cooldown, under `MAX_SESSIONS`, and, when metered, with a finite `SPEND_LIMIT_USD` and charged spend below it. A metered result with no cost is charged `SPEND_UNKNOWN_USD` and counted in `unknown`, never as 0; at the limit no session starts, so no further API call is made. *Verify:* `sh scheduler/capacity.test.sh` and `sh scheduler/loop-t06.test.sh`.
- **T06-AC-6** — With `MAX_SESSIONS`, two loops selecting at once never run more than that many sessions of the profile; a failed turn or start releases the claim; a live session with the profile is counted across every repository. *Verify:* `sh scheduler/capacity.test.sh`.
- **T06-AC-7** — With `SCHED_PROFILE` or `SCHED_PROFILES` set, each start's profile comes from `capacity.py`; with neither, the loop calls `usage.py` as today; `SCHED_THROTTLE=0` keeps today's meaning without profiles and with them turns off soft holds only, never selecting a hard-held profile. *Verify:* `sh scheduler/loop-t06.test.sh`.
- **T06-AC-8** — The status issue's Usage section and `status.sh` show each configured profile's windows, reading age, eligibility or cooldown, running/max and metered spend/unknown/limit, and today's section when no capacity record exists. *Verify:* `sh scheduler/report-t06.test.sh` and `sh scheduler/status-t06.test.sh`.
- **T06-AC-9** — The README's Tuning table has the probe settings and the profile capacity keys, and documents the capacity record. *Verify:* `sh scheduler/readme-t06.test.sh`.

## Risks
- The observation an event with no time gets is its log's mtime, which a later unrelated line moves; a reading can then
  look newer than it is by one tick. The age shown makes that visible, and a reset the owner announced is still read
  from the next session's reading.
- A probe is inference and costs a little: it is limited to a soft hold, a small model, one turn, no tools, and one
  per interval; on a metered profile its cost counts like a session's.
- `capacities.json` is shared by every loop; a lost or unreadable file is treated as no record (all profiles eligible
  as far as capacity goes), and the throttle's credential and window rules still apply.
- The spending policy's unknown-cost reserve is a conservative default, not a measurement; an owner who wants exact
  spending sets a limit well above the reserve.
- Counting a profile's live sessions requires reading every live session's `profile` file; a session started before
  S18 has none and counts as `anthropic`.

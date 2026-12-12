# S21 — local-inference

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S18, T06, S26 | S22 | M |

**Owns:** the `local` profile's use of the existing backend (its endpoint, `AUTH=none` or `api-key`, model aliases and
`METERED=0`, as S18 and T06 define them), the profile's `QUALIFIED` key and its reported state, and
`scheduler/harness-s21.test.sh` (new); if the qualification shows the existing backend cannot complete the workload,
`scheduler/harnesses/local.py` (new) and the `local` value of S26's profile key `HARNESS`, which selects it, with the
backend's cases in `scheduler/harness.test.sh` and
`scheduler/harness-s21.test.sh`; `scheduler/loop-s21.test.sh` (new) and `scheduler/report-s21.test.sh` (new) and their lines in the `Makefile`'s `TESTS`; the
local profile section, the qualification record and rows of `README.md` and `scheduler/readme-s21.test.sh` (new).
**Resolves:** #319, #344

## Purpose
After this node a local inference endpoint is a first-class profile. The owner runs an Anthropic-compatible server on
the machine (or points a profile at one), names it in `~/.config/noodlebot/profiles/local` with `AUTH=none` or a local
key, and adds it to `SCHED_PROFILES`; every session path S18 and S19 built then treats it like any other profile, with
no commercial quota behind it. Whether the existing Claude Code backend is enough is decided by a recorded run of a
small real node, not by assumption: if the run completes the work, no adapter is added; if it cannot, a small
harness backend takes the profile and passes the same conformance suite. With no endpoint configured the node records
the owner's answer and leaves the profile off; nothing changes for a deployment without it. The node keeps the two
claims apart: merging the configurable local profile (and an adapter, if needed) is infrastructure support, while
"qualified" — and the issue's operational definition of inference independence — requires a real test-first workload
on the local endpoint, recorded and accepted by the owner. Missing that evidence may let the infrastructure merge; it
never satisfies the operational definition.

## Tests
- `scheduler/harness-s21.test.sh` (new), with the fake `claude` (and the local backend when change 4 adds one):
  - A `local` profile with `AUTH=none`, a `BASE_URL` on the machine and model aliases starts a session through the
    existing backend: the fake records the endpoint, the aliases and no credential from another profile; with
    `AUTH=api-key` it records the local key and only it. The loop's preflight accepts the profile with no OAuth token.
  - The local profile is not metered: it is eligible with no `SPEND_LIMIT_USD`, and T06's selection does not hold it
    for spending.
  - When change 4 adds the local backend, the same start through it gives the same normalised events, and
    `scheduler/harness.test.sh`'s conformance cases pass against it; a profile with `HARNESS=local` runs its
    sessions through it, by S26's per-profile selection.
- `scheduler/loop-s21.test.sh` (new), end to end with the fake harness: with the two remote profiles ineligible (one
  rejected, one in cooldown), a ready unit starts on the local profile, the start's status line names it, and the
  capacity record counts it as running; with `local` listed in `SCHED_PROFILES` and no profile file the loop refuses to start
  (S19: exit 2, no unit starts), and with the file unreadable the unit waits.
- The qualification: the recorded real test-first workload in the PR (see change 2), or the owner's answer when no
  endpoint is configured.
- `scheduler/readme-s21.test.sh` (new): the local profile section, the qualification record and rows, including the
  `QUALIFIED` state and that an unqualified profile is infrastructure support, not the operational definition.
- The QUALIFIED state: a local profile without `QUALIFIED=1` (an unfilled record or the owner's no-endpoint answer) is
  reported as unqualified, may be configured for manual use but does not count as the independence baseline; with
  `QUALIFIED=1` after the recorded workload it is reported qualified. A report/status case checks both.

## Changes
1. **The local profile.** It is configured exactly as S18's profiles: `AUTH=none` (a local server that checks nothing)
   or `AUTH=api-key` with a `TOKEN_FILE` for a local key, `BASE_URL` an Anthropic-compatible endpoint reachable without
   a commercial provider (normally `http://127.0.0.1:<port>`), `MODEL` and the alias keys, and `METERED=0`. No new
   credential lives in the repository; the endpoint is named only in the owner's profile file. *S21-AC-1.*
2. **A real test-first workload is what qualifies it.** The node's qualification record is a run of one real node on
   a scratch repository with the local profile, with the plugin loaded, tools used, a RED commit followed by GREEN
   test-first work, and the node's PR as its end. The record names the unit, the
   endpoint, the model, the wall time, the tokens and cost if the stream reports them (unknown otherwise, never zero),
   the session log, the RED and GREEN commits, the PR and the CI result. Only that completed workload is a
   qualification; the configurable profile and any adapter are infrastructure support that may merge without it.
   *S21-AC-3.*
3. **The backend decision.** From that record the node takes one of two paths and says which: if the existing backend
   completed the workload reliably, no new backend is added; if it did not, the node adds `scheduler/harnesses/local.py`
   as a harness backend (S08's contract), selected by the profile's `HARNESS=local` (S26's key, which chooses a
   session's backend per profile). The new backend passes the S08 conformance suite and the existing
   loop tests; either way the profile is selected per attempt like any other. *S21-AC-4.*
4. **Failover to local.** With the local profile in `SCHED_PROFILES`, T06 and S19 select it when the profiles before it
   are ineligible, and the loop starts a normal unit on it (fresh, if it continues another profile's work, as S19
   says); the status line and the report name it. It is not metered, so no admission budget holds it. *S21-AC-2.*
5. **No endpoint.** If the machine has no local endpoint when the node runs, the node writes `QUESTION.md` asking the
   owner for one (what server and model the owner intends), and on the answer records it: with an endpoint, change 2's
   run; without one, that answer is the record, the profile stays off (the owner does not add it to `SCHED_PROFILES`),
   the profile is unqualified, and the infrastructure may still merge while the operational definition stays unmet.
   The PR names the gap and says which of the two it met. *S21-AC-3, S21-AC-7.*
6. **Documentation.** The README gets a "Local inference" section: the Anthropic-compatible endpoint, the profile
   file, `AUTH=none` or a local key, the model aliases, `METERED=0`, adding it to `SCHED_PROFILES`, that it stays off
   until the owner enables it, and what qualifies it (`QUALIFIED=1` only after the real workload); the Tuning table
   gains its rows and, if the adapter is added, the `HARNESS=local` value. A test checks the section and rows. *S21-AC-5.*
7. **No local profile, no change.** A deployment without the profile and without `HARNESS=local` behaves exactly as
   before, and the existing tests pass unchanged. *S21-AC-6.*
8. **Qualified is not the same as supported.** `QUALIFIED=1` is set on the local profile only after the owner accepts
   the real workload record; the status issue's Usage section and `status.sh` show `local: qualified` or
   `local: unqualified`. An unqualified profile may be configured for manual use, but it is not the independence
   baseline and the issue's operational definition is not met; the node's PR and record say which claim it supports.
   *S21-AC-7.*

## Gate
- **S21-AC-1** — A `local` profile with `AUTH=none` or a local `api-key`, a `BASE_URL` on the machine, model aliases and `METERED=0` starts a session through the existing backend (the fake records the endpoint, the aliases and only the local credential, if any), the preflight accepts it with no OAuth token, and T06's selection does not hold it for spending. *Verify:* `sh scheduler/harness-s21.test.sh`.
- **S21-AC-2** — With the remote profiles ineligible, the loop starts a ready unit on the local profile, names it in the start's status line, and counts it as running; with the local profile absent (listed in `SCHED_PROFILES`, no profile file) the loop refuses to start (S19: exit 2, no unit starts); unreadable, the unit waits. *Verify:* `sh scheduler/loop-s21.test.sh`.
- **S21-AC-3** — The PR carries a recorded run of one real node on a scratch repository with the local profile, completing a RED then GREEN test-first workload with tools and ending with its PR, and naming the node, endpoint, model, wall time, tokens and cost or unknown, the session log, the RED and GREEN commits, the PR and the CI result; or, with no endpoint configured, the owner's answer in `QUESTION.md`/`ANSWER.md` is the record, the profile stays off, is unqualified, and the PR says the operational definition is unmet. *Verify:* the record in the PR.
- **S21-AC-4** — The record says whether the existing backend completed the workload; if it did not, the node adds `scheduler/harnesses/local.py`, selected by the profile's `HARNESS=local` (S26's key), the new backend passes `scheduler/harness.test.sh`'s conformance cases and the existing loop tests, and the local profile's sessions run through it; if it did, no new backend exists. *Verify:* `sh scheduler/harness-s21.test.sh` and `sh scheduler/harness.test.sh`, and the record.
- **S21-AC-5** — The README's "Local inference" section and its Tuning rows name the endpoint, the profile, the auth, the aliases, `METERED=0`, `SCHED_PROFILES` and (when the adapter is added) `HARNESS=local`, and say the profile stays off until the owner enables it. *Verify:* `sh scheduler/readme-s21.test.sh`.
- **S21-AC-6** — Without the local profile and `HARNESS=local`, the deployment behaves as before and the existing tests pass unchanged. *Verify:* the PR's CI and `sh scheduler/harness-s21.test.sh`.
- **S21-AC-7** — A local profile without `QUALIFIED=1` (an unfinished record or the owner's no-endpoint answer) is reported as unqualified and is not the independence baseline; `QUALIFIED=1` is set only after the owner accepts the real workload record, and the status issue's Usage section and `status.sh` show `local: qualified` or `local: unqualified`; the node's PR and record say which claim (infrastructure support or the operational definition) it supports. *Verify:* `sh scheduler/report-s21.test.sh` (the local line, in report.py's Usage section and in `status.sh`) and the record in the PR.

## Risks
- The existing Claude Code backend may drive a local server only incompletely (tool use, long contexts, cost fields);
  the qualification run decides, and the fallback is a small backend with the same conformance suite, not a guess.
- A local model may be too small for the node skill's strict TDD and review; the qualification records what it
  completed, and "qualified" means the recorded workload, not every workload.
- A local endpoint can be slow; its sessions count against `MAX_SESSIONS` and the machine budget like any other, and
  the owner can give the profile its own cap.
- `AUTH=none` means any process that reaches the endpoint can use it; the profile's `BASE_URL` should bind to the
  machine, and the README says so.
- The qualification's workload is one unit on a scratch repository, not the whole graph; a model that passes it can
  still fail a larger node, which the failover then covers.
- The configurable profile and an adapter can merge without any live local evidence; that is support, not the
  operational claim, and the report's `unqualified` state and the PR's wording keep the two apart.

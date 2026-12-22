# S20 — work-scope

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | U01, T05, S07, G03, S09, S18 | D28, D31, S17, S22, S41 | M |

**Owns:** `scheduler/scope.py` (new: the allowlist's parsing, a unit's home issue and the decision) and
`scheduler/scope.test.sh` (new); in `scheduler/loop.sh`, the scope gate in every start path (a node, follow-up,
triage, update, feedback or adoption session, S06's `resume_idle`, a release and a priority start), the scope line in
the status log and the header comment, and their cases in `scheduler/loop-s20.test.sh` (new) and
`scheduler/loop-s20-pickup.test.sh` (new) and
`scheduler/loop-s20-queue.test.sh` (new),
whose fixture `scheduler/testdata/lib/loop-s20.sh` is new; in `scheduler/issues.py`, the scope filter of `next` and
its cases in `scheduler/scope.test.sh`; in `scheduler/pickup.py`, the scope filter of the items and their cases in
`scheduler/loop-s20-pickup.test.sh`; in `scheduler/report.py`, the status table's scope line and a scope-held unit's
start clause, with `scheduler/report-s20.test.sh` (new) and `scheduler/status-s20.test.sh` (new); the
`SCHED_SCOPE_ISSUES` row, the scope section and the "Bootstrapping issue #319" launch configuration of `README.md`,
`scheduler/loop-s20-bootstrap.test.sh` (new) and `scheduler/readme-s20.test.sh` (new); their lines in the
`Makefile`'s `TESTS`.
**Resolves:** #319

## Purpose
After this node the owner can confine the scheduler to an allowlist of issues. With `SCHED_SCOPE_ISSUES` set to the
issue numbers, a unit starts only when its home issue (U01's mapping) is one of them: a triage of such an issue, a node
whose spec resolves it, the updates and feedback of their PRs, and an adoption's issue. Everything else stays queued
as it is, with no start, no FAILED and no turn taken for it, so the loop's slots go to the allowlisted work. The
pickup agent and every other background inference see only in-scope items, so no unrelated comment or request is
handled. Only an **unset** setting permits unrestricted operation: a setting that is present but empty, or malformed
with no valid number, holds every start (fail closed). With S18's profile, S20 is also the bootstrap gate: the owner
can set `SCHED_PROFILE=deepseek` and `SCHED_SCOPE_ISSUES` to the issue's number and let the loop develop only that
issue's nodes on the DeepSeek account, without waiting for T06, S19, S21, S22 or S17.

## Tests
- `scheduler/scope.test.sh` (new): the parsing (commas, spaces, `#`, unset, empty, whitespace-only, an invalid token, no valid token), the
  home issue of a node (the first issue on its spec's `Resolves:` line), a triage (the issue), a spec PR (its
  `spec/triage-<N>-*` branch's issue, else its node's), a node PR (the node's), a feedback PR and an adoption unit, a
  node with no Resolves line (its Build issue, out of scope), and a unit with no home (out); `issues.py next` with the
  scope returns an in-scope issue and skips an older out-of-scope one.
- `scheduler/loop-s20.test.sh` (new), end to end with the fake harness, the fake forge and the fixture's graph:
  - With `SCHED_SCOPE_ISSUES=319`, an in-scope node and triage start; an out-of-scope node, triage, update, feedback
    and adoption unit do not start, take no turn, write no FAILED and keep their state, and one status-log line per
    unit says the scope holds it.
  - A `noodlebot-priority` unit out of scope does not start; an in-scope `noodlebot-priority-no-throttle` unit does
    (under the soft hold). A P03 release marker on an out-of-scope node is left in place and not acted on, said once.
  - S06's `resume_idle()` obeys the scope with the start queue on (`SCHED_RAMP=1`) and off (`SCHED_RAMP=0`): an
    out-of-scope node and triage session idle at the usage limit is not resumed and keeps its state, said once; an
    in-scope one resumes as S06 does.
  - With the setting unset, every unit starts as before; a setting present but empty, or malformed with no valid
    number, holds every start with one line; a setting with a valid number and an invalid token uses the valid number
    and ignores the token.
- `scheduler/loop-s20-bootstrap.test.sh` (new): with only S18 and S20 in place (a `deepseek` profile file with the
  tested `deepseek-flash[1m]` model), `SCHED_PROFILE=deepseek SCHED_SCOPE_ISSUES=319` and the fixture's graph, the
  loop starts the #319 nodes on the deepseek profile (the fake `claude` records its endpoint and model) and starts no
  unrelated ready node (S16, S17, G13, U08, M06); a rejected Claude window and a persisted Claude hold do not hold it;
  the launch command, the profile file and the external spend bound are in the README.
- `scheduler/loop-s20-pickup.test.sh` (new): a pickup item on an out-of-scope issue or PR and an unprefixed comment on
  the log issue are not listed and get no reply; an in-scope item is handled as S09 does; a tick with only
  out-of-scope items starts no pickup run, and the small model sees no out-of-scope item.
- `scheduler/report-s20.test.sh` (new): the status table's line names the scope and its issues, a scope-held unit is
  queued with the scope as its reason (not failed, not Waiting on you), and with no setting the section is unchanged.
- `scheduler/status-s20.test.sh` (new): `status.sh` shows the scope and its issues, and today's output with no setting.
- `scheduler/readme-s20.test.sh` (new): the Tuning row and the scope section of the README.

## Changes
1. **The allowlist.** `SCHED_SCOPE_ISSUES` is a comma- or space-separated list of positive issue numbers, each with an
   optional `#`. Only **unset** means no scope. A setting that is present but empty or whitespace-only is explicitly
   configured and holds every start (fail closed) with one line naming the setting; a malformed token is ignored with
   one line when at least one valid number remains, and with no valid number every start is held with one line. The
   setting is read per loop and applies to that repository's issues. *S20-AC-1.*
2. **A unit's home issue.** `scope.py` returns the U01 home issue of a unit: a triage's own issue, a node's first
   `**Resolves:**` issue on `origin/main`, a spec PR's `spec/triage-<N>-*` issue (else the node's Resolves issue, as
   report.py resolves it), a node PR's node, a feedback PR's unit, an adoption's issue; a node with no Resolves line
   gets its Build issue and is out of scope, and a unit with no home issue is out of scope. The mapping is one function
   every caller uses. *S20-AC-2.*
3. **The gate.** With the setting, the loop asks `scope.py` before a unit enters the waiting list, takes a turn,
   starts, uses a release or starts as a priority, and before S06's `resume_idle()` resumes a limit-idle session: an
   out-of-scope unit is not listed, takes no turn, uses no start, is not resumed and writes no FAILED, and one
   status-log line per unit per streak says the scope holds it. In-scope units take their usual path; the queue's
   order among them is unchanged. *S20-AC-3, S20-AC-11.*
4. **Triage pickup.** `issues.py next` takes the allowlist and skips an issue outside it, so the triage slot goes to an
   in-scope issue while an out-of-scope issue stays open, labelled and queued; the loop passes the setting. *S20-AC-4.*
5. **Background inference.** `pickup.py items` lists only items whose unit or PR is in scope; an unprefixed comment on
   the log issue has no home issue and is out of scope. A tick with no in-scope items starts no pickup run, and a run's
   prompt holds no out-of-scope item. The pickup run's own profile is selected as S19 says. *S20-AC-5.*
6. **Reviews.** The scope interface covers a review unit too: `scope.py` maps a review of PR N to the PR's home issue
   and returns the decision. S17's review step calls it when built and tests its own integration (S17-AC-7); S20 tests
   the interface here, so S20's gate does not depend on S17's test evidence and S17 does not hold up issue #319.
   *S20-AC-6.*
7. **Visibility.** The status issue's table has one line naming the scope and its issues; a unit the scope holds has
   "waits for the work scope" as its start clause, and is not listed as failed or Waiting on you; the terse status
   shows the scope. *S20-AC-7.*
8. **Only unset, no change.** With the setting unset, no scope function is consulted, every unit and pickup item takes
   today's path, and the existing tests pass unchanged; a setting present but empty holds every start (change 1).
   *S20-AC-8.*
9. **Documentation.** The README's Tuning table gains the `SCHED_SCOPE_ISSUES` row and a section saying what belongs to
   an issue (the U01 home issue) and that unrelated work stays queued. It also gets a "Bootstrapping issue #319"
   subsection with the exact launch configuration (`SCHED_PROFILE=deepseek SCHED_SCOPE_ISSUES=319 scheduler/loops.sh
   start`), the DeepSeek profile file (`AUTH=api-key`, the tested `BASE_URL`, the token file, `MODEL=deepseek-flash[1m]`
   and the same alias for the tiers), the requirement that the DeepSeek account be externally bounded until T06's
   admission policy lands, and that `~/.config/noodlebot/repos` holds only `tuckermclean/noodlebot` while the scope is
   set, because an issue number is repository-local (a second listed repository's issue 319 would otherwise also be in
   scope); a test checks it. *S20-AC-9.*
10. **The bootstrap gate.** With S18 and S20 merged and the configuration of change 9 in place, the loop starts
    restricted autonomous development of the allowlisted issue on the deepseek profile: the issue's ready nodes start,
    no unrelated ready node, triage, update, feedback or pickup item starts, and the Claude history does not hold it.
    Nothing in this path requires T06, S19, S21, S22 or S17. *S20-AC-10.*

## Gate
- **S20-AC-1** — `SCHED_SCOPE_ISSUES` parses a comma- or space-separated list of positive numbers with optional `#`; only unset means no scope; a setting present but empty or whitespace-only, and a malformed setting with no valid number, hold every start with one line; a malformed token is ignored with one line when a valid number remains. *Verify:* `sh scheduler/scope.test.sh` and `sh scheduler/loop-s20.test.sh`.
- **S20-AC-2** — The home issue of a triage, node, spec-PR update, node PR, feedback PR and adoption unit is U01's, with a node's first `Resolves:` issue, a spec PR's `spec/triage-<N>-*` issue, a node's Build issue when it has no Resolves line (out of scope) and no home when none exists (out of scope). *Verify:* `sh scheduler/scope.test.sh`.
- **S20-AC-3** — With the setting, an in-scope node, triage, update, feedback and adoption unit starts, and an out-of-scope one of each does not: no turn, no start, no FAILED, its state kept, one line per streak; a priority unit and a release do not bypass it. *Verify:* `sh scheduler/loop-s20.test.sh`.
- **S20-AC-4** — `issues.py next` with the setting returns an in-scope issue and skips an older out-of-scope one, which stays open and labelled for a later scope. *Verify:* `sh scheduler/scope.test.sh` and `sh scheduler/loop-s20.test.sh`.
- **S20-AC-5** — A pickup item on an out-of-scope unit or PR, and an unprefixed log-issue comment, are not listed and get no reply; an in-scope item is handled as S09 does; a tick with only out-of-scope items starts no pickup run and no out-of-scope item reaches the small model. *Verify:* `sh scheduler/loop-s20-pickup.test.sh`.
- **S20-AC-6** — `scope.py` maps a review unit to its PR's home issue and returns the in-scope or out-of-scope decision, so S17's review step can consult it when built; S20's gate tests the interface, not S17's test evidence. *Verify:* `sh scheduler/scope.test.sh` and `sh scheduler/loop-s20.test.sh`.
- **S20-AC-7** — The status issue's table names the scope and its issues, a scope-held unit is queued with the scope as its reason and is not failed or Waiting on you, and the terse status shows the scope. *Verify:* `sh scheduler/report-s20.test.sh` and `sh scheduler/status-s20.test.sh`.
- **S20-AC-8** — With the setting unset, every unit and pickup item takes today's path and the existing tests pass unchanged; a setting present but empty holds every start. *Verify:* the PR's CI and `sh scheduler/loop-s20.test.sh`.
- **S20-AC-9** — The README's Tuning table has the `SCHED_SCOPE_ISSUES` row, its section explains the home-issue mapping and the queued state, and its "Bootstrapping issue #319" subsection has the exact launch command, the DeepSeek profile file with `deepseek-flash[1m]`, the external spend bound, and that `~/.config/noodlebot/repos` holds only `tuckermclean/noodlebot` while the scope is set because issue numbers are repository-local. *Verify:* `sh scheduler/readme-s20.test.sh`.
- **S20-AC-10** — With S18 and S20 merged and the documented launch configuration, the loop starts the allowlisted issue's ready nodes on the deepseek profile and starts no unrelated ready node, triage, update, feedback or pickup item; a rejected Claude window and a persisted Claude hold do not hold it; no part of this path requires T06, S19, S21, S22 or S17. *Verify:* `sh scheduler/loop-s20-bootstrap.test.sh`.
- **S20-AC-11** — S06's `resume_idle()` obeys the scope with the start queue on and off: an out-of-scope node or triage session idle at the usage limit is not resumed (no `--resume`, its state kept, one line), while an in-scope one resumes as S06 does. *Verify:* `sh scheduler/loop-s20.test.sh`.

## Risks
- A node whose spec has no `Resolves:` line is out of scope whenever the setting is on, so a scoped loop builds only
  the nodes explicitly tied to the listed issues; a node added without a Resolves line waits until the owner widens the
  scope or adds one.
- A unit's home issue is read from `origin/main`'s specs; a spec PR not yet merged has no node spec there, and its
  update/feedback home comes from its branch, as report.py resolves it. A branch that names no issue takes an
  adoption's issue (`spec/adopt*`) or the home of the node waiting on the PR (`WAITING-PR`); with neither it is out of
  scope.
- The scope is per loop: two repositories with the same issue numbers scope independently, which is the intended
  reading of an issue number in each repository.
- Holding work can starve an out-of-scope unit indefinitely; the owner widens or removes the setting, and the status
  line makes the hold visible.
- A release or priority mark on an out-of-scope unit is left in place, not consumed, so it takes effect once the scope
  allows the unit; the status log says it once per streak.
- The bootstrap path has no admission policy of its own until T06 lands; the DeepSeek account must be bounded at the
  provider until then, and the README's bootstrap subsection says so.
- An issue number is repository-local: while the scope is set, the repos list must hold only `tuckermclean/noodlebot`,
  or another listed repository's issue 319 would also be in scope. The README's bootstrap subsection says so.
- A typo that leaves the setting present but empty now holds all work (fail closed) rather than running everything;
  the status-log line naming the setting and the status table make it visible.

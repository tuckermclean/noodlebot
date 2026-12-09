# T07 — priority-levels

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | T05, L01 | none | L |

**Owns:** `scheduler/labels-t07.test.sh` (new), `scheduler/priority-t07.test.sh` (new), `scheduler/loop-t07*.test.sh` (new), `scheduler/report-t07.test.sh` (new) and their lines in the `Makefile`'s `TESTS`; in `scheduler/labels.py`, the label `noodlebot-priority-no-throttle` and the `ensure-no-throttle` entry point that makes it; in `scheduler/priority.py`, the priority level (the `noodlebot-priority-no-throttle` list, the `level` field of `priority.json` and its order); in `scheduler/loop.sh`, which priority units start while the throttle holds (only the no-throttle ones, and only for a soft reason), the status-log line of a priority unit the throttle holds and of a no-throttle start, and their lines in the header comment; in `scheduler/report.py`, the level and the start count of the status issue's **Priority:** line; in `README.md`, the priority rows of the "When to step in" table and of the Tuning table; the T05 and S20 test lines this node changes (Changes 6), listed in its PR.
**Resolves:** #330

## Purpose
After this node there are two levels of priority, and ordinary priority never fights the throttle. The owner's label
`noodlebot-priority` (and an API mark, T05) orders work: while the throttle holds for any reason (the 5-hour projection,
the 7-day pace, or a hard hold) a priority unit waits like any other unit, with one status-log line per streak that names
the hold; when the throttle opens, priority units go first, as T05 made them. The owner's label
`noodlebot-priority-no-throttle` is T05's bypass made explicit: a unit whose home issue (U01) carries it starts despite a
soft hold (the 5-hour projection or the 7-day pace), with no queue turn and no start gap, as T05's priority started. A
hard hold (usage.json's `hard` `true`: a rejected window or the 5-hour `allowed_warning`) still stops it, and it starts
as soon as the hard hold lifts. `SCHED_MAX` and the machine budget (S13) still apply to it: it takes the next free slot
ahead of every other unit (preempting a running session to free one is issue #333, a later node). It orders work too,
ahead of plain priority: no-throttle units first, then priority units, each level in the order the owner marked them.

On 2026-12-08 priority units kept starting past the 5-hour projection until the account's real 5-hour cap stopped running
sessions mid-work (issue #330); this node keeps that bypass for the one issue the owner says must ship regardless.

## Tests
- `scheduler/labels-t07.test.sh` (new): `labels.py ensure-no-throttle` against the fake forge `labels.test.sh` uses, every
  case offline; `scheduler/labels.test.sh` unchanged.
- `scheduler/priority-t07.test.sh` (new): `priority.py sync` with both labels against a fake forge (as `priority.test.sh`
  builds it), every case offline.
- `scheduler/loop-t07*.test.sh` (new; split under `TEST_FILE_BUDGET`): end-to-end loop runs reusing T05's loop fixture
  (`scheduler/testdata/lib/loop-t05.sh`, `loop-t05-gh.py`), its fake usage readings and fake sessions; several loops at once
  in one file, as T05's files do. Each scratch path sits under a folder named `T07`.
- `scheduler/report-t07.test.sh` (new): `report.py`'s Usage section from fixture state, as `report-t05.test.sh`.
- T05's tests, changed only as Changes 6 says (`scheduler/loop-t05*.test.sh`, `scheduler/testdata/lib/loop-t05*`), and
  otherwise unchanged: `scheduler/priority.test.sh`, `scheduler/priority-api.test.sh`, `scheduler/api-t05.test.sh`,
  `scheduler/report-t05.test.sh`.
- The existing throttle, release, queue and label tests, unchanged: `scheduler/usage.test.sh`,
  `scheduler/loop-g01-throttle.test.sh`, `scheduler/loop-g03-throttle.test.sh`, the `loop-t04*`, `loop-p03*` and
  `loop-s20*` tests (`loop-s20.test.sh` changed only as Changes 6 says), `scheduler/api-p03.test.sh`,
  `scheduler/turn*.test.sh`, `scheduler/report.test.sh` and `scheduler/labels.test.sh`, at the node's base and at its
  head.

## Changes
1. **The label.** A new entry point `labels.py ensure-no-throttle --repo OWNER/NAME` makes sure the label
   `noodlebot-priority-no-throttle` exists (a colour and the description "The owner's override: this issue's work starts
   despite the throttle's soft holds"), through the forge interface's label create: a differently-cased existing label
   counts as present and an "already exists" answer is success. `labels.py ensure` and its four labels are unchanged
   (L01's frozen cases count exactly the labels it creates), and `priority.py sync` creates only `noodlebot-priority`, as
   before (T05's frozen cases count its label writes). The loop does not call `ensure-no-throttle`: T05's frozen
   `loop-t05-bgsync.test.sh` counts the label calls of a loop run, and the override is rare, so the owner runs it once
   (the README says how) or creates the label by hand.
2. **The level (`priority.py`).** `priority.py sync` also lists the open issues labelled
   `noodlebot-priority-no-throttle` and keeps those whose label the owner added (the latest `labeled` event for it, by the
   owner, with no `unlabeled` after it), as it does for `noodlebot-priority`. Such an issue is written to `priority.json`
   with `"level": "no-throttle"` and `marked_at` of the owner's no-throttle label event; an issue that also carries
   `noodlebot-priority`, or an API mark, is listed once, at the no-throttle level. Every other entry is plain priority and
   keeps exactly the fields it has today (`number`, `marked_at`, `by`), so T05's frozen shape check holds. The order is the
   no-throttle entries first, oldest mark first, then the plain ones, oldest mark first; `issues.py next` and the loop's
   order read that order, so a no-throttle issue's triage and units go ahead of plain priority ones. An API unmark made
   after the no-throttle mark ends that mark too, as T05's unmark ends a label's mark. API marks are plain priority: the
   override is the label alone. `priority.py is` exits 0 for an issue of either level, as before. With no issue carrying
   the new label, `priority.json` is what T05 wrote.
3. **Priority waits for the throttle (`loop.sh`).** While the throttle holds, whatever the reason, a unit whose home issue
   is plain priority does not start: it waits like any other unit, and the status log has one line per streak (the
   streak ends when the unit starts, its mark ends or the throttle opens):
   `<unit>: priority start waits: the throttle holds (<hold reason>)`, where the hold reason is the throttle's own text
   (`5-hour window …`, `7-day window …`). With the throttle open, priority units go ahead of the others in `priority.json`'s
   order, as in T05.
4. **No-throttle starts past a soft hold (`loop.sh`).** While the throttle holds and `usage.json`'s `hard` is `false`,
   every unit the loop would start with the throttle open whose home issue is at the no-throttle level starts as T05's
   priority units started: it takes its start with `turn.py took` (no queue turn, no start gap), `SCHED_MAX` counts it and
   the machine budget's exit 3 makes it wait (T05's waiting line). The start is one line:
   `<unit>: no-throttle start despite <hold reason>`. With `hard` `true` or the reading unknown it does not start and has
   the waiting line of change 3 once per streak; it starts at the first tick whose reading is no longer hard.
5. **The status issue (`report.py`).** The **Priority:** line marks a no-throttle issue as `#<n> (no-throttle, <units
   running or waiting>)`; a plain issue's part is as in T05. Its count "started today while the throttle held" counts the
   `no-throttle start despite` lines as well as T05's `priority start despite` lines.
6. **T05's tests move to the new label.** This is an owner-approved behaviour change (issue #330). Each T05 loop test case
   that expects a unit to start despite a soft hold because its home issue carries `noodlebot-priority` (in
   `loop-t05.test.sh`, `loop-t05-adopt`, `-feedback`, `-kinds`, `-latemark`, `-machine`, `-max`, `-order`, `-resume`,
   `-slowsync`, `-triage` and `-triage2`, and the fixture lines they use) gives that issue
   `noodlebot-priority-no-throttle` instead and expects the `no-throttle start despite` line where it expected
   `priority start despite`. The API case (`loop-t05-api.test.sh`), whose mark has no label, expects the API-marked node
   to wait under the soft hold with the waiting line of change 3 (the mark seen from the next tick, as before) instead of
   starting, and the node of the unmarked issue still to have no priority line. `t5noprio` in
   `testdata/lib/loop-t05.sh` matches the start lines of both levels, not the waiting line
   (`grep -qE 'priority start despite|no-throttle start despite'`), so it still asserts that nothing started on a
   priority path. No other expectation of T05's tests changes. S20's work-scope case moves the same way: in
   `scheduler/loop-s20.test.sh`, the `hold` repository's in-scope issue #319 is labelled
   `noodlebot-priority-no-throttle` and the in-scope node P01 is expected to start with
   `P01: no-throttle start despite` (title and pattern) where it expected `P01: priority start despite`; the
   out-of-scope #318 (P02) keeps `noodlebot-priority`. No other expectation of S20's tests changes. The node's PR lists
   every changed frozen line (old and new).
7. **The README and the header comment.** The "When to step in" table's priority row says the label orders the work and
   respects the throttle; a new row "Let one issue's work start despite the throttle's soft holds | label it
   `noodlebot-priority-no-throttle` (create the label once with `scheduler/labels.py ensure-no-throttle --repo
   <owner/name>`)". The Tuning table's priority row says the same, with the new label's row: it passes the soft holds
   only, never a hard hold, `SCHED_MAX` or the machine budget. `loop.sh`'s header comment (T05's Priority paragraph) says
   which level starts during a hold.

## Gate
- **T07-AC-1** — `labels.py ensure-no-throttle` creates `noodlebot-priority-no-throttle` with a colour and a description when the repository lacks it, makes no label write when it exists (in any letter case), treats an "already exists" answer as success, and `labels.py ensure` does not create it. *Verify:* `sh scheduler/labels-t07.test.sh` and `sh scheduler/labels.test.sh`.
- **T07-AC-2** — `priority.py sync` lists an open issue the owner labelled `noodlebot-priority-no-throttle` with `"level": "no-throttle"`, ignores one a bot labelled and one whose label was removed, lists an issue carrying both labels once at the no-throttle level, puts the no-throttle entries first (oldest mark first) and the plain ones after (oldest mark first), keeps the plain entries' fields exactly `number`, `marked_at` and `by`, makes no label write for the new label, and an API unmark after the no-throttle mark drops the issue. *Verify:* `sh scheduler/priority-t07.test.sh`.
- **T07-AC-3** — With the 5-hour projection over `USAGE_5H_LIMIT`, a ready node whose spec resolves a `noodlebot-priority` issue does not start within 3 ticks, and the status log has exactly one `<ID>: priority start waits: the throttle holds (5-hour window …)` line over those ticks. *Verify:* `sh scheduler/loop-t07*.test.sh`.
- **T07-AC-4** — With only the 7-day pace over (the 5-hour projection under the limit), the same `noodlebot-priority` node does not start within 3 ticks, and its one waiting line names the 7-day window. *Verify:* `sh scheduler/loop-t07*.test.sh`.
- **T07-AC-5** — With the 5-hour projection over the limit, a ready node whose spec resolves a `noodlebot-priority-no-throttle` issue starts within a tick, with the status-log line `<ID>: no-throttle start despite 5-hour window …`, and a plain node does not start. With a rejected 5-hour window (`hard` `true`) the same node does not start within 3 ticks and has no start line, and it starts within 2 ticks after the reading stops being rejected. *Verify:* `sh scheduler/loop-t07*.test.sh`.
- **T07-AC-6** — With the throttle open and `SCHED_MAX=1`, three ready nodes start one at a time in this order: the node of a `noodlebot-priority-no-throttle` issue, then the node of a `noodlebot-priority` issue marked earlier than the no-throttle one, then a plain node that has waited longest. *Verify:* `sh scheduler/loop-t07*.test.sh`.
- **T07-AC-7** — T05's tests change only as Changes 6 says: every `PASS:` line of `scheduler/loop-t05*.test.sh` at the node's base is at its head (with the new label or the waiting expectation where Changes 6 moves it), none fails, and `scheduler/priority.test.sh`, `scheduler/priority-api.test.sh`, `scheduler/api-t05.test.sh` and `scheduler/report-t05.test.sh` are unchanged and pass; the PR lists each changed frozen line. *Verify:* those files, run at the base and the head, and the PR's list.
- **T07-AC-8** — The status issue's Usage section has `- **Priority:** #<n> (no-throttle, …); <k> started today while the throttle held` from a state with one no-throttle issue and one `no-throttle start despite` line today (k = 1), and counts a `priority start despite` line of the same day as well. *Verify:* `sh scheduler/report-t07.test.sh`.
- **T07-AC-9** — The README's "When to step in" table has the no-throttle row naming `labels.py ensure-no-throttle`, its Tuning table names `noodlebot-priority-no-throttle`, and `loop.sh`'s header comment names it. *Verify:* `grep -n 'noodlebot-priority-no-throttle' README.md scheduler/loop.sh` prints a line of each file and `grep -n 'ensure-no-throttle' README.md` prints a line.
- **T07-AC-10** — The existing throttle, release, queue, scope and label tests keep their results: every `PASS:` line of `scheduler/usage.test.sh`, `scheduler/loop-g01-throttle.test.sh`, `scheduler/loop-g03-throttle.test.sh`, the `loop-t04*`, `loop-p03*` and `loop-s20*` tests, `scheduler/api-p03.test.sh`, `scheduler/turn*.test.sh`, `scheduler/report.test.sh` and `scheduler/labels.test.sh` at the node's base is at its head (with the new label where Changes 6 moves it), and none fails. *Verify:* those files, run at the base and the head.

## Risks
- Owners who labelled issues `noodlebot-priority` for the bypass lose it when this lands; the README's rows say which label
  does what, and the status issue's **Priority:** line shows the level.
- The no-throttle label is created by the owner (`labels.py ensure-no-throttle` or by hand), not by the loop; until then
  the label cannot be put on an issue. The loop calling it would change T05's frozen label-call count.
- No-throttle still spends the week's budget and the 5-hour window on purpose, up to the provider's own cap (a hard hold);
  more than one no-throttle issue at once can run the window out, as T05's priority did.
- Moving T05's tests changes frozen lines in many files at once; the PR's list of them is what the owner approves, and
  T07-AC-7 holds every other line.
- The API cannot mark no-throttle: an API-marked issue is plain priority, so the API's priority control no longer starts
  anything during a hold.

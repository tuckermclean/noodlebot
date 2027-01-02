# T09 — priority-preempt

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | T07, S04, S06, S13 | D35, S38, S77 | M |

**Owns:** `scheduler/preempt.py` (new), `scheduler/preempt.test.sh` (new), `scheduler/pause-resume.md` (new), `scheduler/loop-t09*.test.sh` (new), `scheduler/testdata/lib/loop-t09*` (new), `scheduler/readme-t09.test.sh` (new) and their lines in the `Makefile`'s `TESTS`; in `scheduler/loop.sh`, the pause of a running session for a no-throttle unit, the pause record (`paused`, `paused.last`), the hold a paused unit has on every other start, the resume of a paused session, their status-log lines and their lines in the header comment; in `README.md`, the no-throttle rows of the "When to step in" table and of the Tuning table.
**Resolves:** #333

## Purpose
After this node an issue the owner labels `noodlebot-priority-no-throttle` (T07) ships even when every slot is taken. When
such an issue's node would start but `SCHED_MAX` or the machine budget (S13) is full, the loop pauses its own youngest
running session that is not a no-throttle unit's and gives that slot to the node. A no-throttle triage, PR update or
feedback unit keeps T07's behaviour: it pauses nothing. The paused session keeps its worktree, branch, commits
and state exactly as they were, uses none of its unit's starts, and is resumed in its own conversation
(`--resume <session id>` on its own profile) ahead of every other start once a slot is free and the throttle is open. A loop
pauses only its own sessions, never another repository's (the owner's answer on issue #333); plain `noodlebot-priority`
never pauses anything.

## Tests
- `scheduler/preempt.test.sh` (new): `preempt.py pick` from scratch state folders (a `session.pid` with a set mtime, a
  `paused.last`) and a scratch `usage.json`, with a fixed `--now`; every case offline and without processes.
- `scheduler/loop-t09*.test.sh` (new; split under `TEST_FILE_BUDGET`): end-to-end loop runs reusing T05's loop fixture
  (`scheduler/testdata/lib/loop-t05.sh`, `loop-t05-gh.py`) with the throttle open, a fake session that writes a session id
  (the harness's start event) and waits for its end file, and a fake that records each `claude` start's arguments and
  prompt; a fixture of its own goes in `scheduler/testdata/lib/loop-t09*`. Scratch paths sit under a folder named `T09`.
  These cases are end to end because what they check exists only in a running loop: live session processes and the signal
  that stops one, the loop's count against `SCHED_MAX` and the machine budget, the mapping of each running session to its
  home issue's level, and the order of the starts and the resume within ticks. The choice of the session (youngest, the
  no-thrash window) is the unit test's.
- `scheduler/readme-t09.test.sh` (new): the README's two no-throttle rows, as `readme-t06.test.sh` reads the Tuning table.
- The existing priority, budget and queue tests, unchanged: `scheduler/loop-t05*.test.sh`, `scheduler/loop-t07*.test.sh`,
  `scheduler/loop-s13*.test.sh` and `scheduler/turn*.test.sh`, at the node's base and at its head. They run no plain session
  next to a waiting no-throttle unit under a full `SCHED_MAX` or machine budget, so no pause happens in them.

## Changes
1. **The choice (`preempt.py pick`).** `preempt.py pick --state-root DIR [--now EPOCH]` reads the candidates on stdin, one
   per line: a unit's state folder and the session's profile, separated by a tab. It prints the state folder of the session
   to pause, or nothing, and exits 0 (1 only on an error). The youngest candidate is the one whose `session.pid` has the
   latest mtime (its latest start or resume); a tie goes to the later folder path. A candidate was paused in the current
   window when its `paused.last` holds an epoch P and either the `five_hour` window of its profile's entry under `profiles`
   in `DIR/usage.json` has a `resetsAt` R later than now and P is after R − 18000, or there is no such reading and P is
   less than 18000 s before now. Of the candidates not paused in the current window it prints the youngest. When every
   candidate was paused in the current window it prints the only candidate if there is exactly one, and nothing if there
   are several. *T09-AC-1.*
2. **The pause (`loop.sh`).** In a tick, a node whose home issue (U01) is at the no-throttle level and that T07's rules
   would start now (the throttle open, or held for a soft reason only; in scope, under a valid policy) but that is held only
   by `SCHED_MAX` (the loop's running sessions reach it) or by the machine budget (`turn.py took` exits 3, or `ask` gives no
   turn while `turn.py count` is exactly at the budget, n equal to N: above it, other loops' sessions hold the slots and one
   pause frees none) makes the loop look for a session to pause. A triage, PR update or feedback unit of a no-throttle
   issue never leads to a pause: it keeps T07's behaviour, unchanged. The candidates are the loop's own running sessions (a live `session.pid` under its `node/`, `issue/`, `pr/` or
   `adopt/` folders) whose unit's home issue is not at the no-throttle level, that are not idle by the usage limit (S06's
   check), whose log has a session id, whose harness has the `resume` capability and whose recorded profile is one the loop
   may resume under (as `resume_idle` requires). `preempt.py pick` chooses one. With none, nothing is paused and the unit
   waits with T07's line, as before. Otherwise the loop stops that session as S06 stops an idle one (its `claude` process
   gets SIGTERM so that `run-session.sh` writes `session.rc`, then the rest of its process group goes), removes it from
   its running sessions and its `session.pid`, and without running `ended` writes:
   - `stopped`: one line, the UTC time and `paused for <unit>`;
   - `paused`: the unit it was paused for, the time (epoch) and the session id; it stays until the session is resumed;
   - `paused.last`: the time (epoch) of this pause; it stays after the resume, for the no-thrash window.

   Nothing else changes: no start is counted or given back, no leftover patch is written, the worktree, the branch and its
   commits, the brief and the unit's other state files are untouched, and the session's capacity claim (T06) is left as
   `resume_idle` leaves it. The status log has one line: `session <name> paused for no-throttle <unit> (<what was full>)`,
   where what was full is `SCHED_MAX (N) sessions are running` or the machine budget's text. The unit then takes its
   start with `turn.py took` (no queue turn, no start gap), as T07's no-throttle start does, whether the throttle holds or
   not, with T07's start line under a soft hold. At most one session is paused in a tick. A session that survives the
   stop is noted, as `resume_idle` notes it, and nothing more is paused or started for the unit that tick. The pause needs
   the start queue (`SCHED_RAMP=1`), as T07's priority does: with `SCHED_RAMP=0` no unit is at the no-throttle level, so
   nothing is paused. *T09-AC-2, T09-AC-4, T09-AC-5.*
3. **A paused unit is held (`loop.sh`).** While a unit's `paused` record exists the loop treats the unit as one with a
   running session for every other start: no fresh start, no S04 restart and leftover step, no triage, update or feedback
   start, and no `ended` line, `FAILED` or `rc` record for the stopped process. The record lives in the state folder, so a
   loop restarted while a session is paused resumes it by change 4. *T09-AC-2, T09-AC-3.*
4. **The resume (`loop.sh`, `scheduler/pause-resume.md`).** Each tick, before any other start of the loop but after any of
   its no-throttle units waiting to start, a paused session is resumed when the throttle is open, no policy hold applies,
   its unit is in scope, `SCHED_MAX` has room and `turn.py took` grants it a slot; paused sessions resume oldest pause first. The loop resumes it as `resume_idle` does: `run-session.sh` in its resume
   mode in the same worktree and state folder, `claude -p "<prompt>" --resume <the session id from its log>` under its own
   profile (`SCHED_PROFILE` set to it when the loop has profiles) and role, the output appended to the same
   `session.jsonl` and the new pid in `session.pid`. The prompt is `scheduler/pause-resume.md` with the unit it was paused
   for and the time: the loop paused it to give its slot to that no-throttle unit; its background agents, background
   commands and Monitors were stopped; it should check what they left (files, commits, CI runs), re-dispatch only what it
   still needs and carry on with its task. Its `starts` is unchanged, no leftover step runs, and `paused` is removed. The
   status log has one line: `resuming session <name> (pid <p>) paused for <unit>; start not counted`. A resumed process that
   writes no start is handled as S06's failed resume is (a limit exit, its start given back). *T09-AC-3.*
5. **The README and the header comment.** The "When to step in" table's no-throttle row and the Tuning table's
   `noodlebot-priority-no-throttle` row say that when `SCHED_MAX` or the machine budget is full, the label's unit takes
   the slot of the loop's youngest running session that is not a no-throttle unit's: that session is paused, keeps its
   work and is resumed with its conversation once a slot is free; only the loop's own sessions are paused, and
   `noodlebot-priority` never pauses one. `loop.sh`'s header comment (T07's no-throttle lines) says the same. *T09-AC-6.*

## Gate
- **T09-AC-1** — `preempt.py pick` prints the candidate whose `session.pid` is youngest, the later path on a tie; skips a candidate paused in the current window (its `paused.last` after the profile's 5-hour `resetsAt` minus 5 hours, or with no reading for the profile within 5 hours of now) when another candidate is not; prints a candidate paused in the window when it is the only one; prints a candidate whose last pause was in an earlier window (before `resetsAt` minus 5 hours, or more than 5 hours ago with no reading); prints nothing when several candidates were all paused in the window and nothing for no candidate, exiting 0 in each case. *Verify:* `sh scheduler/preempt.test.sh`.
- **T09-AC-2** — With `SCHED_MAX=2` and the throttle open, while plain nodes A01 and B01 run (B01 started after A01) and plain node C01 waits, a node whose issue the owner labels `noodlebot-priority-no-throttle` becomes ready: within 2 ticks B01's session processes are gone, `node/B01/stopped` holds one line ending in `paused for <ID>`, `node/B01/paused` names the node, B01's `starts` is unchanged, its worktree's HEAD, branch, `git status --porcelain` and a file its session wrote are as they were before the pause, there is no leftover patch, no `FAILED` and no `session B01 ended` line, A01 still runs, the no-throttle node's session starts, C01 has not started, and the status log has exactly one `session B01 paused for no-throttle <ID>` line. *Verify:* `sh scheduler/loop-t09*.test.sh`.
- **T09-AC-3** — In the same run, while the no-throttle node runs B01 gets no session and C01 does not start; within 2 ticks after the no-throttle node's session ends, a `claude` process starts in B01's worktree with `--resume <B01's session id>` and a prompt naming the no-throttle node and saying its background work was stopped, its output is appended to B01's `session.jsonl`, B01's `starts` is still what it was before the pause, `node/B01/paused` is gone, the status log has one `resuming session B01 (pid …) paused for <ID>; start not counted` line, and C01 starts only after that line. *Verify:* `sh scheduler/loop-t09*.test.sh`.
- **T09-AC-4** — With `SCHED_MAX=2` and the throttle open, while two nodes of `noodlebot-priority-no-throttle` issues run, a third such node becomes ready: within 3 ticks no session is stopped, no `paused` record or `paused for` line exists, the third node does not start, and the status log has its T07 waiting line `<ID>: priority start waits: SCHED_MAX (2) sessions are running` once. *Verify:* `sh scheduler/loop-t09*.test.sh`.
- **T09-AC-5** — With `SCHED_MACHINE_MAX=2`, no `SCHED_MAX` and the throttle open, while plain nodes A01 and B01 run (B01 younger), two nodes of `noodlebot-priority-no-throttle` issues become ready at once: B01 is paused and the first no-throttle node in `priority.json`'s order starts; in a later tick A01 is paused and the second starts; no tick has more than one `paused for no-throttle` line, and at no sample do more than 2 sessions of the runtime root run. *Verify:* `sh scheduler/loop-t09*.test.sh`.
- **T09-AC-6** — The README's "When to step in" row and Tuning row for `noodlebot-priority-no-throttle` each say that with `SCHED_MAX` or the machine budget full the unit takes the slot of the loop's youngest session that is not a no-throttle unit's, which is paused and resumed later; the Tuning row no longer says it never passes `SCHED_MAX` or the machine budget; `loop.sh`'s header comment names the pause. *Verify:* `sh scheduler/readme-t09.test.sh` and `grep -n 'paused for' scheduler/loop.sh` prints a line of the header comment.
- **T09-AC-7** — The existing priority, budget and queue tests keep their results: every `PASS:` line of `scheduler/loop-t05*.test.sh`, `scheduler/loop-t07*.test.sh`, `scheduler/loop-s13*.test.sh` and `scheduler/turn*.test.sh` at the node's base is at its head, and none fails. *Verify:* those files, run at the base and the head.

## Risks
- A pause stops a session mid-work: its background agents, commands and CI waits are killed, as S06's resume kills them.
  Whether the resumed session finds what they left is session behaviour the test with fakes cannot show; the prompt tells
  it to look.
- The slot a pause frees under the machine budget can be taken by another repository's loop before `turn.py took` runs;
  the no-throttle unit then waits with T07's line and the paused session stays paused until a slot is free after it. A
  loop with no session of its own to pause never frees a machine slot (the owner's answer: no cross-loop pause).
- The no-thrash rule is literal: when several candidates were all paused in the current window, nothing is paused and the
  no-throttle unit waits for a slot.
- Several no-throttle issues at once can pause every plain session of the loop for hours, and each spends the 5-hour
  window as T07's no-throttle starts do.
- The status issue and `status.sh` show a paused unit as not running; only the status log and its `paused` record say it
  is paused.
- A failed resume falls back to S06's path (a limit exit, its start given back, the usual restart); this path is not
  tested here apart from S06's own cases. A loop restarted while a session is paused is not tested either.
- A paused session's capacity claim (T06) stays held across the pause, as across S06's resume; with a per-profile
  concurrency limit the no-throttle start may still be refused on that profile and wait.

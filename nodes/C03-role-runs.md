# C03 — role-runs

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | C02, R01 | C04, C06 | M |

**Owns:** `scheduler/role_runs.py` (new), `scheduler/role_runs.test.sh` (new), `scheduler/run-session-c03.test.sh` (new) and their lines in the `Makefile`'s `TESTS`, the fixtures `scheduler/testdata/role-runs/` (new); in `plugin/skills/node/SKILL.md`, the role-run record (a new paragraph of step 1 or a section of its own, and the sentences that point to it from the RED, GREEN, review, fresh review, resolution review and feedback steps); in `plugin/skills/triage/SKILL.md`, the role-run record of §4's resolution review; in `scheduler/run-session.sh`, the fill of the record after the record stage has ended and its line in the header comment.
**Resolves:** #296

## Purpose
After this node every role run of a node build leaves a record of what ran and how it ended: which slice and attempt,
the model and effort asked and the model that actually ran, its tokens, list-price cost and wall time, and its outcome.
Each slice records which attempt passed or that it stopped, and the node whether it opened its PR or stopped. Today a
node's records say this only in prose, if at all: a scan of 119 node records found 63 that mention a second or later
implementer attempt, a retry rate nobody measures. The skill writes what only the orchestrator knows (role, slice,
attempt, outcome); a deterministic script fills in what only the harness knows (C02's dispatches) when the session
ends, and keeps every filled line in one ledger per repository for the stats (C04).

## Tests
- `scheduler/role_runs.test.sh` (new): `role_runs.py fill` on fixture worktrees (`scheduler/testdata/role-runs/`) with
  the fake harness (`SCHED_HARNESS=fake`) giving the dispatches, every case offline (a usage-limit exit and its resume
  among them: two fills of one session, a run line added between them); and the wording of both skills'
  role-run record, checked line by line as the other skill-text tests are (prototype each check against a mutant of the
  wording before RED, so a removed clause fails it).
- `scheduler/run-session-c03.test.sh` (new): `run-session.sh` with the fake harness, a worktree holding a role-run
  file and a state directory under a scratch runtime root, as `scheduler/run-session*.test.sh` do; the failing and the
  hanging fill are stand-ins set by `SCHED_FILL_CMD`, under `SCHED_FILL_TIMEOUT=2`.
- The existing `scheduler/run-session*.test.sh`, `scheduler/harness*.test.sh` and `scheduler/agnostic.test.sh`,
  unchanged, at the node's base and head.

## Changes
1. **The record (node skill).** The orchestrator gives every role dispatch a label unique in the session,
   `<ID> s<slice> <role> a<attempt>` (a fresh review `<ID> fresh review <n>`, a resolution review
   `<ID> resolution review <n>`), and once it has judged the run, appends one JSON line to
   `out/node/<ID>/role-runs.jsonl`: `{"kind": "run", "node", "slice", "role", "attempt", "review" (reviewers: `slice`,
   `fresh` or `resolution`), "label", "model_asked" (the agent definition's model, or the override it set),
   "effort_asked" (the definition's or the override's effort, `null` with neither), "outcome", "findings"}`. Outcomes:
   a tester `red_ok` or `red_invalid`; an implementer `green` (its handoff passed the GREEN checks and the slice review
   approved), `gate_failed` (a GREEN check failed), `review_rejected` (the slice review's `request_changes`, with its
   finding count in `findings`) or `abandoned` (no result was judged: its handoff was `blocked`, a resumed session
   finds a dispatch it made without an outcome, or its slice review ended in `test_spec_conflict`); a reviewer `approve`, `request_changes` (with `findings`) or
   `test_spec_conflict`. A reviewer's `attempt` is the implementer attempt it reviewed. Attempts count from 1 per slice
   and role; attempt 4 is the strongest-model attempt. When a slice ends it appends
   `{"kind": "slice", "node", "slice", "outcome": "passed", "passed_at": <attempt>}` or `"outcome": "stopped"` (the
   retry budget spent or a question asked); when the build ends, `{"kind": "node", "node", "outcome": "pr_opened", "pr":
   <N>}` or `"outcome": "stopped"`. The feedback procedure, which runs in the node's own worktree, records its
   dispatches the same way in the same file, continuing its slice and attempt numbers (a file that is not there starts
   at 1; a feedback fix that goes through a new tester is a new slice, numbered after the highest the file holds). An update run (`--update`) works in `worktrees/<name>/pr-<N>`, where the build's file is absent (`out/` is not
   in git): it records its resolution reviews the same way in a new `out/node/<ID>/role-runs.jsonl` of that worktree,
   with `slice` and `attempt` `null`; the fill puts them in the ledger (change 4), and only the ledger keeps them (the
   archive holds the build's worktree only). The skill names no harness: the label is "the description the dispatch
   gives". *AC-1, AC-7.*
2. **The record (triage skill).** §4's resolution review appends the same reviewer line to
   `out/triage/pr-<N>/role-runs.jsonl` (`node` `null`, `pr` the PR's number, `label` the dispatch's description,
   `pr-<N> resolution review <n>`); the session appends it, not the reviewer. *AC-7.*
3. **The fill (`scheduler/role_runs.py`, new).** `role_runs.py fill <worktree> <state-dir> --repo <owner/name>` reads
   every `<worktree>/out/*/*/role-runs.jsonl`, takes the session's dispatches from `harness.py dispatches <state-dir>`,
   and gives each run line not yet filled (no `session` key) the dispatch with the same label (the first one not yet
   taken, in order): `repo`, `session` (the session id of the last `start` event in `harness.py events <state-dir>`,
   which a resume keeps; C02's dispatches carry none), `dispatch` (the dispatch's `id`), `model`, `models`, the four
   token counts, `cost_usd`, `started` and `wall_s`. A dispatch is taken when a filled line of the out file or the
   ledger holds its id, an `unrecorded` line excepted. A line with no matching dispatch gets those keys as `null`
   (unknown, never 0) and `"matched": false`. A dispatch that no line names gets a line of its own in the ledger,
   `"outcome": "unrecorded"`, with its role taken from its agent's name (tester, implementer or reviewer, else `null`).
   An `unrecorded` line holds its dispatch only until a run line names it: after a usage-limit exit, the dispatch still
   running had no line and was filled as `unrecorded`; the resumed orchestrator records it (`abandoned`, or its judged
   outcome), and the next fill gives that run line the dispatch and puts it in the ledger in place of the `unrecorded`
   line (change 4). A slice line gets `cost_usd`, the sum over the run lines of its
   slice (every role and attempt), `null` when any of them is unknown, and `runs_unknown`, their count; the fill stamps
   `repo` and `session` on each slice and node line it fills, and a stamped line is left unchanged by a later fill of
   another session. A dispatch's role is the part of its agent's name after the last `:` or `-`, when that is `tester`,
   `implementer` or `reviewer` (a repository's own agents included), else `null`. The file is
   written to a new file and renamed over the old one. Standard library only. *AC-2, AC-3, AC-4, AC-5.*
4. **The ledger.** The fill appends each filled line to the repository's ledger `role-runs.jsonl` in the repository's
   state folder (two levels above `<state-dir>`) once: a line whose `session` and `label` (or, for slice and node
   lines, `session`, `kind`, `node` and `slice`) are already there is not appended again, so a resumed session's second
   fill adds nothing twice; the one exception is a run line with the session and label of an `unrecorded` line, which
   replaces that line where it stands (the ledger written to a new file and renamed). The ledger is changed under a
   lock. The node's archive keeps the build's filled `out/node/<ID>/role-runs.jsonl`, as it keeps the rest of
   `out/node/<ID>/`. *AC-4, AC-5, AC-8.*
5. **When it runs (`run-session.sh`).** After the record stage has ended and before `session.rc` is written,
   `run-session.sh` runs the fill for its worktree and state directory with the loop's repository, under a timeout.
   Two settings, like the script's other `SCHED_*` ones: `SCHED_FILL_CMD`, the fill command, run with
   `<worktree> <state-dir> --repo <owner/name>` appended (default `python3 -I <scheduler>/role_runs.py fill`), which a
   test sets to a stand-in that fails or sleeps; and `SCHED_FILL_TIMEOUT`, the timeout in whole seconds (default 60; an
   empty or non-numeric value gives the default). A failure or a timeout is one stderr line; the session's exit code
   and `session.rc` are unchanged, and a worktree without a role-run file is no failure. *AC-6.*

## Gate
- **C03-AC-1** — A fixture worktree whose slice passes at implementer attempt 2 (a tester `red_ok`, an implementer `review_rejected` with 3 findings, a reviewer `request_changes`, an implementer `green`, a reviewer `approve`, then the slice line `passed_at: 2`) and the matching fake dispatches fill to two implementer lines (`review_rejected`, then `green`), a reviewer line after each, and the slice line `"outcome": "passed", "passed_at": 2`, each run line with the repository, session, model, tokens, cost and wall time of its dispatch. *Verify:* `sh scheduler/role_runs.test.sh`.
- **C03-AC-2** — A fixture whose attempt 4 dispatch set the strongest model as an override records `model_asked` that override and `model` the model ID the dispatch actually ran, not the agent definition's model; attempts 1–3 record the definition's model asked and the model they ran. *Verify:* `sh scheduler/role_runs.test.sh`.
- **C03-AC-3** — A run line whose dispatch has an unknown token count is filled with that count and `cost_usd` `null`, never 0, and its slice's `cost_usd` is `null` with `runs_unknown` 1; a run line with no matching dispatch has `"matched": false` and `null` model, tokens and cost; a dispatch no line names becomes an `unrecorded` line with its role. *Verify:* `sh scheduler/role_runs.test.sh`.
- **C03-AC-4** — A slice line's `cost_usd` is the sum of its tester, implementer and reviewer lines' costs (the fixture's expected number), and lines already filled by an earlier session are left unchanged by a later fill, even when a later dispatch has the same label. *Verify:* `sh scheduler/role_runs.test.sh`.
- **C03-AC-5** — Running the fill twice on the same session (a resume) leaves each line in the ledger once and the out file identical to the first fill's; two fills of different sessions of one repository both land in its ledger, under the repository's state folder. *Verify:* `sh scheduler/role_runs.test.sh`.
- **C03-AC-6** — `run-session.sh` with the fake harness and the default fill fills the worktree's role-run file and the ledger before `session.rc` appears; with `SCHED_FILL_TIMEOUT=2` and `SCHED_FILL_CMD` a stand-in that fails, and one that sleeps past the timeout, `session.rc` holds the session's own exit code, stderr has one line about the fill, and the run ends within the timeout plus 10 s; a worktree with no role-run file leaves no ledger and no stderr line; the file stays within its 30 s budget. *Verify:* `sh scheduler/run-session-c03.test.sh`.
- **C03-AC-7** — `plugin/skills/node/SKILL.md` states the record of change 1: the label form, each kind of line and its keys, every outcome of each role with its meaning, the attempt numbering with attempt 4 as the strongest-model attempt, the slice and node lines, that feedback dispatches are recorded the same way in the same file, and that an update run records its resolution reviews in a new file of its own worktree with `slice` and `attempt` `null`; `plugin/skills/triage/SKILL.md` states the resolution review's line of change 2; each check fails on a mutant with that clause removed; `scheduler/agnostic.test.sh` passes. *Verify:* `sh scheduler/role_runs.test.sh`, `sh scheduler/agnostic.test.sh`.
- **C03-AC-8** — A fill while a dispatch has no run line (a usage-limit exit) puts an `unrecorded` line for it in the ledger; after the resume, a fill of the same session whose out file now has a run line with that label (`abandoned`) fills that line from the dispatch (no `"matched": false`; the dispatch's model, tokens and cost), and the ledger holds that run line where the `unrecorded` line stood, the dispatch once and no `unrecorded` line for it. *Verify:* `sh scheduler/role_runs.test.sh`.

## Risks
- The record depends on the orchestrator following the skill: a dispatch it forgets is still counted (`unrecorded`,
  with its cost), but its outcome is lost, and a mislabelled dispatch is unmatched. The stats (C04) count both so the
  gap shows.
- The adopt skill's resolution reviews are not recorded: the issue names node, triage and feedback runs only.
- A session killed before `run-session.sh` reaches the fill (the machine restarts) leaves its lines unfilled; the next
  session of the unit fills only its own dispatches, so those lines stay `matched: false`.
- Pre-existing records (before this node) have no role-run file; the stats start from this node's merge.

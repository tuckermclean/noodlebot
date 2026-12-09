# G17 — spec-pr-update-gate

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | G01, G03, G13, A07 | none | M |

**Owns:** `scheduler/spec_update.py` (new: whether a bot spec PR that needs an update gets one: its holds and the
approval at its head), `scheduler/spec_update.test.sh` (new), the fixtures `scheduler/testdata/g17/` (new),
`scheduler/loop-g17.test.sh` (new) and the helper `scheduler/testdata/lib/loop-g17.sh` it may add (this node's only),
`plugin/skills/triage/skill-g17.test.sh` (new), and their lines in the `Makefile`'s `TESTS`; in `scheduler/loop.sh`, in
`next_update`, the spec-PR hold taken when `~/.config/noodlebot/spec-update-approved` exists (running `spec_update.py`
for each spec PR that needs an update), and its lines in the header comment and in `next_update`'s comment; in
`plugin/skills/triage/SKILL.md`, the opening of section 4 (when the loop runs an update) and the merge of main at the
start of section 5 (the feedback run); in `plugin/skills/adopt/SKILL.md` section 9, the same two points for
`--update <N>` and `--feedback <N>`.
**Resolves:** #329

## Purpose
After this node a spec PR is updated from main only when it is about to merge. With the file
`~/.config/noodlebot/spec-update-approved`, a bot spec PR that conflicts with main or has an ID clash gets an update
session only when it is approved at its current head and has nothing outstanding. Approved at its head means an
`APPROVED` review whose commit is the PR's head, by the owner or by the reviewer App (the login in
`~/.config/noodlebot/reviewer-login`), with no later `CHANGES_REQUESTED` review at that head from either. Nothing
outstanding means no pending `FEEDBACK.md`, no new feedback and no `QUESTION.md`, answered or not. A spec PR with
feedback gets only its feedback session, and that session merges main itself as its first step, as an update would:
it renumbers any clashing ID, reruns the checker and sends a conflicted merge through the resolution review. A spec PR
that is neither approved nor has feedback gets no session. Node PRs keep their update rule. Without the file the loop
starts spec-PR updates by G01's rule.

## Tests
- `scheduler/spec_update.test.sh` (new), unit cases of `spec_update.py` over fixtures in a scratch state folder and a
  fake forge serving each PR's reviews (as `scheduler/feedback-g13.test.sh` serves them):
  - An `APPROVED` review at the given head by the owner gives `update`; one by the reviewer login (a bot) gives
    `update` too.
  - An `APPROVED` review at an older head, one by another user or another bot, or none at all gives a hold.
  - An `APPROVED` review at the head followed by a `CHANGES_REQUESTED` review at that head, from the owner or the
    reviewer, gives a hold. A `CHANGES_REQUESTED` review at the head before the approval does not.
  - Without `--reviewer`, the reviewer's approval gives a hold.
  - With an approval at the head, a pending `pr/<N>/FEEDBACK.md`, the `--feedback` flag (new feedback this tick) or a
    `pr/<N>/QUESTION.md`, with or without `ANSWER.md`, each gives a hold that names its reason.
  - A failing review read prints nothing on stdout and exits non-zero.
- `scheduler/loop-g17.test.sh` (new), one end-to-end case with fakes, `spec-update-approved` and `reviewer-login` in
  the fake home, and three CONFLICTING bot spec PRs: the one with an owner `CHANGES_REQUESTED` review not yet acted on
  gets one feedback session (`--feedback`) and no update session; the one approved at its head with no feedback gets
  one update session; the one with neither gets no session. It runs under the 30 s file budget.
- `plugin/skills/triage/skill-g17.test.sh` (new), a text check: section 5 of the triage skill and the `--feedback`
  mode of the adopt skill's section 9 begin with merging the default branch as the update mode does (the merge commit,
  the renumbering, the checker, the resolution review of a conflicted merge, and the abort and question when a
  conflict needs a judgment); section 4 of the triage skill and the adopt skill's `--update` mode say when the loop
  runs an update.
- The existing `scheduler/loop-g01*.test.sh`, `scheduler/loop-g03*.test.sh` and `scheduler/loop-a07*.test.sh` pass
  unchanged: their fake home has no `spec-update-approved`.

## Changes
1. **`spec_update.py`.** `spec_update.py --repo OWNER/NAME --state DIR --owner LOGIN [--reviewer LOGIN] [--feedback]
   check N HEAD` prints `update` when bot spec PR N may be updated, or `hold <reason>` (`feedback`, `question`, `not
   approved`). It holds first on `DIR/pr/N/FEEDBACK.md`, on `--feedback` and on `DIR/pr/N/QUESTION.md` (with or
   without `ANSWER.md`), without reading the forge. Then it reads the PR's reviews through `forge.py` (`pr reviews`,
   every page). The PR is approved when its newest `APPROVED` review whose commit is `HEAD`, by the owner (`LOGIN`,
   not a bot) or the reviewer (`--reviewer`, exactly that login and a bot, as G13 matches it), has no
   `CHANGES_REQUESTED` review by either at `HEAD` submitted after it. A failed read prints nothing, logs one line on
   stderr and exits 1. *G17-AC-1, G17-AC-2.*
2. **The loop's hold.** When `~/.config/noodlebot/spec-update-approved` exists (read each tick), `next_update` runs
   `spec_update.py check` for each bot spec PR that needs an update and is not held by its `done` record, passing
   `--feedback` when the PR has new feedback not yet handed over (`fbcarry`) and `--reviewer` with the first line of
   `~/.config/noodlebot/reviewer-login` when that file exists. Only `update` lists the PR; its stderr goes to
   `report.log`. Without the file `next_update` is unchanged. The feedback step is unchanged: a held spec PR with
   feedback gets its feedback session there, in the triage slot. Node PRs are not passed to `spec_update.py`.
   *G17-AC-3.*
3. **The feedback run merges main.** Section 5 of the triage skill begins with a step 0: merge `origin/main` into the
   branch as section 4 steps 1 to 4 do (a merge commit, keeping both sides where no judgment is needed, renumbering
   a clashing new ID, the checker until PROBLEMS 0, and the resolution review of a conflicted merge before any push),
   then apply the feedback. A conflict that needs a judgment, or a second rejection by the resolution review, drops
   the merge (`git merge --abort`, or `git reset --hard origin/<branch>`), goes to QUESTION.md with the conflicting
   files, and the feedback is applied without the merge. Section 4 says that the loop may run an update only for a PR
   that is approved at its head with nothing outstanding. The adopt skill's section 9 says the same for its
   `--feedback` and `--update` modes, with its own checks. *G17-AC-4.*

## Gate
- **G17-AC-1** — `spec_update.py check` prints `update` for an `APPROVED` review at the head by the owner, or by the reviewer login when `--reviewer` names it, and a hold for an approval at an older head, by anyone else, followed by a `CHANGES_REQUESTED` review at that head from the owner or the reviewer, or missing. *Verify:* `sh scheduler/spec_update.test.sh`.
- **G17-AC-2** — With an approval at the head, a pending `FEEDBACK.md`, `--feedback` or a `QUESTION.md` (answered or not) gives a hold naming its reason, and a failed review read prints nothing and exits non-zero. *Verify:* `sh scheduler/spec_update.test.sh`.
- **G17-AC-3** — End to end with fakes and `spec-update-approved`, of three CONFLICTING bot spec PRs the one with an outstanding owner `CHANGES_REQUESTED` review gets one feedback session and no update session, the one approved at its head with no feedback gets one update session, and the one with neither gets no session; without the file the frozen spec-PR update tests pass unchanged. *Verify:* `sh scheduler/loop-g17.test.sh && sh scheduler/loop-g01.test.sh && sh scheduler/loop-g03-update.test.sh`.
- **G17-AC-4** — The triage skill's section 5 and the adopt skill's `--feedback` mode begin by merging the default branch as the update mode does (merge commit, renumbering, checker, resolution review), dropping the merge and asking when a conflict needs a judgment, and the update modes say the loop runs them only for an approved PR with nothing outstanding. *Verify:* `sh plugin/skills/triage/skill-g17.test.sh`.

## Risks
- The approval lapses when the head moves. A feedback run or an update that pushes a merge of main moves the head, so
  a PR that conflicts again afterwards needs a new approval before the next update runs. Until then it waits.
- With the file, a conflicting spec PR with no approval and no feedback waits for the owner, and the morning report
  does not say why yet. The owner's approval or comment starts the next session.
- An answered `QUESTION.md` with no `FEEDBACK.md` holds the update and starts no feedback session. The owner's next
  comment on the PR starts one. G16 (issue #325) carries the answer's text into the feedback prompt.
- Each tick reads the reviews of every bot spec PR that needs an update and has no other hold: one forge call per such
  PR. There are few, and a failed read only skips that PR for the tick.
- A feedback run on a conflicting PR now does an update's work too, so it runs longer and may dispatch a resolution
  reviewer. It replaces the separate update session and its own reviewer.
- The file is the owner's setup step. Without it nothing changes.

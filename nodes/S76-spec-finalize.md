# S76 — spec-finalize

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | G01, G03, G05, A07 | S77 | M |

**Owns:** `plugin/skills/triage/finalize.py` (new), `plugin/skills/triage/finalize.test.sh` and `plugin/skills/triage/finalize-skill.test.sh` (new), their fixtures and `Makefile` `TESTS` entries; in `plugin/skills/triage/nodes.py`, counting reserved IDs; the finalization steps of `plugin/skills/triage/SKILL.md` (sections 3 to 5) and of `plugin/skills/adopt/SKILL.md`; what the triage, update, feedback and adoption session templates under `scheduler/` say about finalization.
**Resolves:** #545

## Purpose

Spec changes drafted at the same time are finalized one at a time per repository, by one deterministic command. It checks a draft against the latest `main`, the open spec PRs and the reservations of other drafts, reserves its IDs before anything is published, and publishes only what it checked. Drafting, model calls, CI, questions and PR review stay outside the lock.

## Tests

- `plugin/skills/triage/finalize.test.sh` runs the command on scratch repositories with a fake forge and no network. Two real processes are held at synchronization points: both read the same next free ID before either reserves, one holds the lock while the other asks, one is killed, and a forge call blocks during publication. Cases also cover each refusal, renumbering, overlapping amendments, and merging two published branches in both orders.
- `plugin/skills/triage/finalize-skill.test.sh` asserts the operative sentences of the two skills and the templates. It asks for no mutation sweep.
- `plugin/skills/triage/nodes.test.sh` stays unchanged and passes.

## Changes

1. **The records.** The lock, one reservation per unit and the refusal log live in `noodlebot/finalize/` under the git common directory of the clone. Every worktree of that clone shares it, and a triage session of either harness can write it. A unit is an issue, a PR or an adoption step. A record holds the unit, the branch, the validated head, the new node IDs and names, the new AC IDs on existing nodes, the time, and the PR once there is one. Records are written to a temporary file and renamed. *S76-AC-1, S76-AC-5.*
2. **`nodes.py` counts reservations** in its `next free:` line and its clash report, as it counts open spec PRs. A record it cannot read makes the IDs unknown. *S76-AC-1.*
3. **`finalize.py reserve --unit <unit>`**, run in the draft's worktree with the draft committed. Under the lock it fetches, reads `origin/main`, the open spec PRs and the records, renumbers the draft's collisions as one new commit, validates the draft merged with `origin/main`, writes the record and releases the lock. It does not merge `main` into the branch: a draft that conflicts is refused, and the session merges outside the lock and asks again. `--state <folder>`, which the session templates pass with the repository's state folder, lets it see running node sessions. Every git and forge call under the lock has a time limit. *S76-AC-1, S76-AC-2, S76-AC-3, S76-AC-4.*
4. **`finalize.py publish`** takes the unit, the title and the body file. It holds no lock while it pushes or calls the forge. It creates the PR, or updates the one the branch already has. With `--require-label`, which the unattended triage template passes, it also refuses an issue that no longer carries `noodlebot`. *S76-AC-6.*
5. **`finalize.py drop --unit <unit>`** removes an unpublished record. Each `reserve` removes the records whose PR is merged or closed. *S76-AC-5.*
6. **Skills and templates.** A new spec PR, an update, a feedback change and every adoption step reserve, then publish. The session writes commit text and the PR body with the IDs that `reserve` printed. It asks the owner only after `reserve` has returned, never while it runs. *S76-AC-8.*

## Gate

- **S76-AC-1** — Two drafts that both add the same new ID and ask to reserve at the same moment are never both inside the locked step; one keeps the ID, the other gets the next free one, both pass `check-regime.py`, and while either record exists `nodes.py` counts its IDs as taken. *Verify:* `sh plugin/skills/triage/finalize.test.sh`.
- **S76-AC-2** — Renumbering a taken ID changes the spec's file name, its graph entry, deps and group listing, its AC IDs, the header cells and every other reference that is the draft's own, leaves every reference to the other node of that ID unchanged, renumbers new AC IDs that an existing node has already given away, is one new commit, and prints each old and new ID. *Verify:* `sh plugin/skills/triage/finalize.test.sh`.
- **S76-AC-3** — `reserve` refuses, writes no record, publishes nothing, keeps the branch and logs the reason when the draft conflicts with fresh `origin/main`, the merged result has checker problems or a path outside the spec files, an amended node has since merged, become imported or pinned, got an open node PR or a running session, or the open PRs or a PR's graph cannot be read. *Verify:* `sh plugin/skills/triage/finalize.test.sh`.
- **S76-AC-4** — When the draft amends a node that an open spec PR or another unit's record also amends, `reserve` names that node and the other PR or unit and gives the draft's new criteria numbers after theirs; the skill has the session read the other change, keep both where both can hold, and otherwise write `QUESTION.md` and publish nothing. *Verify:* `sh plugin/skills/triage/finalize.test.sh` and `sh plugin/skills/triage/finalize-skill.test.sh`.
- **S76-AC-5** — A `reserve` or `publish` killed while it holds the lock, after writing the record, or after the push and before the PR exists leaves no lock held; the same unit's next run gets the same IDs and ends with exactly one PR, and no other unit gets those IDs meanwhile. *Verify:* `sh plugin/skills/triage/finalize.test.sh`.
- **S76-AC-6** — `publish` pushes only the head that `reserve` validated, never by force, updates the branch's open PR instead of opening a second, refuses when the unit's issue is closed, when an open `spec/triage-<N>-*` PR for the issue is on another branch, or, with `--require-label`, when the label is gone, and while its push or forge call blocks, another unit's `reserve` still completes. *Verify:* `sh plugin/skills/triage/finalize.test.sh`.
- **S76-AC-7** — Take two published drafts that each add a node and change the same graph and header rows: merged into `main` one after the other, in either order, keeping both sides, the checker reports PROBLEMS 0, neither node is renumbered, and each spec keeps its own `Resolves:` line. *Verify:* `sh plugin/skills/triage/finalize.test.sh`.
- **S76-AC-8** — The triage skill (new PR, `--update`, `--feedback`) and the adopt skill (every mode that opens or pushes a spec PR) reserve and then publish through `finalize.py`, ask no question while a command runs, and the records lie inside a writable root of a Codex triage session's command. *Verify:* `sh plugin/skills/triage/finalize-skill.test.sh`.

## Risks

- Records live in the loop's clone. A deleted clone loses the unpublished reservations; open spec PRs still hold their IDs on the forge.
- Spec PRs that node sessions open do not go through the command. Their IDs count once the PR is open.
- An unpublished record from a run by hand stays until `drop`. It costs an unused ID.
- Two published PRs that each add a node still conflict textually in Git. The existing update session resolves that without renumbering.
- A semantic conflict between two amendments is a session's judgment. Only its detection is deterministic.
- S60 (open PR) edits the dispatch sentences of the triage and adopt skills. Whichever merges second keeps both.

# S58 — refused-start-answer

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S03, G05, G16, T06 | none | M |

**Owns:** in `scheduler/release-markers.sh`, a release that can be confirmed or undone; in `scheduler/loop.sh`, what `start_node` and `start_feedback` do with a release when no session starts, and the recovery of a release that was neither confirmed nor undone; `scheduler/release-markers-s58.test.sh`, `scheduler/loop-s58.test.sh` and `scheduler/loop-s58-feedback.test.sh` (new) and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #488

## Purpose

An owner's answer, or a merged spec PR, keeps its unit due until a session has started with it. A start that releases the markers and then starts no session (a refused claim, say) no longer strands a node whose PR is open, and the session that does start is handed the answer.

## Tests

- `scheduler/release-markers-s58.test.sh` (new): release, undo and confirm on a unit folder, with `ready.py` run on the result for a node with an open PR, merged and not.
- `scheduler/loop-s58.test.sh` (new): a node with an open PR and an answered question, with the fake forge and a fake harness. The claim is refused as the `scheduler/loop-t06*.test.sh` cases refuse one; then a slot opens. It also covers a restarted loop, a unit folder left between a release and a start, and a failure other than the claim.
- `scheduler/loop-s58-feedback.test.sh` (new): a spec PR's answered feedback start that is refused once, over G16's fixture.
- The loop cases are end to end because `start_node`, `start_feedback` and `launch` are functions of `scheduler/loop.sh` that need a running loop.
- The existing release-markers, G05, G16 and S03 tests pass unchanged.

## Changes

1. **A release is provisional until the session starts.** `release-markers.sh` offers its callers a release that they confirm or undo. An undo puts each released marker back under its own name with its contents, and `SPEC-PR-CHECKED` with it, without overwriting a marker written since. A caller that asks for neither gets today's release. *S58-AC-1.*
2. **A node start that does not happen undoes it.** Every way `start_node` returns without a session after the release undoes it, so the node stays due on later ticks, with an open PR too, as a follow-up when it is merged. The status log's release line is said for the start that keeps the release, not for each refused attempt. *S58-AC-2, S58-AC-4.*
3. **A loop that stopped in between recovers.** Before it chooses what to start, a loop puts back the markers of a release that was neither confirmed nor undone and whose unit has no session. A release whose session did start is never put back. *S58-AC-3.*
4. **A spec PR's feedback start does the same.** A refused start leaves the answered question pending, so the next start renders it into the prompt again. *S58-AC-5.*

Triage, PR update and adoption starts stay as they are: what makes them due (the label, the conflict, the graph) outlasts the release.

## Gate

- **S58-AC-1** — Undoing a release leaves `QUESTION.md`, `ANSWER.md`, `WAITING-PR`, `SPEC-PR-SCOPE` and `SPEC-PR-CHECKED`, as far as they were released, under their own names with their contents, keeps earlier `answered/` entries and markers written since, and `ready.py` then names the node although its PR is open (as a follow-up when merged); after a confirm, an undo changes nothing. *Verify:* `sh scheduler/release-markers-s58.test.sh`.
- **S58-AC-2** — A node with an open PR and an answered question whose claim is refused gets no session and uses no start, the status log gains no release line over several refused ticks, and once a claim is taken the same loop starts it with the pair in `answered/`, no pending `QUESTION.md` and one release line. *Verify:* `bash scheduler/loop-s58.test.sh`.
- **S58-AC-3** — A loop restarted after the refusal, and a loop started on a unit folder left after a release with no session, each start that node with the answer once a claim is taken. *Verify:* `bash scheduler/loop-s58.test.sh`.
- **S58-AC-4** — A node start that fails after the release for a reason other than the claim (its session prompt missing, say) leaves the node due, and it starts with the answer once the cause is gone. *Verify:* `bash scheduler/loop-s58.test.sh`.
- **S58-AC-5** — A spec PR's feedback start that releases an answer and is refused leaves `QUESTION.md` and `ANSWER.md` pending, and the session that starts later has every line of the answer in its prompt, as G16-AC-1 has it. *Verify:* `bash scheduler/loop-s58-feedback.test.sh`.

## Risks

- A cause that does not pass (a worktree that cannot be made, say) now retries each tick without using a start, as it does for a node with no PR. The failure's line stays said once per streak.
- A session that did start and ended without acting on the answer is not covered: its release is confirmed. S19 covers such ends on a usage limit or a provider error.
- While a release is undone, the status issue shows the unit as answered and not ready to merge (U04-AC-2), which is true: it may still push.
- The refusal in the incident is inferred (the usage throttle held new sessions then). The criteria cover any start that fails after the release.
- `scheduler/loop.sh` and `scheduler/release-markers.sh` are run by running loops: each is replaced by a rename, never edited in place.
- Loop cases cost 10–25 s each; the tester measures each file against the 30 s budget at RED and splits it if needed.

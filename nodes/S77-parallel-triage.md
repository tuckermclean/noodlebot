# S77 — parallel-triage

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S76, S07, G01, G03, A07, T09, T06 | S78 | M |

**Owns:** in `scheduler/loop.sh`, the setting `SCHED_TRIAGE_MAX`, how many planning sessions run, which issue is claimed and when an issue may be triaged again; in `scheduler/issues.py`, the choice among unclaimed issues; `scheduler/issues-s77.test.sh` and `scheduler/loop-s77*.test.sh` (new), their fixtures and `Makefile` `TESTS` entries; the triage and `SCHED_TRIAGE_MAX` text of `README.md`.
**Resolves:** #545

## Purpose

With `SCHED_TRIAGE_MAX` above 1, distinct issues of one repository are triaged at the same time, each in its own worktree and on whichever pool the ordinary selection picks. Spec updates, spec feedback and adoption share the same places, and S76 serializes their final step. An issue never has two owners. Unset, the loop runs one planning session at a time, as now.

## Tests

- `scheduler/issues-s77.test.sh` covers the choice among issues: claimed ones skipped, priority and scope order kept, and the label event that follows a finished triage.
- `scheduler/loop-s77*.test.sh` runs the real loop with the fake forge, fake pools of both subscriptions and fake workers that stop at synchronization points and call the real `finalize.py`. It is split by topic to keep each file in its budget. There are several end-to-end cases because claims, places and the order of starts can be seen only in the running loop.
- The existing one-at-a-time cases in `scheduler/loop-s07-caps.test.sh`, `loop-s07-slots.test.sh`, `loop-g01.test.sh`, `loop-g03-slot.test.sh`, `loop-a07-slot.test.sh` and `loop-s20-queue.test.sh` stay unchanged and pass.

## Changes

1. **The setting.** `SCHED_TRIAGE_MAX` is the number of planning sessions (issue triage, spec-PR update, spec feedback, adoption) a repository runs at once. It defaults to 1; a value that is not a positive whole number counts as 1. Node sessions and node-PR updates do not count, as now. A paused planning session keeps its place. This replaces "one triage or update at a time" in S07-AC-7, G01-AC-5, G03-AC-3 and A07-AC-5 for values above 1. *S77-AC-1, S77-AC-2, S77-AC-6.*
2. **Several candidates.** While places are free, each eligible issue without a session is a waiting unit, up to the number of free places. With the start queue off, the loop starts them in the same order. Every start passes the checks a single start passes today. Selection, caps and the start gap are not changed. *S77-AC-2, S77-AC-3.*
3. **One owner.** An issue whose folder has a running or paused session, a pending question or `FAILED` is not claimed again. The claim is read from the state folder and the live processes, so it holds after a restart. *S77-AC-4.*
4. **Stale labels.** A triage that ends done records when it ended. The issue is triaged again only when the forge shows a `noodlebot` label event by the owner newer than that. For an event that carries no time, the label alone decides, as today. *S77-AC-5.*
5. **Ends.** A triage that ends for good (done, cancelled or `FAILED`) drops its unpublished reservation. A question, a limit exit, a pause or a crash keeps it. *S77-AC-8.*

## Gate

- **S77-AC-1** — With `SCHED_TRIAGE_MAX` unset, 1 or invalid, one planning session runs at a time and the existing one-at-a-time cases pass unchanged. *Verify:* `sh scheduler/loop-s77*.test.sh` and the existing files named under Tests.
- **S77-AC-2** — With `SCHED_TRIAGE_MAX=2` and two labelled issues, two triages run at once in separate worktrees, starts at least the gap apart: one on a Claude pool and one on a Codex pool when each is the selection's pick, both on one pool when it alone is eligible and has two slots; with one slot in all, the second waits with the pool's reason, and a third issue waits for a place. *Verify:* `sh scheduler/loop-s77*.test.sh`.
- **S77-AC-3** — Each of those starts is held by `SCHED_MAX`, the machine budget, the throttle, the disk hold, the policy hold and the work scope as a single triage is, and priority issues start first. *Verify:* `sh scheduler/loop-s77*.test.sh` and `sh scheduler/issues-s77.test.sh`.
- **S77-AC-4** — No issue has two sessions at any moment across ticks, a loop restart, a pause and resume, and a question and its answer; a paused or question-waiting issue does not stop another eligible issue from starting while a place is free. *Verify:* `sh scheduler/loop-s77*.test.sh`.
- **S77-AC-5** — After a triage ends done, an issue list and events that still show the old label start no second triage, also after a loop restart, and a newer `noodlebot` label event by the owner starts one. *Verify:* `sh scheduler/issues-s77.test.sh` and `sh scheduler/loop-s77*.test.sh`.
- **S77-AC-6** — Spec-PR updates and spec feedback run beside triages within the limit, no PR has two sessions, a node-PR update takes no place, triage still waits while the repository's adoption is unfinished, and at most one adoption session runs. *Verify:* `sh scheduler/loop-s77*.test.sh`.
- **S77-AC-7** — Two concurrent fake workers that both drafted the same new ID before either reserved are never both inside the locked step, publish two PRs with different IDs, each answers only its own issue, and both merged into `main` keeping both sides pass the checker. *Verify:* `sh scheduler/loop-s77*.test.sh`.
- **S77-AC-8** — A killed worker is restarted on its own issue; a triage whose issue is closed or unlabelled publishes nothing; a refused validation publishes nothing and keeps its branch and reason; in each case a concurrent spec update and the other issue still start and finalize, and the unit's place is freed when it ends. *Verify:* `sh scheduler/loop-s77*.test.sh`.
- **S77-AC-9** — `README.md` gives `SCHED_TRIAGE_MAX` with its default, what counts toward it, and that only the final graph step is serialized. *Verify:* `sh scheduler/issues-s77.test.sh`.

## Risks

- Nothing changes until the owner starts the loops with `SCHED_TRIAGE_MAX` above 1.
- The proof is with fake workers and fake pools. No live pair of Claude and Codex triages is recorded.
- More sessions fetch in one clone at the same time. A fetch can fail on a ref lock and must be retried or end as a failed start.
- Several drafts can each pick the same placement for related issues. S76 reports overlapping amendments, not two new nodes that do similar work.
- Drafting triages share `SCHED_MAX` and the machine budget with node sessions, so a high limit can delay builds.
- S52 (planned) also edits `loop.sh`'s start path. Whichever merges second keeps both.

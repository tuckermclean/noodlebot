---
name: triage
description: Fit one forge issue into a graph-regime repository's plan (docs/graph.yaml + nodes/<ID>-<name>.md) as a spec change - amend a planned node, add a follow-up or new node, or answer without a change. Produces a spec PR or an issue comment, never code or tests. Use for "/triage <issue>" or when asked where an issue belongs in the node graph.
---

# /triage <issue number> [--dry-run]  |  /triage --update <PR> [--dry-run] (section 4)

Feedback on one of the bot's open spec PRs (the feedback flag with a PR number): go straight to §5; create no branch.

You turn one issue into **plan**, not code. The graph is the only work queue: once your spec PR is
merged, the scheduler builds the node with `/node` as usual, and the loop closes the issue once the nodes are merged.

**Never** write implementation or tests, edit the criteria of a merged, imported or pinned node, or change the repository's
principles. With `--dry-run`, do everything up to a local commit, then stop: no push, no PR, no
comment; write your result to `out/triage/<issue>/result.md` and print it. With `--dry-run` that result.md holds the issue as read, `nodes.py`'s output, the placement and what would have been posted.

Before dispatching any role, finish the gates, logs and edits and stop or join every background writer in its worktree. After `start`, wait through both `running` and `waiting` until `result.json` has the terminal handoff before any other same-worktree role or review, gate, edit, commit or direct write, including logs under `out/`. While waiting, use `roles.py note --id <n> --path out/node/<ID>/<name>` to stage notes; the command takes only paths of that form, so any other write under `out/` waits for the result. Roles on independent worktrees may continue. Keep every review fresh and independent. On a guard rejection, stop without accepting the work or granting another attempt.

## The graph regime (what every such repository has)
- `docs/graph.yaml`: `nodes:` with `id` (letter + two digits), `name`, `deps`, `track`, `summary`,
  and optionally `decisions` (open decisions the owner settles first), `status` (`imported` or `pinned`) and `owns` (globs).
- `nodes/<ID>-<name>.md`: one spec per node, following the repository's template, with acceptance
  criteria `<ID>-AC-<n>` (each with *Verify*, numbered from 1, never reused) and an **Owns:** line.
- A spec checker that must report no problems after any spec change, and branch conventions:
  `node/<ID>-<name>` for node work, `spec/<topic>` for spec changes.
- The repository's own facts come from the repository: read its `AGENTS.md` (or `CLAUDE.md`)
  first, especially how to edit the spec, which document wins in a conflict, the spec checker's
  command and the node template (usually in `SPEC.md`). Follow them over anything here.
If the repository has no `docs/graph.yaml`, stop and say so: bringing a repository into the regime is
a separate job.

## 1. Facts first (deterministic)
- Work in a fresh worktree of `origin/main`, never in someone's checkout:
  `git fetch origin && git worktree add -b spec/triage-<issue>-<topic> <dir> origin/main`.
- Every forge operation goes through the forge CLI `"$NOODLEBOT_FORGE" <family> <op> --opt value` (JSON out; it fetches credentials itself; never print, echo or log a token). With no `NOODLEBOT_FORGE` (a run by hand), use `<plugin dir>/../scheduler/forge-cli.sh --repo <kind>:<owner/name>` in its place (for example `github:owner/name`).
- Read the issue with its comments: `"$NOODLEBOT_FORGE" issue view --number <issue>` and `"$NOODLEBOT_FORGE" issue comments --number <issue>`. Follow its links (PRs, runs,
  logs) far enough to know what it is about.
- Run `python3 -I <this skill's dir>/nodes.py --grep <term> ...` from the worktree root, with the
  paths, tools and words the issue is about as terms. It prints every node's state (merged, imported, pinned, open PR,
  none), deps, what it unlocks and what it **Owns**, and which specs mention each term.
- Read the specs of the 1–3 candidate nodes in full.

## 2. Decide where it fits
Pick the first that holds, and write down why the earlier ones do not:
1. **No change.** Already covered by a criterion of some node (merged or not), a duplicate, not
   actionable, or a question. Reply on the issue with the node/criterion that covers it.
2. **Amend a planned node** (not merged, imported or pinned) whose Purpose and Owns already cover the area, and which has **no open
   PR**: add criteria (next free AC numbers), the matching Tests and Changes items, and Risks.
   A node with an open PR or a running session is in flight: do not move its goalposts; use 3.
3. **Follow-up node** when the area belongs to a merged, imported or pinned node, or to one in flight: a new node with
   that node in its `deps`. A merged, imported or pinned node's spec is history; never add criteria to it.
4. **New node** when nothing owns the area.

Imported and pinned nodes (a graph `status` of `imported` or `pinned`) are done, like merged ones. Work on
their code is a new node that depends on them (3). Never change an imported or pinned node's criteria,
Purpose or `owns`; only its header row's Unlocks is kept in sync, as for any node.

In a graph with ownership (nodes with `owns` globs), a new node depends on the nodes whose files it
changes and on the nodes whose globs match the paths it will add files at, test folders included. Give it
`owns` only for added paths that no existing glob and no `out_of_scope` glob matches: a path out of scope stays out of scope, and a node that needs one asks the owner.

For a new node: the ID for the letter family whose nodes do similar work from the `next free:` line of
`nodes.py`'s output (one line, every letter in use, e.g. `next free: S05 T02`; it counts `main` and every open `spec/*` PR, so two PRs never take one
ID; never pick a number from `ids in use`).
When `nodes.py` cannot tell (IDs unknown, no `next free:` line), the run ends without a PR; a later
start tries again. A short kebab-case `name`; minimal `deps` (only what its gate truly needs; in a graph with ownership also the owners the placement rule above names);
`track` by the repository's rule; a one-sentence `summary`; a full spec from the template; and add it
to the deps of any node that must not pass without it. When the graph has `groups`, list each new node in one subsystem.

A criterion's *Verify* prefers a unit test of the deterministic function or script it changes. A node gets at most one
end-to-end case (a test that runs the whole program with fakes, as the repository's `AGENTS.md` names its end-to-end
tests), for the wiring, unless a criterion can only be seen end to end, and then the spec's **Tests** section says why.
A wording or text check asserts the sentence, and a spec asks for no mutation sweep or mutant prototyping of it. A new
node is sized M or smaller, and a node the triage would size L is split into nodes that each ship something usable.
These rules apply to the nodes and criteria a triage adds or revises (a new node, an amendment, a feedback or update
change); a merged, imported or pinned node's spec is not rewritten to them.

Every node you create or amend gets the issue on a **Resolves:** line in its spec, right after the
**Owns:** line: `**Resolves:** #<issue>` (append `, #<issue>` if the line exists). The session that
builds the node puts `Refs #<issue>` in its PR for each one; the loop closes the issue once the nodes are merged.

Criteria state observable outcomes, each testable as the template requires. When the cause is not
known yet (an intermittent failure, say), the criteria are the outcome (e.g. "passes N consecutive
CI runs, recorded") plus a diagnosis criterion with a recorded run; do not guess the fix.
Every criterion must be achievable whatever the investigation finds: give a diagnosis criterion an
explicit way out (e.g. "or, if N recorded runs show no failure, that record, and the issue is closed as
not reproduced"), so a node can never block its dependants forever on something that may not recur.
Use the latest facts, not only the issue text: later runs and comments may have changed the picture.

Stop and ask the owner instead of choosing when the answer turns on a judgment only they can make:
a principle or scope change, two placements that are both reasonable and lead to different work, or
a new open decision. Interactive: ask. Unattended: follow the run's instructions for questions.

## 3. Write the change
- Edit `docs/graph.yaml` first, then the specs, as the repository's spec-editing rules say (header
  rows from the graph, current-state wording, no revision history in specs).
- Run the spec checker until it reports no problems.
- One commit, subject `Spec: <what changes>, for #<issue>`, body: the placement (1–4) and why, the
  alternatives you rejected, the nodes touched.
- Before the push, run the checker against `origin/main`:
  `python3 -I <this skill's dir>/../node/check-spec-diff.py origin/main HEAD`. On exit 1 it names the
  paths outside the spec files (`NOT SPEC <path>`): stop, and do not push. On exit 2 (git failed) stop too.
- Push the branch and open the PR (`"$NOODLEBOT_FORGE" pr create --head <branch> --base main --title <title> --body-file <file>`, the branch pushed with `"$NOODLEBOT_FORGE" branch push --path <dir> --branch <branch>`). Body: the placement and reasoning, the new or
  changed criteria, `Refs #<issue>`. Remove the worktree.
- Comment on the issue: the placement in one or two sentences and the PR link. For placement 1, the
  comment is the whole result.

**Closing keywords.** A forge closes an issue when a PR description, or a commit message that reaches main, contains a
closing keyword (close, closes, closed, fix, fixes, fixed, resolve, resolves, resolved, with or
without a colon) followed by its number. Write no closing keyword before an issue number
(the loop closes the issues once the nodes are merged); write "issue #N" or "Refs #N", and never quote a spec's
Resolves: line or describe what "closes" an issue next to its number.

## 4. Update a spec PR: `/triage --update <PR> [--dry-run]`
Run by the loop for one of the bot's own open `spec/*` PRs that conflicts with `main` or whose new node
IDs `main` has since given to another node. Work in a worktree checked out on the PR's named branch
(`spec/...`), not a detached HEAD (`nodes.py` takes "on a spec branch" from the branch name); change
nothing else. When the owner's setup file `~/.config/noodlebot/spec-update-approved` exists, the loop runs
an update only for a PR approved at its head with nothing outstanding: an APPROVED review at the PR's head by
the owner or by the reviewer App, with no later CHANGES_REQUESTED review there, and no pending `FEEDBACK.md`
and no `QUESTION.md` (answered or not). A PR with feedback gets its feedback run instead (section 5), which
merges `origin/main` first.
1. `git fetch origin`, bring the branch to `origin/<branch>` (a fast-forward; a leftover worktree may be behind),
   then merge `origin/main` into the branch: a merge commit, never a rebase, never a
   force push. If the merge conflicts and needs no judgment, resolve it by keeping both sides: both
   graph rows, and main's header row with the branch's change put back in; leave no conflict markers.
   The renumbering in step 2 then fixes the duplicate ID. If a conflict needs a judgment (two edits to
   the same criterion, say), run `git merge --abort`, push nothing, comment on the PR with the
   conflicting files and why, and end.
2. Run `nodes.py` from the worktree. Every new node of the PR that it reports as a clash gets the next
   free ID of its letter (renumber one at a time, rerunning `nodes.py`): the spec file name, the graph
   entry, the AC IDs, the PR's own references to it, and the header rows it changes in other specs.
   Change no criterion beyond the renumbering. Commit the renumbering as one commit on top of the merge
   commit; never amend.
3. Rerun the spec checker until it reports PROBLEMS 0.
4. If the merge had conflicts, run the resolution review before anything is pushed. Dispatch a new reviewer
   (the repository's reviewer role, `noodlebot:reviewer` when it names none) with the merge commit
   and its diffs against both parents; these inputs and this checklist replace its usual brief
   and criteria. With no role request command and the model policy file the run names, every resolution review, including the one more
   after `request_changes`, is dispatched with the `final_reviewer` pair as the dispatch's `model` and
   `effort` parameters, overriding the agent definition's frontmatter. With no role request command and without the file, the resolution review
   passes neither parameter and the agent definition's frontmatter is used. Under the role request command the run names, the resolution review is a role request at rung 1, waited on until it has a result, and a run of it that ends with no verdict is run again one rung up; after its last rung fails, one `difficult` request with the same agent and everything the earlier attempts were given, then the node skill's step 7 stop (here, the rule for a rejected re-review below). It checks that the resolution keeps
   the intent of both sides, that the test blocks of
   different nodes share no names or state, and that no frozen test line was changed, removed or
   renamed. Its verdict is posted on the PR as `Resolution review (<verdict>)`: a comment, never an approval
   (with `--dry-run` it goes into `result.md`, step 5, and is not posted). Its role request carries `--pr <N> --review resolution --label "pr-<N> resolution review <n>" --reviewed-work <merge sha>` along with the request ID and reviewer guard. Once its verdict is judged, the session (not the reviewer) appends the resolution review's line to `out/triage/pr-<N>/role-runs.jsonl`, with `node` `null`, `pr` the PR's number and `label` the dispatch's description `pr-<N> resolution review <n>`, as the node skill's role-run record has it (`/node`, step 1). The line names the request and the producing launch. Nothing is pushed until the
   review approves. On `request_changes`, fix the findings as new commits and run one more new
   reviewer on the result. A second rejection pushes nothing: comment on the PR with the findings
   (with `--dry-run`, write them to `result.md`), run `git reset --hard origin/<branch>` (no merge commit left) and end. An
   update (not a dry run) that ends without pushing after committing its merge does the same. Each role's rungs are counted by its own ladder. A rejected step is not repeated. The node skill's rules for refused, unlaunched and startup-failed requests apply.
5. With `--dry-run`, stop here (no push, no PR edit, no comment) and write `out/triage/pr-<N>/result.md`:
   the merge, each renumbering (old -> new), the checker's output and the review's verdict.
   A conflict that needs a judgment (step 1) is written to the same `result.md` and gets no comment.
6. Push the branch. Update the PR's title and body to the new IDs. Comment on the PR with what was
   merged, each renumbering (old -> new) and the checker's result.

## 5. Feedback on a spec PR: `/triage --feedback <PR> [--dry-run]`
Run by the loop for one of the bot's own open `spec/*` PRs that has new feedback from the owner. Work in a worktree checked out on the PR's named branch, brought to `origin/<branch>` (a fast-forward); read `FEEDBACK.md` in your state folder: each item has its kind, URL, author, body and, for a line comment, its file, line and thread.
0. Merge `origin/main` into the branch as section 4 steps 1 to 4 do: a merge commit, never a rebase or a force
   push. Where a conflict needs no judgment, keep both sides (both graph rows, and main's header row with the
   branch's change put back in) and leave no conflict markers. After the merge, renumber a clashing new ID as
   section 4 step 2 does, rerun the spec checker until PROBLEMS 0, and if the merge had conflicts, run section
   4's resolution review (step 4) before anything is pushed. A conflict that needs a judgment, or a second
   rejection by that review, drops the merge (`git merge --abort` before the merge is committed, else
   `git reset --hard origin/<branch>`): the conflict goes to QUESTION.md as a point of item 3, with the
   conflicting files, and the feedback is applied without the merge.
1. Change the PR's specs as `FEEDBACK.md` asks, by the triage rules above (graph first, current-state wording, a new node's ID from the `next free:` line of `nodes.py`, never the criteria of a merged, imported or pinned node), as one new commit: never an amend, a rebase or a force push.
2. Rerun the spec checker until it reports PROBLEMS 0.
3. A point that needs a judgment only the owner can make (a placement that is reasonable both ways, a principle or scope change) is not guessed: it goes to QUESTION.md with your recommendation (item 4 or 6 says when it is written).
4. With `--dry-run`: no push, no PR edit, no reply, no thread resolved. Write `out/triage/pr-<N>/result.md` holding the commit, the checker's output and one reply per item, each naming the commit (or why nothing changed) and, for a fixed line comment, the thread it would resolve; and write QUESTION.md for the points of item 3, in the state folder the loop gives or, with none (a dry run by hand), next to result.md as `out/triage/pr-<N>/QUESTION.md`. Stop there.
5. Otherwise push the branch and update the PR's title and body when its nodes or criteria changed.
6. Reply to each point: a line comment in its own thread, every other point in one PR comment that links each of them. Each reply says what changed, with the commit, or why nothing did. Resolve the line threads you fixed (`"$NOODLEBOT_FORGE" pr resolve-thread --thread <id>`; reply in a thread with `pr reply`); leave the others open. Write no closing keyword before an issue number. Write QUESTION.md last, for the points of item 3.

## 6. Report
End with: the issue, the placement, the PR (or comment) URL, the nodes touched, and anything the
owner should check first.

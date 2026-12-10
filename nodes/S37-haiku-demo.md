# S37 — haiku-demo

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| later | S24 | none | S |

**Owns:** the record, kept in the PR (no repository file).
**Resolves:** #323

## Purpose
S24 puts the model policy's ladder and each role's pair into the node skill's text, and its wording checks prove the
skill says so. This node is the other half of issue #323's acceptance: one real node build, on this repository, with
the orchestrator and the implementer's first rung on `haiku`, completing the regime, with its record. It was
criterion S24-AC-6 until the owner decided on issue #323 (Q1, option (a)) to move it here, so that S24 merges on its
wording checks and the run waits for the owner's policy file. It is `later` for that reason: it is built when
`~/.config/noodlebot/models.json` has `orchestrator` on `haiku`, and the owner's file is the owner's alone.

## Tests
- A recorded real run: one node built by the orchestrator under the policy on the Haiku tier, with its PR's evidence
  table giving the model and effort of each implementer attempt and of each tester, slice reviewer and whole-node
  reviewer dispatch. There is no test file: the node adds no repository file.

## Changes
1. **The demonstration.** One real node, on this repository, is built with a policy whose orchestrator and
   implementer's first rung are `haiku`, and whose later rungs are `sonnet` and `opus`. The PR records the model and
   effort of every implementer attempt and of every tester, slice reviewer and whole-node reviewer dispatch. If no
   attempt above the first is needed, the PR says so and S37-AC-1 passes on the recorded first attempt; the
   escalation itself is then checked by the wording cases of S24-AC-3 and S24-AC-5 only, and the PR says that too.
   The node built is the loop's first node build under such a policy after S24 has merged, other than this node. This
   node's own PR links that build's PR and quotes its evidence table; the link is also posted in issue #323. When the
   session finds no such build (the policy file is not on `haiku`, or no node has been built under it), it writes
   `QUESTION.md` saying so and ends: it never builds the demonstration under another policy and never writes the
   policy file. *S37-AC-1.*

## Gate
- **S37-AC-1** — A recorded real node build run with the orchestrator and the implementer's first rung on `haiku` completes the regime (RED, GREEN, review, the PR with its criterion-to-evidence table) and its record, the PR's evidence table, gives the model and effort asked of each implementer attempt and of each tester, slice reviewer and whole-node reviewer dispatch, with the escalation the run needed or, if none was needed, the PR's statement that none was. *Verify:* a recorded run: the node's PR and its evidence table, linked in the PR and in issue #323.

## Risks
- The record is one run: it shows what that orchestrator did once, not that every Haiku-led build keeps the policy.
- The node waits on the owner's policy file, which sessions never write; until `orchestrator` is `haiku` in it, this
  node stays unbuilt and issue #323's acceptance is open by design.
- The loop starts any node whose deps are merged, whatever its `track`, so a session of this node may start before the
  run exists; it then asks (Change 1) and does nothing else.
- The run's PR carries S24's text only when S24 has merged; a policy file with a different ladder is recorded as it is,
  not corrected here.

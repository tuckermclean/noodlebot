# D27 — proportionate-tests

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | D18, A07 | none | M |

**Owns:** in `plugin/skills/triage/SKILL.md`, the test-size and node-size rules of section 2 (the sentence "Size it honestly." and the rules beside the criteria paragraph); in `plugin/skills/adopt/SKILL.md`, the sentence of section 8 that applies those rules to the planned nodes it writes; in `plugin/skills/node/SKILL.md`, the test-size item of the brief (step 1), the tester's rework limit and what the orchestrator does with the `blocked` handoff it returns (step 2); the end-to-end sentence of `AGENTS.md`'s **Tests:** line; `plugin/skills/node/skill-d27.test.sh` (new) and its line in the `Makefile`'s `TESTS`; the dry-run fixture `plugin/skills/triage/testdata/d27/` (new).
**Resolves:** #328

## Purpose
After this node the specs a triage writes ask for proportionate tests, and testers write them. A criterion's *Verify* prefers a unit test of the deterministic function or script it changes; a node gets at most one end-to-end case, for its wiring, unless a criterion can only be seen end to end and the spec says why; a wording or text check asserts the sentence, with no mutation sweep or mutant prototyping; a new node is sized M or smaller, and one the triage would size L is split into nodes that each ship something usable. The node skill's brief tells the tester the same, and a tester whose RED needs more than one rework reports to the orchestrator instead of iterating. The rules apply to new and revised specs; merged specs are not rewritten.

## Tests
- `plugin/skills/node/skill-d27.test.sh` (new) reads the files this node changes and checks, one sentence per case (the sentence helper of `plugin/skills/node/skill-a10.test.sh`, copied under D27 names), that:
  - section 2 of `plugin/skills/triage/SKILL.md` states each rule of D27-AC-1, each in its own case;
  - section 8 of `plugin/skills/adopt/SKILL.md` applies the same rules to the planned nodes it writes (D27-AC-2);
  - the brief of `plugin/skills/node/SKILL.md` (step 1) carries the test-size rule, and step 2 the rework limit and the orchestrator's choice (D27-AC-3);
  - `AGENTS.md`'s **Tests:** line names `scheduler/loop*.test.sh` as this repository's end-to-end tests (D27-AC-4).
  Each case asserts its sentence; the file follows its own rule and has no mutation sweep.
- `scheduler/agnostic.test.sh` (unchanged) holds the plugin files to naming no repository, forge or harness.
- Every existing `plugin/**/*.test.sh` passes unchanged.
- The recorded dry run of D27-AC-5 on the fixture `plugin/skills/triage/testdata/d27/`, in the PR.

## Changes
1. **The triage skill.** Section 2 replaces "Size it honestly." with the rules: a criterion's *Verify* prefers a unit test of the deterministic function or script it changes; a node gets at most one end-to-end case (a test that runs the whole program with fakes, as the repository's `AGENTS.md` names its end-to-end tests), for the wiring, unless a criterion can only be seen end to end, and then the spec's **Tests** section says why; a wording or text check asserts the sentence, and a spec asks for no mutation sweep or mutant prototyping of it; a new node is sized M or smaller, and a node the triage would size L is split into nodes that each ship something usable. The rules apply to the nodes and criteria a triage adds or revises (a new node, an amendment, a feedback or update change); a merged, imported or pinned node's spec is not rewritten to them. *D27-AC-1.*
2. **The adopt skill.** Section 8 (`--plan`) says the planned nodes and criteria it writes follow the same test-size and node-size rules of the triage skill. *D27-AC-2.*
3. **The node skill.** The brief (step 1) gains an item: the tester writes the smallest test that pins each criterion, a unit-level case of the function or script the criterion names first, an end-to-end case only where the criterion's *Verify* names one, and no mutation sweep or mutant prototyping of a wording check (a pin's `Pin-Mutation` and a sweep the node spec's **Tests** section asks for stay); and a RED that needs more than one rework is not iterated: the tester returns `blocked` with the failing output, what is in the way and a proposal. Step 2 says what the orchestrator does with that `blocked`: a new tester given the report and the proposal, or step 7 when the spec or a frozen test is at fault. *D27-AC-3.*
4. **This repository.** `AGENTS.md`'s **Tests:** line names this repository's end-to-end tests: the `scheduler/loop*.test.sh` files, which run the loop with the fake forge and the fake `claude`. *D27-AC-4.*
5. **The dry-run fixture.** `plugin/skills/triage/testdata/d27/` holds a small graph-regime repository (`SPEC.md`, an `AGENTS.md` that names its unit and end-to-end tests, `docs/graph.yaml` with one merged node and its spec, a script with its unit test and one end-to-end test) and one issue asking for a small change to the script's behaviour, in the form the fake forge (`scheduler/testdata/forge/`) serves. *D27-AC-5.*

## Gate
- **D27-AC-1** — Section 2 of `plugin/skills/triage/SKILL.md` states, each in a sentence of its own: a criterion's *Verify* prefers a unit test of the deterministic function or script it changes; a node gets at most one end-to-end case, for the wiring, unless a criterion can only be seen end to end, and then the spec says why; a wording or text check asserts the sentence, with no mutation sweep or mutant prototyping; a new node is sized M or smaller, and one the triage would size L is split into nodes that each ship something usable; the rules apply to new and revised specs, and merged specs are not rewritten to them. The file names no repository, forge or harness. *Verify:* `plugin/skills/node/skill-d27.test.sh` and `scheduler/agnostic.test.sh`.
- **D27-AC-2** — Section 8 of `plugin/skills/adopt/SKILL.md` states that the planned nodes and criteria it writes follow the triage skill's test-size and node-size rules (unit test first, at most one end-to-end case, no mutation sweep of wording checks, size M or smaller). *Verify:* `plugin/skills/node/skill-d27.test.sh`.
- **D27-AC-3** — `plugin/skills/node/SKILL.md`'s brief (step 1) tells the tester to write the smallest test that pins each criterion (a unit-level case first, an end-to-end case only where the criterion's *Verify* names one, no mutation sweep or mutant prototyping of a wording check) and to return `blocked` with the failing output and a proposal when a RED needs more than one rework, instead of iterating; step 2 says the orchestrator then dispatches a new tester with the report or goes to step 7. *Verify:* `plugin/skills/node/skill-d27.test.sh`.
- **D27-AC-4** — `AGENTS.md`'s **Tests:** line names `scheduler/loop*.test.sh` as this repository's end-to-end tests. *Verify:* `plugin/skills/node/skill-d27.test.sh`.
- **D27-AC-5** — A recorded unattended dry run of `/noodlebot:triage <N> --dry-run` on the fixture repository `plugin/skills/triage/testdata/d27/`, its issue served by the fake forge, with the skill text of the node's head, writes a `result.md` whose spec gives each criterion that changes the script a unit test in its *Verify*, has at most one end-to-end case in its **Tests** section, asks for no mutation sweep and is sized S or M. *Verify:* the recorded run and its `result.md`, in the PR.
- **D27-AC-6** — The node's PR rewrites no merged spec: `git diff --stat origin/main...HEAD -- nodes/ SPEC.md` names no file but this node's own spec (small amendments). *Verify:* the recorded diff stat, in the PR.

## Risks
- The rules are wording; a session can still write a heavy Tests section. The dry run of D27-AC-5 is the only behavioural check, on one small issue.
- Fewer end-to-end cases may let a wiring bug through that a second loop case would have caught; the one end-to-end case per node is for the wiring, and a criterion that can only be seen end to end keeps its case with the reason in the spec.
- Wording checks without a mutation sweep may pass on a loose match (G07 lost review rounds to loose windows); the sentence helper matches one sentence, which keeps each check tight without a sweep.
- S24 (planned) owns the tester's dispatch sentence in step 2 of the node skill; this node adds its own sentences beside it and changes no dispatch sentence, so whichever merges second keeps both.
- Specs merged before this node keep their Tests sections; a node built from one still follows its spec, and the brief's rule only shapes how its tests are written.

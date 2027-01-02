# S75 — spec-stuck-points

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S16, G13 | none | S |

**Owns:** the spec-PR part of `scheduler/unattended-review.md`; the `stuck_points` key of the review JSON and its `checks.md` marker in `scheduler/reviewer.py`; the matching step in `plugin/skills/triage/SKILL.md`; `scheduler/reviewer-s75.test.sh` (new) and its line in the `Makefile`'s `TESTS`.
**Resolves:** #498

## Purpose
Choices are raised at planning. A spec PR's review asks where a builder could get stuck, and an unsettled point is settled in the spec before any build.

## Tests
- `scheduler/reviewer-s75.test.sh` (new): `prepare` and `draft` for a spec PR and a node PR, and the sentences of the prompt and the triage skill.

## Changes
1. For a spec PR, `prepare` marks `checks.md` as needing `stuck_points`, and `draft` then requires the list (empty allowed). The prompt defines a stuck point: a choice left open that is owner-only or cannot be undone, a criterion that cannot be verified as written, or a frozen line the build would have to change. *S75-AC-1.*
2. Each unsettled point is a major finding, so the review requests changes and the ordinary feedback run settles it in the spec or asks the owner. *S75-AC-2.*
3. The triage skill asks the same of its own specs before it pushes. *S75-AC-3.*

## Gate
- **S75-AC-1** — `draft` refuses a spec PR's review without `stuck_points` and accepts one with an empty or filled list; a node PR's review needs none. *Verify:* `sh scheduler/reviewer-s75.test.sh`.
- **S75-AC-2** — A review with an unsettled stuck point and no major or blocker finding for it is refused, and the prompt defines the three kinds. *Verify:* `sh scheduler/reviewer-s75.test.sh`.
- **S75-AC-3** — The triage skill requires each new or amended spec to settle those points before the push. *Verify:* `sh scheduler/reviewer-s75.test.sh`.

## Risks
- Reviewer tests with spec-PR drafts may go through `prepare`: the tester reads them first, and a frozen line that would have to change is the owner's to approve.
- Without a reviewer App only the triage step applies.

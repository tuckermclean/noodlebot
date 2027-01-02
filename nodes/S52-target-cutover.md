# S52 — target-cutover

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S51, C06, S45, S61 | C05, S46, S55, S59, S62, S70 | M |

**Owns:** target activation in `scheduler/loop.sh`, `scheduler/run-session.sh`, `scheduler/harness.py`, the harness backends, capacity, pickup and reporting consumers, legacy runtime readers `scheduler/models.py` and `scheduler/catalog.py`, the role-dispatch skills and templates, and the cutover tests, fixtures and operator documentation.
**Resolves:** #440, #345

## Purpose

The loop builds itself using one validated target configuration. Every new session and role dispatch uses it, with one owner-controlled configuration conversion and the same guarded build workflow.

## Tests

- One new end-to-end case starts a fake multi-harness node from converted configuration, exercises a same-rung refusal followed by guarded role work on another harness, and verifies the evidence, spend claim and build handoffs.
- Unit and wording cases exercise every top-level start kind, role dispatch, configuration rejection, bounded retries, safe interrupted activation and restart or resume from recorded state.
- Proposed frozen fixture conversions for the owner's approval:
  - In `scheduler/testdata/lib/{independence,loop-s23,loop-s23-kinds,loop-s23-model,loop-s23-roles,loop-s32,loop-s33,loop-s36,models-s47}.sh`, use fake providers, pools and targets in place of operational profile aliases and versioned policy fixtures. Apply equivalent fixture or expected route changes in `scheduler/loop-s18.test.sh`, `loop-s20-bootstrap.test.sh`, `loop-s21.test.sh`, `loop-s26.test.sh`, `loop-s27.test.sh`, `loop-s28.test.sh`, `loop-s28b.test.sh`, `loop-s28c.test.sh`, `loop-s28d.test.sh`, `loop-s30.test.sh`, `loop-s32.test.sh`, `loop-s33.test.sh`, `loop-s33-{end,limits,resume}.test.sh`, `loop-s36.test.sh`, `loop-s42.test.sh` and `loop-t09-s32.test.sh` under `scheduler/`. Preserve their independent guard, retry, stop, claim and history assertions.
  - In `scheduler/harness-s{18,19,21,26,29,32,33,36,42}.test.sh`, `scheduler/capacity-s{19,27,28,33,42}.test.sh`, `scheduler/roles.test.sh`, `scheduler/router.test.sh`, `scheduler/router-s32.test.sh`, `scheduler/run-session-s{33,36,47}.test.sh` and `scheduler/models-s47.test.sh`, replace legacy inputs and legacy selection or snapshot expectations with target inputs, exact argv and target identity expectations. The existing capacity, guard, read-only and isolated Python assertions carry over.
  - Convert the profile inputs and expected identity or policy diagnostics in `scheduler/loop-independence-{failover,preserve,scope,state}.test.sh`, `scheduler/loop-s19-{error,error2,failover,restart,stranded,wait}.test.sh`, `scheduler/loop-s20-{pickup,queue}.test.sh`, `scheduler/loop-s20.test.sh`, `scheduler/loop-t06.test.sh`, `scheduler/loop-t06-{claims,held,pickup,policy,policy2,policy3,probe,quiet,spend}.test.sh`, `scheduler/loop-t09-{claim,kinds,kinds2,over}.test.sh`, `scheduler/capacity.test.sh` and the T08 capacity tests. Existing workload, budget, provider-limiting and claim assertions still apply. Fixtures for reporting historical profiles remain historical.
  - In `scheduler/loop-s23-*.test.sh`, port snapshot, refusal, secret exclusion, invalid/unreadable configuration, role and session-kind assertions to the single snapshot and retire the legacy no-policy/in-harness fallback assertions in `loop-s23-none.test.sh`, `loop-s23-kinds0.test.sh` and `loop-s23-prkinds0.test.sh`. Move any other assertions in those files before retiring their old fallback cases.
  - Replace `scheduler/models.test.sh`, `scheduler/models-s{23-echo,23-secret,26,31}.test.sh`, `scheduler/catalog.test.sh` and their `scheduler/makefile-s23.test.sh` registration assertions with target validation and offline conversion cases. Retain secret exclusion, invalid configuration holds and unreachable-role checks. Update `scheduler/readme-s{18,19,20,21,26,30,31,32}.test.sh`, `scheduler/readme-t06.test.sh`, `plugin/skills/node/{ladder,skill,skill-s34}.test.sh` and cutover-relevant prompt assertions in `scheduler/loop-R02-prompts.test.sh` for target and request wording. Preserve TDD, difficult-request and fresh-reviewer checks.
  - Replace the hard-coded or vendor-reported price expectations in `scheduler/harness-c02.test.sh`, `scheduler/harness.test.sh`, `scheduler/role_runs.test.sh` and the cost fixtures in `scheduler/usage-t06.test.sh` with C06's billing basis for new runs. Keep coverage for recorded historical costs and unknowns.
  - Convert the policy fixtures of `scheduler/roles-s61.test.sh` and `scheduler/loop-s61.test.sh` to target bindings, keeping their refusal, unchanged-state and waiting-reason assertions.
- The pre-cutover S37 and S43 demonstration records remain valid evidence for their respective base releases. They supply neither a dependency nor a release gate here.
- The implementation PR lists the exact before and after frozen lines. Any additional changed frozen lines go back to the owner under the usual approval rule.

## Changes

1. Activate the new schema at one release boundary after the owner has prepared and validated the candidate and arranged for old processes and claims to drain or settle. Keep a rollback pair of release and configuration. Read a single validated configuration snapshot per session and use it for every start kind, including pickup, review, feedback, follow-up and role requests. A missing or invalid new file gives an actionable hold. *S52-AC-1.*
2. Remove live version 1 and version 2 policy loading, catalog ranges, profile model aliases, adapter effort substitution, the legacy Agent dispatch branch and the hard-coded price table. Keep the one-shot offline converter and historical record readers. Role request templates keep fresh sessions, original guard identities, same-rung waits, the retry budget and one `difficult` request before stop. *S52-AC-2.*
3. Leave active-claim and spend identities intact at activation. Resume only with established execution identity, otherwise restart fresh from the existing worktree and durable evidence when admitted. Keep S45's admission behavior except for the per-pool rules below, with T12's rule for unavailable usage, up to the unified quota stages, using the existing S45 read path for the converted OpenAI subscription. Refresh configured quota before locking even with SCHED_THROTTLE=0. Each subscription pool configures hard limits and optional pacing or reserve independently per supported window. SCHED_THROTTLE=0 disables all optional pacing and reserves across paths. When enabled honor the pool policy. Provider refusals, hard ceilings and spending caps always apply, including priority starts. Preserve least-used routing, existing enforced ceilings, claim accounting, quota freshness, reset and lock ordering. Document conversion and differences explicitly. Test throttle on and off, refresh with throttle off, weekly and five-hour hard limits and optional pacing, two differently configured pools, priority, provider refusal and spend enforcement. Core dispatches through the registry for each target. *S52-AC-3.*
4. The check of a request's step (S61), at `roles.py start` and when the loop serves a request, reads the saved target binding: a rung binding has the rungs of its eligible suffix, and a fixed binding has one step. Its refusals, messages and waiting reasons stay. *S52-AC-4.*

## Gate

- **S52-AC-1** — Converted configuration takes a queued node through guarded RED, GREEN and an independent reviewer handoff in the loop fixture. Invalid config holds new work and a rehearsed rollback restores the preceding release and its original configuration. *Verify:* one fake end-to-end case and offline activation tests.
- **S52-AC-2** — Each session kind and role uses the target snapshot. An old policy, ambient model alias, or unsupported effort cannot select or substitute a target. Existing quick-gate guard checks and CI pass. *Verify:* entry-point unit and wording checks and retained regressions.
- **S52-AC-3** — Claim and monthly spend totals survive cutover with redelivery-safe settlement, and a conversation is resumed only on its recorded identity. The base's hard capacity and provider stops still hold. Optional pacing and reserves follow Change 3. *Verify:* migration, resume and admission fixtures and a sanitized owner-run activation record.
- **S52-AC-4** — With target bindings, a request past a rung binding's last rung, or past the one step of a fixed binding, is refused with nothing published, and a published one waits with the missing-rung reason. *Verify:* `sh scheduler/roles-s61.test.sh` and `sh scheduler/loop-s61.test.sh` on target fixtures.

## Risks

- An old process and a new process accounting for the same run can misattribute reservations. The owner cutover checklist includes the drain, state checkpoint and verification before new admissions.
- A fixture expressing an obsolete policy may also carry a live behavior check. Preserve that check against the converted fixture before removing the obsolete expectation.

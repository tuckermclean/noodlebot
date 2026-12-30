# S43 — codex-outage-build

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S44, S45, T12 | none | S |

**Owns:** the run record in the demonstration PR's evidence table and its link in the S43 PR.
**Resolves:** #345

## Purpose

Record one scheduled node build that reaches independent acceptance and a passing PR while the native Anthropic
pool is unavailable. The run uses S33 role sessions, S34 dispatch, and S42 guards. S40 retains its separate
multi-pool demonstration. S17's automatic GitHub review and G15's automatic merge retain their own gates.

## Tests

- One recorded real run on S45, from its first guarded RED through its quick gate and PR CI. The run record includes the
  owner-authorized policy and scope, role routes, guarded handoffs, verdict, and exact-head CI. If an unmet
  precondition or guard failure stops the run, record it and ask the owner before continuing.

## Changes

1. **Prepare the run.** Confirm S44 and S42 are deployed, S45 is eligible, and no S45 session or PR is already in
   flight. Record a read-only Codex window check before starting. Ask the owner before starting and before any
   live configuration change. S45 belongs to issue #344. The owner may authorize a temporary scope limited to
   that issue and restoration of the prior scope afterward. If S45 ceases to be eligible, ask the owner to name
   another existing node. *S43-AC-1.*
2. **Route review during the outage.** The owner approves the temporary slice-review rung at tier [2, 2], High
   (GPT-6.2 Sol on Codex), and final-review rung at tier [4, 4], High (GPT-6.3 Astra on Codex). Check those
   entries against the live catalog, validate the policy, and verify the router selects a pool with the
   Codex reviewer role capability for each. Keep the existing implementer ladder, orchestrator and tester routes,
   catalog, credentials, and capacity and spending controls. Keep the native Anthropic pool excluded throughout.
   The owner decides whether to retain the temporary review routes after the run. *S43-AC-1, S43-AC-3.*
3. **Run the node.** Use the node skill with separate guarded tester, implementer, and reviewer sessions.
   Verify RED fails for the described reason, GREEN passes, and a fresh whole-node reviewer gives a verdict at
   the proposed PR head. While pickup is unavailable, the delegate relays any question to the owner and conveys
   the owner's answer through the documented local answer mechanism or the home issue as authorized.
   Hold for a missing required route, a failed guard, or a decision that only the owner can give.
   *S43-AC-1, S43-AC-2, S43-AC-3.*
4. **Record the outcome.** Link the demonstration PR in the S43 PR with the role request IDs, effective model and
   effort where observable, pool, RED and GREEN SHAs, guard and result checks, independent verdict, and CI run.
   Record any DeepSeek use and metered spend from the existing ledgers. The owner retains the merge decision.
   *S43-AC-2, S43-AC-3.*

## Gate

- **S43-AC-1** — With native Anthropic excluded and unavailable, the scheduler starts one owner-authorized in-scope node on Codex. The node uses separately dispatched guarded tester, implementer, and reviewer sessions, and receives a real independent Codex reviewer verdict. *Verify:* scheduler and role request records.
- **S43-AC-2** — The demonstration PR records verified RED and GREEN for each slice, a passing quick gate, a fresh independent whole-node approval and passing CI at its exact head, and any required owner approval for frozen-test changes. *Verify:* the PR's criterion-to-evidence table and its linked CI run.
- **S43-AC-3** — The run record names the owner-approved scope and review routes, any metered use, how any owner decision was conveyed, and whether the prior review routes were restored or the owner retained the new ones. If the run stops, the record and owner question identify the blocker. A stopped run does not satisfy AC-1 or AC-2. *Verify:* run record, routing evidence, and owner decision when applicable.

## Risks

The Fable-only frontier and Opus-only difficult route are unavailable during the outage. If the run needs one,
preserve its state and report the blocked rung. S45 is developed under the deployed scheduler and its new hold applies after S45 is deployed. The
demonstration ends at an independently reviewed PR with
passing CI. Formal GitHub approval and merge follow the repository's normal rules.

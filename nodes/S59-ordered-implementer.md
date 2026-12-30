# S59 — ordered-implementer

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S52 | C10 | M |

**Owns:** ordered binding validation in scheduler/targets.py, selection in scheduler/router.py, retry state in scheduler/roles.py, node dispatch instructions and templates, README.md guidance and new focused tests with Makefile entries.
**Resolves:** #414

## Purpose

An owner can prioritize specific implementer targets and spend one additional frontier attempt on a different family. Existing configurations keep S51 selection.

## Tests

- New target and router unit cases use fake accounts, repeated pools, mixed efforts and prices, and unavailable capabilities. Check both harnesses' exact launch arguments.
- New role transition and dispatch wording tests cover refusal scope, interrupted requests, independent checks and exhaustion. Keep frozen tests intact.

## Changes

1. Accept optional ordered selection on the implementer ladder binding and an explicit family on targets, required and nonblank for its last rung. Use stable family names across releases, pools and efforts. Document the issue's Economy through Frontier preferences as illustrative target references, with optional Luna inserted first and consecutive numbering from 1. Keep offline tier conversion and fixed bindings intact. *S59-AC-1.*
2. Apply SPEC §2 ordering after eligibility checks. Persist order mode, candidate identities, exclusions and reasons alongside selected target and claim. Keep S50 exact launches and all S51 admission checks. *S59-AC-2.*
3. Carry findings through failed work and persist the frontier family and extra attempt across restarts. Keep the original implementer guard and independent GREEN verification at each step, including difficult. Align dispatch instructions with the scheduler's remaining attempts. *S59-AC-3.*

## Gate

- **S59-AC-1** — A converted range policy keeps default selection. An ordered mixed-effort snapshot resolves each target's model, effort, pool and billing. Bad references, missing frontier family, invalid mode or unsupported combinations fail validation. README requires installed CLI and account evidence for true Codex max before advertising it. *Verify:* target validation fixtures and README sentence check.
- **S59-AC-2** — Reversing declaration order beats usage within ordered subscriptions only. Default and other roles retain S51 ranking. A model refusal leaves another same-pool target eligible, a pool refusal skips all its targets, and all-held initial routing waits without consuming work. Metered DeepSeek follows usable subscriptions within existing caps. Parked pools, excluded Google and MiniMax routes and unqualified harnesses stay unavailable in the issue fixture. Selected Claude and Codex argv match exact model and effort without max substitution. *Verify:* selector, claim and fake harness tests including refused claims and recorded reasons.
- **S59-AC-3** — A claimed GREEN failing independent checks advances with findings like any work failure. At the final ordered rung a failed Fable skips Fable variants and tries Opus, or Astra if Opus refuses before work. No eligible different family or failed extra work leads to one difficult request with history then the ordinary stop and question on failure. Verified GREEN anywhere goes directly to fresh independent review. Redelivery, resume and sideways refusals grant no extra attempts. *Verify:* durable request transition fixtures including no alternate, both retry outcomes, default budget and dispatch wording tests.

## Risks

- Inconsistent family names could make effort variants appear independent. Show the resolved families in the owner's validation view.
- A delayed refusal can arrive after a new claim. Scope transitions to the recorded request and claim.

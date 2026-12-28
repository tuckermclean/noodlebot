# S49 — inference-target-config

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S30, S31 | S50 | M |

**Owns:** the new `scheduler/targets.py` reader and validator, the offline conversion command, target configuration and cutover guidance in `README.md`, and new focused test files and fixtures with their Makefile entries.
**Resolves:** #440

## Purpose

A single owner file describes the inference the machine may use. An offline command checks a prospective configuration and prepares the owner's one-time conversion while the deployed loop continues building on its existing configuration.

## Tests

- A new target-config test covers the schema in SPEC §2, active OpenAI and Claude subscriptions, a Go subscription shared across different harnesses, models and API formats, one mixed-harness and mixed-effort rung, fixed roles and roles starting at different ladder entries. Invalid references, conflicting pools for one subscription ID, invalid window and model limit definitions, duplicate keys, missing roles, nonfinite prices and secret-bearing fields fail with path-specific redacted diagnostics.
- A new conversion test uses sanitized version 1 and version 2 examples. It checks explicit models and efforts, ambiguous or unmapped values, budget preservation, and repeated runs with no original file edits. Existing frozen tests and fixtures require no changes.

## Changes

1. Read and validate `~/.config/noodlebot/inference.json` in one module. Expose a typed, immutable snapshot and a redacted check/list view. Adapters contribute validation through the contract in S50. Structural validation runs offline. *S49-AC-1.*
2. Supply an owner-run conversion that expands old mappings and candidate ranges into explicit targets. Report ambiguities when role assignments or suffixes cannot share one ladder, when an effort was implicitly translated, or when billing or credential references need input. Accept owner-supplied choices and emit a candidate file to a separate path. Preserve budget, subscription attribution, pool names, limits, endpoint and secret references where they are expressible. Document validation and paired configuration/code rollback. *S49-AC-2.*

## Gate

- **S49-AC-1** — A valid configuration resolves every role to its exact target or a starting rung in the single ladder. Two routes using one subscription resolve to the same allowance and pool, with the configured windows and model limits intact. Different route-specific IDs for the same subscription model resolve to one model scope. Every invalid fixture is rejected without emitting credentials or partial effective settings. *Verify:* new offline target-config test.
- **S49-AC-2** — The converter produces deterministically valid candidates for unambiguous fixtures and reports concrete choices for ambiguous or unsupported inputs. The input files stay intact and a current loop has the same start behavior. *Verify:* conversion cases and the existing configuration regressions.

## Risks

- The old range-based policies can express multiple incompatible ladders. The conversion needs the owner's explicit composition in that case.
- Shared pools must retain stable names or the cutover needs an explicit accounting identity map.

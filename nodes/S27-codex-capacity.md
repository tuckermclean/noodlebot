# S27 — codex-capacity

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S26, T06 | S28, S45, W08 | S |

**Owns:** in `scheduler/capacity.py`, the rules of a profile whose harness is `codex` (never metered, `METERED=1`
refused for it, the hold of a Codex usage limit until its reported reset or `COOLDOWN`) and the probe's skip of a
profile whose harness has no small-model start; in `scheduler/loop.sh`, the status-log line of that skipped probe;
`scheduler/capacity-s27.test.sh` (new), `scheduler/loop-s27.test.sh` (new) and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #344

## Purpose
After this node the codex profile has its own capacity record under T06, like every profile. Its usage windows and its
hard limit come from what Codex reports (S25's `usage` events: a usage-limit rejection with its reset, and any plan-limit
reading Codex gives), and a Codex usage limit holds the codex profile until that reset while every other profile stays
eligible. The ChatGPT subscription is not metered: no admission budget or spending limit applies to it, and nothing
here enables paid overage. Codex has no small-model start, so T06's probe never runs for it.

## Tests
- `scheduler/capacity-s27.test.sh` (new), on `capacity.py` with session folders whose `harness` and `profile` are
  `codex` or `anthropic` and S25's recorded Codex usage-limit output translated into their `events.jsonl`:
  - A Codex usage limit with a reset holds `codex` until that reset: `select --profiles codex,anthropic` prints
    `anthropic` meanwhile and `codex` once the reset has passed; a Codex usage limit with no reset holds it for
    `COOLDOWN`; an `anthropic` rejected window does not hold `codex`.
  - `codex` is eligible with no `SPEND_LIMIT_USD`, takes no reservation and shows no spend; a profile file with
    `HARNESS=codex` and `METERED=1` is ineligible with a reason naming the key.
- `scheduler/loop-s27.test.sh` (new), the node's one end-to-end case, with the fake harness standing in for Codex
  configured without the small-model start and fake usage readings: under a soft hold with a stale reading on that
  profile, no probe starts and the status log says once why; T06's probe cases of other profiles are unchanged.

## Changes
1. **The hold.** `capacity.py` reads a codex session's readings from its `events.jsonl` as for any profile; a `usage`
   event with status `rejected` makes `codex` hard-held until its `reset`, or for `COOLDOWN` (T06) when it has none,
   and no other profile's record changes. *S27-AC-1, S27-AC-2.*
2. **Never metered.** A profile whose harness is `codex` is not metered: it needs no `SPEND_LIMIT_USD`, takes no
   reservation and is never held for spend; `METERED=1` in its file makes it ineligible, with the reason naming the key,
   since a subscription login has no per-call cost to account and a metered OpenAI API key is out of scope.
   *S27-AC-3.*
3. **No probe without a small-model start.** T06's probe runs only for a profile whose harness has the small-model start
   (S25: Codex has none); for any other the loop skips it and says so once per streak, and the hold releases on the next
   real reading or the reset. *S27-AC-4.*

## Gate
- **S27-AC-1** — A Codex usage limit with a reset in a codex session's events holds `codex` until that reset: `capacity.py select --profiles codex,anthropic` prints `anthropic` until then and `codex` after it, and an `anthropic` rejected window does not hold `codex`. *Verify:* `sh scheduler/capacity-s27.test.sh`.
- **S27-AC-2** — A Codex usage limit with no reset holds `codex` for `COOLDOWN` and no longer. *Verify:* `sh scheduler/capacity-s27.test.sh`.
- **S27-AC-3** — `codex` is eligible with no `SPEND_LIMIT_USD`, takes no reservation and shows no spend, and a profile file with `HARNESS=codex` and `METERED=1` is ineligible with a reason naming the key. *Verify:* `sh scheduler/capacity-s27.test.sh`.
- **S27-AC-4** — Under a soft hold with a stale reading on a profile whose harness has no small-model start, the loop starts no probe for it and says so once in the status log. *Verify:* `sh scheduler/loop-s27.test.sh`.

## Risks
- If Codex gives no plan-limit reading before its limit, the codex profile is never soft-held and is held only after a
  session hits the limit; the session that hit it ends as a limit exit and uses no start.
- Codex's reset time is read from its error; an absent or unreadable one falls back to `COOLDOWN`, so the profile may be
  tried again before the real reset, where Codex refuses again at no start's cost.

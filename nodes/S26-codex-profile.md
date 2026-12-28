# S26 — codex-profile

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | S25, S18, S23 | S21, S27, S30, S36, W08 | M |

**Owns:** in `scheduler/harness.py` and `scheduler/run-session.sh`, the per-profile backend selection (the profile's
harness: the built-in `codex` profile's, a profile file's `HARNESS` key, else `SCHED_HARNESS`), the check of a profile
file's keys against its harness, the refusal of a resume across harnesses, and a Codex session's model and effort
resolved from its policy copy and given to the Codex backend, with their lines in the docstring; in
`scheduler/harnesses/claude_code.py`, the profile key `HARNESS` in S18's profile file reading; in `scheduler/models.py`,
the tier mapping of a profile whose harness is `codex`; in `scheduler/loop.sh`, the selected profile's backend for the
loop's capability lines, preflight, process match and skill command, the profile given to the policy check when
`SCHED_HARNESS=codex` alone selects `codex`, and their lines in the header comment; in `README.md`, the Codex profile in
the "Inference profiles" section, its tier keys and the `HARNESS` key; in `AGENTS.md`, the rule that sessions never
read Codex's login folder; `scheduler/harness-s26.test.sh` (new), `scheduler/models-s26.test.sh` (new),
`scheduler/loop-s26.test.sh` (new), `scheduler/readme-s26.test.sh` (new) and their lines in the `Makefile`'s `TESTS`.
**Resolves:** #344

## Purpose
After this node an inference profile names its harness, so Codex is a profile like any other: `SCHED_PROFILE=codex` runs
the loop's sessions under the Codex backend on the owner's own ChatGPT login, read by Codex from its usual place, never
copied into a repository, state folder, log or prompt, never printed and never sent to another provider. A profile file
can name its harness with a `HARNESS` key, which is also how S21's local adapter, if it is needed, is chosen. The
credentials stay apart in both directions: a Codex session never sees the Claude OAuth token, an Anthropic-compatible
profile's token or a forge credential, and a Claude session never sees Codex's login. A conversation is never resumed
under another harness. Codex runs under the owner's model policy (S23) like any profile: a codex profile maps the tiers
`haiku`, `sonnet` and `opus` to GPT models with the keys `MODEL_HAIKU`, `MODEL_SONNET` and `MODEL_OPUS`, so
`models.json`'s roles apply under Codex unchanged, a tier it leaves unmapped holds starts before any session runs, and
each Codex session runs its role's mapped model and effort. This makes the profile usable on its own (with
`SCHED_PROFILE`); capacity is S27's and failover S28's.

## Tests
- `scheduler/harness-s26.test.sh` (new), with the fake `claude`, the fake `codex` of S25 and marker credentials (the
  OAuth token, a DeepSeek-style profile's `TOKEN_FILE`, the forge token script's output and a scratch `CODEX_HOME`
  login):
  - `SCHED_PROFILE=codex` with no `SCHED_HARNESS` and no profile file starts the session under the Codex backend; a
    profile file `HARNESS=codex` does the same under its own name; `SCHED_PROFILE=deepseek` (no `HARNESS`) and the
    built-in `anthropic` use the Claude Code backend; a profile file whose `HARNESS` names an unknown backend, or that
    sets a key its harness does not take (`AUTH`, `BASE_URL`, `TOKEN_FILE`, `MODEL` or `MODEL_SUBAGENT` with
    `HARNESS=codex`), makes `preflight` exit 2 naming the profile and the key; a codex profile file with `MODEL_HAIKU`,
    `MODEL_SONNET` and `MODEL_OPUS` passes.
  - With a policy copy (S23's `NOODLEBOT_MODELS` and `NOODLEBOT_MODEL_ROLE`) and a codex profile mapping each tier to a
    distinct marker GPT model, a Codex session's start and resume argv carry, for a role of each tier, `--model` with
    the model that tier maps to, and, for a role of each of the five efforts, the reasoning-effort setting S25's table
    gives (`max` as `xhigh`); no `haiku`, `sonnet`, `opus` or `claude-` value reaches the argv or environment; without a
    policy file the argv carries neither option.
  - The issue's credential-isolation test: the Codex session's environment, argv and prompts (the start prompt and the
    rendered system prompt) hold none of the Claude, DeepSeek or forge markers, and the Claude sessions' (anthropic and
    deepseek) hold no Codex marker and no `OPENAI_API_KEY` or `CODEX_API_KEY`; no marker appears in any event, log or
    state file.
  - `harness.py resume` of a state folder whose recorded harness differs from the selected profile's runs no command
    and exits 2 with a message; a same-harness resume runs as before.
- `scheduler/models-s26.test.sh` (new): `models.py check --profile` with a valid policy naming all three tiers passes
  for a codex profile mapping every tier (the built-in `codex` with a profile file of its name, and a file with
  `HARNESS=codex`) and passes for one mapping only the tiers the policy names; exits 1 with a line naming the tier and
  the profile for a codex profile leaving a named tier unmapped and for the built-in `codex` with no profile file; and
  accepts every one of the five efforts under a codex profile.
- `scheduler/loop-s26.test.sh` (new), the node's one end-to-end case, with the fake forge: a loop whose `SCHED_PROFILE`
  names a profile file with `HARNESS=fake` (the fake harness standing in for Codex) and a `claude` on `PATH` that fails
  any call starts a ready node through the fake harness, writes `profile` and `harness` in its state folder and names
  the profile in the start's status line.
- `scheduler/readme-s26.test.sh` (new): the README's Codex profile lines and the `HARNESS` key's row, and the
  `AGENTS.md` rule.
- The existing suite passes with its expectations unchanged.

## Changes
1. **The profile names its harness.** The built-in `codex` profile needs no file: its harness is `codex` and its
   credential is Codex's own ChatGPT login. A profile file may set `HARNESS=<backend>`; without it the profile's harness
   is `SCHED_HARNESS` (default `claude-code`), as today. `run-session.sh` starts each session through its profile's
   backend and records it in `<state-dir>/harness` (S25); the loop asks the selected profile's backend for its
   capability lines, `preflight`, process match and skill command. With `SCHED_PROFILE=codex`, `SCHED_HARNESS` need
   not be set; `SCHED_HARNESS=codex` alone still means the `codex` profile (S25). *S26-AC-1.*
2. **A profile's keys follow its harness.** S18's keys (`AUTH`, `BASE_URL`, `TOKEN_FILE`, `MODEL`, the tier keys and
   `MODEL_SUBAGENT`) are the Claude Code backend's. A profile whose harness is `codex` takes `HARNESS` and the tier keys
   `MODEL_HAIKU`, `MODEL_SONNET` and `MODEL_OPUS`, each naming a GPT model, and none of the others (Codex's login is its
   own credential, and it has no endpoint, no single-model key and no subagent override). The built-in `codex` profile
   takes its tier keys from a profile file of its name, as the built-in `anthropic` may have one. A key its harness does
   not take, or an unknown `HARNESS`, is an error at loop start naming the profile and the key. *S26-AC-1.*
3. **Credentials stay apart.** Before any start the child's environment loses every backend's provider variables
   (S25), then gets only the selected profile's: a Codex session's environment, argv and prompts hold no Claude,
   Anthropic-compatible or forge credential, and a Claude session's hold no Codex login, `OPENAI_API_KEY` or
   `CODEX_API_KEY`. The sessions' rules in `AGENTS.md` gain Codex's login folder (`$CODEX_HOME`, default `~/.codex`)
   beside `~/.config/noodlebot/`: a session never reads it. *S26-AC-2, S26-AC-5.*
4. **No resume across harnesses.** `harness.py resume` refuses, with exit 2 and a message and no command run, a state
   folder whose recorded harness is not the selected profile's backend; S18's cross-profile guard keeps the loop from
   asking for one, and this makes a mistaken call harmless. *S26-AC-3.*
5. **Documentation.** The README's "Inference profiles" section gains the Codex profile: `SCHED_PROFILE=codex`, the
   owner's `codex login` with the ChatGPT account as its credential, read by Codex from its usual place and never
   copied, the keys a Codex profile file takes (`HARNESS` and the tier keys `MODEL_HAIKU`, `MODEL_SONNET` and
   `MODEL_OPUS`, each a GPT model, which the model policy needs mapped for every tier it names), and that
   role-dispatching sessions do not run on it until S29's run shows they can; the Tuning table gains the `HARNESS` key.
   *S26-AC-5.*
6. **No setting, no change.** With no `HARNESS` key and no `SCHED_PROFILE=codex`, every session's backend, argv and
   environment are exactly as before. *S26-AC-6.*
7. **The model policy under a codex profile (`scheduler/models.py`).** `models.py check --profile <name>` for a profile
   whose harness is `codex` (the built-in `codex`, or a profile file with `HARNESS=codex`) passes when every tier the
   policy names is mapped by the profile's tier key, and reports each tier it leaves unmapped as a problem naming the
   tier and the profile, as for any profile: S23's native-endpoint rule (no `BASE_URL` maps every tier) does not apply
   to it, so the built-in `codex` with no profile file maps no tier. Every one of the five efforts is valid under it,
   since S25's table maps the one Codex lacks. The loop's check (S23 change 2) is given `codex` when
   `SCHED_HARNESS=codex` alone selects it, so an unmapped tier holds new starts with S23's status-log line before any
   Codex session runs. *S26-AC-7.*
8. **Each Codex session's model and effort.** With a valid policy file, a session whose profile's harness is `codex`
   gets its role's pair from its policy copy (S23's `NOODLEBOT_MODELS` and `NOODLEBOT_MODEL_ROLE`): `harness.py` gives
   the Codex backend's start and resume the GPT model the profile maps the role's tier to and the role's effort, which
   S25 passes as Codex's model option and reasoning-effort setting. No tier alias or Claude model id reaches Codex.
   Without the file the backend is given neither and Codex's configured default runs. *S26-AC-8.*

## Gate
- **S26-AC-1** — `SCHED_PROFILE=codex` with no `SCHED_HARNESS` and no profile file, or a profile file with `HARNESS=codex`, starts sessions under the Codex backend; profiles without `HARNESS` use `SCHED_HARNESS` as before; an unknown `HARNESS`, or a key the profile's harness does not take (`AUTH`, `BASE_URL`, `TOKEN_FILE`, `MODEL` or `MODEL_SUBAGENT` under `codex`), makes `preflight` exit 2 naming the profile and the key, and a codex profile file with `MODEL_HAIKU`, `MODEL_SONNET` and `MODEL_OPUS` passes. *Verify:* `sh scheduler/harness-s26.test.sh`.
- **S26-AC-2** — With marker credentials for the OAuth token, a profile's `TOKEN_FILE`, the forge token and Codex's login, the Codex session's environment, argv and prompts hold no Claude, Anthropic-compatible or forge marker, the Claude sessions' hold no Codex marker, `OPENAI_API_KEY` or `CODEX_API_KEY`, and no marker appears in an event, log or state file. *Verify:* `sh scheduler/harness-s26.test.sh`.
- **S26-AC-3** — `harness.py resume` of a state folder whose recorded harness is not the selected profile's backend runs no command and exits 2 with a message; a same-harness resume runs as before. *Verify:* `sh scheduler/harness-s26.test.sh`.
- **S26-AC-4** — A loop whose `SCHED_PROFILE` names a profile file with `HARNESS=fake`, with a `claude` on `PATH` that fails any call, starts a ready node through the fake harness, writes `profile` and `harness` in its state folder and names the profile in the start's status line. *Verify:* `sh scheduler/loop-s26.test.sh`.
- **S26-AC-5** — The README's "Inference profiles" section names `SCHED_PROFILE=codex`, the ChatGPT login read by Codex from its usual place and never copied, the codex profile's tier keys `MODEL_HAIKU`, `MODEL_SONNET` and `MODEL_OPUS`, the `HARNESS` key (also in the Tuning table) and that role-dispatching sessions do not run on Codex yet; `AGENTS.md` says sessions never read Codex's login folder. *Verify:* `sh scheduler/readme-s26.test.sh`.
- **S26-AC-6** — With no `HARNESS` key and no codex profile selected, sessions' backends, argv and environments are unchanged and the existing suite passes with its expectations unchanged. *Verify:* `sh scheduler/harness-s26.test.sh` and the PR's CI run of `make test`.
- **S26-AC-7** — With a valid policy naming `haiku`, `sonnet` and `opus`, `models.py check --profile` passes for a codex profile (the built-in `codex` with a profile file of its name, and a file with `HARNESS=codex`) that maps every tier the policy names, accepts each of the five efforts under it, and exits 1 with a line naming the tier and the profile when the profile leaves a named tier unmapped, the built-in `codex` with no profile file included. *Verify:* `sh scheduler/models-s26.test.sh`.
- **S26-AC-8** — With a policy copy and a codex profile mapping each tier to a distinct marker GPT model, a Codex session's start and resume argv carry `--model` with the model the role's tier maps to, for a role of each tier, and the reasoning-effort setting of S25's table, for a role of each of the five efforts; no tier alias or `claude-` id reaches its argv or environment; without a policy file the argv carries neither option. *Verify:* `sh scheduler/harness-s26.test.sh`.

## Risks
- A Claude session runs as the same user as Codex and could read Codex's login file from disk; the environment, argv
  and prompts are what the tests check, and `AGENTS.md`'s rule is what keeps sessions out of the folder.
- The three tier keys are the whole mapping for now: one GPT model per tier, the efforts fixed by S25's table. Issue
  #345 generalises it into a model catalog with numbered tiers: each catalog model names its pool, harness, model id and
  the efforts it supports, so a codex profile's tier keys become catalog entries of the codex pool, S25's effort table
  becomes each model's supported efforts, and the router picks among the models of a role's tier, horizontally across
  pools such as `codex`, rather than one model per alias.
- Until S28, the codex profile is chosen only by pinning `SCHED_PROFILE`; a loop pinned to it starts no role-dispatching
  session (S25's roles check), so its node work waits until the owner switches back.

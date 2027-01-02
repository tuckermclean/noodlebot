# noodlebot — Specification

## 0. What this is

noodlebot is the n00dl3b0t's automation. A scheduler builds a repository's planned work, its node
graph, with unattended Claude Code sessions, test-first, and hands every result to the owner as a pull
request or a question. It runs on one machine, for several repositories, as the GitHub App
`n00dl3b0t`. noodlebot is itself one of those repositories: its own work is planned and built the same
way.

## 1. Principles

1. **The owner sets the rules and merges the plan.** Bots never push to `main`, change branch protection
   or repository settings, or merge a spec or adoption PR. Only the reviewer App may approve or request
   changes on a PR, and only for the exact head it reviewed. A node PR is merged by the forge's own
   auto-merge, under the branch protection the owner sets, once the auto-gate holds at its head (the
   reviewer App's approval at that head is one of its points); the loop only turns auto-merge on. Spec
   and adoption PRs, and approvals of frozen-test changes, stay the owner's alone. Every result reaches
   the owner as a PR, a comment or a question.
2. **Not precious.** Every piece can be thrown away and rebuilt from Git and GitHub: a closed status
   issue is replaced, a lost worktree recreated, a restarted loop takes over running sessions. A failing
   part logs its failure and the rest carries on.
3. **Repository-agnostic.** Nothing in the scheduler or the plugin names one repository. A
   repository's own facts (its documents' authority, role agents, commands, porting rules) live in that
   repository's `AGENTS.md`, section "Building a node".
4. **Credentials stay outside.** They live in `~/.config/noodlebot/`, are fetched per command, and are
   never printed, logged, committed or stored in Git configuration. Sessions get them only through the
   token script.
5. **Tested.** `make test` covers every scheduler path end to end, with fake `gh` and `claude`, and runs
   in CI on every PR.
6. **Safe to change while running.** Scripts a running loop or session executes are replaced (write a
   new file, then rename it), never edited in place: bash reads a script as it runs it.
7. **Forge- and harness-agnostic.** The scheduler, the skills and the session templates reach the code
   forge and the agent harness only through backend interfaces. GitHub and Claude Code are backends like
   any other, chosen per loop (default `github`, `claude-code`).
8. **An inference market, not a model hierarchy.** Models, harnesses, pools, reasoning efforts, role ladders and
   budgets are the owner's configuration, never code. Each role starts at the least expensive qualified tier with
   capacity and moves up only on an attempt's actual failure or a reviewer's findings. An exhausted pool moves the work
   sideways, not up. Subscription allowances are used before metered inference, metered spend stays within the owner's
   monthly budget, and no single provider can stop the work. Durable work and evidence survive every change of model or
   harness, and verified throughput, first-pass success, rework and effective cost are measured.

## 2. Architecture

- `scheduler/`: `loop.sh` (one loop per repository: `loop.sh <owner/name>`), `run-session.sh` (one
  unattended session), `ready.py` (which nodes may start), `release-markers.sh` (answers and merged
  spec PRs), `issues.py` (issues the owner labels `noodlebot`), `report.py` (the status issue),
  `status.sh` (a terminal view), `move-runtime.sh` (the one-time move of an older installation's runtime
  folders to the runtime root), and the session templates `unattended.md` and
  `unattended-triage.md`.
- `container/`: the image (`Containerfile`, the entrypoint that puts the live checkout on the home volume and starts the
  loops), `compose.yaml` for one host and `k8s/` for a cluster (one replica), with `.containerignore` and the image
  workflow `.github/workflows/image.yml`.
- `plugin/`: the Claude Code plugin every session loads (`--plugin-dir`): the skills
  `/noodlebot:node` (build a node) and `/noodlebot:triage` (fit an issue into the graph), and the graph
  regime's spec checker `plugin/skills/node/check-regime.py`.
- Runtime, outside any checkout: the runtime root `$NOODLEBOT_DATA` (default `~/.local/share/noodlebot`)
  holds `repos/<name>` (a clone per repository), `worktrees/<name>/<ID>` (one per running node) and
  `state/<name>/` (logs, markers, the status issue's state, archived evidence). Every loop and helper
  must see the same `NOODLEBOT_DATA`; the root may not lie inside a Git working tree.
- **The graph regime.** A repository under it has `docs/graph.yaml` (nodes with id, name, deps,
  track, summary), one spec per node `nodes/<ID>-<name>.md`, and an `AGENTS.md` "Building a node"
  section. `check-regime.py` checks the first two. A graph may also carry `groups:`, a list of systems, each with
  subsystems that list node ids, giving a node one primary subsystem (nodes W15–W17); it changes no dependency, state
  or scheduling decision.
- **Adopted repositories** (nodes A02–A08). A repository brought into the regime by `/noodlebot:adopt` has its whole
  existing code in the graph, not only the work still to do. A node has a `status`: `planned` (work to build, the
  default), `imported` (code that already exists, described by its spec) or `pinned` (imported, with every criterion
  shown by a test or superseded by a later node's). It names the files it owns as `owns:` globs, and every tracked file is owned by exactly one node or
  listed under `out_of_scope:` with a reason, lies in an adoption area still to map, or is one of the
  regime's own files. The graph's `gate:` names the repository's one test command and the
  failures it already had when adopted (`known_red`). While an adoption is in progress, `adoption: {areas: [...]}` lists
  the parts of the code still to map; the graph itself is the record of what has been mapped. Imported and pinned
  nodes are done: they are never started and they satisfy deps. A node's change stays within its own files and its
  deps' files; behaviour of imported code it keeps is pinned by a test before the code is changed, and behaviour it
  changes is superseded by its own criteria. A graph with none of
  these fields means what it always has.
- **The reviewer** (nodes G12, S16, S17, G13, U08). A second GitHub App, separate from `n00dl3b0t` and with its own
  token script, reviews every open PR of the owner's or of `n00dl3b0t`'s own (by its exact App login, from the
  loop's own setup) from a branch of the repository itself (never a fork's, a stranger's or another bot's) at each new head once the head has settled and its CI has finished. A read-only
  session with no forge credential writes a JSON review that `scheduler/reviewer.py draft` checks (the verdict
  follows the findings), and the loop posts it as one review at that head through a forge profile that allows only
  reviews and the reviewer's own threads. Its `request_changes` at a PR's current head is feedback like the owner's.
  It never approves a frozen-test change the owner has not approved, nor a change that needs the owner's decision.
- **Backends.** The forge interface (`scheduler/forge.py`, node G04) and the harness interface
  (`scheduler/harness.py`, node S08) are core's only way to the code forge and the agent harness; what
  only makes sense for one backend (the GitHub App token script, gist publishing and the Pages
  workflow, Claude Code's plugin manifest and hook wiring, the parsing of stream-json) lives in that
  backend, and core turns a capability off, with one logged line, when the loop's backend lacks it.
- **The auto-gate** (nodes G14, G15, U09). A node PR of the bot's merges by the forge's own squash auto-merge once five
  points hold at its head: the reviewer App's approval of that head, every check there passed (never re-run), no
  unapproved frozen-line change, a clean ownership check and no spec-file change, no protected path (the repository's
  `.noodlebot/protected-paths` at the base branch's tip, plus `.noodlebot/**`, `.github/**`, `AGENTS.md` and
  `CLAUDE.md`; a `Makefile` change that only adds the PR's new test files to its `TESTS` list does not count), and a
  30-minute window after the approval with no owner comment or changes-requested review and no `hold` label. The loop
  then turns auto-merge on and marks that head with the `noodlebot/auto-gate` commit status, which the base branch's
  rules require from the bot's App; it does nothing while they do not. Only the loop marks a PR: a session's forge CLI
  refuses both marks, and the gate undoes any mark it has no record of making. Spec and adoption PRs are never gated.
### Inference targets

The inference market uses the owner's numbered ladder for the qualification and escalation described in §1.
Subscriptions are the primary deployment. OpenAI and Anthropic (Claude) are active, and OpenCode Go
is the next planned subscription integration. Metered targets use the same selection and guard rules.
The owner alone maintains `~/.config/noodlebot/inference.json`. The scheduler validates it as a
whole before a new start and uses one immutable snapshot for selection, dispatch and accounting. JSON
object keys are unique. Names are stable identifiers. The file has one schema version and these types.

| Type | Fields |
|---|---|
| Subscription | Named service account and its allowance, with quota source and external credential reference when needed, supported windows and applicable model limits. One subscription can serve several models, harnesses and API formats through several provider routes. |
| Provider | Named endpoint and API format or adapter-native service, with an external credential reference and request-header requirements as needed. The harness obtains transport credentials at execution time. |
| Pool | Named admission boundary with concurrency and reservation settings. A subscription pool references one subscription and may set quota policy overrides. All targets drawing from the same subscription use its single pool. Metered pools may specify a spend cap. |
| Target | Named tuple of harness, provider, exact provider model ID, exact effort and pool. Billing is either subscription or metered with decimal USD rates per million tokens for input, output and applicable cache buckets. A target's billing mode agrees with its pool's admission policy. |
| Ladder | One ordered list of rungs, numbered consecutively from 1. Each rung contains a nonempty ordered list of distinct target names. A target may appear in several rungs. |
| Role binding | Exactly one fixed target or one starting rung of that ladder, for orchestrator, pickup, triage, tester, implementer, slice reviewer, final reviewer and difficult. The eligible suffix supplies the ladder attempt budget. A fixed binding supplies one work attempt. |

Every subscription, provider, pool and target reference must resolve. The selected adapter validates the
specific endpoint, API format, model, effort and required headers and exposes the supported role and
session capabilities. A subscription target uses a provider route configured for the referenced account.
A mismatch or unsupported model or effort yields an explicit validation error. A known but temporarily unavailable
target can be configured and remains ineligible until its required checks pass. The deployed schema
uses no profile aliases or ordinal model tiers. The operator converts old owner files once, validates
the candidate before activation and can roll back using the paired prior release and configuration.
Runtime records from earlier releases remain readable. The shared monthly budget remains in
`~/.config/noodlebot/budget` and uses UTC months.

The blended price of a metered target weighs its input and output rates by the owner's `token_mix`, an optional
top-level object of `inference.json`: `{"input": n, "output": n}`, finite non-negative numbers, not both 0, and
`{"input": 3, "output": 1}` when absent. The price is the input rate times `input / (input + output)` plus the output
rate times `output / (input + output)`. Cache rates are not part of it. An offline, read-only command shows the token
mix observed in recorded usage beside the configured one, so the owner can set it.

The optional top-level object `subscription_ranking` of `inference.json` has two settings for the least-used order,
each off when absent. With `shared_windows`, the admitted subscriptions are compared on the account-wide window kinds
that every one of their pools with a reading reports. A reported window past its reset counts as unused, a window a
pool does not report is left out of the comparison for all of them, and a pool with no reading ranks as unused. With
`fewer_claims_on_tie`, subscriptions with exactly equal usage are ordered by fewer running and pending claims of their
pools, then declaration order. Neither setting changes admission: every hold and limit applies to every reported
window, compared or not.

For a fixed binding, capacity unavailability waits on that target. For a ladder binding, selection
is confined to the current rung. Among candidates admitted by capability, freshness, capacity and spend,
the router prefers subscriptions with usable allowance, least used first, then metered targets by
the owner's blended price. Declaration order breaks ties. An implementer ladder binding can opt into
ordered selection. For that role only, declaration order then ranks admitted subscriptions first
and admitted metered targets second, preserving the same admission checks. Ordered frontier
targets carry an explicit model family. After failed work on that final rung, the implementer
gets at most one extra work attempt on the first eligible different family with prior findings.
If none qualifies or the extra work fails, the ladder is exhausted. A scoped provider refusal tries other
eligible candidates in the same rung. When none qualify, the role waits with the same attempt count.
Only an actual failure of that role moves it up a rung. A review verdict requesting changes goes
back to implementation. After the last work attempt fails, the existing single `difficult` request
uses its binding with the prior evidence and the same guard, then the workflow stops for the owner
if it fails. Each decision records the candidate reasons and the target claimed. Claims, pool spend
limits and the monthly budget gate every admitted metered start.

The harness registry is the only dispatch surface. Each adapter implements target validation and
capability discovery, guarded start and resume, event normalization and replay, normalized results
and tokens. Backend-specific credential handling, endpoint setup, process invocation and guard
registration stay in the adapter. The adapter supplies required provider headers using its native
transport or a supported mapping. When a provider requires a session header, its value stays stable
for the conversation across requests and resume. A fresh conversation has its own identity.
Start receives the resolved target, worktree, prompt, session kind and guard identity. Resume also
receives the pinned conversation identity and requires the same harness, provider route, model, effort and
pool, including its subscription identity where applicable. A different target identity may start a fresh
conversation using the durable work and evidence.
Capabilities identify supported session kinds, roles and operations. A guarded kind requires verified
enforcement before launch and independent result checks before handoff, including evidence of effective
confinement when hook failure could otherwise allow the action.

A normalized result carries terminal outcome, final text, execution identity and observed token
counts with missing counts identified. Metered runs use the rate card pinned at admission, applied to
normalized disjoint billable token buckets. Unknown spend remains explicit and conservatively reserved.
A subscription owns its quota source and refresh policy. A subscription source may read provider usage
directly or consume evidence produced by a client, such as Claude Code logs or Codex's read-only
refresh. Admission, ranking and status use the same store, keyed by subscription, window and scope.
Subscriptions show utilization, reset and observation age from that store. Supported windows can
include rolling, weekly and monthly limits, with provider-supplied reset times. A model-scoped
observation applies only to that model across the subscription’s routes. Routes using different spellings
of the same model resolve to the same subscription model identity for quota. A provider can also publish a model-specific monthly dollar
equivalent for consuming the shared allowance. Go publishes these equivalents and reports account-wide
rolling, weekly and monthly usage through [its usage API](https://opencode.ai/docs/go/#usage).
The store distinguishes published limits from observed utilization and keeps missing readings explicit.
Unavailable usage information never stops a start on a subscription pool: a window that is not reported, or a
reading that is missing, stale, expired, unsupported, timed out or unreadable, holds nothing by itself. A reported
window is held to its limits until its reset, also after a later read fails, and a provider's rejection holds through
its reset. Status shows a missing or old reading as such, never as measured free capacity. Metered spending budgets
and holds that are not about subscription usage are separate rules. Probe and refresh operations are bounded. Existing sessions keep their claims,
guard rules and result checks as the next selection changes.

## 3. Node spec template

Every `nodes/<ID>-<name>.md` follows this template (`docs/graph.yaml` names its headings):

```markdown
# <ID> — <name>

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now / later | <deps or none> | <nodes that depend on this, or none> | S / M / L |

**Owns:** <paths this node creates or changes>

## Purpose
2–4 sentences: what exists afterwards that did not before.

## Tests
The tests this node adds (and existing tests it extends), and what each shows.

## Changes
Each change, numbered, with the criterion it produces.

## Gate
- **<ID>-AC-1** — <one testable statement>. *Verify:* <the test, reached by `make test`, or a recorded run>.

## Risks
Bullets: unverified behaviour, what could go wrong in production.
```

- AC ids are `<ID>-AC-<n>`, numbered from 1 and never reused. Sizes: S is under a day, M two or three
  days, L more.
- A node is done when every criterion passes in CI on `main` and the owner has merged its PR. An imported or pinned
  node (an adopted repository's existing code) is done by declaration.

## 4. Open decisions

None.

## 5. Conventions

- Branches `node/<ID>-<name>` (one node per PR, squash-merged) and `spec/<topic>` (spec changes).
- A PR body or commit message names an issue with a closing keyword only where it is meant to close it.
- Write specs and docs as the current state; change notes go in commit messages.

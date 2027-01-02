# noodlebot

**noodlebot turns a written plan for a piece of software into working, tested code, while you do something else.**
You decide what gets built and approve every change. AI agents do the building, around the clock.

## Why you'd want it

Building software is mostly a long list of small jobs: add this feature, fix that, make this faster. Each job is quick
to describe but takes hours of someone's careful work. AI coding agents can now do much of that work, but used directly
they need a person beside them, starting each task, watching it, and checking the result. The person becomes the
bottleneck again.

noodlebot removes that babysitting. You write the plan once, as a list of small jobs, each with a description and a
check that proves it is done. From then on, noodlebot runs on its own:

- **It works through the list by itself**, day and night. It starts a job as soon as the jobs it depends on are
  finished, runs several at once, and picks up where it left off after an interruption.
- **Every result waits for your approval.** A finished job arrives as a *pull request*: a proposed change you can read,
  comment on, and accept or turn down. Nothing becomes part of the project until you accept it. When a job needs a
  decision only you can make, it stops and asks you in plain words, and carries on once you answer.
- **The work checks itself.** Each job writes its tests first (small programs that prove the job is done), builds
  until they pass, and is reviewed by a second agent before it reaches you. Every pull request is tested again
  automatically, and you see the result.
- **It keeps you informed.** One short log a day, as a GitHub issue, says what started, what finished, what it cost
  and what is waiting on you, and GitHub notifies you of each step.
- **It stays within your AI plan.** It watches your usage and stops starting new work before you hit your limit, so
  you can still use your AI yourself.

You spend your time on the decisions only you can make, not on typing code or minding agents.

## How it works

The plan lives in the project itself, as a set of short documents. Each document describes one job (a *node*): what
it must do, how to check it, and which other nodes it depends on. noodlebot then repeats one cycle:

1. **Pick.** It finds every node whose dependencies are finished.
2. **Build.** It starts an AI session on each one, in its own private copy of the project.
3. **Hand over.** The session either opens a pull request with the finished, tested work, or asks you a question.
4. **You decide.** You answer the question or review the pull request. To accept it, you *merge* it.
5. **Repeat.** Your merge finishes that node, which may unlock others, and the cycle carries on.

New ideas don't need a full plan. Label an ordinary GitHub issue `noodlebot`, and it drafts the new node for you to
approve. One machine can do this for several projects at once. noodlebot is built this way itself: its own plan is in
`docs/graph.yaml` and `nodes/`.

## What you'll need

- A **GitHub** repository for each project, and a **GitHub App** for noodlebot to act as (here, `n00dl3b0t`).
  The App can propose changes but never accept them.
- An **AI plan** for the agents (it runs Claude Code sessions today).
- A **Linux machine** that stays on, or a container host ([Setting it up](#setting-it-up)).
- **The plan:** a `docs/graph.yaml` and a `nodes/` folder in the project. For a project without one, the
  `/noodlebot:adopt` skill drafts it from the code and your answers.

The rest of this page is for running it. How noodlebot is built is in [`SPEC.md`](SPEC.md) (design) and
[`AGENTS.md`](AGENTS.md) (working on its code).

## Your part, day to day

| Something to do | Where you see it | What you do |
|---|---|---|
| A node has a **question** | a comment on the node's issue, and a line in the daily log | Reply on that issue in plain words ([Answering a question](#answering-a-question)). |
| A **node PR** is ready (finished work) | a pull request on a `node/<ID>-<name>` branch | Review it. Comment to have the bot change it; merge it when it's right. |
| A **spec PR** is ready (a change to the plan) | a pull request on a `spec/...` branch, from a question or a labelled issue | Merge it, and the node is built (again) to the new plan. |
| You want **something new built** | | Label an issue `noodlebot` ([Handing an issue to the bot](#handing-an-issue-to-the-bot)). |
| A node is **FAILED** (it gave up) | the daily log, `nbctl.py status` | Read why, fix the cause, delete the marker ([Troubleshooting](#troubleshooting)). |

noodlebot does everything else by itself: it starts sessions, resumes them after a usage limit or a restart, updates
pull requests that clash with newer work, and installs its own updates.

## Watching it: the daily log

Each repository gets one log issue a day, "noodlebot log <date>", labelled `noodlebot-status`:
[open `noodlebot-status` issues](https://github.com/tuckermclean/noodlebot/issues?q=is%3Aissue+label%3Anoodlebot-status+is%3Aopen).

- Its **body** is the status table: what waits on you, the running sessions with their latest narration, usage and the
  deployed commit.
- Its **comments** are the day: the morning overview first, then one line per start, end (with its cost), release,
  merge and question, so GitHub notifies you.
- At the first run on a new date the loop posts the day's summary on the old issue, closes it, opens the new one, links
  the two and tries to pin the new one. Closing today's issue yourself is fine: the loop opens another.

`scheduler/report.py` writes it after each 60 s tick. Its failures go to `state/<name>/report.log` and never stop the
loop.

From a terminal:

    scheduler/nbctl.py status                # throttle, deploy, one line per repository
    scheduler/nbctl.py status <owner/name>   # one repository: sessions, what waits on you, nodes, open PRs
    watch -n 10 scheduler/nbctl.py status <owner/name>
    scheduler/nbctl.py events                # follow the events as they happen

`scheduler/attempt_stats.py [--repo <owner/name>] [--since YYYY-MM-DD] [--until YYYY-MM-DD] [--json]` prints the
attempt figures of each model from the role-run ledgers for a date range (the last 7 days by default): the first-attempt
pass rate, the fail rate by reason, the slices that reach attempt 4 or stop, the cost per completed slice and the
reviewers' request-changes rate.

`scheduler/attempt_stats.py --full [--json] [--repo <owner/name>] [--since YYYY-MM-DD] [--until YYYY-MM-DD]` prints the
extended figures instead (version 2; `--json` gives the object of `daily()`, without it a table): per local day,
repository, role, model and pool, the launches, retries, refusals, interrupted launches, missing verdicts, usage and cost,
the judgments by attempt number (the difficult fallback apart), the reviews and the slices (on the day of their last
run). `reviewed` gives the reviews by the reviewed attempt's model and pool, and `coverage` the last evidenced day and
the undated, missing and conflicting evidence of each repository. Without `--full` the figures above do not change.

## Answering a question

A session that needs a decision stops, and the loop posts the question as a comment on the unit's **home issue**. For
a node that is the first issue on its spec's **Resolves:** line, or a "Build <ID> <name>" issue labelled `noodlebot-unit`
that the loop opens for it; for a triage it is the labelled issue itself. A new question reopens a closed home issue.

- **Reply on that issue in plain words** ("Q1 approve, Q2 as recommended"). Only the repository owner's comments count.
  Your comment gets a +1 and becomes the unit's answer within about a minute (the next GitHub check). The node then
  starts again with 2 fresh starts, at its turn in the start queue and unless the throttle holds, and reads every
  answer so far. A local `ANSWER.md` (below) is taken within seconds.
- If several questions are open on the same issue, start with the ID (`B03: ...`). You can also reply on the daily log
  issue, starting with the ID (or `#<N>:` for a triage).
- **Locally**, write `ANSWER.md` next to the question:
  `$NOODLEBOT_DATA/state/<name>/node/<ID>/QUESTION.md` → `.../ANSWER.md`. Write it to a temporary name and `mv` it into
  place, so the loop never reads half a file.

If your answer approves a spec change, the session opens a `spec/<ID>-*` PR and the node waits for it. Merge the PR and
the node starts again on the new spec at its next turn (the log says so when it has to wait).

## Reviewing and merging PRs

- **The owner sets the rules and merges the plan.** Bots never push to `main`, change branch protection or repository
  settings, or merge a spec or adoption PR. Only the reviewer App may approve or request changes on a PR, and only for
  the exact head it reviewed. A node PR is merged by the forge's own auto-merge, under the branch protection the owner
  sets, once the auto-gate holds at its head (the reviewer App's approval at that head is one of its points); the loop
  only turns auto-merge on. Spec and adoption PRs, and approvals of frozen-test changes, stay the owner's alone. Every
  result reaches the owner as a PR, a comment or a question.
- **Until the auto-gate is built** (issue #175), you merge node PRs too (squash), as you merge spec and adoption PRs.
- **Comment or review on a bot PR** to have it changed: the loop collects your comments and reviews and starts a feedback
  session for that PR, which pushes the change and replies.
- A node PR that conflicts with `main` gets an update session by itself.
- On a node PR, each pushed head gets its CI result and a fresh review's verdict as comments on the node's home issue.
- A merged node closes its home issue once every node resolving it is merged and nothing on it is still open.

## Handing an issue to the bot

Add the `noodlebot` label to an issue. Only labels the repository owner adds count. The loop triages it when no other
triage runs (`/noodlebot:triage <N>`): the result is a **spec PR** that fits the issue into the graph, or a **comment** that
answers it, and the label becomes `noodlebot-triaged`. Merge the spec PR and the new or amended node is built like any
other.

## Controlling it

| To | Run |
|---|---|
| Start every loop (and the API) | `scheduler/loops.sh start` |
| See them | `scheduler/loops.sh status` |
| Restart dead loops on a timer | `scheduler/loops.sh watch-unit` prints a systemd service and timer for `loops.sh watch` and the commands that install them; you run those once per machine |
| Stop every loop | `scheduler/loops.sh stop`, or `touch ~/STOP` (sessions keep running) |
| Stop one repository's loop | `touch ~/STOP-<name>` |
| Let a FAILED node or issue start again | `rm` its `FAILED`, or the API's `DELETE .../failed` ([API](#api)) |
| Start one node the throttle holds | `POST .../nodes/<ID>/release` ([API](#api)) |
| Put one issue's work first, and let it wait for the throttle | label it `noodlebot-priority`, or `POST .../priority/<issue>` ([API](#api)): the label orders the work and respects the throttle, the API mark too |
| Let one issue's work start despite the throttle's soft holds | label it `noodlebot-priority-no-throttle` (create the label once with `scheduler/labels.py ensure-no-throttle --repo <owner/name>`). When `SCHED_MAX` or the machine budget is full, a node of that issue takes the slot of the loop's youngest running session that is not a no-throttle unit's: that session is paused, keeps its work and is resumed with its conversation once a slot is free. A triage, update or feedback unit of that issue pauses nothing. Only the loop's own sessions are paused, and `noodlebot-priority` never pauses one. |
| Retry a rejected deploy, or roll back | `POST /v1/deploy/retry`, `POST /v1/deploy/rollback` ([API](#api)) |

- **`loops.sh watch`** (run by that timer) restarts a dead loop and the API with the settings of the last `loops.sh start`,
  never after `loops.sh stop` or while a STOP file exists. A loop that is running but whose heartbeat is older than
  `LOOPS_STALE` seconds (default 1800) is not signalled: `watch` notes it in `state/watch.log` and comments once on the log
  issue. `LOOPS_WATCH_EVERY` (default `5min`) is how often the printed timer runs `watch`.
- With `~/.config/noodlebot/units` and `systemctl --user` answering, `start` also sets up a transient user timer
  `noodlebot-watch` that runs `loops.sh watch` every `LOOPS_WATCH_EVERY`, with the `NOODLEBOT_DATA` and `PATH` of that
  `start`, unless it is already active. `stop` stops it. `status` then has one more line naming the active watch timers
  (system, user or none). The system timer from `watch-unit` also survives the end of the user manager.
- After the deploy that brings this, run `loops.sh stop` and `loops.sh start` once so `state/loops.env` is recorded: a loop started by an older `start` left no settings, and `watch` restarts it without them.
- **Stopping a loop never stops a session.** Sessions run detached; a restarted loop takes over the running ones.
- `start` starts the loops that are not running and removes a stale `~/STOP-<name>`; it refuses while `~/STOP` exists.
- Loops run in tmux sessions `sched-<name>` (the API in `sched-api`). Use `loops.sh`, not tmux, to start and stop them.
- With `~/.config/noodlebot/units`, `start` and `status` also check lingering (`loginctl show-user`, read only) and says so when it is off:
  a logout then stops the loops and the API; `loginctl enable-linger <user>` (run by you, never by `loops.sh`) keeps them.
  Without the file, `start` prints one line saying the loops run in the calling shell's session.
- A forge that lacks a feature the loop uses (the site, pinning, resolving threads, visibility) gets one status line
  per loop start, `forge <name> lacks <capability>: <feature> off`, and that feature is skipped.
- Only one loop runs per repository (a lock in its state folder). Each repository has its own lock, state, clone,
  worktrees and log issue.

## Setting it up

You need: Linux, bash, git, gawk, python3 with PyYAML, `gh`, tmux, Node, the Claude Code CLI, and podman if the
repositories' builds use containers. Or run [the container](#running-it-in-a-container), which has all of it.

1. Clone noodlebot to `~/gitrepos/noodlebot`. This checkout is the **live checkout** the loops run from and deploy into:
   don't work in it.
2. Fill the config folder `~/.config/noodlebot/` (never part of any repository):

   | File | What it is | Needed |
   |---|---|---|
   | `repos` | The repositories to build, one `[<forge>:]<path>` per line (`owner/name` means `github:owner/name`), `#` comments allowed. | yes |
   | `token` | An executable that prints a GitHub App installation token for the repository it's given (`token owner/name`). | yes |
   | `oauth-token` | The Claude Code credential the sessions use. | yes |
   | `gitconfig` | Git identity for the container's sessions' commits. | container only |
   | `units` | Present (its contents do not matter): `loops.sh start` runs the tmux server in a systemd user unit, `noodlebot-loops`, so the loops outlive the login session. Without a user manager or without the file the loops run in the calling shell's session. | no |
   | `deploy-ci` | Deploy on CI instead of local tests ([How it deploys itself](#how-it-deploys-itself)). | no |
   | `gist`, `gist-token`, `site` | The status site ([Status site](#status-site)). | no |
   | `housekeeping` | Present (its contents do not matter): the loops keep the disk in hand. At most once a day (`SCHED_HOUSEKEEP_EVERY`), and once more when the disk hold engages, one loop removes the podman images no name points at and the unused images that can be pulled again, and the `buildah*` folders older than a day in the build folder (`SCHED_BUILD_TMP`). Images built on the machine are kept, and the status issue's Disk line shows how many and their size. The image step waits while a session runs, and both steps wait while a podman or buildah process runs. Every tick the free disk is read: below `SCHED_DISK_MIN_GB` no new session starts ([Tuning](#tuning)). Without the file nothing changes. | no |

3. `scheduler/loops.sh start`, then `scheduler/loops.sh status`.

At its first start in a repository the loop creates the labels `noodlebot`, `noodlebot-triaged`, `noodlebot-status` and
`noodlebot-unit`.

### Tuning

Set these in the environment of `scheduler/loops.sh start`; it passes them to each loop (`USAGE_*`, `SCHED_*`, `PICKUP*`
and `NOODLEBOT_DATA`), for example `USAGE_7D_PACE=0 scheduler/loops.sh start`. Only loops that `start` launches get
them: a running loop keeps its settings, so `scheduler/loops.sh stop` first, then start with the new ones.

| Variable | Default | What it does |
|---|---|---|
| `NOODLEBOT_DATA` | `~/.local/share/noodlebot` | The runtime root ([Where things are](#where-things-are)). Every loop and tool must see the same one. |
| `USAGE_5H_LIMIT` | `0.90` | **The throttle:** no new session starts while the 5-hour usage window is projected to pass this by its reset. Running sessions are never stopped. |
| `USAGE_7D_PACE`, `USAGE_7D_MARGIN` | `1` (on), `0.10` | The throttle also holds while the 7-day window is more than the margin ahead of pace; `USAGE_7D_PACE=0` turns that weekly pace hold off. |
| `USAGE_PROBE` | `1` | When the throttle holds for a soft reason, a probe: one small session that refreshes a profile's usage reading; `0` turns the probes off. It takes the profile's capacity like a session. |
| `USAGE_PROBE_AGE` | `900` | A probe starts only when the newest reading of the held profile is older than this many seconds. |
| `USAGE_PROBE_EVERY` | `300` | At most one probe starts across the machine per this many seconds. |
| `METERED` | `0` | Profile key (in the profile's file, [Inference profiles](#inference-profiles)): `1` bills each call, so its sessions reserve against the admission budget. |
| `SPEND_LIMIT_USD` | none | Profile key: the **admission budget**. No session is admitted whose reservation would take the profile's settled, unknown and reserved spend past it. A metered profile with no finite value starts nothing (`capacity.py` refuses it: "no finite SPEND_LIMIT_USD"), so `none` is not unlimited. It is not the provider's own cap or balance. |
| `SPEND_UNKNOWN_USD` | `1.00` | Profile key: the charge for a result whose cost is unknown, and for a session that ends with no result. |
| `SPEND_RESERVE_USD` | `1.00` | Profile key: the reservation each admitted session makes, released when its result settles its actual cost. |
| `MONTHLY_USD` | none | Not a profile key: the owner's monthly budget for every metered profile together, in the file `~/.config/noodlebot/budget` (`MONTHLY_USD=<amount>`); see the paragraph below the table. Only the owner sets or raises it. |
| `MAX_SESSIONS` | none | Profile key: the most sessions running under the profile at once, across every repository. |
| `COOLDOWN` | `300` | Profile key: seconds the profile stays out of use after a `rate`, `network`, `server` or `timeout` provider error that gives no `Retry-After`, after a start timeout or a hang, and after a hard limit whose reset is unknown ([Failover and recovery](#failover-and-recovery)). |
| `QUALIFIED` | unset (unqualified) | Profile key, for the [local profile](#local-inference): `1` marks it qualified, which is set only after the owner accepts its recorded real workload. Any other value, or none, leaves it unqualified: infrastructure support, not the independence baseline. |
| `SCHED_MAX` | `0` (no cap) | The most sessions a loop runs at once. |
| label `noodlebot-priority` | none | Not a variable: the owner's label on an issue orders that issue's units (triage, nodes, feedback, updates) ahead of the others, and they respect the throttle: while it holds for any reason (the 5-hour projection, the 7-day pace, or a rejected window) they wait, with one status line per wait. The API mark does the same. With `SCHED_RAMP=0` priority changes nothing. |
| label `noodlebot-priority-no-throttle` | none | Not a variable: the owner's override. It lets that issue's units start while the throttle holds for a soft reason (the 5-hour projection or the 7-day pace), ahead of the `noodlebot-priority` ones. It passes the soft holds only, never a hard hold (a rejected window or the 5-hour `allowed_warning` hold), and, with `SCHED_MAX` or the machine budget full, a node of that issue takes the slot of the loop's youngest running session that is not a no-throttle unit's: that session is paused, keeps its work and is resumed with its conversation once a slot is free. A triage, update or feedback unit of that issue pauses nothing. Only the loop's own sessions are paused, never another repository's, and `noodlebot-priority` never pauses one. Create the label once with `scheduler/labels.py ensure-no-throttle --repo <owner/name>`. |
| `SCHED_RAMP`, `SCHED_START_GAP` | `1`, the tick | The start queue: new sessions start one per gap across all loops (triages, updates and resumes first). `SCHED_RAMP=0` starts every ready unit at once. |
| `SCHED_STARVE` | `21600` | A unit waiting longer than this (seconds) goes first. |
| `SCHED_TICK`, `SCHED_POLL` | `60`, `2` | Seconds between GitHub checks, and between local checks. |
| `SCHED_HARNESS` | `claude-code` | The agent harness the sessions run in: `claude-code` (the default, Claude Code on its own login) or `codex` (Codex on the owner's ChatGPT login, checked by `codex login status`, never an OpenAI API key). Under `codex`, role-dispatching sessions (node builds, updates and feedback) do not run unless the guard hooks are available and routed role requests are in use (a valid version 2 policy and a catalog; S42): then the loop starts them with Codex's per-session guard hooks, and triage and adoption sessions always run. The per-role and per-kind statement is in "Roles and session kinds under Codex" of [`scheduler/harnesses/README.md`](scheduler/harnesses/README.md). The tester, implementer and reviewer run as role sessions under Codex when `scheduler/harnesses/codex-roles` names them (S42: all three), and the sandbox and guard hook each role runs under are in [Codex role sessions](scheduler/harnesses/README.md#codex-role-sessions). Every role session's result is checked by the scheduler (`role_check.py`), whatever the harness, when its worktree is a git repository (every unit's is); a worktree that is not one is not checked, and `run-session.sh` says so on stderr; a role session that is killed, or stopped with its unit's session, is checked by the loop once it is gone. |
| `SCHED_PROFILE` | `anthropic` | The [inference profile](#inference-profiles) the sessions run under: its endpoint, credential and model aliases. Unset means the built-in `anthropic` profile, unless `SCHED_PROFILES` is set: then the first eligible profile of its order runs each start ([Failover and recovery](#failover-and-recovery)). |
| `SCHED_PROFILES` | unset | The order of [inference profiles](#inference-profiles) to try, comma-separated (for example `anthropic,deepseek`): each start takes the first eligible one, and an unavailable one is skipped. With `SCHED_PROFILE` set too, it must be the order's first entry, else the loop exits 2; a name with no profile file (other than `anthropic`) exits 2. See [Failover and recovery](#failover-and-recovery). |
| `HARNESS` | unset: the profile's own harness, else `SCHED_HARNESS` | Profile key (in the profile's file, [Inference profiles](#inference-profiles)): the harness that runs the profile's sessions, `claude-code`, `codex` or `fake`. |
| `SCHED_START_TIMEOUT` | `120` | Seconds a started session may take to write its first `start` event. Past that the loop stops it as a timeout, an infrastructure failure: the start is given back, the profile goes into its cooldown and the unit moves to the next eligible profile. |
| `SCHED_HANG` | `900` | Seconds a running session may go with its raw log neither growing nor being written, and no live child process (a tool, a subagent or a command) under it, before the loop counts it as hung. A session with a live child, a log that grew, or a process in the stopped state (`T`) is not a hang. A session whose log already holds its final non-error result is ended as finished (an exit-0 end); any other hang is the unit's own failed start: its start stays counted, no profile is held, it restarts on its first eligible profile, and a second hang in a row writes FAILED. A hang whose log holds a `provider_error` keeps that error's handling and hold instead. |
| `SCHED_SCOPE_ISSUES` | unset (no scope) | The [work scope](#work-scope): a comma- or space-separated list of issue numbers (each with an optional `#`); only work belonging to them starts. A setting that is present but empty, or has no valid number, holds all work. |
| `SCHED_THROTTLE`, `SCHED_REPORT`, `SCHED_SITE` | `1` | `0` turns off the throttle, the daily log, the status site. |
| `SCHED_DISK_MIN_GB` | `5` | **The disk hold:** below this many GB (of 10^9 bytes) free on the runtime root's filesystem, no new session starts and the status issue says why, as while the throttle holds. Running sessions go on, and an idle one at the usage limit is still resumed. `0` turns the hold off. |
| `SCHED_HOUSEKEEP_EVERY` | `86400` | Seconds between housekeeping runs (the `housekeeping` file in [Setting it up](#setting-it-up)); a disk hold that engages starts one run. |
| `SCHED_BUILD_TMP` | `/var/tmp` | The build folder whose `buildah*` folders housekeeping removes once they are older than a day. Empty or a relative path means `/var/tmp`. |
| `SCHED_TEST_SLOT` | unset (off) | A file path: the lock that the large local test runs take turns on. A `scheduler/runtests.sh` run of at least `SCHED_TEST_SLOT_FILES` test files holds an exclusive lock on that file until it ends, so the large runs of every session on the machine run one at a time; a run that finds it held prints `SLOT waiting` and waits. It is set in the environment the loops are started with (`loops.sh start` passes it on). |
| `SCHED_TEST_SLOT_FILES` | `50` | The threshold for `SCHED_TEST_SLOT`: a run of at least this many test files (counted after `TEST_SHARD`) takes the slot. A value that is not a positive whole number means `50`. |
| `PICKUP`, `PICKUP_RUNS`, `PICKUP_CEILING` | `1`, `12`, `90%` | The small-model step that places owner comments the log can't: on or off, runs per 5-hour window, no run above this usage. |

The monthly budget is one file for the whole machine, `~/.config/noodlebot/budget`, holding a line `MONTHLY_USD=<amount>` (a finite number, zero or more). With it, a metered session is not started when its reservation would take the month's metered spend past the budget, even under its own `SPEND_LIMIT_USD`. The month's spend is the settled and unknown charges of every metered profile dated in that UTC calendar month, plus the reservations held now and those of sessions that ended without a result that month, so a new month starts from zero with nothing to reset. Subscription profiles are not counted, and running sessions are never stopped. Without the file nothing changes; a file that cannot be used starts no metered session until it is fixed. Only the owner sets or raises it: no scheduler command or session writes the file. The status issue's Usage section and `scheduler/status.sh` show the month's line.

## Inference profiles

A session runs under a named *inference profile*: the endpoint it talks to, the credential it sends and the model
aliases it uses. With `SCHED_PROFILE` unset it runs under the built-in `anthropic` profile: today's OAuth credential,
no extra endpoint and the CLI's own model names, exactly as before. With `SCHED_PROFILES` set, each start instead takes
the first eligible profile of that order ([Failover and recovery](#failover-and-recovery)).

A profile is a file `~/.config/noodlebot/profiles/<name>` (mode 0600) of `KEY=value` lines:

| Key | What it is |
|---|---|
| `HARNESS` | The harness that runs the profile's sessions: `claude-code`, `codex` or `fake`. Unset, it is `codex` for the built-in `codex` profile, else `SCHED_HARNESS` (default `claude-code`). A profile whose harness is `codex` takes no `AUTH`, `BASE_URL`, `TOKEN_FILE`, `MODEL` or `MODEL_SUBAGENT`. |
| `AUTH` | `oauth`, `api-key` or `none`: where the credential comes from. |
| `BASE_URL` | The Anthropic-compatible endpoint (`api-key` and `none` need it). |
| `TOKEN_FILE` | For `AUTH=api-key`: an absolute path to the credential file, outside any repository. |
| `MODEL` | The model for everything a tier does not name. |
| `MODEL_HAIKU`, `MODEL_SONNET`, `MODEL_OPUS` | The three tiers' model aliases (a missing one falls back to `MODEL`). |
| `MODEL_SUBAGENT` | The model subagents run on (missing: `MODEL_SONNET`). |

The credential lives in `~/.config/noodlebot/` only (a Codex profile's login is Codex's own, see below): it is never
part of a repository, and never in an argv, an event log or a state file. `AUTH=oauth` reads
`~/.config/noodlebot/oauth-token` (the built-in `anthropic` profile's own file
is never read); `AUTH=api-key` reads its `TOKEN_FILE`; `AUTH=none` sends no credential. A missing or unreadable
credential, an unreadable profile or an unknown name stops the loop at its start, naming the profile.

The tested DeepSeek Flash configuration, with the DeepSeek key in `~/.config/noodlebot/deepseek-key`:

    # ~/.config/noodlebot/profiles/deepseek (mode 0600)
    AUTH=api-key
    BASE_URL=https://api.deepseek.com/anthropic
    TOKEN_FILE=/home/you/.config/noodlebot/deepseek-key
    MODEL=deepseek-flash[1m]
    MODEL_HAIKU=deepseek-flash[1m]
    MODEL_SONNET=deepseek-flash[1m]
    MODEL_OPUS=deepseek-flash[1m]
    MODEL_SUBAGENT=deepseek-flash[1m]

Then start every loop under it with `SCHED_PROFILE=deepseek scheduler/loops.sh start`.

**Codex profile.** `SCHED_PROFILE=codex` names the built-in `codex` profile, which needs no file and whose harness is `codex`: its
sessions run under Codex on the owner's ChatGPT login. Capacity selection for Codex starts also applies S27's provider
rejection hold and S45's subscription quota hold (see below).
The login is made with `codex login` on the ChatGPT account, and
`codex login status` checks it: an API key is never used. Codex reads the login from its own login folder (`$CODEX_HOME`,
default `~/.codex`), and it is never copied into a repository, a state folder, a log or a prompt, never printed and never
sent to another provider. A profile file with `HARNESS=codex` (under any name) is a Codex profile too. The credentials stay apart:
a Codex session never sees the Claude token, a provider's token or a forge credential, and a Claude session never sees
Codex's login.

A profile file with `HARNESS=codex` takes the tier keys `MODEL_HAIKU`, `MODEL_SONNET` and `MODEL_OPUS`, each naming a GPT
model; a file named `codex` gives the built-in `codex` profile its tier keys. The model policy needs every tier it names
mapped under the codex profile: a tier the profile leaves unmapped holds new starts before any session runs, and
`models.py check --profile` reports it. A key a codex profile does not take (`AUTH`, `BASE_URL`, `TOKEN_FILE`, `MODEL` or
`MODEL_SUBAGENT`) is an error at the loop's start, naming the profile and the key. An example file, with placeholder model
names for the owner's GPT models:

    # ~/.config/noodlebot/profiles/codex (mode 0600)
    HARNESS=codex
    MODEL_HAIKU=gpt-example-small
    MODEL_SONNET=gpt-example-medium
    MODEL_OPUS=gpt-example-large

Role-dispatching sessions do not run on Codex unless S42's guard hooks and routed role requests are configured; with both,
guarded role-dispatching sessions run under Codex. With `SCHED_HARNESS=codex` alone, the loop uses the built-in `codex`
profile for capacity checks, including S27 provider rejections and S45's quota hold, without adding a profile-order
fallback. Use `SCHED_PROFILE=codex` or include `codex` in `SCHED_PROFILES` to configure the profile order and failover.

With capacity selection and `SCHED_THROTTLE=1`, `capacity.py` reads `account/rateLimits/read` through Codex's app server,
using the same inherited Codex login context as routed sessions and without starting a model turn. Unavailable usage
information never stops a start: a reply with no usable window, a timeout, a remote error, an unavailable CLI, an
unreadable or missing cache, and a failed quota lock or refresh add no hold of their own, and ordinary, priority and
guarded role starts are admitted where no retained window holds them; a failed lock uses the cache. The capacity status
shows a missing reading, or one past its reset, as missing or expired, with no percentage presented as current
headroom. Each Codex window is read by its own duration. A reply with only the weekly
window, as codex-cli 0.180.0 gives, is a reading of that window; a missing, ambiguous or malformed window is not reported,
and a valid window beside it is still applied. A reported window is held to its limit until its reset: the five-hour
window holds every new Codex start, priority and guarded role starts included, once actual use reaches
`USAGE_5H_LIMIT` (default 90%), and the projection and the weekly pace hold ordinary starts. Each window keeps its own
reset and read time until that reset, when a later read fails and when a later reply does not carry it, and its holds
last until that reset however old its read is; a read older than 120 seconds is shown as expired. A provider rejection
holds through its reset. The last normalized reading is shared across selectors and profile aliases: it is reused for 60
seconds, and refresh attempts are at least 60 seconds apart. Priority passes the existing soft projection and weekly-pace
holds but cannot pass the five-hour reserve or S27's provider rejection. Other eligible profiles remain available for
failover. `SCHED_THROTTLE=0` turns off the quota reserve, and the loop's own profile selections then pass the soft
holds as priority starts do; a routed start without priority, or `capacity.py select` without `--priority`, is still held
by them. S27's provider rejection still applies.

Usage is kept per profile in `usage.json` (`profiles` entries), so one profile's windows and holds never hold
another's sessions; the throttle, the pickup run and the daily log read the selected profile's view.

Each profile's capacity is kept in `state/capacities.json` under the runtime root: its windows and when each reading was
observed, whether it is available and the reasons a selection of it would be refused (`refuse`), its cooldown, its running
count and cap, and, when `METERED=1`, its settled, unknown, reserved and exposure spend. `capacity.py` replaces it under a
lock, and a restarted `capacity.py` reads it back to the same eligibility. The admission budget (`SPEND_LIMIT_USD`) is
noodlebot's own ceiling: it admits a session only while the session's reservation (`SPEND_RESERVE_USD`) fits within it, and
a session already running is never cut off, though it may spend more than its reservation. A provider's own cap or balance
is a different number, recorded beside the budget with `scheduler/capacity.py provider --profile <name> --cap <usd>` (or
`--balance <usd>` for the balance); a cap or balance below the admission budget makes the profile ineligible. The report
and `scheduler/status.sh` label the provider's limits separately from noodlebot's budget.

## Local inference

A local Anthropic-compatible inference server, on this machine or one the owner runs, can be a profile like the ones in
[Inference profiles](#inference-profiles). Its sessions go through the existing Claude Code backend, with no commercial
quota behind them. The profile stays off until the owner enables it: it is not in `SCHED_PROFILES` by default. The owner
adds `local` to that comma-separated list to enable it; failover tries the listed profiles in order, so the position of
`local` is the owner's choice.

Its file is `~/.config/noodlebot/profiles/local` (mode 0600), with the keys of the profile table above:

    # ~/.config/noodlebot/profiles/local (mode 0600)
    BASE_URL=http://127.0.0.1:<port>
    AUTH=none
    MODEL=<the server's model>
    MODEL_HAIKU=<the server's model>
    MODEL_SONNET=<the server's model>
    MODEL_OPUS=<the server's model>
    METERED=0

`BASE_URL` is the endpoint: an Anthropic-compatible one, reachable on this machine. `AUTH=none` sends no credential, for a
server that checks none. `AUTH=api-key` with a `TOKEN_FILE` sends a local key from a file outside any repository instead.
`MODEL`, `MODEL_HAIKU`, `MODEL_SONNET` and `MODEL_OPUS` name the server's models; a missing tier alias falls back to
`MODEL`. `METERED=0` says the profile bills nothing, so no admission budget holds it. Leave `HARNESS` unset, so its sessions
use the existing `claude-code` harness; no separate backend exists for the profile.

`AUTH=none` means that any process that can reach the endpoint can use it, with no login. Bind `BASE_URL` to this machine
(the loopback address `127.0.0.1`), not to a network address, unless the owner means to share the server.

`QUALIFIED` says whether the profile counts as the independence baseline. Leave it unset until a recorded real workload has
run on the local endpoint: one real node on a scratch repository, built test-first with tools and ending in its PR.
`QUALIFIED=1` is set only after the owner accepts that record. Until then the profile is unqualified.

An unqualified profile is infrastructure support: it may be configured for manual use, but it is not the independence
baseline, and the operational definition of inference independence is not met by it. The status issue's Usage section and
`scheduler/status.sh` show `local: qualified` or `local: unqualified`, and show no local line while the profile file does
not exist.

## Failover and recovery

With neither `SCHED_PROFILES` nor `SCHED_PROFILE` set, nothing here applies: every unit starts on the built-in `anthropic`
profile, as before. With either, each session start takes the first eligible profile of the order and runs under it, and
its status line names the profile. The order is `SCHED_PROFILES`, comma-separated. With `SCHED_PROFILE` set too, it must be
the order's first entry, else the loop exits 2. With `SCHED_PROFILE` alone, the order is that one profile and nothing fails
over. An unknown name exits 2. A listed profile whose credential is missing or unreadable, or whose profile file is
unreadable, is logged once as unavailable and skipped, and the loop starts anyway. With every profile unavailable or held,
it holds its work and says why.

**The hard limit.** A session that ends on its plan's usage limit makes its profile ineligible until the reset the limit
names, or for `COOLDOWN` when no reset is known. The same tick's next start takes the next eligible profile. Sessions
already running on that profile are not stopped. An idle session waiting on the limit is stopped as soon as its own profile
is held and another profile of the order is eligible, before its reset, and it restarts there in the same worktree and
branch. With no other eligible profile it waits for the reset, as before.

**The fresh restart.** A restart on a different profile is a new conversation, never a `--resume` of the old session. The
worktree, its commits, brief, frozen tests and evidence stay as they are, and the uncommitted changes are saved in the
unit's leftover patch. The rendered resume section names the old and the new profile and says the old conversation is not
available on the new one, so the run carries on from what the worktree holds. A restart on the same profile still resumes
its conversation.

**The cooldown and the holds.** A session that ends with a provider error (a `provider_error` event, see
`scheduler/harnesses/README.md`) and has no PR or question gives its start back, writes no FAILED, and holds its profile:

- `rate`, `network`, `server` and `timeout`: a cooldown of the `Retry-After` the error gives, else `COOLDOWN`.
- `auth` (401 or 403, or a rejected login): the auth hold lasts until the profile's credential file changes.
- `balance` (402, or a credit balance too low): until the owner refreshes the profile's capacity with
  `scheduler/capacity.py refresh --profile <name>`, or a later probe or session succeeds. No credential change is needed.

The unit then restarts on the next eligible profile. An error that matches no kind is an ordinary failed start: it uses a
start like any failed try, so it cannot retry without bound.

**The start timeout and the hang.** A started session that writes no `start` event within `SCHED_START_TIMEOUT` seconds
(default 120) is stopped as a timeout: the start is given back, the profile is in its cooldown and the unit moves to the
next eligible profile. A running session whose raw log has neither grown nor been written for `SCHED_HANG` seconds
(default 900), with no live child process (a tool, a subagent or a command) under it, is stopped as a hang. A hang is not
charged to a profile: its start stays counted, no profile is held and the unit restarts on its first eligible profile (a
second hang in a row writes FAILED, so a unit that hangs every time cannot retry without bound). A hang whose log holds a
`provider_error` keeps that error's handling and hold, as for any provider error. A session whose log already holds its
final non-error result is ended as an exit-0 end of that session, not as a hang, and the status line says it had finished.
A session whose process is in the stopped state (`T`) is not a hang; the silence window starts again when it runs.

**The stranded PR.** A node session that ends with a PR and no question, after a hard limit or a provider error, and whose
PR's head has no `Fresh review` comment, is left without its review: it is stranded. The loop restarts it on an eligible
profile (a fresh conversation when the profile changed), so its final review follows. With no eligible profile, the PR
becomes one **Waiting on you** item that names the PR and the reason. A PR whose head has a `Fresh review` comment, and a
session that ended normally, are left as they are; a session that left a question waits for its answer.

**No eligible profile.** When no profile of the order is eligible, the unit keeps its place and waits: it takes no turn,
uses no start and writes no FAILED. The status log says why once per streak, the report says the unit waits for an
inference profile, and it starts at its turn once a profile is eligible.

## Model policy

The owner chooses the model and the reasoning effort of each role in `~/.config/noodlebot/models.json`. Without that file
nothing changes: every session starts with the argv and environment it had before, and the status log has no policy line.

The file is one JSON object of these keys, each required, and no other key at any level:

    {
      "version": 1,
      "orchestrator": {"model": "opus", "effort": "high"},
      "triage": {"model": "sonnet", "effort": "medium"},
      "tester": {"model": "haiku", "effort": "xhigh"},
      "slice_reviewer": {"model": "sonnet", "effort": "high"},
      "final_reviewer": {"model": "opus", "effort": "max"},
      "pickup": {"model": "haiku", "effort": "low"},
      "implementer": {"ladder": [{"model": "haiku", "effort": "medium"}, {"model": "sonnet", "effort": "max"}]}
    }

| Key | Its sessions |
|---|---|
| `version` | must be the number `1` |
| `orchestrator` | a node build, a follow-up, a node-PR or spec-PR update, a feedback session, an adopt session, and a resume or restart of these |
| `triage` | an issue's triage session, and its resume or restart |
| `pickup` | the small session of the pickup run |
| `tester`, `slice_reviewer`, `implementer`, `final_reviewer` | the dispatches inside a session (S24); `final_reviewer` also the reviewer App's review session (S17). This version checks them and passes none of them to a session |

`model` is a tier alias, `haiku`, `sonnet` or `opus`. `effort` is one of `low`, `medium`, `high`, `xhigh` or `max`. The
`implementer` key holds `{"ladder": [...]}`, a non-empty list of `{"model", "effort"}` rungs.

Refused under every profile: a raw model id (a model name with a digit, a slash or a dot, such as `claude-opus-5-5` or
`deepseek-flash[1m]`), `inherit`, any other value that is not a tier, an unknown key and a missing key. Under a profile that
has a `BASE_URL`, a tier the profile does not map is refused too: a tier needs its `MODEL_HAIKU`, `MODEL_SONNET` or
`MODEL_OPUS` key, or `MODEL`. The built-in `anthropic` profile and a non-codex profile without a `BASE_URL` map all three
tiers. A codex profile (the built-in `codex`, or a file with `HARNESS=codex`) maps a tier only by its `MODEL_<TIER>` key
(`MODEL` and `BASE_URL` play no part). The built-in `codex` with no profile file maps none, so a policy that names a tier
needs a `codex` profile file with that tier's key.

The loop checks the file at the start of every tick, under the selected profile (`SCHED_PROFILE`; `codex` when
`SCHED_HARNESS=codex` alone selects it; else `anthropic`). While the file is invalid, or cannot be read (a folder, a FIFO,
no permission), no new session starts: no node, follow-up, triage, update, feedback, adopt, resume or pickup run. Running
sessions go on. The status log gets one line that names the file and its first problem, said once for each change of that
problem. A `model` value that is no tier is quoted in that line (as JSON, up to 60 characters), so it can show a raw model
id; a version or an effort value is never quoted. Once the owner fixes the file, the next tick starts the waiting work. A
check that does not finish within 10 seconds holds the tick the same way.

Each session start copies the file into the session's state folder (a `models.json` there, checked before the start; the
pickup run's copy is `pickup/models.json`) and, under version 1, gives the session `NOODLEBOT_MODELS`, the copy's path, and
`NOODLEBOT_MODEL_ROLE`, its role. The session reads only its copy, so an edit of `~/.config/noodlebot/models.json` after the
start changes nothing that runs. Under `claude-code` the backend passes the role's pair as
`--model <tier> --effort <effort>` and sets no `CLAUDE_CODE_SUBAGENT_MODEL`, so the Agent tool's own model parameter
of each dispatch is what runs. The profile's tier aliases are set as before. Under `codex` the backend passes the
profile's GPT model for the role's tier as `--model` and the effort as `-c model_reasoning_effort=<effort>` (`max` as
`xhigh`). A tier the profile leaves unmapped, or whose `MODEL_<TIER>` value is a tier alias or a `claude-` id, fails the
start (exit 2) instead of running another model.

Under version 1, a tier the harness refuses (the CLI reports the model as unavailable) ends that session with the refusal
in its record. No session starts with another model in its place. That end is a failed start like any other: it uses one
of the unit's starts, and once they are used the unit is `FAILED`.

To check the file by hand, run `python3 -I scheduler/models.py check ~/.config/noodlebot/models.json` (add
`--profile NAME` to check the tiers against a profile). It prints `OK` and exits 0, or one line per problem and exits 1; it
exits 2 when the file cannot be read.

Version 2 lets the owner name tiers instead of models. A file says `"version": 2`, and each role holds a ladder of
rungs, `{"ladder": [...]}`: the roles `orchestrator`, `triage`, `pickup`, `tester`, `slice_reviewer`,
`final_reviewer` and `implementer` as in version 1, and the role `difficult`, for a problem that a role's own ladder
did not resolve. Each role is required, and no other key is allowed at any level, as in version 1. Version 1 files
are unchanged: they are checked as described above.

Each rung is `{"tiers": [LO, HI], "effort": E}`. The tiers are a range of the catalog's tiers: integers with
0 <= LO <= HI <= 6, a range within 0 to 6. `E` is one of `low`, `medium`, `high`, `xhigh` or `max`. A ladder is a
non-empty list of rungs, and each rung's LO and HI are at least the previous rung's. A rung names no model, since the
models are the catalog's: a rung with a `model` key is refused.

The role `difficult` has exactly one rung: in the example below its one rung is tiers 5 to 6 with effort `high`.

Here is a version 2 file. Each rung needs a catalog model that qualifies for it, so this one is valid against a
catalog whose models include one at tier 2 with `medium` among its efforts, one at tier 4 with `high` among its
efforts and one at tier 5 with `high` among its efforts:

    {
      "version": 2,
      "orchestrator": {"ladder": [{"tiers": [4, 5], "effort": "high"}]},
      "triage": {"ladder": [{"tiers": [2, 2], "effort": "medium"}]},
      "pickup": {"ladder": [{"tiers": [2, 2], "effort": "medium"}]},
      "tester": {"ladder": [{"tiers": [4, 5], "effort": "high"}]},
      "slice_reviewer": {"ladder": [{"tiers": [4, 5], "effort": "high"}]},
      "final_reviewer": {"ladder": [{"tiers": [5, 5], "effort": "high"}]},
      "implementer": {"ladder": [{"tiers": [2, 2], "effort": "medium"}, {"tiers": [4, 4], "effort": "high"},
                                 {"tiers": [5, 6], "effort": "high"}]},
      "difficult": {"ladder": [{"tiers": [5, 6], "effort": "high"}]}
    }

`python3 -I scheduler/models.py check FILE --catalog CATALOG` checks a version 2 file against the catalog (see
[Model catalog](#model-catalog)). Each rung needs at least one catalog model whose tier is in the rung's range and
whose efforts include the rung's effort; a problem line names the role and the rung. `--profile` plays no part in a
version 2 file, whose pools are the catalog's, so it is ignored.

Without `--catalog` a version 2 file is refused: `check` exits 1, and its first line is
`version: version 2 needs the catalog`. The loop passes `--catalog` when `~/.config/noodlebot/catalog.json` exists, so a
valid version 2 file starts sessions ([Routed starts](#routed-starts) below). With no catalog file the loop checks the file
without one, so it holds a version 2 file as it holds an invalid one: no new session starts while the file says version 2,
and the status log names that first line.

`python3 -I scheduler/models.py rung FILE --role ROLE --rung K` prints rung K of the role's ladder, counted from 0, as
`LO HI EFFORT LENGTH`: its tiers, its effort and the number of rungs in the ladder. Past the ladder's end it exits 1
with nothing on stdout. It checks the file's shape and needs no catalog.

`python3 -I scheduler/router.py pick --policy FILE --catalog CATALOG --role ROLE --rung K` picks a model for a rung.
Its candidates are the catalog's models that qualify: the tier is in the rung's range, the efforts include the rung's
effort, neither the model nor its pool is excluded (`--exclude-model`, `--exclude-pool`), the pool is in `--pools` when
that is given, and the pool's harness has each `--needs` capability.

The candidates are put in order before any is asked. A subscription model comes before every metered model. Among the
subscription models, the one whose pool's most used window is least used comes first, so the allowance with the most
room is spent first; a pool with no reading counts as 0, and so does every pool when there is no readable capacity
record. Metered models follow, cheapest first by blended price: the input price times the input share of `token_mix`
plus the output price times the output share, the two shares summing to 1. A tie keeps the catalog's order.

The router asks T06's selection (`capacity.py select`, with `--priority` when given, which lets a soft hold through)
for each candidate's pool, once per pool and in that order. The first pool selected keeps T06's claim and reservation,
and its candidate is the pick; no other pool is asked, so the chosen pool alone holds the claim. A pool the selection
refuses is passed over: its other candidates are refused with the same reason, and the router asks the next candidate.
The reasons are `capacity.py`'s, such as a soft hold, `MAX_SESSIONS`, the admission budget or a cooldown.

The pick prints one JSON object with `name`, `pool`, `harness`, `model`, `tier`, `effort` and `rung`, and exits 0.
With no pool selected it prints `none`, then one line per qualified candidate with its outcome, takes no claim and
exits 1. A bad argument or file exits 2 with a message. Each decision, a pick or `none`, appends one line to
`$NOODLEBOT_DATA/state/routes.jsonl`: the time, the unit (from `--unit`, as `KIND/ID`), the role, the rung, its tiers
and effort, each candidate's order key and outcome, and the pick. Under a version 2 policy and a valid catalog the
loop's sessions start on the pick (see [Routed starts](#routed-starts) below).

### Routed starts

**The routed start.** Under a version 2 policy and a valid catalog ([Model catalog](#model-catalog)), `router.py start`
decides the model and pool of every session the loop routes. Today the loop routes the node build, follow-up, update,
feedback, adopt, triage and pickup starts: it asks the router before each one. A session given a role key (the reviewer
App's review session, S17) will be routed the same way once S17 lands; nothing routes it until then. The pool of the pick
becomes the session's profile, the session runs on the pick's model id and effort, and the start's status line names the
model and the pool.

**The rung.** A unit's start k uses rung k of its role's ladder: k is one more than the unit's failed starts, capped at
the ladder's length. So the first start uses rung 1, a start after one failed start uses rung 2, and every start past the
last rung uses the last one. Rungs count from 1 here, where `--rung` counts from 0. Only failed starts count: a start that
ends on a hard limit, a provider error or a model's refusal does not advance the rung.

**The sideways move.** A hard limit, a provider error or a model's refusal uses no start, so the next start goes sideways:
to another model of the same rung, never up. A refused model is held for its pool's `COOLDOWN` (the profile's key, 300 s
by default) in `$NOODLEBOT_DATA/state/model-holds.json`, and no start takes a held model until its hold ends. This is the
version 2 rule: under version 1 a refusal is a failed start, as above.

**The wait.** When nothing is eligible the unit waits: no start is made, and the unit keeps its place. The status log gets
one line, written once for each change of the reasons, that names the role, the rung and each candidate's reason: "held
until" a time, "refused by this unit at this rung", or the reason the pool's selection gave (a soft hold, `MAX_SESSIONS`,
the admission budget or a cooldown). A unit whose candidates were all refused for it at its rung keeps waiting until the
owner fixes the catalog and clears the record. When a unit's session is refused by a model, the model's name is recorded
in the unit's state folder, in the file `refused`, as one line `<rung> <model name>` per refusal (the rung counted from 0,
as `--rung` does), and the unit does not use that model at that rung again, even after the pool's hold in
`state/model-holds.json` ends. To clear the record, the owner, after fixing the catalog entry, deletes that unit's `refused`
file (or renames the catalog model); the hold itself ends by itself after the pool's `COOLDOWN`.

**The session.** `route.json` is written to the session's state folder and holds the pick: its name, pool, harness,
model, tier, effort and rung. The file `profile` beside it in that folder holds the pool of the pick. A version 2
session gets no `NOODLEBOT_MODELS`: S24's dispatch rules use the agents' frontmatter until S34 routes the dispatches.
A version 1 file, or no file, is unchanged, and its sessions have no `route.json`.

### Role requests

A unit's session asks for its role sessions with `roles.py start`, then follows each one with `roles.py wait --id <n>`.
A request is the folder `roles/<n>/` of the unit's state folder (for a node, `$NOODLEBOT_DATA/state/<name>/node/<ID>/`).
`wait` prints the request's status while it has no result and exits 3 when its timeout passes first; once there is a
result, it prints the result's JSON on one line and exits 0. The table gives, for each state, what `wait` prints and
which files of `roles/<n>/` show it.

| State | `wait` prints | Files of `roles/<n>/` |
|---|---|---|
| Refused at `start` | nothing: `start` exits 2 and says why on stderr | no `roles/<n>/` folder: nothing is written |
| Not served yet | `waiting: not served yet` | `request.json`, no `status` |
| A rung that does not exist | `waiting: <role> rung <k> does not exist: its ladder has <n> rungs, so this request can never start` | `status` |
| An unavailable policy | `waiting: the policy is unavailable: <reason>` | `status` |
| A router failure | `waiting: the router could not pick (exit <n>)` | `status` |
| No model can take it (a quota or capacity hold) | `waiting: no model can take it: role <role>, rung <k>: <reasons>` | `status` |
| Running | `running` | `status`, `route.json`, `session.pid` |
| Ended with no route (never launched) | the result: `outcome` `stopped`, its `routes` empty or only `refused`, `limit` or `error` | `result.json` |
| A startup failure | the result: `outcome` `failed`, its route `failed` too | `session.stderr` holds the shell's error (`Argument list too long`, issue #506); `session.jsonl` has no harness output |
| Launched with no verdict | the result: `outcome` `ended`, or `failed` when the session's exit code is not 0, or `stopped` when the unit's session ends while the review runs; its route; an empty `report` | `session.jsonl` holds the harness's output; no report in `result.json` |
| Not established | the result, with its route | `route.json`; no report, and neither the startup failure's error nor the harness's output |

Other waits the loop gives (an unreadable `request.json`, a pick it cannot read, a pool that refuses the claim, a route
it cannot record) show their own `waiting: <reason>` in `status`. A request whose model refused it, or whose session
ended on a usage limit or a provider error, shows `waiting: restarting after` and the cause until the next tick starts
it on another model of its rung. While routed starts are off (no valid version 2 policy with a catalog) or a start is
held (the throttle or the disk hold), the loop checks and serves no request, so its status does not change (`waiting: not
served yet` if it was never served) while its unit's session runs.

To find the requests already stranded, look for no `result.json`, no `route.json`, and a `rung` in `request.json` above
the role's ladder in the unit's `models.json` (the owner's `~/.config/noodlebot/models.json` when the unit has none). A
stranded request stays: noodlebot does not edit or reassign it. Ending the unit's session stops such a request with no
route.

## Model catalog

The owner lists the models the machine may run in one file, `~/.config/noodlebot/catalog.json`: for each model its pool,
its model id, the reasoning efforts it supports, its tier and its cost. Without that file nothing changes: every session
starts with the argv and environment it had before.

A valid file has one subscription model on the built-in `anthropic` pool and one metered model on the pool `deepseek`, a
profile file (see [Inference profiles](#inference-profiles)) with `METERED=1` added to the one shown there. The prices are
examples:

    {
      "version": 1,
      "models": [
        {"name": "opus", "pool": "anthropic", "model": "claude-opus-5-5",
         "efforts": ["high", "max"], "tier": 3, "cost": "subscription"},
        {"name": "flash", "pool": "deepseek", "model": "deepseek-flash[1m]",
         "efforts": ["medium", "high"], "tier": 1,
         "cost": {"input_usd_per_mtok": 0.5, "output_usd_per_mtok": 2}}
      ],
      "token_mix": {"input": 3, "output": 1}
    }

Each model is an object with exactly six keys, all required, and the file allows no other key at any level. The keys:

| Key | What it is |
|---|---|
| `version` | must be the number `1` |
| `models` | a non-empty list of model objects |
| `name` | a label of one printable word with no spaces, unique in the file |
| `pool` | the name of an inference profile: `anthropic`, `codex`, or a profile file under `~/.config/noodlebot/profiles/` |
| `model` | the model id, one printable word with no spaces, that the pool's harness is given |
| `efforts` | a non-empty list of distinct reasoning efforts, each `low`, `medium`, `high`, `xhigh` or `max` |
| `tier` | an integer from 0 to 6 |
| `cost` | `"subscription"`, or an object with `input_usd_per_mtok` and `output_usd_per_mtok` (see below) |
| `token_mix` | `{"input": n, "output": n}`, required when any model's cost is metered (see below) |
| `input_usd_per_mtok`, `output_usd_per_mtok` | the two prices of a metered cost: non-negative numbers, in USD per million tokens |
| `input`, `output` | the two numbers of `token_mix`: non-negative, not both 0 |

`cost` is either the string `"subscription"`, for a model under a subscription, or an object with the two prices of a
metered model, `input_usd_per_mtok` and `output_usd_per_mtok`, in USD per million tokens of input and output. A metered
cost is allowed only on a pool whose profile sets `METERED=1` (the pool bills each call), and a subscription only on one
that does not. The check's problem line names the model and its pool when either is wrong.

`token_mix` is the share of input and output tokens that a metered price is weighed by: two non-negative numbers, not both
0, read as a ratio, so `3` and `1` weigh input three parts to one part output. It is required when any model's cost is
metered.

The tiers 0 to 6 are the owner's provisional ranking of the models, and the owner may change any model's tier. Nothing in
the code names a model's tier.

A `pool` is an inference profile (see [Inference profiles](#inference-profiles)): the built-in `anthropic` or `codex`, or a
profile file. Several models may share one pool. A model's harness is its pool's: the profile's `HARNESS` key, else
`SCHED_HARNESS` (`claude-code` by default), and `codex` for the built-in `codex` pool. It is never a key of the catalog, so
it cannot disagree with its pool.

`python3 -I scheduler/catalog.py check ~/.config/noodlebot/catalog.json` prints `OK` and exits 0, or one line per problem,
each starting with its key path (such as `models[1].tier`), and exits 1; it exits 2 when the file cannot be read.
`python3 -I scheduler/catalog.py list ~/.config/noodlebot/catalog.json` prints one line per model with its name, pool,
harness, model id, tier, efforts and cost; `--json` prints the same fields as one JSON list. A list of an invalid file
prints the check's problem lines and exits 1.

The loop checks the file at the start of every tick, right after the model policy check and before any start. While the
file is invalid, or cannot be read (a folder, a FIFO, no permission), no new session starts, of any kind the model policy
holds back (a node, follow-up, triage, update, feedback, adopt, resume or pickup run). Running sessions go on. A check that
does not finish within 10 seconds holds the tick the same way.

The status log gets one line that names the file and its first problem, said once for each change of that problem. Once the
owner fixes the file, the next tick starts the waiting work.

The router (S31) reads the catalog to choose a model. With a version 2 policy and a valid catalog, the loop starts every
session on its pick (see Model policy, the routed start); without a version 2 policy a valid catalog changes no session.

## Inference targets

Inference targets are the owner's next configuration for models, subscriptions and pools, in
`~/.config/noodlebot/inference.json`. The offline `token_mix.py` report reads the owner's mix from this file.
Until cutover (S52), the loop continues to use the profile, policy and catalog files.

The file is JSON with the keys `version` (the number 1), `subscriptions`, `providers`, `pools`, `targets`, `ladder`,
`roles` and the optional `token_mix`. Only the documented keys are allowed, and keys are unique at every level.
`token_mix` sets the relative weights of input and output prices when ranking metered targets. Its `input` and
`output` must be finite non-negative numbers with at least one positive value. A *subscription* is a service, its quota source
and credential reference and its windows (`five_hour`, `rolling`, `weekly`, `monthly`) with optional model identities
and limits. A *provider* is the API it speaks (`native`, `anthropic-messages`, `openai-chat`, `openai-responses`), its
endpoint (for a non-native API), its credential reference (`file`, `env`, `native`, `none`) and optional headers. A
*pool* holds the sessions, cooldown, reserve, unknown and spend cap limits and the subscription it belongs to (none
when metered); at most one pool belongs to a subscription. A *target* is a harness (`claude-code`, `codex`, `fake`), provider,
model, effort (`low`, `medium`, `high`, `xhigh`, `max`), pool and billing (`subscription` or prices per million
tokens); `model_scope` is the subscription's model identity that holds the model. The *ladder* is a non-empty list of
non-empty rungs of target names, and *roles* binds each of the eight roles (`orchestrator`, `pickup`, `triage`,
`tester`, `implementer`, `slice_reviewer`, `final_reviewer`, `difficult`) to a fixed `target` or a starting `rung`.

`python3 -I scheduler/targets.py check FILE` prints `OK` and exits 0 for a valid file; for an invalid file it prints
one path-specific line per problem and exits 1; an unreadable file exits 2. `python3 -I scheduler/targets.py list FILE`
prints a redacted one-line-per-role-and-target view (`--json` for one JSON object): it never holds a credential
reference, endpoint or header value. A problem line never shows a value of the file.

`python3 -I scheduler/targets.py convert --policy FILE [--catalog FILE] [--profiles DIR] [--order a,b] [--choices FILE] --out FILE`
turns a version 1 or version 2 model policy, the catalog (needed for a version 2 policy) and the profiles (default
`~/.config/noodlebot/profiles`) into a candidate `inference.json`, written atomically with mode 0600 after it passes
`check`. The same inputs give the same bytes. It never modifies an input file, and `--out` may not be an input file or
`~/.config/noodlebot/oauth-token`, or lie inside the profiles folder.

`--order` is the profile failover order of a version 1 policy. It defaults to `anthropic` alone, so give the order of
`SCHED_PROFILES` (such as `--order anthropic,deepseek`), or the other profiles are left out. A version 2 policy takes
its profiles from the catalog: `convert` refuses `--order` for it (exit 2), and the limit that `SCHED_PROFILES` puts on
today's starts is not carried over, so every catalog model in a rung's tiers is in the candidate.

A profile with `METERED=1` is metered whatever its `AUTH` is. A profile with a `BASE_URL` keeps that endpoint; billed
by subscription, it is its own service with no quota source, not a Claude subscription. A metered profile without
`SPEND_LIMIT_USD` converts to a pool with no spend cap, and `convert` says so (today's capacity selection refuses such a
profile).

The running loop reads `~/.config/noodlebot/oauth-token` for `AUTH=oauth` and ignores `TOKEN_FILE`, so today such a
profile uses the same account as `anthropic`; the candidate names `TOKEN_FILE` (and `convert` says so), which makes it a
subscription of its own: check that the file holds the credential you mean. One account is one subscription with one
pool, so `convert` exits 2, naming both profiles, when two of them use one account: two codex profiles (there is one
Codex login), or the same endpoint and credential file, such as two `AUTH=oauth` profiles with one `TOKEN_FILE`. Naming
the `oauth-token` file in the `credentials` choice is therefore refused when `anthropic` is also converted: drop one of
the two. What the running loop refuses, such as an unknown `HARNESS` or an `AUTH` key on a codex profile, exits 2.

Where an input is ambiguous it writes nothing and exits 1 with one
`choices.<path>: ...` line per decision needed, naming the `--choices` file keys: `models` (pool and tier to exact model
id), `billing` (pool to rates or `subscription`), `credentials` (pool to a credential reference), `efforts` (pool and
old to new effort), `roles` (role to a `target` or `rung` binding) and `ladder` (the rungs' target names). A profile's
`MAX_SESSIONS`, `COOLDOWN`, `SPEND_RESERVE_USD`, `SPEND_UNKNOWN_USD` and `SPEND_LIMIT_USD` become the pool's limits.

The `roles` and `ladder` choices use the candidate's target names: `<pool>-<tier>-<effort>` for a version 1 policy (the
pool is the profile's name, such as `anthropic-opus-high`) and `<catalog name>-<effort>` for version 2, where the
catalog name is the model's `name` in the catalog (such as `opus-high`). The effort is the chosen one where `efforts`
changes it, and a character that a name cannot hold becomes `_`. A `choices.roles.<role>` line lists the target names of
each rung, the targets in no rung and what the old policy selects for the role; a name longer than 32 characters shows
as `?` there, and the rule above gives it.

A version 2 policy's metered prices come from the catalog. A rates object in `billing` replaces the catalog's prices for
every model of that pool, and `convert` prints a note when it does. `convert` does not copy the catalog's `token_mix`;
when the candidate has a metered target, add the desired `token_mix` to the generated `inference.json` by hand. Its
default is `{"input": 3, "output": 1}`.

To choose a useful mix from recorded usage, run
`python3 -I scheduler/token_mix.py [--repo <owner/name>] [--since <date>] [--until <date>] [--json]`. It reads each
unit and role session's final token totals under `$NOODLEBOT_DATA/state`, shows uncached input, cache writes, cache reads,
output and the observed mix beside the configured `token_mix` (or its default), and reports incomplete runs separately.
Use `--repo` for a listed repository with a unique name, `--since` and `--until` for inclusive UTC dates (YYYY-MM-DD),
and `--json` for machine-readable output. To match the observed mix, set `input` to uncached input plus cache writes
and `output` to output tokens, or use the same ratio in smaller numbers, such as `{"token_mix":{"input":3,"output":1}}`.

The monthly budget file (`~/.config/noodlebot/budget`) is unchanged: it is neither read into the candidate nor written,
and environment settings such as `USAGE_5H_LIMIT` are not converted.

Validate the candidate before activation: run `targets.py check` on it, review `targets.py list` against the owner's
intent, and test it with the new configuration in a copy or a scratch runtime before switching. Activation and
rollback are paired: deploy the prior release together with the prior configuration files (the converter leaves them
untouched), and roll back the release and the configuration files together. Checking and listing a candidate or running
the offline report leaves a running loop unchanged.

## Work scope

`SCHED_SCOPE_ISSUES` confines the loop to an allowlist of issues, for example
`SCHED_SCOPE_ISSUES="12 40" scheduler/loops.sh start`. Only an unset variable means no scope. An empty or
whitespace-only value, or one with no valid number, holds every start; a malformed token beside a valid number is
ignored. The status log says which.

A unit starts only when its home issue is listed:

| Unit | Home issue |
|---|---|
| A triage | The issue it triages. |
| A node, its PR, and their updates and feedback | The first issue on the spec's `**Resolves:**` line on the main branch. |
| A spec PR on `spec/triage-<N>-*`, its updates and feedback | The issue `<N>`. |
| The adoption's PRs (`spec/adopt`, `spec/adopt-*`), their updates and feedback | The adoption's issue. |
| A spec PR whose branch names no issue, its updates and feedback | That of the node waiting on the PR; with no node waiting on it, it is out of scope. |
| An adoption | The adoption's issue. |

A node whose spec has no `Resolves:` line is out of scope, even when its Build issue is listed, and so is a unit with
no home issue. The pickup step sorts only comments on a listed issue's own thread, never those on the daily log.

Unrelated work stays queued as it is: it does not start or resume, takes no turn and is not marked failed. The status
log says once that the scope holds it, and the daily log and `scheduler/status.sh` show the scope. To release it,
`scheduler/loops.sh stop`, then start with a wider list or without the variable.

### Bootstrapping issue #319

To have the loop develop only issue #319's nodes on a DeepSeek account:

1. List only `tuckermclean/noodlebot` in `~/.config/noodlebot/repos` while the scope is set. An issue number is
   repository-local, so another listed repository's issue 319 would also be in scope.
2. Bound the DeepSeek account's spend at the provider (a prepaid balance or a billing limit). Until T06's admission
   policy lands, nothing in noodlebot caps that spend.
3. Put the key in `~/.config/noodlebot/deepseek-key` and write the profile `~/.config/noodlebot/profiles/deepseek`
   (mode 0600; see [Inference profiles](#inference-profiles)):

        AUTH=api-key
        BASE_URL=https://api.deepseek.com/anthropic
        TOKEN_FILE=/home/you/.config/noodlebot/deepseek-key
        MODEL=deepseek-flash[1m]
        MODEL_HAIKU=deepseek-flash[1m]
        MODEL_SONNET=deepseek-flash[1m]
        MODEL_OPUS=deepseek-flash[1m]
        MODEL_SUBAGENT=deepseek-flash[1m]

4. Stop any running loops (`scheduler/loops.sh stop`), then start:

        SCHED_PROFILE=deepseek SCHED_SCOPE_ISSUES=319 scheduler/loops.sh start

## The reviewer App

The reviewer is a second GitHub App, separate from n00dl3b0t, so that the approvals it gives to node PRs come from an identity that never writes code. Create it once under your account.

1. Settings: a name of your choice; no webhook (leave Active unchecked); GitHub requires a Homepage URL, and any URL will do (for example the repository's).
2. Repository permissions: Pull requests read and write.
3. Repository permissions: Contents, Checks, Commit statuses, Actions, Issues and Metadata read.
4. Nothing else: no other permission is granted, and nothing but Pull requests is granted write.
5. Install the App on the repositories in `~/.config/noodlebot/repos`, and on no others.
6. Write the token script `~/.config/noodlebot/reviewer-token` with mode 700. It prints the installation token for `<owner/name>`, as the existing `token` script does.
7. Write the login file `~/.config/noodlebot/reviewer-login`: one line holding the App's login, `<slug>[bot]` (the App's slug with `[bot]` after it).

Until the token script works the reviewer logs `no reviewer App token; nothing reviewed`. Until the login file exists it logs `no reviewer App login; nothing reviewed`. In both cases nothing else is held up.

Whose PRs the reviewer reads: n00dl3b0t's own login file `~/.config/noodlebot/login`, next to `token`, holds n00dl3b0t's App login (`n00dl3b0t[bot]` here). The reviewer reviews only the owner's PRs and the PRs of that exact login. Until that file exists the reviewer reviews only the owner's PRs.

No other bot's PR is ever reviewed: the owner reviews dependabot's PRs and other Apps' PRs.

The reviewer's forge profile reads these settings from the environment: `NOODLEBOT_FORGE_PROFILE=reviewer` selects it, `NOODLEBOT_FORGE_REVIEWER_LOGIN` names the login file and defaults to `~/.config/noodlebot/reviewer-login`, while `NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT` names the token script and has no default: the caller (the reviewer loop) points it at `~/.config/noodlebot/reviewer-token`. The reviewer loop itself arrives with S16 and S17.

## How it deploys itself

Each loop tick runs `scheduler/deploy.sh`, which brings new commits on noodlebot's `main` into the live checkout:

- A change to docs, specs or workflows only (`README.md`, `SPEC.md`, `AGENTS.md`, `CLAUDE.md`, `docs/`, `nodes/`, `.github/`) is
  fast-forwarded at once, with no check and no restart.
- A runtime change is checked first, then fast-forwarded, and every loop restarts itself on the new code, keeping its
  running sessions. A commit that fails its check is **rejected**: one status line, and the old code keeps running.
- **The check** is local `make test`, unless `~/.config/noodlebot/deploy-ci` holds a line
  `<owner/name> <workflow file> <branch>` (for example `owner/repo test.yml main`; a malformed line deploys nothing).
  That line names the CI to trust instead: the
  deploy waits for that workflow's push run on the commit, deploys after it passes (and a short local syntax check),
  and rejects the commit when it fails. The App behind `token` must be able to read that repository's Actions.
- Each runtime deploy records the commit it replaced as the rollback point.

`nbctl.py status` shows the deployed commit, the rollback point, the rejected commits and the last failure;
`GET /v1/deploy` also has the last deploy. To retry a rejected commit (for example after re-running its CI) or to roll back, use the deploy controls of
the [API](#api); `deploy.sh` carries them out at its next run. Its log is `state/<name>/deploy.log`.

## Troubleshooting

| You see | It means | Do |
|---|---|---|
| `FAILED` in a unit's folder (`node/<ID>/`, `issue/<N>/`, `pr/<N>/`) | It gave up: for example its session exited twice without a PR or question, or its PR was closed without merging. The file says why and what to do. | Do what the file says (look at the folder's `session.stderr` for a session that failed), then delete `FAILED` (2 fresh starts). |
| `HOLDING: ...` in `nbctl.py status`, `throttle engaged` in the status log | The throttle: the 5-hour window is projected past the limit, a usage window is rejected, or the week is ahead of pace (unless `USAGE_7D_PACE=0`). New sessions wait; running ones go on. | Wait for the window to reset, or release one node. |
| A session that hit the usage limit | It's resumed by itself after the reset. | Nothing. |
| `not deployed: ... fails CI` / `make test` | A new noodlebot commit failed its check; the old code still runs. | Fix `main`, or re-run its CI and retry the deploy. |
| `loop not running` in `loops.sh status` | It stopped (a STOP file, or it crashed). | Remove `~/STOP` if it exists, then `scheduler/loops.sh start` (it removes a stale `~/STOP-<name>` itself). |
| `nbctl.py`: "the API is not running" | The API isn't running. | `scheduler/loops.sh start`. |
| Nothing new in the daily log | The log step failed (it never stops the loop). | `state/<name>/report.log`. |

Every loop writes `state/<name>/status.log`, one line per event; it's the first place to look.

## Status site

The loop can publish a status site for the repositories it watches. The files are sent to a public gist you make once by
hand; the publisher never creates a gist.

1. Create a public gist (any file will do; the first publish replaces it) and note its ID, the last part of its URL.
2. Make a token that can only touch gists: a classic token with only the `gist` scope, or a fine-grained token with only
   the Gists account permission (read and write).
3. Put the ID in `~/.config/noodlebot/gist` and the token in `~/.config/noodlebot/gist-token`, both mode 0600.

With either file missing the loop says `status site off: no gist configured` once and publishes nothing; `SCHED_SITE=0`
turns publishing off. The gist token goes only to the publish command, never to a session. A failed publish is one status
line (`status site: publish failed (<status>)`), with details in `state/<name>/site.log`; `status site: publishing again`
follows the next success.

**Links to the site.** The log issue and the bot's comments link each node's ID to the site when the repository is public,
the loop publishes the site, and `~/.config/noodlebot/site` holds its address on one line, e.g.
`https://<owner>.github.io/noodlebot/`: a valid `https://` address (no spaces, quotes, parentheses or angle brackets).
Otherwise the texts have no links; an invalid address is one status line (`status site links off: <reason>`).

**The front end** in `site/` is a static page that reads the gist from the browser. `.github/workflows/pages.yml`
deploys it to GitHub Pages when `site/**` changes on `main` (or by hand, with `workflow_dispatch`). To enable it:

1. In the repository's Settings, Pages, set the source to GitHub Actions.
2. In Settings, Secrets and variables, Actions, Variables, add the repository variable `NOODLEBOT_GIST_ID` with the
   gist's ID. The workflow writes it to `site/config.json` and fails with a message while it is unset.

The page also takes `?gist=<id>`, which wins over `config.json`.

**`pools.json`** lists the inference pools from the capacity record: each pool's state, reason, reopening time, windows,
running sessions, spend and five-hour history, the month's metered spend, the last ten sessions and the summary of
eligible pools. It is written only when two or more pools are recorded; with fewer it is left out, as when there is no
capacity record. It never holds credentials or keys, endpoints, repository names, unit IDs or local paths.

**The throttle page's pool panel** (with `pools.json`) has one overall line, `new work can start on: <pools>`, `every pool is held until <time>` or `every pool is held`; the month's metered spend against its budget; a card per pool with its harness, its state (eligible, soft hold, hard hold or off), its reason, its reopening time with a countdown, its windows, its five-hour history where it has one and, for a metered pool, its spend against its limit; and a strip of the pools of the last sessions, newest first. Without the file the page shows the plan's windows and its held or open line, as before.

## API

An HTTP API over the runtime files, for dashboards and scripts: `scheduler/api.py`, on the Unix socket
`$NOODLEBOT_DATA/api.sock` (mode 0600, so only you can use it). `loops.sh start` and `stop` start and stop it with the
loops. Every answer is JSON with `"version": 1`, except the event stream.

    curl --unix-socket ~/.local/share/noodlebot/api.sock http://localhost/v1/repos

**Reads** (GET):

- `/v1/repos`, `/v1/repos/<owner>/<name>`, and under it `/nodes`, `/nodes/<ID>`, `/sessions`, `/prs`, `/issues`.
- `/v1/repos/<owner>/<name>/priority`: the priority issues.
- `/v1/throttle`, `/v1/deploy`: the usage throttle; the deployed commit, rollback point, last deploy and rejections.
- `/v1/stats`, `/v1/repos/<owner>/<name>/stats`: the attempt stats of `attempt_stats.py --json`, for every listed repository or for one. `?since=YYYY-MM-DD` and `?until=YYYY-MM-DD` set the range, both ends included (default: the last 7 days); a bad date is 400, an unknown repository 404.
- `/v1/schema/<resource>`: the JSON schema of a resource.
- `/v1/events`: a `text/event-stream` (not JSON) of status-log events. `?repo=<owner>/<name>` limits it to one repository;
  `?since=<cursor>` (or `Last-Event-ID`) resumes after an event.

**Controls.** Each writes only a marker the loop or `deploy.sh` already reads (and, for the loop's controls, a request
record in `state/<name>/requests/`), and is carried out at the loop's next tick or `deploy.sh`'s next run. The API starts
no loop and signals no process. They answer 202 when accepted, 404 for an unknown repository, node, issue or commit,
409 when there's nothing to do. The loop logs each loop control as a status-log event.

The priority control is the exception: it writes `state/<name>/priority-requests/<issue>` instead of a `requests/`
record, and is not a status-log event. A DELETE ends the issue's mark however it was made: a label left on counts
again only when it is added again. An issue the API answers 404 for is marked with the label instead.

| Control | Request (under `/v1/repos/<owner>/<name>` unless it starts with `/v1/deploy`) |
|---|---|
| Delete a node's or an issue's `FAILED` | `DELETE /nodes/<ID>/failed`, `DELETE /issues/<N>/failed` |
| Stop a repository's loop; allow it again | `PUT /stop`, `DELETE /stop` (`~/STOP-<name>`; allowing doesn't start it: `loops.sh start` does) |
| Start one node the throttle holds, once | `POST /nodes/<ID>/release` |
| List the priority issues; mark one as priority, or end its mark | `GET /priority`, `POST /priority/<issue>`, `DELETE /priority/<issue>` (the loop applies it at its next tick; the mark counts as the owner's, with no label) |
| Retry a rejected commit | `POST /v1/deploy/retry` with `{"sha": "<commit>"}` |
| Roll back to the rollback point | `POST /v1/deploy/rollback` |

In full (with `S=~/.local/share/noodlebot/api.sock` and `R=http://localhost/v1/repos/<owner>/<name>`):

    curl --unix-socket $S -X DELETE $R/nodes/<ID>/failed
    curl --unix-socket $S -X DELETE $R/issues/<N>/failed
    curl --unix-socket $S -X PUT $R/stop
    curl --unix-socket $S -X DELETE $R/stop
    curl --unix-socket $S -X POST $R/nodes/<ID>/release
    curl --unix-socket $S -X GET $R/priority
    curl --unix-socket $S -X POST $R/priority/<issue>
    curl --unix-socket $S -X DELETE $R/priority/<issue>
    curl --unix-socket $S -X POST -d '{"sha": "<commit>"}' http://localhost/v1/deploy/retry
    curl --unix-socket $S -X POST http://localhost/v1/deploy/rollback

**`scheduler/nbctl.py`** is the API's command-line client (Python standard library only, no token, no `gh`).
`--socket <path>` (before the command) uses another socket; with nothing listening it says so and exits 2.

    scheduler/nbctl.py status [<owner/name>]
    scheduler/nbctl.py events [--repo <owner/name>] [--since <cursor>]
    scheduler/nbctl.py get repos/<owner>/<name>/prs   # the JSON of /v1/<path>; exit 0 for 200, 1 for 404, 2 otherwise

**From another machine**, forward the socket over SSH (set `StreamLocalBindUnlink yes` if `/tmp/nb.sock` is left over):

    ssh -L /tmp/nb.sock:/home/<user>/.local/share/noodlebot/api.sock host
    scheduler/nbctl.py --socket /tmp/nb.sock status

## Running it in a container

The image holds the toolchain (bash, git, gawk, python3 with PyYAML, `gh`, tmux, Node, the Claude Code CLI with its
self-updater off, rootless podman) and a copy of noodlebot in `/opt/noodlebot`. At start it puts the live checkout on the
home volume, starts the loops, and stops them cleanly on SIGTERM.

**Get the image.** `.github/workflows/image.yml` builds `container/Containerfile` and, on a push to `main`, pushes
`ghcr.io/<owner>/<name>` (the repository's name in lowercase) tagged with the commit and `latest`; the package's
visibility is yours to set. Or build it from a fresh full clone with its tags (the build context becomes
`/opt/noodlebot`, and an untracked local file would end up in it):

    podman build -f container/Containerfile --build-arg REPO_URL=https://github.com/<owner>/<name>.git .

**The config folder** is `~/.config/noodlebot` as in [Setting it up](#setting-it-up), plus, optionally, `gitconfig`, which
the container's `~/.gitconfig` includes so sessions commit with your identity. It's mounted read-only and never part of
the image. The container's user is `noodlebot`, uid 1000: the folder and the token script must be readable (and the
script executable) by that uid.

**On one host:** `container/compose.yaml` has one service with a named volume `noodlebot-home` at `/home/noodlebot`, the
config folder (`$NOODLEBOT_CONFIG`, default `~/.config/noodlebot`) read-only at `/home/noodlebot/.config/noodlebot`,
`restart: unless-stopped`, a stop grace period of 330 s (longer than `loops.sh stop`'s 300 s wait) and no published port.
Name your image in it (or in an override file), then:

    docker compose -f container/compose.yaml up -d     # or: podman compose -f container/compose.yaml up -d

**On a cluster:** `container/k8s/` holds a `kustomization.yaml` and a StatefulSet. Create the Secret from the config
folder, then apply:

    kubectl create secret generic noodlebot-config --from-file=$HOME/.config/noodlebot
    kubectl apply -k container/k8s

The Secret is mounted read-only with mode `0550` (the files belong to the pod's `fsGroup`, which `noodlebot` is in, so it
can run the token script). The kustomization's `images:` entry names another image. There is no Service: the API is the
Unix socket on the volume (`kubectl exec ... nbctl`). The `home-config` init container (uid 1000, not privileged, the same
image) creates `~/.config` on a new, empty PVC.

**One replica per runtime root.** The StatefulSet has `replicas: 1`: the volume holds the runtime root and the live
checkout, and two schedulers on the same `repos` (two replicas, or the container and the machine's own loops) start every
session twice. Never scale it up.

**Updates.** Code deploys go through `deploy.sh` inside the container, as on a machine. A new image (toolchain or Claude
Code CLI) takes a restart, which stops running sessions; they resume afterwards. A repository whose builds need more
tools gets a derived image: `FROM ghcr.io/<owner>/<name>` plus the tools, keeping its `ENTRYPOINT`.

### Nested rootless podman

Sessions run `podman` as `noodlebot`, with no container-runtime socket mounted and without `--privileged`. That takes
these settings in the compose file and the manifests:

| Setting | Why |
|---|---|
| `/dev/fuse` (compose `devices`) | The storage driver is fuse-overlayfs. Kubernetes has no device field: the cluster needs a FUSE device plugin that offers `/dev/fuse` to the pod, or set `STORAGE_DRIVER=vfs` (slow, no device). |
| `label=disable` (compose `security_opt`) | SELinux doesn't confine the container, so nested podman can mount. |
| `seccomp=unconfined` (compose), `seccompProfile: Unconfined` (pod `securityContext`) | The default profile blocks the `mount` and `unshare` calls a user namespace needs. |
| `apparmor=unconfined` (compose), `appArmorProfile: Unconfined` (container `securityContext`) | The same, on AppArmor hosts. |
| `allowPrivilegeEscalation: true` | `newuidmap` and `newgidmap` have file capabilities (`cap_setuid`, `cap_setgid`; not setuid), which is a privilege gain too. They map the user's 65536 subordinate ids (the same range as `quay.io/podman/stable`, so it also works when the outer container is rootless). Not tested in a pod with `hostUsers: false`. |
| `systempaths=unconfined` (compose), `procMount: Unmasked` (container `securityContext`) | Docker and Kubernetes mask parts of `/proc`, which stops nested podman from mounting a `/proc` of its own. `procMount: Unmasked` needs `hostUsers: false` (the pod's own user namespace). |

The trade-offs:

- `systempaths=unconfined` removes the masked and read-only paths (such as `/proc/kcore`, `/sys/firmware`, `/proc/sys`,
  `/proc/sysrq-trigger`, `/proc/irq`, `/proc/bus`, `/proc/fs`). Under rootful Docker without userns-remap, root in the
  container is root on the host, so anything that gains root in it could write host kernel settings. Rootless Docker or
  Podman, or userns-remap, limits that for compose; in the pod, `hostUsers: false` makes the container's root
  unprivileged on the node. Nested containers get their own `/proc`, masked by nested podman.
- `procMount: Unmasked` needs the cluster to support user namespaces for pods: the feature gates
  `UserNamespacesSupport` and `ProcMountType` (both on by default from Kubernetes 1.33; with `ProcMountType` off the API
  server silently drops the field), and a runtime and node kernel that support it.
- **Pod Security:** the `Unconfined` seccomp and AppArmor profiles and `procMount: Unmasked` are rejected below the
  `privileged` level. Put the namespace at `pod-security.kubernetes.io/enforce: privileged` (the pod itself is still not
  `privileged: true` and mounts no socket).
- The image's `/etc/containers/containers.conf` has no cgroup manager, the file events logger and the container's network
  namespace (so no `/dev/net/tun`), and doesn't bind the outer `/proc` into nested containers (that would expose it to
  every nested container, whose root is uid 1000).

**Host requirements:** Linux 5.14 or newer (the loop probes read the `ino:` line of `/proc/<pid>/fdinfo`; older kernels would miss a running loop), unprivileged
user namespaces allowed (on Ubuntu 24.04, `sysctl kernel.apparmor_restrict_unprivileged_userns=0`), `/dev/fuse`, and a
volume filesystem that supports the overlay storage driver (not NFS). The image workflow's run of
`container/compose.yaml` is the recorded check.

## Where things are

| Path | What |
|---|---|
| `scheduler/loop.sh`, `loops.sh` | The loop (one per repository) and the script that starts and stops them all. |
| `scheduler/deploy.sh` | Self-deploy of the live checkout. |
| `scheduler/report.py`, `nbctl.py`, `api.py` | The daily log, the terminal client, the API. `status.sh` is the older terminal view, replaced by `nbctl.py status`. |
| `scheduler/unattended*.md`, `pickup.md`, `limit-resume.md` | The prompts the sessions get. |
| `scheduler/forge.py`, `forges/` | The forge interface and its GitHub backend (the fake forge for tests is in `scheduler/testdata/forge/`) ([`forges/README.md`](scheduler/forges/README.md)). |
| `scheduler/harness.py`, `harnesses/` | The agent-harness interface and its backends: Claude Code, and Codex (S25: on the ChatGPT login; run for real by S29, and S42 admits role-dispatching sessions under Codex when guard hooks are available and routed role requests are in use: see Roles and session kinds under Codex in harnesses/README.md) ([`harnesses/README.md`](scheduler/harnesses/README.md)). Under Codex the tester, implementer and reviewer run as role sessions when `codex-roles` names them (S42), with the guard hooks registered per session; the roles and sandboxes each runs under are in [Codex role sessions](scheduler/harnesses/README.md#codex-role-sessions), and every role session's result is checked when its worktree is a git repository. |
| `plugin/` | The skills every session loads (`/noodlebot:node <ID>`, `/noodlebot:triage <issue>`, `/noodlebot:adopt`) and their agents. With Claude Code: `claude --plugin-dir ~/gitrepos/noodlebot/plugin`. |
| `container/` | The image, `compose.yaml`, `k8s/`. |
| `site/` | The status site's front end. |
| `docs/graph.yaml`, `nodes/` | noodlebot's own planned work, under the same regime as the repositories it builds. |
| `make test` | Every test, offline, with fake `gh` and `claude`; CI runs it on every PR. |

**Runtime**, outside any checkout, under `$NOODLEBOT_DATA` (default `~/.local/share/noodlebot`):

| Path | What |
|---|---|
| `repos/<name>` | The scheduler's own clone of each repository. |
| `worktrees/<name>/<ID>`, `pr-<N>` | One worktree per node session or PR update. |
| `state/<name>/` | `status.log`, `deploy.log`, `report.log`, `site.log`; per unit `node/<ID>/`, `issue/<N>/`, `pr/<N>/` with the session's logs and the markers `QUESTION.md`, `ANSWER.md`, `FAILED`, `WAITING-PR`, and `answered/` for the questions already answered. |
| `deploy/` | Self-deploy's records: the rollback point (`previous`), rejected commits, tries, and the retry and rollback requests. The deployed commit is the live checkout's `HEAD`. |
| `api.sock` | The API. |

An older installation kept `repos/`, `worktrees/` and `state/` inside the checkout. Move them once: `touch ~/STOP`, wait
until no session runs, `scheduler/move-runtime.sh ~/gitrepos/noodlebot`, then `scheduler/loops.sh start`. Until then,
`start` refuses while a loop from before the move still holds `<checkout>/state/<name>/loop.lock`.

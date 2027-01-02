# AGENTS.md

Agent guidance for noodlebot. Architecture and principles are in `SPEC.md`; usage is in `README.md`.

## Where things are

- `scheduler/`: the loop and its helpers, each with a `*.test.sh` next to it; `scheduler/testdata/`.
- `container/`: the image (`Containerfile`, `entrypoint.sh`), `compose.yaml`, the manifests `k8s/`, their tests and
  `testdata/`; `.containerignore` and `.github/workflows/image.yml` are its build context rules and CI.
- `plugin/`: neutral content (skills `node`, `triage` and `adopt`, the agents, the regime checker, the role guard's neutral check) plus a small Claude Code adapter (`plugin/hooks/claude_code.py`, `plugin/hooks/hooks.json`, `plugin/.claude-plugin/`).
- `docs/graph.yaml` and `nodes/`: this repository's planned work, under the graph regime.
- `.claude/agents/`: this repository's role agents.
- Runtime lives outside the checkout, under `$NOODLEBOT_DATA` (default `~/.local/share/noodlebot`: `repos/`,
  `worktrees/`, `state/`). Never committed: anything under `~/.config/noodlebot/` (credentials).

## Commands

- `make test`: the whole suite, which CI runs on the PR (a session runs the quick gate, see **Tests:**): every test (the scheduler's unit and end-to-end tests with fake `gh` and `claude`, and also
  `nbctl` and the site; the list is the Makefile's `TESTS`). Offline. It runs through `scheduler/runtests.sh`:
  the files run at once and print `TIME` lines per file, `SLOW` lines past a budget and a `TOTAL` line, tuned by
  `TEST_JOBS`, `TEST_FILE_BUDGET`, `TEST_BUDGET` and `TEST_SHARD` (`k/n`: only the files at positions k, k+n, ...; CI runs three shards). `TEST_TOTAL_ADVISORY=1` makes a total over `TEST_BUDGET` only warn (a `::warning::` line): in CI on a pull request a file over its budget fails the run and the total over its budget only warns. A run started in
  the top folder of the checkout fails with a `LOST` line when a tracked file of that folder disappears. It takes under three
  minutes on the scheduler's machine (head runs measured about 175-220 s under load from other
  sessions).
- `python3 -I plugin/skills/node/check-regime.py`: checks `docs/graph.yaml` against `nodes/`.
- `scheduler/status.sh [owner/name]`: one repository's scheduler at a glance.
- `scheduler/move-runtime.sh <checkout>`: one-time move of an older installation's `repos/`, `worktrees/`,
  `state/` to the runtime root; stop the loops first (`touch ~/STOP`) and wait until no session runs.

## Building a node

Build a node with `/noodlebot:node <ID>`. This section is this repository's part of it.

- **Authority:** `SPEC.md`, `docs/graph.yaml`, the node spec `nodes/<ID>-<name>.md`, then this file.
- **Role agents:** `noodlebot-tester`, `noodlebot-implementer` and `noodlebot-reviewer`
  (`.claude/agents/`). No guard hook holds them to their roles yet (node R01): the orchestrator's
  checks of each handoff do (`git show --stat` of a RED commit touches only test paths, and so on).
- **Spec files:** `SPEC.md`, `docs/graph.yaml`, `nodes/` (a trailing slash marks a folder); a spec PR changes only these, and plugin/skills/node/check-spec-diff.py checks a branch against them.
- **Spec checker:** `python3 -I plugin/skills/node/check-regime.py` (PROBLEMS 0). **Decisions
  table:** SPEC §4.
- **Tests:** the quick gate is the change's red targets plus the test files of each file it touches (for
  `scheduler/<name>.sh` or `.py`, `scheduler/<name>.test.sh` and `scheduler/<name>-*.test.sh`; for another file, the
  test files that name it), run through `TEST_JOBS=2 make test TESTS="<files>"`, so that a change to
  `scheduler/loop.sh`, whose quick gate is about a hundred test files, runs two at a time. Role sessions run the red targets and the quick gate through `run-in-copy.py` (`python3 -I -B plugin/skills/node/run-in-copy.py -- <command>`, with the helper path the role prompt gives when it has one). With `SCHED_TEST_SLOT` set (the Tuning table of the README), a large gate (at least `SCHED_TEST_SLOT_FILES` test files, 50 by default) is started once, as the harness's background run with a time limit that covers the wait and the run, and is not started again while it says `SLOT waiting`. The whole `make test` runs
  in CI on the PR (`.github/workflows/test.yml`); a session does not run it locally. A script that repeats the tests (a mutation sweep) applies each mutant in a scratch copy of the tree, never in the node's own worktree, and runs one test file at a time. Tests are the `*.test.sh` files
  and `scheduler/testdata/` (the frozen paths). A red target has the form
  `sh scheduler/<name>.test.sh` (or `bash` for `loop.test.sh`). A new script gets its own
  `*.test.sh`. A new case waits for the condition it checks (no
  fixed sleep where a condition can be observed), uses the shared helpers in `scheduler/testdata/lib/`, and
  keeps its file under `TEST_FILE_BUDGET` (30 s); a new test file is added to the Makefile's `TESTS` list.
  The end-to-end tests of this repository are the `scheduler/loop*.test.sh` files, which run the loop with the fake forge
  and the fake `claude`.
- **Porting rules:** none; noodlebot ports nothing.
- **CI evidence:** `.github/workflows/test.yml` runs `make test` on the PR; the PR's CI run is the whole suite's evidence, so record its run URL. Behaviour
  that needs a live loop, real GitHub or real Claude sessions is shown by the end-to-end test with fakes;
  where a criterion needs more, it says what to record.

## Constraints on every change

- Never edit a script in place that a running loop or session may be executing (`scheduler/*.sh`,
  `~/.config/noodlebot/token`): write a new file and rename it over the old one.
- Sessions work only in their worktree. They never change the live checkout `~/gitrepos/noodlebot`,
  never start, stop or restart a loop, never read `~/.config/noodlebot/` except by running the
  token script, and never read Codex's login folder (`$CODEX_HOME`, default `~/.codex`).
- Nothing names one repository: take it from the loop's `owner/name` argument.
- The scheduler never depends on the status issue: `report.py`'s failures are logged and ignored.

## Traps

- **Bash reads scripts incrementally.** An in-place edit makes a running script resume at its old byte
  offset in the new text.
- **`pgrep -f` matches its own shell** and a session's prompt text. Find sessions through
  `$NOODLEBOT_DATA/state/<name>/node/<ID>/session.pid` and `/proc/<pid>/cmdline`.
- **App tokens expire after an hour.** A wait loop fetches a fresh token on every poll and treats a
  failed `gh` call as an error.
- **Container-made files** in worktrees belong to podman's subordinate ids; remove them with
  `podman unshare rm -rf` when plain `rm` fails.
- **Worktree sessions also load skills and agents from the clone's main checkout**, so the loop keeps
  that checkout on `origin/main`.
- **Closing keywords** ("closes #N" and the like) in a PR body or a commit message reaching `main` close
  the issue on merge.
- **`mktemp -d` leaves its variable empty when it fails**, and `set -u` does not catch it. A test makes its
  scratch folder with `<var>=$(mktemp -d) && [ -d "$<var>" ] || exit 1` before it sets a trap. A cleanup
  never runs `pkill -f`, `kill` or `rm -rf` with a pattern or path that can be empty or `/`.
  A cleanup or fake that signals a pid or group taken from `$PPID`, or read from a file a fake wrote from `$PPID`, first
  checks that it is a number above 1 whose command line names the test's scratch folder
  (`scheduler/testdata/lib/kill-own.sh`), because a parent that has ended makes `$PPID` 1 and `kill -- -1` signals every
  process of the user; except the make recipes of `scheduler/deploy.test.sh`, whose `$$PPID` is a single make outside
  the test's scratch folder.
  `scheduler/scratch-guard.test.sh` checks the first rule.

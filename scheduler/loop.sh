#!/bin/bash
# Node scheduler for one repository: starts a `claude -p "/noodlebot:node <ID>"` session for every
# ready node (ready.py --all), each in its own worktree, all at once (SCHED_MAX caps them; default
# 0, no cap), plus one triage at a time for issues the owner labels `noodlebot`, or one update session
# for a bot's spec/* PR that conflicts with main or whose graph gives an ID of main to another node
# (/noodlebot:triage --update <N>, or /noodlebot:adopt --update <N> for a spec/adopt* PR; the same one slot as a triage); and one update session for each bot's
# node/* PR that GitHub reports CONFLICTING (/noodlebot:node --update <N>; no slot, but it counts toward
# SCHED_MAX, and its node's own session waits for it).
# With ~/.config/noodlebot/spec-update-approved (G17, read each tick) a bot's spec/* PR is updated only when spec_update.py check says
# update (approved at its head, nothing outstanding); a held spec PR with feedback gets its feedback session in the feedback step.
# Each tick it also reads the last finished run of feedback.py (which runs in the background, one at a time): the owner's new comments and reviews on the bot's open PRs start one
# feedback session for the PR's unit (/noodlebot:node --feedback <N> for a node or follow-up PR, in the node's
# worktree; /noodlebot:triage --feedback <N> for a spec PR (/noodlebot:adopt --feedback <N> for a spec/adopt* PR), in the triage's slot), with the items in the unit's
# FEEDBACK.md. Feedback sessions count toward SCHED_MAX.
# Reviewer feedback (G13): with the file ~/.config/noodlebot/reviewer-login (read at each feedback.py run; its first line, trailing
# blanks and a CR trimmed, is the reviewer App's login) feedback.py also gets --reviewer LOGIN, so the reviewer's REQUEST_CHANGES review
# at a bot PR's current head and its inline comments start a feedback session too, and --rounds-max from SCHED_REVIEW_ROUNDS (default 3):
# every M >= 0 caps, and 0 holds every reviewer-started set from the first round. After M feedback sessions on a PR started by the reviewer
# alone (feedback/<N>.rounds), its later reviews wait for an owner item (feedback/<N>.held). A SCHED_REVIEW_ROUNDS that is not a
# non-negative integer uses 3, and the status log names it once per value. Without the file nothing changes.
# The review step (S17): with ~/.config/noodlebot/reviewer-token and a non-empty ~/.config/noodlebot/reviewer-login and no
# $NOODLEBOT_DATA/state/review.stop, each tick starts one background pass unless one still runs (a lock under state/<name>/review/).
# The pass runs reviewer.py candidates with --settle SCHED_REVIEW_SETTLE (default 600) and --bot-login from the first line of
# ~/.config/noodlebot/login when it is non-empty, publishes each in-scope open PR's candidate state (one line
# "<head sha> <state>", replaced by rename, for report.py) in state/<name>/review/<N>/candidate, or in
# state/<name>/review/candidate.<N> for a PR the review step will not take, takes the first
# eligible PR in PR number order, runs reviewer.py prepare, and
# lists the unit review/<N> with the waiting units (started through the queue or directly, with the throttle's hold). The
# review session starts read-only (SCHED_READ_ONLY=1; run-session.sh passes --read-only and exports no NOODLEBOT_FORGE* or token),
# with the model role final_reviewer (S23). Its end copies the session log into the job folder review/<N>/<sha>/ and, when the
# job has review.json, posts it with reviewer.py post in a process of its own under the reviewer profile and token script;
# otherwise it adds one to review/<N>/<sha>/attempts and, at 2 attempts, posts one no-verdict note with post --no-verdict and
# starts no further session at that head (a job folder with no record and fewer than 2 attempts is retried at its head without
# another prepare; a new head starts the count again). The running-sessions scan reads review/*/session.pid too, so a
# restarted loop takes a live review session over and runs its end. Without the token script (or with one that fails) or a non-empty
# reviewer-login the step does nothing and logs one line in state/<name>/review.log per loop start; without
# ~/.config/noodlebot/login it logs that and reviews only the owner's PRs. With SCHED_SCOPE_ISSUES set, scope.py --kind review
# decides each open PR before candidates and an out-of-scope PR is skipped with one status line per unit per loop start.
#   tmux new -d -s sched ~/gitrepos/noodlebot/scheduler/loop.sh [owner/name]   (default tuckermclean/themonolith)
# One loop per repository, each with its own lock, state and status issue.
#   touch ~/STOP          (every loop exits within seconds; running sessions keep going)
#   touch ~/STOP-<name>   (only that repository's loop exits)
# It acts as soon as something changes: it checks the node markers and the running session every
# SCHED_POLL seconds (default 2, local only) and asks GitHub about PRs every SCHED_TICK seconds
# (default 60); a running session whose node's PR is merged, or closed without merging after the session
# started (and no open PR), is stopped (its process group), and a closed PR holds the node with FAILED; after each tick it updates the GitHub status issue (report.py). Only one loop runs at a time ($NOODLEBOT_DATA/state/<name>/loop.lock). Sessions run under setsid and
# are recorded in node/<ID>/session.pid, so a restarted loop picks up a running session instead of
# starting a second one.
# A node session (fresh or follow-up, not a node's feedback session, which reads no PR list) found gone whose end is not older than the start of the tick's PR-list fetch is left for the next
# tick (session.pid stays): its end is judged (with a PR, or not) only from lists fetched after it ended. The start is the mtime of
# $state/fetch.began, touched before the fetch.
# The start queue (SCHED_RAMP, default 1; 0 = off, every ready unit starts in the same tick and turn.py is
# never run): new sessions start one per SCHED_START_GAP seconds (default: the largest SCHED_TICK among the
# live loops) across every loop of the machine, in the order turn.py gives (triages, PR updates,
# follow-ups and resumes, then fresh nodes by their spec's Size; a unit that waited over SCHED_STARVE
# seconds, default 21600, goes first). Each tick the loop lists its waiting units (waiting records
# state/<name>/{node,issue,pr}/<key>/waiting) and, with the throttle open, asks for a turn. SCHED_START_GAP
# and SCHED_STARVE are read by turn.py from the environment. SCHED_MACHINE_MAX (unset or 0 = no budget) caps the sessions
# running on the whole machine, any repository: turn.py ask gives no turn at the budget, and the loop that has a waiting unit
# writes one line naming the machine budget (not again until a start of its goes through). It needs the start queue.
# Self-deploy: each tick runs deploy.sh on this checkout (a passing origin/main is fast-forwarded in,
# a failing one is one status line); when the checkout's HEAD moved and deploy.sh --runtime-changed says
# a runtime path changed (or the check failed), the loop execs the new loop.sh (same pid, same arguments) and takes over
# its running sessions like a restart; a non-runtime move keeps the running loop. deploy.sh's stderr
# goes to state/<name>/deploy.log; its state and lock are $NOODLEBOT_DATA/deploy/ (the loop passes its runtime root).
# Layout under $NOODLEBOT_DATA (default ~/.local/share/noodlebot; never inside a Git working tree, else exit 2):
#   repos/<name>             a clone of the repository, used only by the scheduler (never the owner's checkout)
#   worktrees/<name>/<ID>    one worktree per node, on node/<ID>-<name>
#   worktrees/<name>/pr-<N>  one worktree per update of a spec PR or a node PR, or per spec-PR feedback session, on the PR's branch
#   worktrees/<name>/adopt-<key>  one worktree per adoption unit, on spec/adopt (scaffold) or spec/adopt-<key>, from origin/main
#   state/<name>/            status.log, heartbeat, report.json/report.log (the GitHub status issue); node/<ID>/{session.jsonl,session.stderr,unattended.md,
#                            session.pid,session.rc,starts} and the markers ready.py reads:
#                            QUESTION.md, ANSWER.md (the owner's), WAITING-PR, FAILED, SPEC-PR-SCOPE (the loop's: the spec PR
#                            named by WAITING-PR changes files outside the spec files; sends the node back), SPEC-PR-CHECKED
#                            (the loop's cache: "<PR> <head>" last checked);
#                            visibility (public, private or unknown: the repository's, asked at start and again while unknown),
#                            site.log (stderr of the status-site publish step);
#                            answered/ keeps released questions, spec PRs and finished FEEDBACK.md;
#                            feedback/ (feedback.py's record per PR: N, N.md, N.next; N.rounds, the count of reviewer-only sets since the last owner set; N.held, the hold at the rounds cap); FEEDBACK.md in a unit's folder holds the
#                            feedback handed to its session and not yet answered; session.kind says "feedback" for such a session;
#                            node/<ID>/detached names the branch the loop detached its idle worktree from for an update (start_node and a node's feedback put it back);
#                            issue/<N>/ (a triage) and pr/<N>/ (an update of a spec PR or a node PR, or a spec-PR feedback: also from, done,
#                            and node, the node ID, for a node PR's update) hold the same files; a node PR's question moves into its answered/
#                            once the PR is no longer open (pr_gone)
#                            adopt/<key>/ (the adoption unit: scaffold, an area's name or plan; the same files, MERGE-SEEN is the loop's: the PR
#                            WAITING-PR names was merged and the fetched origin/main did not show it in the tick that saw it) holds
#                            the one adoption session, in the triage's slot. Each tick reads docs/graph.yaml at origin/main: no graph is
#                            scaffold, adoption with areas is the first area, adoption with no area is plan; a triage waits while the
#                            graph is missing or has adoption. The unit's worktree is removed once it wrote WAITING-PR or FAILED.
# Session scope (S12): with the file ~/.config/noodlebot/units present the loop hands SCHED_UNITS=1 to run-session.sh alone (not to the rest of what it runs) and run-session.sh starts the
# first stage of each session in a systemd user scope (systemd-run --user --scope) with a memory ceiling; without the file, or if
# systemd-run fails, the session runs as before. SCHED_MEMORY_MAX and SCHED_SWAP_MAX (MemoryMax and MemorySwapMax; default half of
# MemTotal and of SwapTotal; `infinity` sets no ceiling) and SCHED_OOM_ADJ (the agent CLI's oom_score_adj, default 500, never below
# the value the session started with) pass through the environment. The unit's end is in node/<ID>/session.unit; an oom-kill ends the
# session as "out of memory in its unit (MemoryMax <ceiling>, rc N)" in stopped, the end line and the resume prompt, and counts as any
# other end without a PR or question.
# An older installation (repos/, worktrees/, state/ in the checkout) is moved once with
# scheduler/move-runtime.sh <checkout>, after stopping the loops (touch ~/STOP) and waiting for no session.
# At the start of every iteration (before the ~/STOP check) it logs each API request record under
# state/<name>/requests/*.json (one event naming the control and its target, in name order) and removes it;
# a broken record is logged as such and removed. The tick does the same again after ready.py and before it starts
# any node, so a request's event always comes before its effect (each record is logged once). A node/<ID>/RELEASE marker (the API's release control) is
# consumed at the next tick: a ready node the throttle holds starts despite the hold (SCHED_MAX still applies; with the
# start queue on, SCHED_RAMP=1, it takes no turn but its start is recorded, turn.py took, and a failed start is given back;
# with the throttle open it waits for its turn like any node), otherwise nothing extra starts and the reason is logged; every RELEASE is removed at that tick.
# With SCHED_MACHINE_MAX full, turn.py took refuses (exit 3): the node is not started, that is no failed took, one line says it waits, and the
# RELEASE marker is put back, so the next tick takes it again and the node starts, released, once a session ends.
# That kept release is dropped like every RELEASE when a tick ends before the ready list (a fetch, forge or graph failure).
# Priority (T05, T07): each tick, after the tick's starts, the loop starts priority.py sync in the background (at most one in flight, 30 s at most;
# not waited for) and a later tick reads the state/<name>/priority.json it wrote (the open issues the owner labelled noodlebot-priority or
# noodlebot-priority-no-throttle: the no-throttle ones (level "no-throttle") first, each oldest mark first; a failure is said once per streak and
# the last file is kept); on a loop's first tick with no priority.json yet the sync runs before the starts and is waited for. The sync ensures the
# label until one has succeeded in this loop run (then --no-label); with SCHED_RAMP=0 there is no sync. issues.py next triages the oldest-marked
# priority issue first. While the throttle holds, for any reason, a unit whose home issue is plain priority (a node's **Resolves:** issue, an
# adoption's state/adopt/scaffold/issue, a triage's own issue) waits like any other unit, and one line per streak says so:
# "<unit>: priority start waits: the throttle holds (<reason>)". Only the no-throttle level (the owner's noodlebot-priority-no-throttle) starts
# during a hold, and only a soft one (usage.json's hard is false: the 5-hour projection or the 7-day pace): it starts as a released node does, with
# no queue turn and no gap, turn.py took (the machine budget's exit 3 makes it wait, said once per streak), SCHED_MAX still counts it; one line
# "<unit>: no-throttle start despite <reason>". With hard true or unknown it does not start and waits with the line above, until the reading is not
# hard. With the throttle open, the priority units go ahead of the others, in priority.json's order (ready nodes are taken in that order, and the
# queue is asked for the first priority unit alone). Only with the start queue on (SCHED_RAMP=1).
# Pause (T09): a no-throttle node that would start, but that SCHED_MAX or the machine budget (turn.py took exits 3) holds, pauses the loop's youngest
# running session that is not a no-throttle unit's (preempt.py pick; one a tick; its claude stopped as an idle session's is, its state kept): the status
# log says "session <name> paused for no-throttle <unit> (<what was full>)". With the throttle open or held softly the machine-budget pause needs
# the count exactly at the budget (n == N; above it other loops' sessions hold the slots and one pause frees none). The pause needs the start queue
# (SCHED_RAMP=1); noodlebot-priority never pauses a session, and a triage, PR update or feedback unit pauses nothing. A paused unit holds its folder
# for every other start, and its session is resumed in its own conversation (pause-resume.md; "resuming session <name> (pid <p>) paused for <unit>;
# start not counted") once the throttle is open and a slot is free, ahead of the queue's other starts.
# At start, once, it makes sure the labels noodlebot, noodlebot-triaged, noodlebot-status and noodlebot-unit exist (labels.py).
# After each tick's report it publishes the status site (site.py publish) when ~/.config/noodlebot/gist and
# ~/.config/noodlebot/gist-token exist and SCHED_SITE is not 0; the gist token goes only to that one command.
# Links to the status site: each tick reads the first line of ~/.config/noodlebot/site. The links are on exactly when it is an
# https:// address with no whitespace, ( ) < > or ", the loop publishes the site (the condition above) and state/<name>/visibility
# is public. Then report.py gets --site <address without the trailing /> and the session prompts render their @SITE@ line;
# otherwise report.py gets no --site and the line is removed. An invalid address is one status line, `status site links off: <reason>`.
# The pickup step (S09): once per loop iteration after `report`, when the tick reached the forge (also while the throttle holds), pickup.py
# run sorts the owner comments report.py cannot place with one small-model, no-tools session (harness.py small-start), carries out
# its decisions and replies once to each comment. It takes no turn, no start count and no SCHED_MAX slot; each line it prints is one
# status-log event. Settings: PICKUP (default 1; 0 is off), PICKUP_RUNS (runs per 5-hour window across all loops, default 12),
# PICKUP_CEILING (no run when a usage window is at or above it, default 90%); the pace hold does not stop it, a rejecting window does.
# Off (PICKUP=0, or `harness.py small` fails, or no pickup.py): one status line at start, and report.py gets no --pickup.
# Sessions run under the inference profile named by SCHED_PROFILE (unset: the built-in anthropic), whose credential the
# backend's preflight checks at the loop's start (~/.config/noodlebot/oauth-token, or the profile's TOKEN_FILE); the loop
# keeps the setting in its environment, so every run-session.sh and the throttle's usage.py run inherit it. The
# session's credential is read by the backend into the child's environment only (CLAUDE_CODE_OAUTH_TOKEN for the
# built-in profile). A session idle by the usage limit is resumed only on its own profile: one recorded on another
# profile than the selected one is stopped as a limit exit (its start given back) and restarts fresh on the selected
# profile through the stopped session's resume path, with one status line naming it and both profiles (S18-AC-11).
# The selected profile's backend (its HARNESS key; the built-in codex profile's is codex; else SCHED_HARNESS) gives the loop's
# capability lines, preflight, process match and skill command (S26). The profile the model policy is checked under is the
# selected one: codex when SCHED_HARNESS=codex alone selects it (S26).
# Profile capacity (T06): with SCHED_PROFILES (the profiles to try, in order, comma separated) or SCHED_PROFILE set, capacity.py gives each
# start its profile instead of usage.py's one hold: the throttle step asks `capacity.py select` (a plain one: a soft hold refuses; the claim
# is released at once), while usage.py still runs each tick for usage.json (the pickup's ceiling, the report and the site read it) and its
# hold is not the throttle's; a start claims the first eligible profile of the order under its unit folder
# (--priority, which a soft hold does not refuse, for a released or no-throttle start, and with SCHED_THROTTLE=0), runs under that profile
# (SCHED_PROFILE=<it>, named in its start line, in the unit's profile file) and has no start when no profile can take it; the end of a
# session is settled on it with every attempt in its log (capacity.py settle: a result's reported cost is spent, an unknown basis or no
# result is charged as unknown; only a session with no events, a start whose harness never ran, is released). A limit-idle session is
# resumed under its own profile when that is in the order (its log gets the resumed attempt). With neither setting the loop calls
# usage.py as before and never capacity.py.
# Profile settings (S19, Changes 1 and 11): SCHED_PROFILES is the order of eligible profiles (comma separated, empty pieces ignored); with
# SCHED_PROFILE too, SCHED_PROFILE must be its first entry, else the loop exits 2 with one line; an unknown name (no profile file) exits 2 too.
# With SCHED_PROFILE alone the one profile is the order (no failover), and the start check is the preflight as before (no credential: exit 2).
# With SCHED_PROFILES the start check is each listed profile's own: one that is not available is said once at start, after the loop's lock,
# as `profile <name> unavailable: its credential or profile file is not usable`. That line carries the profile's name and this fixed reason
# only: nothing the profile reader printed reaches the status log or the output (a key pasted where a path belongs would show there), and
# capacity.py skips the profile. The loop starts whether or not one is available: with none, it holds its work and the throttle's line
# names each profile's reason (it does not exit).
# Hard limits (S19, Changes 3 and 5): a session that ends on the plan's usage limit (rc not 0, limit_exit) holds its profile in capacity.py
# (limit_hold): until the reset its log names, or for COOLDOWN when none is known; a reset already past holds nothing, and a running session
# of that profile is not stopped. An idle-by-limit session (S06) resumes under its own profile while that one is eligible; when its own is
# not and another profile of the order is, it is stopped as a limit exit (its start given back) and restarts fresh there: the same worktree
# and branch with S04's leftover step, a new conversation (the rendered resume section names both profiles and says the old one is not
# available). With no eligible profile it waits, and the next tick asks again.
# Provider errors and infrastructure stops (S19, Changes 4 and 12; with profiles only): a unit session whose last attempt ends with a provider_error
# (hev perr: its kind and its retry hint; a session that went on after the failed call, with a text, tool or result, recovered and is no failure),
# and that ended with no PR, question or limit end, gives its start back (no FAILED, twice in a row too) and holds its profile: a cooldown until
# the retry hint, else for COOLDOWN (rate, network, server, timeout), a balance hold (capacity.py refresh ends it), or for auth until the profile's
# credential file changes (<root>/state/auth-hold/<profile> keeps that file's mtime; no capacity call; an AUTH=none profile has no credential file,
# so its profile file's mtime is kept and editing that file ends the hold). The unit restarts at its next turn on the next eligible profile. A
# failure no kind names stays an ordinary failed start. A session or a probe that succeeds on a profile whose balance hold stands ends the hold
# (capacity.py refresh). A node's FEEDBACK session is a unit like any other: its PR is its node's and always open, so that PR does not make its
# end a PR's end (infra_why). A node session that ends with its PR and no Fresh review at its head is stranded (stranded_end), and so is one the
# loop stopped: a start timeout, or a hang with a provider_error in its log, gives its start back, holds its profile and restarts on the next eligible
# profile (or its PR waits as one Waiting-on-you item); a hang with no provider_error in its log is the unit's own failed start (S38-AC-2): its start
# stays counted, no profile is held, and it restarts on the first eligible profile, a second hang in a row writing FAILED. The liveness pass stops a
# unit session when it has no start event SCHED_START_TIMEOUT seconds after its launch (default 120), or its raw log has been silent for SCHED_HANG
# seconds (default 900) with no live child under its agent (run-session.sh's children other than its record stage, and their children) and is not idle
# by the limit, and whose process is not stopped (state T: a stopped process is no hang, nothing held, its silence window starting again when it runs,
# S38-AC-4): a start timeout, with its start given back and its profile held; a hang with no provider_error in its log as the unit's own failed start
# (S38-AC-2); a hang whose log holds one as infrastructure, its profile held (S19-AC-3). A session whose raw log already holds its final result and it
# is not a limit (hev result, hev limit) is no hang: the loop stops
# it and ends it as the exit-0 end of that session, with no profile held and no FAILED (S38-AC-1). Its cost per tick is bash only (stuck_check): a
# session launched less than min(both) seconds ago is not looked at, the hang check runs at most every max(5, SCHED_HANG / 20) seconds per session,
# and each session's launch and log path are read once per pid.
# A stranded PR (S19, Change 6; with profiles): a node session (not a feedback session, whose end is its feedback's) that ends rc not 0 on a hard
# limit or a provider error, with its PR still open and no QUESTION.md, WAITING-PR or FAILED, is stranded unless the PR has a `Fresh review (<verdict>) at <sha>` first line at its head (the
# comments are read at such an end, once per end: <unit>/pr-review keeps the answer until the next end). Stranded: stopped holds the end reason ("usage limit" or
# "provider error (<kind>)") although the session ended with a PR, its start is given back, and <unit>/stranded (the PR number) keeps it.
# Its ready line (stranded_ready) starts it as a resumed session at its turn on the first eligible profile, the unit's PR and branch kept (its
# profile switch as any other, the same worktree); with none eligible it waits with no start, one status line per streak names the PR and the
# wait (report.py's Waiting on you item says the same). The marker goes when its session starts, its PR is no longer open or it gets a review.
# The usage probe (T06): under a soft hold only (usage.json says hard false, or capacity.py refuses only for soft holds) whose newest reading
# is older than USAGE_PROBE_AGE (900 s), one small-model start of usage-probe.md (harness.py small-start, in the foreground like the pickup
# run) runs right after the throttle step in state/<name>/probe/<UTC stamp>/, under the held profile; usage.py reads the folder like a
# session's, so its usage events refresh the reading. At most one probe starts per USAGE_PROBE_EVERY (300 s) across the machine, counted from
# the last one's end (state/probe.last, under flock on state/capacities.lock); USAGE_PROBE=0 turns it off. It takes no start, no queue turn
# and no SCHED_MAX slot; with profiles it takes the profile's capacity like a session (claimed with the loop as the claim's holder, so it
# counts as a running session until its end, then settled as a session's end is). A failed probe is one status line per streak and
# keeps the hold. S27: with profiles the small-model start is asked of the held profile's own harness (SCHED_PROFILE=<it>, harness.py
# small, before any claim); a profile whose harness has none gets no probe and no claim, and one status line per streak says so.
# Under a policy hold (S23) no probe starts (S7). A pickup run with profiles selects its profile first (a priority selection, held the same way; with none no run
# starts and the item stays pending), runs under it and is settled at its end.
# Roles (S25 D7): under a harness whose `harness.py roles` exits 1 (codex), no node build, node-PR or spec/adoption-PR update
# or feedback starts or resumes, fresh or resumed, and the loop says once at start `harness <name> lacks roles: node builds,
# updates and feedback off`. Such a unit is not queued: it stays ready, takes no turn, uses no start and writes no FAILED, and
# it keeps its place: its waiting record is left alone (by the queue's sweep and by the no-queue one: a node/ or pr/ record
# stays for a loop that has roles) and its RELEASE marker is not consumed (it stays in place, as an out-of-scope node's does,
# with one status line per node per streak). Triage and adoption sessions (scaffold, area, plan) start as usual.
# Kinds and roles with profiles (S28): each selection (capacity.py select) is for a session kind (cap_kind: a start's node, followup, update,
# feedback, triage or adopt; a resume's by its folder; pickup; probe; the throttle's none), so a profile whose harness lacks roles (codex) is
# passed over for a role-dispatching kind (node, followup, update, feedback) and still takes triage, adoption, pickup and probe starts. The
# loop's own harness having roles and a profile of the order lacking them (roles_lack, asked at start), roles_check asks once a tick whether any
# profile of the order can run a node build (no routed start), by the selection launch makes for an open throttle (no explicit priority): when
# none can while the throttle is open, roles_ok is 0 and every such unit (node, follow-up, PR update or feedback) waits as S25's units do, with
# no turn, start or FAILED, its records and RELEASE marker kept, and one status line per streak names the reasons (roles_held: "<unit>: not
# started, no eligible profile runs it: <reasons>"). An idle session is never held by roles_ok: resume_idle resumes it on its own profile when
# that is selected for its kind, else moves it to a profile of its kind, else says why and waits. The throttle's own line stays when the throttle holds.
# Work scope (S20): SCHED_SCOPE_ISSUES is a comma- or space-separated allowlist of positive issue numbers (each with
# an optional '#'). Only an unset setting means no scope; one present but empty or whitespace-only, or malformed with
# no valid number, holds every start (fail closed) with one status line naming it, and a malformed token beside a
# valid number is ignored with one line. scope.py parses it once at the loop's start and owns the U01 home-issue
# mapping; the setting stays in the loop's environment, and the loop passes --scope to issues.py only when it is set.
# With a scope, the loop asks scope.py decide before a unit enters the waiting list, takes a turn, starts, uses a
# RELEASE marker or starts as a priority, and before resume_idle resumes a limit-idle session. A decision that fails
# (scope.py or its git) holds the unit that time and is asked again. With a scope the tick takes the RELEASE markers
# after its fetch, so a failed fetch leaves them in place. An in-scope unit is queued and started as without a scope.
# An out-of-scope unit
# is not listed, takes no turn, is not started or resumed and writes no FAILED; a RELEASE marker on an out-of-scope
# node is left in place. One status line per unit per streak says the scope holds it; a labelled issue issues.py next
# skipped is named from state/issues.json. The loop records the parsed setting in state/scope ("scope <n> ..." or
# "hold"; removed when unset) for report.py and status.sh; pickup.py reads the environment.
# The disk hold (M06): with ~/.config/noodlebot/housekeeping, each tick runs disk.py check (under timeout, before the
# throttle's decision) and, while it says hold (free space below SCHED_DISK_MIN_GB), starts are held as the throttle holds
# them, whether or not the throttle is on: no node, triage, update, feedback, adoption or follow-up session starts; the
# start queue grants a turn only to a resumed unit with a live session (an idle session at the usage limit is still
# resumed); a RELEASE marker starts its node as under the throttle, and no priority start (T05) does. Running sessions go
# on; the pickup step goes on.
# Engaging and releasing are one status line each; a failed check is one line (not repeated while it fails) and holds
# nothing. Without the file no disk.py runs and nothing is written. With the file, each tick also starts disk.py housekeep
# in the background (M06 change 4): never waited for, one at a time, stopped on the loop's exit; its summary, or its waiting
# line (said again only when it changes), is one status line starting housekeeping:; a failed run is no status line (its
# stderr goes to report.log) and holds nothing.
# Model policy (S23): ~/.config/noodlebot/models.json, when it exists (tested with -e), is checked at the start of every tick
# by models.py check under the selected profile (SCHED_PROFILE, else codex when SCHED_HARNESS=codex alone selects it (S26), else
# anthropic). An invalid or unreadable file holds every new start of any kind (a node, a
# follow-up, a triage, an update, a feedback, an adoption, a resume and the pickup run) and leaves running sessions alone; one
# status line names the file and its first problem, once per change of that problem. A valid file, or none, changes nothing.
# With profiles (T06) a start or a resume is also checked under the profile capacity.py selected for that start (S7: launch, after the claim,
# and resume_idle, under the session's own profile): a file not valid under it holds that unit only (its claim is released, one line names
# the profile and the role's tier); no probe starts under a policy hold.
# With the file, each session start hands run-session.sh its role (SCHED_MODEL_ROLE: orchestrator for a node, a follow-up, an update,
# a feedback or an adoption, triage for an issue's triage; a resume keeps the role recorded in the unit's model.role), and run-session.sh
# gives the session its own copy of the file (NOODLEBOT_MODELS) and the role (NOODLEBOT_MODEL_ROLE). Without the file neither is passed.
# The pickup run takes the pickup role the same way: pickup() copies the file to <state>/pickup/models.json (a temp file, then renamed),
# checks that copy under the selected profile, and gives pickup.py NOODLEBOT_MODELS and NOODLEBOT_MODEL_ROLE=pickup on its command line,
# so its small session gets the pickup pair (pickup.py itself takes no change). A failed or invalid copy runs no pickup that tick, and
# report.log names the path; without the file pickup.py gets neither variable.
# Model catalog (S30): ~/.config/noodlebot/catalog.json, when it exists (tested with -e), is checked at the start of every tick,
# right after the policy check, by catalog.py check (timeout 10, as the policy's). An invalid or unreadable file, or a check
# that does not return, holds the tick's new starts exactly as an invalid policy file does (pol_hold: every kind S23 names;
# running sessions go on), and one status line names the file and its first problem, once per change of that problem. A valid
# file, or none, changes nothing: catalog.py is not run without the file.
# Routed sessions (S32): with route_on (the policy file is version 2, the catalog file exists and the tick's checks pass) every start of a
# unit (node, follow-up, update, feedback, adopt, triage) and the pickup run is the router's pick for its role: `router.py start --state
# <unit folder> --role <role> --kind <kind>` takes the claim under the unit's folder in place of cap_sel. The kind is the folder's (node,
# followup when it has the FOLLOWUP marker, update for a PR, triage for an issue, adopt; a feedback start passes feedback to launch). The
# pick is <unit folder>/route.json (written to a temporary file and renamed over it; launch removes the earlier one at every start) and its
# pool is <unit folder>/profile and the session's SCHED_PROFILE. The started line names the model and the pool: "model <catalog name>
# (<model id>) on pool <pool>". When no model can take the start (router.py exit 1) nothing starts and the unit keeps its place: one status line
# per change of the reasons, "<unit>: not started, no model can take it: role <role>, rung <k>: <model> <reason>; ...". A session that ends on
# its route's model refusal (its last result says "issue with the selected model", and it ended with rc not 0) is not a failed start:
# router.py refused holds that model for its pool's COOLDOWN, the start is given back (no FAILED), and one status line names the unit, the
# model and the pool; the next start takes another model of the same rung. A resume stays on its own pool and never changes route.json.
# A routed start's provider error, start timeout, hang, balance or auth end is an infrastructure end as under profiles (S19): its start is
# given back and its pool is held as a cooldown or balance hold, which the pick reads (an auth error holds the pool as a cooldown too, as the
# pick reads no auth hold). The policy check and the resume check pass the
# catalog (--catalog) when it exists; a version 2 file without one holds starts with S23's line. Without route_on nothing here applies:
# no route.json, and the S19 and S23 starts as before. The pickup run's pick is copied by pickup.py into the run's folder (small-start reads it).
# Role sessions (S33): under route_on a node, follow-up, update or feedback session gets NOODLEBOT_STATE (its unit folder) and NOODLEBOT_ROLES
# (python3 -I <scheduler>/roles.py, the command roles.py start, wait and ladder run as) from launch and from its resumes (role_env). At each
# tick (role_tick, in tick_run: after the running sessions are listed and their ends handled and the start hold is known, before prio_sync and
# resume_idle) a request of a live unit (roles/<n>/request.json) that has no route.json and no result.json is the router's pick for its role and
# rung: router.py pick --needs role_sessions --needs role_session:<guard role>, the unit as --unit, the models it was refused on at its
# rung and the models held by a refusal (router.py pick does not exclude holds) excluded. Its claim is taken under the
# unit's ID by the pick and moved to the request folder, the role session's own key (capacity.py counts it while its session.pid runs), then
# route.json and profile are the pick and run-session.sh starts the role session in the unit's worktree as SCHED_PROFILE only: no start, no
# queue turn, no SCHED_MAX slot. The status says running; one status line names the unit, the request, the model and the pool. No model can
# take it (router.py exit 1): the status says "waiting: no model can take it: <reasons>" and one status line per change of the reasons.
# S61: before the pick, the request's rung is checked against the ladder of the policy the pick reads (the unit's models.json entry, else the owner's file). A rung
# that does not exist (roles.py check exit 3) waits with "waiting: <role> rung <k> does not exist: its ladder has <n> rungs, so this request can never
# start"; an unavailable policy (exit 4) with "waiting: the policy is unavailable: <reason>"; each is one status line per change. Such a request gets no
# pick, claim or route, and the loop neither ends, edits nor moves it. Another router failure keeps "waiting: the router could not pick (exit <n>)".
# A role session that is gone (session.pid not a live run-session.sh) gets its report (report.md, the last result's text), routes.json (the
# route with its outcome: ended for rc 0, else failed) and result.json, which is written last of the files, and its claim is settled (cap_end).
# A model refusal (rc not 0, the last result says so: refusal_end) is no end (role_refused): router.py refused holds the model for its pool's
# COOLDOWN, the route goes into routes.json with outcome refused, its claim is settled, and the request, with no route, is served again at the next
# tick on another model of its rung (its rung never changes; no result is written; no start of the unit is used; one status line names the request,
# the model and the pool). A unit whose session has ended (no live session.pid in its folder, at any tick, under no hold) stops its requests
# (role_stop): a running role session is stopped as a unit's session is (its process group), its route gets outcome stopped, and result.json says
# stopped (a request that waits has no route in it). A usage limit or a provider error (rc not 0, with the route: limit_exit, hev perr) is no end
# either (role_sideways): the route goes into routes.json with outcome limit or error, the model is excluded at its rung in the request's refused file
# (router.py refused is not called: it is for a refusal only), a limit holds its pool until its reset as a unit's session does, and the request is
# served again at the next tick on another model of its rung (its rung never changes; no result is written; no start of the unit is used).
# S36-AC-5: a role session whose result check found a change its guard role forbids (run-session.sh's violation file) is no end to restart, whatever
# its rc or route: the request ends failed with `role violation: <reason>` and no report (role_finish), and one status line names the unit, the request,
# the guard role, the route and the reason. A role session that run-session.sh did not end by itself (run-session.sh was killed, or role_stop ended the
# session's process group with its unit's session) leaves no session.rc, so the loop makes that check (role_recheck, from role_end and role_stop) once
# the session is gone: role_end ends the request failed with the violation as above; role_stop keeps outcome stopped and says the violation in its line.
# S60: a request with a violation ends only once its worktree is known to be restored (role_restore). Until then it waits with the reason in its status
# and one status line, and each tick tries the restore again. A request in its turn owns its worktree, by any path, until its result is written: no
# session starts or resumes there, and no end or cleanup removes or resets it (role_unit_free, role_start_held). It owns the branch of its snapshot too,
# also when no worktree has it checked out, because the restore moves that branch back (role_branch_held).
# Every forge call goes through forge.py (G04), which
# runs the token script ~/.config/noodlebot/token (named by NOODLEBOT_FORGE_TOKEN_SCRIPT, exported below) once per process; the loop holds no token.
set -u -o pipefail
repo=${1:-tuckermclean/themonolith}
nb=$(cd "$(dirname "$0")/.." && pwd -P) || exit 2
here=$nb/scheduler
# The argument is [<forge>:]<path> (forge.py parses it: owner/name = github:owner/name, fake:<state folder>); the runtime
# name (state/<name>, repos/<name>, worktrees/<name>, STOP-<name>) and the repository owner come from it, before any folder is made.
# The same process gives the forge's capabilities and the clone URL (read below; one process per start, not three).
if ! names=$(python3 -I -S "$here/forge.py" --repo "$repo" runtime 2>&1); then
	echo "loop.sh: $(echo "$names" | head -n1 | sed 's/^forge\.py: //')" >&2; exit 2
fi
rtname=${names%%$'\t'*} names=${names#*$'\t'}
owner=${names%%$'\t'*} names=${names#*$'\t'}
canon=${names%%$'\t'*} names=${names#*$'\t'}   # canon: owner/name for GitHub (both spellings), the spec itself for fake:
fcaps=${names%%$'\t'*} clone_url=${names#*$'\t'}
spec=$repo repo=$canon   # spec: as typed (the start line, the restart)
root=${NOODLEBOT_DATA:-$HOME/.local/share/noodlebot}
case $root in /*) ;; *) root=$PWD/$root ;; esac
clone=$root/repos/$rtname
wtroot=$root/worktrees/$rtname
state=$root/state/$rtname
unset GH_TOKEN   # the forge's credential is the token script's (a caller's GH_TOKEN is used as given); only site.py publish gets one, per call
export NOODLEBOT_FORGE_REPO=$repo NOODLEBOT_FORGE_TOKEN_SCRIPT=$HOME/.config/noodlebot/token
# the session scope (S12): run-session.sh puts the first stage in a systemd scope when SCHED_UNITS=1, which says ~/.config/noodlebot/units exists;
# given to run-session.sh only (deploy.sh's tests and the other children never see it)
unset SCHED_UNITS; units=; [ -e "$HOME/.config/noodlebot/units" ] && units=1
# S23: the model policy's variables are set per session by run-session.sh (from the role each start passes in SCHED_MODEL_ROLE): none
# is inherited by the loop or its children
unset SCHED_MODEL_ROLE NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE
unset NOODLEBOT_REPLACE   # only a no-throttle node's own selection may name a session to pause
log=$state/status.log
tick_s=${SCHED_TICK:-60} poll_s=${SCHED_POLL:-2} quiet_s=600 ramp=${SCHED_RAMP:-1} turn_note='' mhold=0
declare -A relheld=()   # released nodes the machine budget holds (their line is written once)
# priority (T05, T07): porder = the priority issues in the owner's order; pidx[issue] = its place; pnt[issue] = 1 for a no-throttle issue;
# pstart = 1 while a soft hold lets the no-throttle level start; pprio = this tick's ready nodes whose home issue is priority, pntn = those at
# the no-throttle level; pwant[key] = the place of a waiting unit's home issue; nhome = node -> home issue;
# pwait/pseen = the waiting units whose "waits" line is said (kept while they keep waiting; a hold's line is keyed "hold|<key>")
porder=() pstart=0 preason='' psync_failed=0 psync_done=0 psync_first=0 psync_saw=''
psync_pid='' psync_pre='' psync_n=0 plabel=0   # the background sync in flight, its files' prefix and count; plabel=1: the label is ensured
declare -A pidx=() pnt=() pprio=() pntn=() pwant=() nhome=() pwait=() pseen=() pdone=()
mmax=0   # 1 when turn.py count says a machine budget is set (read once at the start; the loop does not parse SCHED_MACHINE_MAX)
# The runtime root must not lie inside a Git working tree (sessions would load its CLAUDE.md and
# AGENTS.md). The root may not exist yet: ask from its nearest existing ancestor.
probe=$root
while [ ! -d "$probe" ] && [ "$probe" != / ] && [ "$probe" != . ]; do probe=$(dirname "$probe"); done
if top=$(git -C "$probe" rev-parse --show-toplevel 2>/dev/null); then
	echo "loop.sh: the runtime root $root is inside the Git working tree $top; set NOODLEBOT_DATA to a folder outside it" >&2
	exit 2
fi
mkdir -p "$root" || exit 2
mkdir -p "$state/node" "$state/issue" "$state/pr" "$state/adopt" "$wtroot"
# git worktree list prints resolved paths: free_branch and branch_behind_origin compare them with this one
wtroot_p=$(cd "$wtroot" && pwd -P) || exit 2
start_head=$(git -C "$nb" rev-parse -q --verify HEAD 2>/dev/null || true)
pid='' node='' last_note='' last_note_t=0

say() { echo "$(date -u +%FT%TZ) $*" >>"$log"; echo "$*"; }
# note <text> [<extra>]: like say, but a line equal to the last note is written only every
# $quiet_s seconds (with <extra> appended), so an idle loop leaves one line per 10 minutes.
note() {
	local now; now=$(date +%s)
	if [ "$1" != "$last_note" ] || [ $((now - last_note_t)) -ge $quiet_s ]; then
		say "$1${2:+, $2}"; last_note=$1 last_note_t=$now
	fi
}
ids() { sed -n 's#^node/\([A-Z][0-9][0-9]\)-.*#\1#p' | sort -u | tr '\n' ' '; }
# starts_of <dir> / set_starts <dir> <n>: a task's session starts (node/<ID>, issue/<N> or pr/<N>).
starts_of() { cat "$1/starts" 2>/dev/null || echo 0; }
set_starts() { echo "$2" >"$1/starts"; }
# The profile settings (S19, Changes 1 and 11). SCHED_PROFILES is the order of eligible profiles: comma separated, empty pieces ignored, each
# piece trimmed. SCHED_PROFILE, when both are set, must be its first entry. A name is [A-Za-z0-9][A-Za-z0-9._-]*; a name with no profile file
# in ~/.config/noodlebot/profiles is unknown (the built-in anthropic has none). Each refusal is one stderr line and exit 2.
sp_list=() sp_raw=() sp_bad=()   # sp_bad: the listed names whose own check fails (said once the loop holds its lock)
if [ -n "${SCHED_PROFILES:-}" ]; then
	IFS=, read -r -d '' -a sp_raw <<<"$SCHED_PROFILES" || true
	for p in "${sp_raw[@]}"; do
		p=${p#"${p%%[![:space:]]*}"} p=${p%"${p##*[![:space:]]}"}
		[ -n "$p" ] || continue
		for q in "${sp_list[@]}"; do [ "$q" = "$p" ] && continue 2; done   # a name listed again is one entry, at its first place
		sp_list+=("$p")
	done
fi
for p in "${sp_list[@]}"; do
	[[ $p =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "loop.sh: SCHED_PROFILES: $p is not a profile name ([A-Za-z0-9][A-Za-z0-9._-]*)" >&2; exit 2; }
	[ "$p" = anthropic ] || [ -e "$HOME/.config/noodlebot/profiles/$p" ] ||
		{ echo "loop.sh: SCHED_PROFILES names $p, which has no profile file in ~/.config/noodlebot/profiles" >&2; exit 2; }
done
if [ -n "${SCHED_PROFILE:-}" ]; then
	[[ $SCHED_PROFILE =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "loop.sh: SCHED_PROFILE is not a profile name ([A-Za-z0-9][A-Za-z0-9._-]*)" >&2; exit 2; }
	[ "${#sp_list[@]}" -eq 0 ] || [ "$SCHED_PROFILE" = "${sp_list[0]}" ] ||
		{ echo "loop.sh: SCHED_PROFILE=$SCHED_PROFILE must be the first entry of SCHED_PROFILES=$SCHED_PROFILES" >&2; exit 2; }
fi
if [ "${#sp_list[@]}" -gt 0 ]; then
	# Change 11: each listed profile is checked on its own, by the claude-code profile reader (its profile file and credential, which capacity.py
	# reads under any harness; a fake harness's preflight checks neither). One that fails is noted in sp_bad and said once the loop holds its
	# lock; the loop starts anyway: capacity.py skips it, and with none available the throttle holds the work and says why. The reader's output
	# is dropped here: it can quote a value of the profile file (a key pasted as a path), so none of it is printed.
	for p in "${sp_list[@]}"; do
		SCHED_HARNESS=claude-code SCHED_PROFILE=$p python3 -I -B "$nb/scheduler/harness.py" preflight >/dev/null 2>&1 && continue
		sp_bad+=("$p")
	done
else
	pf=$(python3 -I -B "$nb/scheduler/harness.py" preflight 2>&1) || { echo "loop.sh: $pf" >&2; exit 2; }
fi
# cap_order: the profiles capacity.py chooses among (T06): the listed order (SCHED_PROFILES, each name once), else SCHED_PROFILE alone,
# else implicit codex when SCHED_HARNESS selects it, otherwise empty and usage.py's hold. The order is written for report.py once the loop holds its lock.
implicit_codex=0
if [ "${#sp_list[@]}" -gt 0 ]; then cap_order=$(IFS=,; echo "${sp_list[*]}"); else
	cap_order=${SCHED_PROFILE:-}
	if [ -z "$cap_order" ] && [ "${SCHED_HARNESS:-}" = codex ] && { [ -f "$here/capacity.py" ] || [ "${SCHED_THROTTLE:-1}" = 1 ]; }; then cap_order=codex implicit_codex=1; fi
fi
# The selected inference profile (S18, S26): harness.py profile prints it (SCHED_PROFILE; codex when SCHED_HARNESS=codex alone selects it; else
# the built-in anthropic). With SCHED_PROFILE alone the preflight above refused an unknown or credential-less one (exit 2). With SCHED_PROFILES and
# no SCHED_PROFILE, sel_profile is that default (anthropic), which no check here covers (the per-name check covers the listed names only). Its
# uses: the model policy check (policy_check, the pickup run's copy) and, with no order, the profile an idle session must have been recorded on to
# be resumed (on_profile).
sel_profile=$(python3 -I -B "$nb/scheduler/harness.py" profile 2>/dev/null) || sel_profile=
sel_profile=${sel_profile:-${SCHED_PROFILE:-anthropic}}
# SCHED_START_TIMEOUT and SCHED_HANG (S19, Change 12): seconds. A unit session with no start event that long after its launch (default 120), and
# one whose raw log is silent that long with no live child (default 900); a value that is no positive whole number is the default. ahdir: the auth
# holds (S19-AC-14), one file a profile holding its credential file's mtime at the refused call (auth_held); start_ok: the sessions seen to start.
start_s=${SCHED_START_TIMEOUT:-120} hang_s=${SCHED_HANG:-900}
[[ $start_s =~ ^[1-9][0-9]*$ ]] || start_s=120
[[ $hang_s =~ ^[1-9][0-9]*$ ]] || hang_s=900
ahdir=$root/state/auth-hold
declare -A start_ok=()
# stuck_check (S19 Change 12) keeps, per session dir: sc_pid the pid its other entries belong to, sc_launch its session.pid's mtime (µs), sc_hang
# the time of its last hang check (s), sc_log its raw log's path (log_stat's, read once per pid), and for a stopped process (S38-AC-4) sc_stop when
# it was last seen stopped (µs) and sc_win the silence window's start (µs, set at the check that first finds it running). stuck_min: a session launched less than that
# long ago is neither stuck nor hung; hang_gap: the seconds between two hang checks of one session (max(5, SCHED_HANG / 20)).
declare -A sc_pid=() sc_launch=() sc_hang=() sc_log=() sc_stop=() sc_win=()
stuck_min=$start_s; [ "$hang_s" -lt "$stuck_min" ] && stuck_min=$hang_s
hang_gap=$((hang_s / 20)); [ "$hang_gap" -ge 5 ] || hang_gap=5
lim_dir='' lim_rc=''   # ended(): the session whose limit_exit answer is asked once for its end, and the answer (0: a limit end)
cred_st='' cred_what=''   # cred_stamp: the stamp of a profile's credential file (or its profile file, AUTH=none), and which of them it is
# The throttle's selection state (T06): cap_prof/cap_why: the last selection's profile or its reasons; cap_out: capacity.py's output; cap_soft: the throttle
# holds for soft holds only (a priority selection takes a profile), cap_soft_prof that profile; cap_said_t[line]: when each status line of
# capacity.py was last said; cap_said[unit]: the reasons a unit's refused start said; lprof: the profile launch gave the session started last;
# probe_on (without profiles; with them probe_small, S27): -1 not asked yet, else whether the probe can run (usage-probe.md and the harness's small start); probe_failed: the last probe failed.
cap_prof='' cap_why='' cap_out='' cap_soft=0 cap_soft_prof='' cap_kind=''   # cap_kind (S28): the session kind of the selection a call makes (a prefix assignment), '' for none
lprof='' probe_on=-1 probe_failed=0
probe_skipped=''   # S27: the profile whose skip line the current streak of probe_step said ('' when none)
declare -A probe_small=()   # S27: per profile, whether its harness has the small-model start (1 or 0), asked once by probe_step
route_on=0   # S32: 1 under a valid version 2 policy with the catalog (tick_run): the starts are the router's picks
lnote=''   # launch: the start's status-line text (the profile, or the model and the pool of a routed start)
rt_out=''   # router_call: the stdout of the last router.py call
declare -A route_said=()   # S32: the wait line, and the router's failure, said last per unit dir (unset when the unit starts)
declare -A role_said=()   # S33: the wait reason said last per request folder (role_wait; unset when the request starts)
declare -A role_survived=()   # S33: the time a role session's group last survived SIGKILL (role_stop tries it again 30 s later)
declare -A role_pending=()    # terminal results awaiting a write retry, kept in the loop after checking and publication
declare -A role_locks=()   # S60: the marker path of each canonical worktree path hashed so far (role_lock_path)
declare -A cap_said=()
# cap_said_t holds one entry per distinct line: a small set per profile and reason, so it has no prune (an unset of a line's text would evaluate it as a subscript)
declare -A cap_said_t=()   # capacity()'s status lines: the time each was last said (each line once, and again every $quiet_s seconds)
declare -A pol_unit_said=()   # S7: pol_held's memory per unit dir: the profile and tier its held line said last (unset when the unit's check passes or its claim is not made)
# The harness's capabilities, read once per loop start; each one lacking is said once and its feature is off. hname is the
# selected profile's backend (harness.py name, S26), named in the lines that say a capability is lacking.
hname=$(python3 -I -B "$nb/scheduler/harness.py" name 2>/dev/null) || hname=
hname=${hname:-${SCHED_HARNESS:-claude-code}}
caps_failed=0
caps=$(python3 -I -B "$nb/scheduler/harness.py" capabilities 2>/dev/null) || { caps='usage resume bg-wait'; caps_failed=1; }
caps=" $(echo $caps) "
# The harness's process match as an extended regex with @UNIT@ for the task key (empty: ask it for each check).
match_tpl=$(python3 -I -B "$nb/scheduler/harness.py" match-pattern '@UNIT@' 2>/dev/null) || match_tpl=
# The harness's node feedback command with the PR number as a regex (alive recognises a feedback session by it).
fb_node_re=$(python3 -I -B "$nb/scheduler/harness.py" skill-command node '--feedback 0' 2>/dev/null | sed -e 's/[][\.*^$+?(){}|]/\\&/g' -e 's/0$/[0-9]+/') || fb_node_re=
has_cap() { [[ $caps == *" $1 "* ]]; }
exec 9>"$state/loop.lock"
flock -n 9 || { echo "loop.sh: another loop is already running for $repo" >&2; exit 1; }
# Written by the loop that holds the lock only (a second loop exits above and writes nothing): the effective profile order, one line, for
# report.py's no-profile clause (S19); removed with no order, so an earlier loop's file is not read. Then the listed profiles that are unavailable.
if [ -n "$cap_order" ]; then
	{ echo "$cap_order" >"$state/profile-order.tmp" && mv "$state/profile-order.tmp" "$state/profile-order"; } 2>/dev/null || say "could not write $state/profile-order"
else
	rm -f "$state/profile-order"
fi
# Status readers resolve the target loop's login and policy from its state.
quota_login=$(python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import usage; print(usage.codex_quota_context())' "$here" 2>/dev/null) || quota_login=''
if [[ $quota_login =~ ^[a-f0-9]{64}$ ]]; then
	{ printf '%s %s %s %s %s\n' "$quota_login" "${SCHED_THROTTLE:-1}" "${USAGE_5H_LIMIT:-0.90}" \
		"${USAGE_7D_MARGIN:-0.10}" "${USAGE_7D_PACE:-1}" >"$state/codex-quota-policy.tmp" &&
		mv "$state/codex-quota-policy.tmp" "$state/codex-quota-policy"; } 2>/dev/null || say "could not write Codex quota policy"
else
	rm -f "$state/codex-quota-policy"
fi
for p in "${sp_bad[@]}"; do say "profile $p unavailable: its credential or profile file is not usable"; done
# forge <args>: one forge.py call (a JSON document on stdout). The loop's forge processes run with -S: the forge needs only
# the standard library, and Python's start-up then skips the site-packages scan (so do issues.py's and labels.py's).
forge() { python3 -I -S "$here/forge.py" --repo "$repo" "$@"; }
[ -d "$clone/.git" ] || git clone -q "$clone_url" "$clone" || { echo "loop.sh: cannot clone $repo" >&2; exit 2; }

# The loop's version and signature, once per start (a deploy's re-exec is a new start). Without
# version.sh in the checkout, or if it fails, "unknown"; never a reason to stop.
version=$(sh "$here/version.sh" "$nb" 2>/dev/null) || version=
[ -n "$version" ] || version=unknown
signature=$(sh "$here/version.sh" --signature "$nb" 2>/dev/null) || signature=
[ -n "$signature" ] || signature="— n00dl3b0t unknown"
{ echo "$version" >"$state/version.tmp" && mv "$state/version.tmp" "$state/version"; } 2>/dev/null || say "could not write $state/version"
say "loop started for $spec, version $version"
# Work scope (S20): SCHED_SCOPE_ISSUES, parsed once per loop start. Only unset means no scope: without it no scope
# function is consulted below and every path is today's. A setting present but empty, whitespace-only or with no valid
# number holds every start (scope state hold); scope.py's one stderr line per such setting (and per ignored malformed
# token beside a valid number) is one status line. shold keeps the units whose held line was said (one per streak);
# sseen marks the units a tick sees in its lists (and each gate it consults), so scope_tidy can forget only those
# that are gone. scope.py owns the U01
# home-issue mapping: the loop only names the unit in its kinds and flags (triage, node, spec-pr, node-pr, feedback,
# adopt, and a resume's dir), never the mapping itself.
scope_set=0 scope_state=off scope_head='' scope_sigv=''
declare -A shold=() sseen=() sdec=()
if [ -n "${SCHED_SCOPE_ISSUES+x}" ]; then
	export SCHED_SCOPE_ISSUES   # the setting stays in the loop's environment for its children (issues.py, pickup.py, ...)
	scope_set=1
	scope_out=$(python3 -I -B "$here/scope.py" parse --value "$SCHED_SCOPE_ISSUES" 2>"$state/scope-parse.err")
	scope_rc=$?
	if [ -s "$state/scope-parse.err" ]; then
		while IFS= read -r scope_line; do [ -z "$scope_line" ] || say "$scope_line"; done <"$state/scope-parse.err"
	fi
	rm -f "$state/scope-parse.err"
	if [ "$scope_rc" != 0 ]; then
		scope_state=hold; say "could not parse SCHED_SCOPE_ISSUES; every start is held"
	elif [ "$scope_out" = hold ]; then
		scope_state=hold
	elif [ "${scope_out#scope }" != "$scope_out" ]; then
		scope_state=on
	else
		scope_set=0   # "unset" (not reachable while the variable is set): no scope
	fi
fi
# The effective setting, for report.py and status.sh (which run outside this environment): no file means no scope.
if [ "$scope_set" = 1 ]; then
	[ "$scope_state" = on ] || scope_out=hold
	{ echo "$scope_out" >"$state/scope.tmp" && mv "$state/scope.tmp" "$state/scope"; } 2>/dev/null || say "could not write $state/scope"
else
	rm -f "$state/scope"
fi

# scope_sig: what a decision depends on: origin/main (a node's Resolves line, a spec's presence), the recorded Build
# issues and WAITING-PRs, an adoption's issue and the open PR branches. A cached decision is reused while it is
# unchanged; scope.py is one process per unit, so this keeps the tick's processes near the baseline.
scope_sig() {
	local f line s=$scope_head
	for f in "$state"/node/*/issue "$state"/node/*/WAITING-PR "$state"/adopt/scaffold/issue "$state"/pr/*/node; do
		[ -e "$f" ] || continue
		line=''; { IFS= read -r line <"$f"; } 2>/dev/null || :
		s+="|$f=$line"
	done
	if [ -e "$state/open-prs.tsv" ]; then
		while IFS= read -r line; do s+="|pr=$line"; done <"$state/open-prs.tsv"
	fi
	printf '%s' "$s"
}

# scope_decide <kind> [<scope.py decide flags>]: sets REPLY to in/out; a failure holds the unit (fail closed). Only
# asked with the setting, and never in the hold state (the parse already holds every unit). A decision is cached
# (sdec) while scope_sig is unchanged: the same unit is asked at its waiting list and again at its start. A failed
# decision is not cached: it holds the unit this time and is asked again.
scope_decide() {
	local kind=$1 ck out; shift
	ck="$kind $*|$scope_sigv"
	if [ -n "${sdec[$ck]+x}" ]; then REPLY=${sdec[$ck]}; return 0; fi
	if [ "$scope_state" != on ]; then REPLY=out; sdec[$ck]=$REPLY; return 0; fi
	if ! out=$(python3 -I -S -B "$here/scope.py" decide --value "$SCHED_SCOPE_ISSUES" --kind "$kind" --clone "$clone" --state "$state" "$@" 2>>"$state/report.log"); then
		REPLY=out; return 0
	fi
	if [ "$out" = in ]; then REPLY=in; else REPLY=out; fi
	sdec[$ck]=$REPLY
}

# scope_resume <dir>: the decision for the unit whose limit-idle session lives in <dir>. It follows the unit's
# fresh-start rule: a node and a node PR decide through their node (scope.py decide --kind node/node-pr), so a node
# with no Resolves line on origin/main is out even when its recorded Build issue is listed (S20-AC-2); a triage,
# spec PR and adoption decide as their starts do.
scope_resume() {
	local d=$1 id b
	case $d in
	"$state"/node/*) scope_decide node --node "$(basename "$d")" ;;
	"$state"/issue/*) scope_decide triage --issue "$(basename "$d")" ;;
	"$state"/pr/*)
		id=$(basename "$d")
		if [ -e "$d/node" ]; then
			scope_decide node-pr --node "$(cat "$d/node")"
		else
			b=$(awk -v n="$id" '$1 == n { r = $2 } END { print r }' "$state/open-prs.tsv" 2>/dev/null) || b=
			[ -n "$b" ] || b=$(sed -n 's/^Branch:[[:space:]]*//p' "$state/pr/$id/FEEDBACK.md" 2>/dev/null | head -n1) || b=
			scope_decide spec-pr --branch "$b" --pr "$id"
		fi ;;
	"$state"/adopt/*) scope_decide adopt ;;
	*) REPLY=out ;;
	esac
}

# scope_spec <want spec>: sets REPLY to in/out for a unit the loop names in a want/spec string.
scope_spec() {
	local t a b c d e
	IFS='|' read -r t a b c d e <<<"$1"
	case $t in
	triage) scope_decide triage --issue "$a" ;;
	node) scope_decide node --node "$a" ;;
	adopt) scope_decide adopt ;;
	update)
		if [ -n "$e" ]; then scope_decide node-pr --node "$e"; else scope_decide spec-pr --branch "$b" --pr "$a"; fi ;;
	fbspec) scope_decide feedback --branch "$b" --pr "$a" ;;
	fbnode) scope_decide feedback --node "$a" ;;
	review) scope_decide review --pr "$a" --branch "$e" ;;
	resume) scope_resume "$a" ;;
	*) REPLY=out ;;
	esac
}

# scope_check <key> <name> <spec>: 0 when the unit may go on (no scope, or in scope: its streak is cleared); 1 when
# the scope holds it, with one status line per unit per streak. Every gate of the loop asks this.
scope_check() {
	[ "$scope_set" = 1 ] || return 0
	sseen[$1]=1
	scope_spec "$3"
	if [ "$REPLY" = in ]; then unset "shold[$1]"; return 0; fi
	[ -n "${shold[$1]:-}" ] && return 1
	shold[$1]=1
	say "${saw:+$saw; }$2: the work scope holds it"
	return 1
}

# alive_hb: the loop is alive while it asks for a turn, with or without a work scope, but a loaded tick can outlast
# turn.py's liveness window (three SCHED_TICKs). Refresh a stale heartbeat before the queue is asked (the list and each
# ask) so the machine's queue still sees this loop. With no waiting unit nothing is asked, so nothing is refreshed.
alive_hb() {
	local h
	[ "${#wlist[@]}" -gt 0 ] || return 0
	h=$(cat "$state/heartbeat" 2>/dev/null) || h=0
	case $h in '' | *[!0-9]*) h=0 ;; esac
	[ $(( $(date +%s) - h )) -lt $(( 3 * tick_s )) ] || { date +%s >"$state/heartbeat.tmp" && mv "$state/heartbeat.tmp" "$state/heartbeat"; }
	return 0
}

# scope_tidy: a unit the scope held that no list reported and no gate consulted this tick is gone; forgetting it
# starts its streak anew if it returns.
scope_tidy() {
	local k
	[ "$scope_set" = 1 ] || return 0
	for k in "${!shold[@]}"; do
		case $k in '#'*) continue ;; esac   # scope_triage_issues clears these when issues.json is re-read
		[ -n "${sseen[$k]:-}" ] || unset "shold[$k]"
	done
	sseen=()
}

# scope_triage_issues: issues.py next skips an out-of-scope labelled issue before the loop sees it, so the loop says
# its line from state/issues.json, which lists every issue next read (number, title, labelled true/false).
scope_triage_issues() {
	local n k seen=''
	[ "$scope_set" = 1 ] || return 0
	[ -s "$state/issues.json" ] || return 0
	while IFS= read -r n; do
		[ -n "$n" ] || continue
		seen+=" #$n "
		scope_check "#$n" "#$n" "triage|$n"
	done < <(python3 -I -B -c '
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    sys.exit(0)
for i in d.get("issues") or []:
    if isinstance(i, dict) and i.get("labelled") is True and isinstance(i.get("number"), int):
        print(i["number"])' "$state/issues.json" 2>/dev/null)
	# An issue that left issues.json is gone: its streak starts anew if it returns. One with a session (idle by the
	# limit, held by resume_idle) is not gone, listed or not. A tick that does not run issues.py next never reaches
	# here, so scope_tidy leaves a triage streak it did not re-check alone.
	for k in "${!shold[@]}"; do
		case $k in '#'*) case " $seen " in *" $k "*) ;; *) [ -e "$state/issue/${k#?}/session.pid" ] || unset "shold[$k]" ;; esac ;; esac
	done
	return 0
}
if [ -n "${SCHED_MACHINE_MAX:-}" ] && mc=$(python3 -I "$here/turn.py" count --root "$root" --repo "$rtname" 2>/dev/null); then
	mc=${mc#* of }   # "<n> of <N> sessions ...": N is 0 without a budget
	awk -v m="${mc%% *}" 'BEGIN { exit !(m + 0 > 0) }' && mmax=1
fi
[ "$mmax" = 1 ] && [ "$ramp" != 1 ] && say "SCHED_MACHINE_MAX=$SCHED_MACHINE_MAX is set, but the start queue is off (SCHED_RAMP=0): the machine budget is off"
[ "$caps_failed" = 0 ] || say "could not read the harness's capabilities; assuming all"
has_cap usage || say "harness $hname lacks usage: throttle off"
# The forge's capabilities, once per start: each one core uses and the forge lacks is one status line, and its feature is off.
# A failed read (runtime's capabilities field empty) assumes all (the calls then fail on their own).
[ -n "$fcaps" ] || fcaps='visibility pin resolve_threads site'
fcaps=" $(echo $fcaps) "
forge_has() { [[ $fcaps == *" $1 "* ]]; }
fname=${spec%%:*}; [ "$fname" != "$spec" ] || fname=github
for fc in "site:site publishing" "pin:pinning" "resolve_threads:resolving threads" "visibility:visibility record"; do
	forge_has "${fc%%:*}" || say "forge $fname lacks ${fc%%:*}: ${fc#*:} off"
done
has_cap resume || say "harness $hname lacks resume: limit resume off"
has_cap bg-wait || say "harness $hname lacks bg-wait: cut-off check off"
# The roles check (S25 D7): harness.py roles exits 1 for a harness whose sessions do not dispatch role agents; see the header.
roles_on=1
python3 -I -B "$nb/scheduler/harness.py" roles >/dev/null 2>&1 || roles_on=0
roles_ok=$roles_on roles_why=''   # S28: roles_check's answer for each tick (1 unless no profile of the order can run a role-dispatching kind)
# roles_lack (S28): 1 when a profile of the order has a harness without roles (SCHED_PROFILE=<it> harness.py roles, asked once here, as
# harness.py's selection resolves it): only then does roles_check make its selections, so a loop of profiles that all have roles is unchanged.
roles_lack=0
if [ "$roles_on" = 1 ] && [ -n "$cap_order" ] && [ "$implicit_codex" != 1 ]; then
	for p in ${cap_order//,/ }; do SCHED_PROFILE=$p python3 -I -B "$nb/scheduler/harness.py" roles >/dev/null 2>&1 || roles_lack=1; done
fi
[ "$roles_on" = 1 ] || say "harness $hname lacks roles: node builds, updates and feedback off"
# The pickup step (S09): on unless PICKUP=0, the harness lacks the small-model start, or pickup.py is missing (then silently as before).
pickup_on=0
if [ "${PICKUP:-1}" = 0 ]; then say "PICKUP=0: pickup off"
elif [ ! -f "$here/pickup.py" ]; then :
elif python3 -I -B "$nb/scheduler/harness.py" small >/dev/null 2>&1; then pickup_on=1
else say "harness $hname lacks small-model start: pickup off"; fi
# sedesc <text>: text for a sed replacement (delimiter |) with & | \ escaped.
sedesc() { printf '%s' "$1" | sed 's/[&|\\]/\\&/g'; }
vsub=$(sedesc "$version") ssub=$(sedesc "$signature")
# site_links: sets site_addr (no trailing /) when the links to the status site are on, else ''. An invalid address in
# ~/.config/noodlebot/site is said once (again when it changes).
site_addr='' site_said=''
site_links() {
	local cfg=$HOME/.config/noodlebot a why=''
	site_addr=''
	[ -e "$cfg/site" ] || { site_said=''; return 0; }
	a=$(head -n1 "$cfg/site" 2>/dev/null)
	case $a in
	https:///*) why="the address has no host" ;;
	https://?*) ;;
	*) why="not an https:// address" ;;
	esac
	if [ -z "$why" ]; then
		case $a in
		*[[:space:]]*) why="the address has whitespace" ;;
		*[\(\)\<\>\"]*) why="the address has ( ) < > or \"" ;;
		esac
	fi
	if [ -n "$why" ]; then
		[ "$site_said" = "x$a" ] || say "status site links off: $why"
		site_said=x$a; return 0
	fi
	site_said=''
	[ "${SCHED_SITE:-1}" != 0 ] && [ -s "$cfg/gist" ] && [ -s "$cfg/gist-token" ] || return 0
	[ "$(cat "$state/visibility" 2>/dev/null)" = public ] || return 0
	while [ "${a%/}" != "$a" ]; do a=${a%/}; done
	site_addr=$a
}
# site_sed: sets ssed, the sed arguments that render a template's @SITE@ line (removed while the links are off).
ssed=()
site_sed() {
	site_links
	if [ -n "$site_addr" ]; then
		ssed=(-e "s|^@SITE@\$|The status site is at $(sedesc "$site_addr"): a node of this repository named in a PR body or a GitHub comment links its ID to $(sedesc "$site_addr")/#/repo/$(sedesc "$repo")?node=<ID>.|")
	else ssed=(-e '/^@SITE@$/d'); fi
}

# The commit-msg hook: joins the trailer-only paragraphs at the end of the message into one final block, adds "Noodlebot-Version: $NOODLEBOT_VERSION" (replacing the message's own) to
# every commit made in a session, in the clone and all its worktrees; does nothing outside one.
install_hook() {
	local hooks h
	hooks=$(git -C "$clone" rev-parse --git-common-dir 2>/dev/null) || { say "commit-msg hook: no git dir in $clone; not installed"; return; }
	case $hooks in /*) ;; *) hooks=$clone/$hooks ;; esac
	hooks=$hooks/hooks; h=$hooks/commit-msg
	if mkdir -p "$hooks" 2>/dev/null && hook_text >"$h.tmp.$$" 2>/dev/null && chmod 755 "$h.tmp.$$" && mv "$h.tmp.$$" "$h"; then :
	else rm -f "$h.tmp.$$"; say "commit-msg hook: could not install it in $hooks; carrying on"; fi
}
hook_text() {
	cat <<'HOOK'
#!/bin/sh
# installed by noodlebot's loop.sh
[ -n "${NOODLEBOT_VERSION:-}" ] || exit 0
# join the trailer-only paragraphs at the end of the message into one final block (going back from the last paragraph, each
# paragraph made only of "token: value" lines; stop at any other paragraph; never the subject paragraph, the one at the first non-blank line), then drop every
# Noodlebot-Version line from that block (the last paragraph, unless it is the subject)
t="$1.nb.$$"
awk '{ l[NR] = $0 } END {
	f = 1; while (f <= NR && l[f] ~ /^[ \t]*$/) f++
	e = NR; while (e > 0 && (l[e] ~ /^[ \t]*$/ || l[e] ~ /^#/)) e--
	s = e; while (s > f && l[s-1] !~ /^[ \t]*$/) s--
	p = e; js = 0
	while (p > 0) {
		ps = p; while (ps > 1 && l[ps-1] !~ /^[ \t]*$/) ps--
		if (ps <= f) break
		ok = 1; for (i = ps; i <= p; i++) if (l[i] !~ /^[A-Za-z0-9-]+:[ \t]+[^ \t]/) ok = 0
		if (!ok) break
		js = ps; p = ps - 1; while (p > 0 && l[p] ~ /^[ \t]*$/) p--
	}
	if (!js) js = s
	for (i = 1; i <= NR; i++) {
		if (js > f && i >= js && i <= e && (l[i] ~ /^[ \t]*$/ || l[i] ~ /^Noodlebot-Version:/)) continue
		print l[i]
	}
}' "$1" >"$t" && cat "$t" >"$1"
rm -f "$t"
git interpret-trailers --in-place --if-exists replace --trailer "Noodlebot-Version: $NOODLEBOT_VERSION" "$1"
HOOK
}
install_hook

# The label step, once per loop start (never on a tick): the labels the bot relies on exist in the
# repository. A failure is logged and the loop goes on.
# vis_ask: record whether the repository is public, private or unknown in state/visibility.
# The token script is not probed on its own: its failure is read from the stderr of the first forge process ("token script").
vis_ask() {
	local v out rc
	forge_has visibility || { echo unknown >"$state/visibility.tmp" && mv -f "$state/visibility.tmp" "$state/visibility"; return 0; }
	out=$(forge repo visibility 2>&1); rc=$?   # one process, no temp file: stdout is the JSON string, a failure's one stderr line goes to report.log
	case $rc:$out in
	0:'"private"') v=private ;; 0:'"public"') v=public ;; *) v=unknown ;;
	esac
	[ "$rc" = 0 ] || [ -z "$out" ] || echo "$out" >>"$state/report.log" 2>/dev/null
	echo "$v" >"$state/visibility.tmp" && mv -f "$state/visibility.tmp" "$state/visibility"
	[[ $out != *'token script'* ]]
}
ensure_labels() {
	local out
	vis_ask || { say "label step: no GitHub App token; labels not checked"; return; }
	if out=$(python3 -I -S "$here/labels.py" ensure --repo "$repo" 2>>"$state/report.log"); then
		[ -z "$out" ] || say "label step: $(echo "$out" | sed 's/^created label //' | paste -sd' ' | sed 's/^/created labels: /')"
	else
		say "label step failed (see report.log); carrying on"
	fi
}
ensure_labels

# pr_tsvs <open limit> [1]: the forge's merged, open and closed PR lists as the loop's TSVs, in one process (one token run).
# The three lists are asked for at once; then the files are written in order, each emptied first, so a failed list leaves
# its file empty (report.py then sees "unknown") and the later files keep what they held (they are not written); each row is
# the line the forge gave (`line`), else built from the row's keys. A failed token script writes no file: all three keep
# their bytes. With 1 the process also does vis_ask's part (the forge has the visibility capability): the same
# `forge.py repo visibility` call, asked alongside the lists, the same state/visibility and report.log line, written
# before the lists' files.
pr_tsvs() {
	python3 -I -S -c '
import io, json, os, sys, threading
here, repo, state, open_limit, want_vis = sys.argv[1:6]
sys.dont_write_bytecode = True   # the checkout gets no __pycache__
sys.path.insert(0, here)
import forge
def s(v):
    return "null" if v is None else str(v).lower() if isinstance(v, bool) else str(v)
def row(kind, r):
    if r.get("line") is not None:
        return r["line"]
    if kind == "merged":
        c = [r["number"], r["head"]]
    elif kind == "open":
        c = [r["number"], r["head"], r["head_sha"], (r.get("author") or {}).get("is_bot"), r["mergeable"]]
    else:
        c = [r["number"], r["head"], r["closed_at"], r["state"] == "merged"]
    return " ".join(s(v) for v in c)
vis = []
def ask_vis():   # what "forge.py --repo REPO repo visibility" prints (stdout, else its stderr line) and its exit code
    out, err = io.StringIO(), io.StringIO()
    try:
        rc = forge.main(["--repo", repo, "repo", "visibility"], out, err)
    except Exception:
        rc = 1
    vis.append((rc, (out.getvalue() + err.getvalue()).rstrip("\n")))
vt = [threading.Thread(target=ask_vis)] if want_vis == "1" else []
for t in vt:
    t.start()
def vis_record():   # as vis_ask: a failed call is unknown and its line goes to report.log
    while vt:
        vt.pop().join()
        rc, text = vis[0] if vis else (1, "")
        v = text.strip("\"") if rc == 0 and text in ("\"private\"", "\"public\"") else "unknown"
        try:
            if rc != 0 and text:
                with open(os.path.join(state, "report.log"), "a") as fh:
                    fh.write(text + "\n")
            with open(os.path.join(state, "visibility.tmp"), "w") as fh:
                fh.write(v + "\n")
            os.replace(os.path.join(state, "visibility.tmp"), os.path.join(state, "visibility"))
        except OSError:
            pass
try:
    f = forge.open(repo)
    lists = (("merged", 500, ["number", "head"]),
             ("open", int(open_limit), ["number", "head", "head_sha", "author_is_bot", "mergeable"]),
             ("closed", 500, ["number", "head", "closed_at", "merged"]))
    got = [None] * len(lists)
    def ask(i):   # the lists wait on the network: asked at once, written in order below
        try:
            got[i] = f.pr_list(state=lists[i][0], limit=lists[i][1], fields=lists[i][2])
        except Exception as e:
            got[i] = e
    ts = [threading.Thread(target=ask, args=(i,)) for i in range(len(lists))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    vis_record()
    for rows in got:   # the token script failed (every list fails alike): no file is touched
        if isinstance(rows, Exception) and "token script" in str(rows):
            raise rows
    for (kind, limit, fields), rows in zip(lists, got):
        path = os.path.join(state, kind + "-prs.tsv")
        open(path, "w").close()
        if isinstance(rows, Exception):
            raise rows
        with open(path, "w") as out:
            out.write("".join(row(kind, r) + "\n" for r in rows))
except Exception as e:
    vis_record()
    print("forge pr list: %s" % " ".join(str(e).split())[:300], file=sys.stderr)
    sys.exit(1)
' "$here" "$repo" "$state" "$1" "${2:-0}"
}

# alive <pid> <key>: the process exists and is that task's session, whose prompt ends in <key>
# (a node ID or an issue number), or is a node feedback prompt on node/<key>; guards against pid reuse.
alive() {
	kill -0 "$1" 2>/dev/null || return 1
	local cmd key=$2
	cmd=$(tr '\0' ' ' 2>/dev/null <"/proc/$1/cmdline")
	# an adoption unit's key is its state folder (an absolute path, which is in the command line before the prompt)
	case $2 in /*) [ -z "$match_tpl" ] || key=$(printf '%s' "$2" | sed 's/[][\.*^$+?(){}|]/\\&/g') ;; esac
	# a node's feedback prompt ends in the PR number, so it is recognised by the node's state folder
	[ -z "$fb_node_re" ] || ! grep -qE "run-session\.sh [^ ]+ [^ ]*/node/$2 $fb_node_re( |\$)" <<<"$cmd" || return 0
	if [ -n "$match_tpl" ]; then   # the harness's pattern, asked once per loop start: no python run per check
		grep -Eq -- "${match_tpl//@UNIT@/$key}" <<<"$cmd"
	else
		python3 -I -B "$here/harness.py" matches "$2" "$cmd"
	fi
}

# hev <mode> <dir> [<n>]: the session's normalised events (harness.py events) read by one python run:
#   limit   exit 0 if the last usage reading is not "allowed" or the last result names a usage or rate limit
#   idle    print "<reset epoch> <session id of the last start, or ->" if the log's last line is a usage reading that
#           is not "allowed" or a result naming the limit, and a reset time is known; else exit 1
#           (an unparseable last line makes the last line unknown)
#   starts  print the number of session starts in the log
#   cutoff  exit 0 if the harness stopped background tasks still running after the last turn
#   profile print the profile of the last start event, else the session's profile file, else anthropic (S18-AC-11)
#   session print the session id of the last start event, else exit 1 (T09: a paused session is resumed in its conversation)
#   cost    print how the session's attempts ended (an attempt begins at each start; a resumed session's log holds several), for
#           capacity.py settle (T06): "<basis> <cost> <earlier cost> <earlier unknown>", the basis of the last attempt being "reported"
#           with its cost when its result carries a number whose basis is reported, "unknown" for any other result and "none" when
#           it has no result (cost "-" for both); then the sum of the earlier attempts' reported costs and how many of them have no
#           such cost (an unknown basis or no result). "unstarted" when the session has no events at all (the harness never ran).
#           <n>: the starts of the unit's earlier sessions that the log holds (claim.starts): only the events from the next start on
#           are this session's
#   perr    print "<kind> <retry seconds or ->" when the last attempt (the events after the log's last start) ends with a provider_error:
#           its last one, and no work after it (a text, tool or tool_result, or a result that does not start with "API Error": such
#           a session recovered, S19 Change 4), else exit 1 (S19-AC-3: the end of a session whose provider failed)
#   result  exit 0 when the last attempt holds a result and no provider_error that ends it (a session that ended successfully)
#   refusal exit 0 when the last attempt's last result holds the provider's refusal of the route's model (S32: "issue with the selected
#           model" in the result's text; a tool's result or the assistant's text is no result of the session), else exit 1
#   report  print the text of the last attempt's last result (S33: a role session's final report; nothing when it has none)
hev() {
	python3 -I -B -c '
import os, sys
sys.path.insert(0, sys.argv[1])
import harness
mode, evs = sys.argv[2], harness.events(sys.argv[3])
def limited(e):   # a usage reading that is not "allowed" (absent counts as allowed)
    return e.get("has_status") and e.get("status") != "allowed"
if mode == "starts":
    print(sum(1 for e in evs if e.get("type") == "start")); sys.exit(0)
if mode == "cutoff":
    sys.exit(0 if any(e.get("type") == "cutoff" for e in evs) else 1)
if mode == "cost":
    import math
    n = int(sys.argv[4]) if len(sys.argv) > 4 else 0
    if n > 0:
        at = [i for i, e in enumerate(evs) if e.get("type") == "start"]
        evs = evs[at[n]:] if len(at) > n else []
    if not evs: print("unstarted"); sys.exit(0)
    att = []   # the result of each attempt, None while it has none
    for e in evs:
        if e.get("type") == "start": att.append(None)
        elif e.get("type") == "result":
            if not att: att.append(None)
            att[-1] = e
    att = att or [None]   # events and no start: the harness ran
    def cost(r):   # the reported number of a result, else None
        c = r.get("cost") if r and r.get("cost_basis") == "reported" else None
        return float(c) if isinstance(c, (int, float)) and not isinstance(c, bool) else None
    early = [cost(r) for r in att[:-1]]
    spent = [c for c in early if c is not None and math.isfinite(c) and c >= 0]   # as capacity.py settles a cost
    r, c = att[-1], cost(att[-1])
    print("none" if r is None else "unknown" if c is None else "reported", "-" if c is None else repr(c), repr(float(sum(spent))),
          len(early) - len(spent))
    sys.exit(0)
if mode == "profile":
    p = None
    for e in evs:
        if e.get("type") == "start": p = e.get("profile")
    if not p:
        try:
            with open(os.path.join(sys.argv[3], "profile"), encoding="utf-8") as f:
                p = f.read().strip()
        except OSError:
            p = ""
    print(p or "anthropic"); sys.exit(0)
if mode == "session":
    s = None
    for e in evs:
        if e.get("type") == "start": s = e.get("session")
    if not isinstance(s, str) or not s: sys.exit(1)
    print(s); sys.exit(0)
if mode == "limit":
    u = r = None
    for e in evs:
        if e.get("type") == "usage": u = e
        elif e.get("type") == "result": r = e
    if u and u.get("info_bad"): sys.exit(1)
    sys.exit(0 if (u and limited(u)) or (r and r.get("limit")) else 1)
if mode == "refusal":   # S32: the last result of the last attempt holds the refusal of the route model
    at = [i for i, e in enumerate(evs) if e.get("type") == "start"]
    tail = evs[at[-1] + 1:] if at else evs
    rs = [e for e in tail if e.get("type") == "result"]
    if rs and harness.state_backend(sys.argv[3]).NAME == "codex" and rs[-1].get("subtype") != "error":
        sys.exit(1)
    sys.exit(0 if rs and "issue with the selected model" in str(rs[-1].get("text") or "") else 1)
if mode == "report":   # S33: the text of the last result of the last start, the final report of a role session (empty when it has none)
    at = [i for i, e in enumerate(evs) if e.get("type") == "start"]
    tail = evs[at[-1] + 1:] if at else evs
    rs = [e for e in tail if e.get("type") == "result"]
    print(str(rs[-1].get("text") or "") if rs else ""); sys.exit(0)
if mode in ("perr", "result"):
    import math
    at = [i for i, e in enumerate(evs) if e.get("type") == "start"]
    tail = evs[at[-1] + 1:] if at else evs
    # S19 (Change 4): the last provider_error of the attempt ends it only when no work follows it. A session that recovered from a failed call
    # went on: a later text, tool or tool_result, or a result that is not the closing "API Error" result of the CLI (a success with real text).
    def work_after(e):
        t = e.get("type")
        return t in ("text", "tool", "tool_result") or \
            (t == "result" and not str(e.get("text") or "").lstrip().startswith("API Error"))
    pi = [i for i, e in enumerate(tail) if e.get("type") == "provider_error"]
    end = pi[-1] if pi else None
    if end is not None and any(work_after(e) for e in tail[end + 1:]): end = None
    if mode == "result":
        sys.exit(0 if end is None and any(e.get("type") == "result" for e in tail) else 1)
    if end is None: sys.exit(1)
    pe = tail[end]
    r = pe.get("retry")
    ok = isinstance(r, (int, float)) and not isinstance(r, bool) and math.isfinite(r) and 0 < r < 1e15
    print("%s %s" % (pe.get("kind") or "-", int(math.ceil(r)) if ok else "-")); sys.exit(0)
last = reset = sid = None
for e in evs:
    t = e.get("type")
    if t == "garbled": last = None; continue
    if t == "cutoff": continue   # not a line of the log: a cut-off note left by an earlier part must not hide its end
    last = e
    if t == "usage":
        if e.get("info_bad"): sys.exit(1)
        if limited(e): reset = e.get("reset")
    elif t == "start": sid = e.get("session")
if last is None or not isinstance(reset, (int, float)): sys.exit(1)
if last.get("type") == "usage": ok = limited(last)
else: ok = last.get("type") == "result" and last.get("limit")
if not ok: sys.exit(1)
print(int(reset), sid or "-")' "$here" "$@"
}

# The profile capacity (T06), used with SCHED_PROFILES or SCHED_PROFILE set (cap_order), never without.
# capacity <capacity.py arguments>: one capacity.py call: its output in cap_out, its status returned. Its status lines (stderr) go to the
# status log, each line once, and again every $quiet_s seconds (not note: that would alternate with the other notes).
capacity() {
	local rc l now t
	cap_out=$(NOODLEBOT_DATA=$root USAGE_7D_PACE=${USAGE_7D_PACE:-1} timeout 60 python3 -I "$here/capacity.py" "$@" 2>"$state/capacity.err")
	rc=$?
	while IFS= read -r l; do
		[ -n "$l" ] || continue
		now=$(date +%s)
		t=${cap_said_t[$l]:-}
		if [ -z "$t" ] || [ $((now - t)) -ge "$quiet_s" ]; then
			say "${saw:+$saw; }$l"; cap_said_t[$l]=$now
		fi
	done <"$state/capacity.err"
	return $rc
}
# cap_sel <claim key> [priority [held]]: the first profile of the order that is eligible, claimed under the key (capacity.py select): sets
# cap_prof and returns 0, or returns 1 with cap_why the reasons. A soft hold refuses it unless the second word is priority or
# SCHED_THROTTLE is not 1 (SCHED_THROTTLE=0 turns off the soft holds only; a hard-held profile is never selected). With held the loop is
# the claim's holder (--holder): the claim counts as a running session until it is settled or released, for a run the loop makes in the
# foreground (a probe, a pickup run) has no session.pid to count it by (T06-AC-14).
# S28: a selection is for a session kind when cap_kind is set for that one call (a prefix assignment: `cap_kind=node cap_sel "$d"`): it
# gives capacity.py select --kind, so a profile whose harness lacks roles is passed over for node, followup, update and feedback. Unset
# (the throttle's selection), no --kind is given and the selection is as before.
cap_sel() { cap_sel_in "$cap_order" "$@"; }
# cap_sel_in <profiles> <claim key> [priority [held|resume]]: cap_sel over that order (S19-AC-4: a session's own profile is selected alone first). A profile
# whose auth hold stands is left out of the order it gives capacity.py (S19-AC-14): with none left, no selection is asked and the reason is said.
cap_sel_in() {
	local order=$1 pr=() ho=() kd=() p keep='' pool_file=''
	shift
	for p in ${order//,/ }; do auth_held "$p" || keep=${keep:+$keep,}$p; done
	if [ -z "$keep" ]; then cap_prof='' cap_why='every profile of the order is held by an auth error until its credential file changes'; return 1; fi
	order=$keep
	{ [ "${2:-}" = priority ] || [ "${SCHED_THROTTLE:-1}" != 1 ]; } && pr=(--priority)
	[ "${3:-}" != held ] || ho=(--holder "$$")
	[ -z "${cap_kind:-}" ] || kd=(--kind "$cap_kind")   # S28: the session kind of this selection
	cap_prof='' cap_why=''
	# With only the catalog to choose from, a legacy conversation has no route
	# to identify its reservation after a policy change. Keep the selected pool.
	if [ "${3:-}" = resume ] && [ "$route_on" = 1 ] && { [ -z "$cap_order" ] || [ "$implicit_codex" = 1 ]; } &&
		[ ! -e "$1/route.json" ]; then
		pool_file=$1/resume.pool
		if [ -e "$pool_file" ] && { [ ! -f "$pool_file" ] || [ ! -w "$pool_file" ]; }; then
			cap_why='cannot record the resume pool'; return 1
		fi
	fi
	capacity select --profiles "$order" --claim "$1" "${pr[@]}" "${ho[@]}" "${kd[@]}" || { cap_why='capacity.py failed'; return 1; }
	case $cap_out in
	"none: "*) cap_why=${cap_out#none: }; return 1 ;;
	esac
	[[ $cap_out =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { cap_why='capacity.py gave no profile'; return 1; }
	cap_prof=$cap_out
	if [ -n "$pool_file" ]; then
		printf '%s\n' "$cap_prof" >"$pool_file" || { cap_why='cannot record the resume pool'; return 1; }
	fi
}
# cap_release <claim key> <profile>: the claim and its reservation are dropped (nothing started).
cap_release() { capacity release --profile "$2" --claim "$1"; }
# A fresh launch replaces the log before publishing its first attempt marker.
# Stage both redirections in the parent before preemption. A refused turn leaves
# the previous log, stderr and context markers together. Role starts use one step.
# A resume opens both append destinations before claiming or stopping anything.
fresh_log() {
	local d=$1 step=${2:-both}
	if [ "$step" = append ]; then
		if { [ ! -e "$d/session.pid" ] || { [ -f "$d/session.pid" ] && [ -w "$d/session.pid" ]; }; } &&
			{ [ ! -e "$d/session.stderr" ] || [ -f "$d/session.stderr" ]; } &&
			{ [ ! -e "$d/session.jsonl" ] || [ -f "$d/session.jsonl" ]; } &&
			exec {errfd}>>"$d/session.stderr"; then
			exec {outfd}>>"$d/session.jsonl" && return 0
			exec {errfd}>&-
		fi
		say "could not open session logs to resume $(task_name "$d")"; return 1
	fi
	if [ -d "$d/session.jsonl" ] || [ -d "$d/codex-quota-contexts" ] ||
		{ [ "$step" != both ] && { [ -d "$d/session.pid" ] || [ -d "$d/session.stderr" ]; }; }; then
		say "could not prepare session log for $(task_name "$d")"; return 1
	fi
	if [ "$step" != publish ]; then
		rm -f "$d/session.jsonl.tmp" && : >"$d/session.jsonl.tmp" ||
			{ say "could not prepare session log for $(task_name "$d")"; return 1; }
	fi
	if [ "$step" = stage ]; then
		{ [ ! -e "$d/session.stderr" ] || [ -w "$d/session.stderr" ]; } &&
			rm -f "$d/session.stderr.tmp" && exec {outfd}>>"$d/session.jsonl.tmp" && exec {errfd}>"$d/session.stderr.tmp" ||
			{ say "could not prepare session log for $(task_name "$d")"; return 1; }
		return 0
	fi
	{ [ "$step" != publish ] || mv -fT "$d/session.stderr.tmp" "$d/session.stderr"; } &&
		mv -fT "$d/session.jsonl.tmp" "$d/session.jsonl" && rm -f "$d/codex-quota-contexts" ||
		{ say "could not publish session log for $(task_name "$d")"; return 1; }
}
# quota_context_record <unit dir> <profile> [prior starts]: attribute appended events to the attempt that produced them.
quota_context_record() {
	local d=$1 p=$2 prior=${3-0} backend
	[ -n "$p" ] && [[ $prior =~ ^[0-9]+$ && $quota_login =~ ^[a-f0-9]{64}$ ]] || return 0
	backend=$(SCHED_PROFILE=$p python3 -I -B "$here/harness.py" name 2>/dev/null) || return 0
	[ "$backend" = codex ] || return 0
	printf '%s %s %s\n' "$(date +%s)" "$quota_login" "$prior" >>"$d/codex-quota-contexts" 2>/dev/null ||
		say "could not record Codex quota context for $(task_name "$d")"
}
# pol_held <unit dir> <profile> <role> <text>: S7 (S23-AC-7, T06-AC-14): a unit's start or resume under <profile> is held while the owner's policy
# file is not valid under it. One status line per change: pol_unit_said[<dir>] keeps the profile and the tier the line said last, and the line is
# said again only when either changes (unset when the unit's check passes or its claim is not made). The line names the profile and the role's
# tier, the tier read from the file's role and printed only when it is haiku, sonnet or opus; it carries no text of any file.
pol_held() {
	local tier=''
	[ -f "$HOME/.config/noodlebot/models.json" ] && tier=$(timeout 10 python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]]["model"])' "$HOME/.config/noodlebot/models.json" "$3" 2>/dev/null)
	[[ $tier =~ ^(haiku|sonnet|opus)$ ]] || tier=''
	[ "${pol_unit_said[$1]:-}" = "$2 $tier" ] && return 0
	pol_unit_said[$1]="$2 $tier"
	say "$4 (held: the model policy file is not valid under profile $2, for the $3 role${tier:+, tier $tier}; nothing started)"
}
# cap_end <claim key> <profile> <dir>: the session whose log is in <dir> ended (a unit's, a probe's or a pickup run's): its claim is
# settled on its profile with every attempt of the session (capacity.py settle: a reported cost is spent, any other basis and no result
# are charged as unknown, and a last attempt with no result keeps its reservation as exposure); a unit's log may also hold its earlier
# sessions, already settled, whose starts launch counted in claim.starts. Only a session with no events (the harness never ran: a failed
# start) releases its claim.
cap_end() {
	local basis='' cost='' ecost='' eunk='' n
	n=$(cat "$3/claim.starts" 2>/dev/null) && [[ $n =~ ^[0-9]+$ ]] || n=0
	read -r basis cost ecost eunk <<<"$(hev cost "$3" "$n" 2>/dev/null)"
	[ "$cost" != - ] || cost=''
	if [ "${basis:-none}" = unstarted ]; then
		capacity release --profile "$2" --claim "$1"
	else
		capacity settle --profile "$2" --claim "$1" --basis "${basis:-none}" ${cost:+--cost "$cost"} \
			--earlier-cost "${ecost:-0}" --earlier-unknown "${eunk:-0}"
	fi || { cap_rc=1; say "${saw:+$saw; }capacity.py could not record the end of ${1##*/} on profile $2"; }
	return 0
}
# on_profile <profile>: a session recorded on it may be resumed (S18-AC-11): it is one of the order with profiles (T06), else the selected one.
on_profile() {
	if [ -n "$cap_order" ] && [ "$implicit_codex" != 1 ]; then [[ ",$cap_order," == *",$1,"* ]]
	elif [ "$route_on" = 1 ]; then route_pool "$1"   # S32: with routed starts and no S19 order, the catalog's pools are the profiles
	else [ "$1" = "$sel_profile" ]; fi
}

# limit_exit <dir>: the session ended because of the plan's usage limit: its last usage reading is
# not "allowed", or its last result names a usage or rate limit. Such an end uses up no start. ended() asks once for its
# session (lim_dir): every check of that end reads the same answer (lim_rc), one hev run.
limit_exit() {
	[ -e "$1/force-limit" ] && return 0   # the loop itself stopped it, or the resume failed (see ended)
	if [ -n "$lim_dir" ] && [ "$1" = "$lim_dir" ]; then
		[ -n "$lim_rc" ] || { hev limit "$1"; lim_rc=$?; }
		return "$lim_rc"
	fi
	hev limit "$1"
}

# idle_by_limit <dir>: the session's log ends with the usage limit (its last line is a usage reading
# that is not "allowed", or a result naming the limit) and has a reset time. Prints
# "<reset epoch> <session id of the last start, or ->". A log that moved on is not idle.
idle_by_limit() { hev idle "$1"; }

# limit_hold <dir> <saw> [<name>]: a session that ended on the plan's usage limit holds its profile (S19-AC-2, with profiles): capacity.py
# hold until the reset its log names (the last limited reading), or for COOLDOWN when no reset is known. A reset already past
# holds nothing: the profile's own reading has passed it. The name in its failure line is <name> (default: the task name of dir; a
# role session's folder passes its unit's).
limit_hold() {
	local d=$1 saw=$2 p reset
	p=$(hev profile "$d" 2>/dev/null) || p=''
	[[ $p =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || return 0
	if reset=$(idle_by_limit "$d" | cut -d' ' -f1) && [[ $reset =~ ^[0-9]+$ ]]; then
		[ "$reset" -gt "$(date +%s)" ] || return 0
		capacity hold --profile "$p" --kind cooldown --until "$reset"
	else
		capacity hold --profile "$p" --kind cooldown
	fi || say "${saw:+$saw; }${3:-$(task_name "$d")}: capacity.py could not hold profile $p after the usage limit"
	return 0
}

# cred_stamp <profile>: sets cred_st to the mtime of the profile's credential file, as stat prints it (empty when the file cannot be read),
# and cred_what to "credential". A profile with no credential file (AUTH=none: the reader gives no path) has its profile file's mtime
# instead, and cred_what "profile": editing that file ends its auth hold. The paths come from the claude-code reader (harness.py
# credential-path) and the profiles folder; neither is printed.
cred_stamp() {
	local c=''
	c=$(SCHED_HARNESS=claude-code timeout 10 python3 -I -B "$here/harness.py" credential-path "$1" 2>/dev/null) || c=''
	if [ -n "$c" ]; then
		cred_what=credential cred_st=$(stat -c %y -- "$c" 2>/dev/null)
	else
		cred_what=profile cred_st=''
		[[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] && cred_st=$(stat -c %y -- "$HOME/.config/noodlebot/profiles/$1" 2>/dev/null)
	fi
	return 0
}
# auth_held <profile>: its auth hold stands (S19-AC-14): a session was refused as unauthorized on it and its credential file is still the one
# that was refused (the same mtime). A changed file ends the hold (its record goes). A held profile is left out of every selection (cap_sel_in).
auth_held() {
	local f=$ahdir/$1 want
	[ -e "$f" ] || return 1
	want=$(cat "$f" 2>/dev/null)
	cred_stamp "$1"
	[ "$cred_st" = "$want" ] && return 0
	rm -f "$f"
	say "profile $1: its $cred_what file changed, its auth hold ends"
	return 1
}
# balance_clear <profile> [saw]: a session or a probe that succeeded on a profile whose balance hold stands ends it (S19-AC-14): capacity.py
# refresh, which the owner's refresh does too (it also clears a cooldown). Nothing else changes.
balance_clear() {
	local p=$1
	[[ $p =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || return 0
	grep -q '"balance_hold": true' "$root/state/capacities.json" 2>/dev/null || return 0   # no balance hold on any profile: no python run
	python3 -I -c 'import json, sys
try:
    on = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]].get("balance_hold") is True
except Exception:
    on = False
sys.exit(0 if on else 1)' "$root/state/capacities.json" "$p" 2>/dev/null || return 0
	capacity refresh --profile "$p" || say "${2:+$2; }capacity.py could not clear the balance hold of profile $p"
	return 0
}
# live_below <pid>: a process below <pid> (a child, a child's child ...) that is alive and not a zombie.
live_below() {
	local k s
	for k in $(pgrep -P "$1" 2>/dev/null); do
		s=$(sed 's/^.*) //' "/proc/$k/stat" 2>/dev/null | cut -c1)
		[ -z "$s" ] || [ "$s" = Z ] || return 0
		live_below "$k" && return 0
	done
	return 1
}
# has_child <session pid>: a live process under the session's agent CLI: below any child of run-session.sh other than its record stage (the
# harness.py record that copies the stream). The agent is that child; its tools, subagents and commands are below it.
has_child() {
	local c
	for c in $(pgrep -P "$1" 2>/dev/null); do
		{ tr '\0' ' ' <"/proc/$c/cmdline"; } 2>/dev/null | grep -q 'harness\.py record ' && continue
		live_below "$c" && return 0
	done
	return 1
}
# start_seen <dir> <session pid>: the session has its start event: its log holds a start beyond the starts there were when it was launched
# (claim.starts). A session seen to start is not asked again (for that pid).
start_seen() {
	local n b
	[ "${start_ok[$1]:-}" = "$2" ] && return 0
	n=$(hev starts "$1" 2>/dev/null) || return 1
	# the starts before this launch: a resume's (resume.starts, written by resume_idle), else the claim's (launch)
	if [ -e "$1/resume.starts" ]; then b=$(cat "$1/resume.starts" 2>/dev/null); else b=$(cat "$1/claim.starts" 2>/dev/null); fi
	[[ $b =~ ^[0-9]+$ ]] || b=0
	[ "${n:-0}" -gt "$b" ] || return 1
	start_ok[$1]=$2
}
# usec <text>: usec_v becomes the microseconds since the epoch of a time text (EPOCHREALTIME, or stat -c %.6Y); status 1 and usec_v -1 for any other.
usec() {
	if [[ $1 =~ ^([0-9]+)[.,]([0-9]{6})$ ]]; then usec_v=$((10#${BASH_REMATCH[1]} * 1000000 + 10#${BASH_REMATCH[2]})); return 0; fi
	usec_v=-1
	return 1
}
# stuck_check <dir> <session pid> <saw>: a unit session that is stuck before its work is stopped as infrastructure (S19-AC-11, Change 12;
# with profiles or a route (S32)): no start event SCHED_START_TIMEOUT seconds after its launch (start), or its raw log silent for SCHED_HANG seconds with
# no live child and not idle by the usage limit (hang). A process in the stopped state (T, or t) is no hang (S38-AC-4): nothing is stopped, and its
# silence window starts again at the check that first finds it running (sc_stop: when it was last seen stopped; sc_win: the window's start). A session
# whose log already holds its final non-error result (finished_log) is not a hang: it
# is stopped and ended as its exit-0 end (finished_stop, S38-AC-1). Returns 0 when it stopped the session and ended it. Per tick it runs no python and
# forks only a stat, and only for a session old enough to be checked (stuck_min): a start event seen is kept (start_ok), the session's
# launch and its raw log's path are read once per pid, and the hang check runs at most every hang_gap seconds for one session.
stuck_check() {
	local d=$1 p=$2 saw=$3 now mt why='' launch last m st=''
	usec "$EPOCHREALTIME"; now=$usec_v
	if [ "${sc_pid[$d]:-}" != "$p" ]; then   # a new pid: its launch time is read once
		mt=$(stat -c %.6Y -- "$d/session.pid" 2>/dev/null) && usec "$mt" || return 1
		sc_pid[$d]=$p sc_launch[$d]=$usec_v sc_hang[$d]='' sc_log[$d]='' sc_stop[$d]='' sc_win[$d]=''
	fi
	launch=${sc_launch[$d]}
	[ $((now - launch)) -ge $((stuck_min * 1000000)) ] || return 1   # launched less than stuck_min ago: neither stuck nor hung
	if [ $((now - launch)) -gt $((start_s * 1000000)) ] && ! start_seen "$d" "$p"; then
		why=start
	else
		last=${sc_hang[$d]:-}
		if [ -z "$last" ] || [ $((now / 1000000 - last)) -ge "$hang_gap" ]; then
			sc_hang[$d]=$((now / 1000000))
			{ read -r st <"/proc/$p/stat"; } 2>/dev/null && st=${st##*) } && st=${st:0:1}
			case $st in
			T|t) sc_stop[$d]=$now sc_win[$d]='' ;;   # a stopped process is no hang; when it runs its silence window starts again (S38-AC-4)
			*)
				[ -z "${sc_stop[$d]:-}" ] || { sc_win[$d]=$now sc_stop[$d]=''; }
				[ -n "${sc_log[$d]:-}" ] || sc_log[$d]=$(python3 -I -B -c 'import sys
sys.path.insert(0, sys.argv[1])
import harness
print(harness.log_stat(sys.argv[2]).get("path") or "")' "$here" "$d" 2>/dev/null)
				if m=$(stat -c %.6Y -- "${sc_log[$d]:-/nonexistent}" 2>/dev/null) && usec "$m"; then
					[ -z "${sc_win[$d]:-}" ] || [ "${sc_win[$d]}" -le "$usec_v" ] || usec_v=${sc_win[$d]}
					[ $((now - usec_v)) -ge $((hang_s * 1000000)) ] && ! has_child "$p" && ! idle_by_limit "$d" >/dev/null && why=hang
				fi ;;
			esac
		fi
	fi
	[ -n "$why" ] || return 1
	if [ "$why" = hang ] && finished_log "$d"; then
		finished_stop "$d" "$p" "$saw"
		return
	fi
	infra_stop "$d" "$p" "$saw" "$why"
}
# finished_log <dir>: the session's raw log already holds its final result, and it is no error: hev result passes (a provider failure that ends
# the attempt makes it fail) and hev limit finds no limit. Such a session has finished; its process outlived it (S38-AC-1).
finished_log() { hev result "$1" >/dev/null 2>&1 && ! hev limit "$1" >/dev/null 2>&1; }
# finished_stop <dir> <session pid> <saw>: the hang check found a session that had finished (finished_log): its group ends and its end is handled
# as an exit-0 end. There is no session.rc (the process outlived its result), so the finished marker gives that end its rc 0 (ended_body).
finished_stop() {
	local d=$1 p=$2 saw=$3
	: >"$d/finished" 2>/dev/null || return 1
	stop_group "$p" || { note "$saw; session $(task_name "$d") (pid $p) survived SIGKILL"; return 1; }
	ended "$d" "$saw"
}
# infra_stop <dir> <session pid> <saw> <why>: the loop stops a unit session as infrastructure (why: start or hang): its group ends, and ended()
# gives its start back and holds its profile (the reason is in <dir>/infra until then). A group that survives SIGKILL is tried again next tick.
infra_stop() {
	local d=$1 p=$2 saw=$3
	echo "$4" >"$d/infra" 2>/dev/null || return 1
	stop_group "$p" || { note "$saw; session $(task_name "$d") (pid $p) survived SIGKILL"; return 1; }
	ended "$d" "$saw"
}
# infra_why <dir> <ID>: the infrastructure reason of a unit's end (S19-AC-3, -11, -12) with profiles or a route (S32): the loop's own stop
# (start or hang, the infra file) or the provider error its last attempt holds ("<kind> <retry or ->"; a hang whose log holds a provider_error keeps
# that kind's handling and names the provider, S38-AC-3). None (exit 1) for an end with FAILED,
# a question, a PR (a node's: stranded_end's, the loop's stop included (slice E, S19 Change 6); a feedback session's PR is its node's and always
# open, so it is not a PR's end, S19 Change 4), a limit end (slice C's), or with neither profiles nor a route.
infra_why() {
	local d=$1 id=$2 w m
	[ -n "$cap_order" ] || [ -e "$d/route.json" ] || return 1   # S32: a routed session's infrastructure ends are S19's too, on its pool
	[ ! -e "$d/FAILED" ] && [ ! -e "$d/QUESTION.md" ] && [ ! -e "$d/WAITING-PR" ] && [ ! -e "$d/force-limit" ] || return 1
	if [ "$(basename "$(dirname "$d")")" = node ] && [ "$(cat "$d/session.kind" 2>/dev/null)" != feedback ] && has_pr "$d" "$id"; then return 1; fi
	w=$(cat "$d/infra" 2>/dev/null)
	if [ -n "$w" ]; then
		# S38-AC-3: a hang whose log holds a provider_error keeps that kind's handling (hev perr, its recovered-error rule included): the evidence
		# names the provider, the start is given back and the profile held as that kind has it.
		if [ "$w" = hang ]; then m=$(hev perr "$d" 2>/dev/null) && [ -n "$m" ] && { echo "$m"; return 0; }; fi
		echo "$w"; return 0
	fi
	limit_exit "$d" && return 1
	w=$(hev perr "$d" 2>/dev/null) && [ -n "$w" ] || return 1
	echo "$w"
}
# infra_end <dir> <saw> <rc> <why>: a unit session ended as infrastructure (S19-AC-3, -11, -12): its start is given back (starts as the other ends
# do), it writes no FAILED, and its profile is held: a capacity.py cooldown until the retry hint (else COOLDOWN), a balance hold (ended by
# capacity.py refresh, or a later successful session or probe), or for auth the auth hold of the profile's credential file (auth_held). The unit
# restarts at its next turn on the next eligible profile. why: "<kind> <retry or ->", or start or hang (the loop's own stop).
infra_end() {
	local d=$1 saw=$2 rc=$3 why=$4 name prof kind retry ut='' text cause
	name=$(task_name "$d")
	prof=$(hev profile "$d" 2>/dev/null) || prof=''
	[[ $prof =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || prof=''
	read -r kind retry <<<"$why"
	record_stop "$d" "$rc"
	not_counted "$d"
	case $kind in
	start) cause="stopped by the loop: no start event within SCHED_START_TIMEOUT ($start_s s of its launch)" ;;
	hang) cause="stopped by the loop: a hang (its log silent for SCHED_HANG $hang_s s, no live child)" ;;
	*) cause="ended (rc $rc) with a provider error ($kind)" ;;
	esac
	if [ -z "$prof" ]; then
		text="no profile to hold"
	else
		case $kind in
		auth)
			if [ -e "$d/route.json" ]; then   # S32: a routed start's pick reads capacity holds only (router.py start), so the pool is a cooldown
				capacity hold --profile "$prof" --kind cooldown || say "$saw; session $name: capacity.py could not hold profile $prof"
				text="$prof in a cooldown (COOLDOWN) after its auth error: a routed start reads no auth hold, so it is tried again then"
			else
				cred_stamp "$prof"
				if mkdir -p "$ahdir" && printf '%s\n' "$cred_st" >"$ahdir/$prof"; then
					text="$prof held until its $cred_what file changes"
				else
					say "$saw; session $name: the auth hold of profile $prof could not be recorded"; text="$prof not held"
				fi
			fi ;;
		balance)
			capacity hold --profile "$prof" --kind balance || say "$saw; session $name: capacity.py could not hold profile $prof for its balance"
			text="$prof held until its balance is refreshed (capacity.py refresh)" ;;
		*)
			if [[ $retry =~ ^[1-9][0-9]*$ ]]; then
				ut=$(($(date +%s) + retry))
				capacity hold --profile "$prof" --kind cooldown --until "$ut" || say "$saw; session $name: capacity.py could not hold profile $prof"
				text="$prof in a cooldown until $(date -u -d "@$ut" +%FT%TZ)"
			else
				capacity hold --profile "$prof" --kind cooldown || say "$saw; session $name: capacity.py could not hold profile $prof"
				text="$prof in a cooldown (COOLDOWN)"
			fi ;;
		esac
	fi
	say "$saw; session $name $cause, start not counted; $text"
}

# bg_cut_off <dir>: the harness stopped background tasks still running after the last turn (whatever
# the exit code). Such an end uses up no start. Skipped when the harness has no such setting.
bg_cut_off() { has_cap bg-wait && hev cutoff "$1"; }

# not_counted <dir>: give back the start a limit exit used.
not_counted() { local n; n=$(starts_of "$1"); [ "$n" -gt 0 ] && set_starts "$1" $((n - 1)); }

# fu_branch <node dir>: the follow-up branch in its FOLLOWUP marker; fails if there is none (a missing,
# empty or blank marker is no marker).
fu_branch() { local b; b=$(tr -d '[:space:]' 2>/dev/null <"$1/FOLLOWUP") && [ -n "$b" ] && echo "$b"; }

# has_pr <dir> <ID>: the node has an open or merged PR that ends a session as "with a PR". A follow-up
# (its FOLLOWUP marker holds the branch) counts only a PR on its own follow-up branch.
has_pr() {
	local br
	if br=$(fu_branch "$1"); then
		grep -qxF "$br" "$state/open-prs.txt" 2>/dev/null || awk -v b="$br" '$2 == b { f = 1 } END { exit !f }' "$state/merged-prs.tsv"
	else
		[[ " $open $merged " == *" $2 "* ]]
	fi
}

# open_pr_of <dir> <ID>: "<PR number> <head sha>" of the node's open PR (the one on its follow-up branch when it has a FOLLOWUP marker);
# nothing when it has none open (merged, closed or never opened).
open_pr_of() {
	local br
	if br=$(fu_branch "$1"); then
		awk -v b="$br" '$2 == b { print $1, $3; exit }' "$state/open-prs.tsv" 2>/dev/null
	else
		awk -v b="node/$2-" 'index($2, b) == 1 { print $1, $3; exit }' "$state/open-prs.tsv" 2>/dev/null
	fi
}

# pr_review_at <dir> <PR number> <head sha>: 0 when the PR has a Fresh review at its head (S19, Change 6): the first line of one of its comments is
# `Fresh review (<verdict>) at <sha>` with <sha> (7-40 hex digits) a prefix of the head, read as report.py reads them. 1 when none does, 2 when the
# comments cannot be read (logged to report.log). The answer is kept in <dir>/pr-review ("<PR> <head> fresh" or "... none") for the ticks until the
# next end: ended drops it at each end with a PR, so each such end reads the comments again (S19, Change 6).
pr_review_at() {
	local d=$1 pr=$2 head=$3 cur rc v
	cur=$(cat "$d/pr-review" 2>/dev/null)
	case $cur in
	"$pr $head fresh") return 0 ;;
	"$pr $head none") return 1 ;;
	esac
	forge issue comments --number "$pr" 2>>"$state/report.log" | python3 -I -S -c '
import json, re, sys
def fresh(cs, head):
    for c in cs if isinstance(cs, list) else []:
        first = str(c.get("body") or "").splitlines()[:1]
        m = re.match(r"[^\w>]*Fresh review \(\w+\) at ([0-9a-fA-F]{7,40})\b", first[0] if first else "")
        if m and head.lower().startswith(m.group(1).lower()):
            return True
    return False
try:
    ok = fresh(json.load(sys.stdin), sys.argv[1])
except Exception:
    sys.exit(2)
sys.exit(0 if ok else 1)' "$head"
	rc=$?
	case $rc in
	0) v=fresh ;;
	1) v=none ;;
	*) echo "$(date -u +%FT%TZ) $(basename "$d"): the comments of PR #$pr could not be read; its Fresh review is looked at again" >>"$state/report.log"; return 2 ;;
	esac
	echo "$pr $head $v" >"$d/pr-review"
	return "$rc"
}

# stranded_end <dir> <ID> <rc> <saw> [<stop>]: a node session that ended with its open PR on a hard limit, a provider error, or a stop of the loop's own
# (stop: start or hang, the reason ended keeps past its rm; S19, Change 6 and Change 12; with profiles or a route) and has no Fresh review at that PR's head is
# stranded. Its end reason goes to stopped (S04's rule that a PR's end removes stopped does not hold for it), its start is given back (a start
# timeout, a provider error or a limit, through infra_end, which holds its profile as for any other unit; a limit's profile was held by ended), except
# for a hang with no provider_error in its log, the unit's own failed start whose start stays counted and whose profile nothing holds (S38-AC-2), and the
# stranded marker (the PR number) keeps it for the restart (stranded_ready). A second such hang in a row writes FAILED and starts no third time (S38-AC-2),
# and a hang whose log holds a provider_error keeps that kind's hold and names the provider (S38-AC-3). Returns 0 when it is stranded (said here), else 1:
# the end is a PR's end as before, which the caller says.
stranded_end() {
	local d=$1 id=$2 rc=$3 saw=$4 stop=${5:-} pr head why w kind='' bare='' m
	{ [ -n "$cap_order" ] || [ -e "$d/route.json" ]; } && [ "$(basename "$(dirname "$d")")" = node ] || return 1
	read -r pr head <<<"$(open_pr_of "$d" "$id")" && [ -n "$pr" ] || return 1
	if [ "$rc" != 0 ] && limit_exit "$d"; then
		why='usage limit'
	elif [ -n "$stop" ]; then   # the loop stopped it (no start event within SCHED_START_TIMEOUT, or a hang): an infrastructure end, whatever its rc
		w=$stop kind=$stop
		case $stop in start) why='a start timeout' ;; *) why='a hang' ;; esac
	elif [ "$rc" != 0 ]; then
		w=$(hev perr "$d" 2>/dev/null) && [ -n "$w" ] || return 1
		kind=${w%% *}
		why="provider error ($kind)"
	else
		return 1
	fi
	if pr_review_at "$d" "$pr" "$head"; then return 1; fi   # a Fresh review at its head: the end is a PR's end, as before
	if [ "$kind" = hang ] && ! m=$(hev perr "$d" 2>/dev/null); then
		if [ "$(starts_of "$d")" -ge 2 ]; then   # S38-AC-2: a second hang in a row is a failure no kind names; FAILED, and 2 fresh starts once it is deleted
			record_stop "$d" "$rc"
			echo "$(date -u +%FT%TZ) second hang (rc $rc) with a PR and no Fresh review at its head" >"$d/FAILED"
			set_starts "$d" 0
			say "$saw; session $id ended (rc $rc) with a PR and no Fresh review at its head ($why); 2 starts used: wrote FAILED"
			return 0
		fi
		bare=1   # S38-AC-2: a hang with no provider_error is the unit's own failed start: its start stays counted, no profile held
	elif [ -n "$kind" ]; then
		[ "$kind" != hang ] || w=$m   # S38-AC-3: a hang whose log holds a provider_error keeps that kind's handling and names the provider
		infra_end "$d" "$saw" "$rc" "$w"   # its profile held and its start given back (infra_end says so)
	else
		not_counted "$d"
	fi
	echo "$(date -u +%FT%TZ) $why" >"$d/stopped"
	echo "$pr" >"$d/stranded"
	if [ -n "$bare" ]; then
		say "$saw; session $id ended (rc $rc) with a PR and no Fresh review at its head ($why): stranded, start counted, no profile held"
	else
		say "$saw; session $id ended (rc $rc) with a PR and no Fresh review at its head ($why): stranded, start not counted"
	fi
	return 0
}

# stranded_ready: sets sready to the stranded nodes' lines in ready.py's form ("<ID> <name>", and a third word followup for a follow-up), the
# nodes this tick may start as resumed sessions (S19, Change 6). A marker is dropped when its node has a session running, its PR is no longer open,
# or the node has a question, a WAITING-PR or FAILED (its ready line would not start it); when its PR has a Fresh review at its head (pr_review_at
# answers from the end's read, see there). A failed read keeps the marker and starts nothing this tick.
declare -A strd_said=()   # the stranded nodes waiting for an inference profile: one status line per streak (unset when they start or are not stranded)
stranded_ready() {
	local f d id pr head name fu
	sready=''
	for f in "$state"/node/*/stranded; do
		[ -e "$f" ] || continue
		d=$(dirname "$f") id=$(basename "$d")
		if [ -e "$d/session.pid" ] || [ -e "$d/QUESTION.md" ] || [ -e "$d/WAITING-PR" ] || [ -e "$d/FAILED" ] ||
			! read -r pr head <<<"$(open_pr_of "$d" "$id")" || [ -z "$pr" ]; then
			rm -f "$f"; continue
		fi
		pr_review_at "$d" "$pr" "$head"
		case $? in
		0) rm -f "$f"; continue ;;
		2) continue ;;
		esac
		name=$(awk -v p="node/$id-" 'index($2, p) == 1 && $2 !~ /-followup-[0-9]+$/ { print substr($2, length(p) + 1); exit }' \
			"$state/open-prs.tsv" "$state/merged-prs.tsv" 2>/dev/null)
		[ -n "$name" ] || continue
		fu=''; fu_branch "$d" >/dev/null && fu=' followup'
		sready+="${sready:+$'\n'}$id $name$fu"
	done
}

# oom_ceiling <dir>: when run-session.sh's session.unit says the unit ended with oom-kill, print its MemoryMax and succeed.
oom_ceiling() {
	local u r m
	{ read -r u r m <"$1/session.unit"; } 2>/dev/null && [ "$r" = oom-kill ] && [ -n "$m" ] && printf '%s' "$m"
}
# oom_note <dir>: " (out of memory in its unit, MemoryMax <ceiling>)" for such an end, else nothing; follows "(rc N)" in end lines.
oom_note() { local m; m=$(oom_ceiling "$1") && printf ' (out of memory in its unit, MemoryMax %s)' "$m"; return 0; }

# record_stop <dir> <rc>: write <dir>/stopped, "<UTC time> <reason>", for a session that ended with no
# PR, QUESTION.md or WAITING-PR. rc is the session.rc value, or ? when there is none.
record_stop() {
	local why="rc $2" mm
	if mm=$(oom_ceiling "$1"); then why="out of memory in its unit (MemoryMax $mm, rc $2)"
	elif [ "$2" != 0 ] && limit_exit "$1"; then why='usage limit'
	elif [ "$2" = '?' ]; then why='stopped (no exit code)'
	elif [[ $2 =~ ^[0-9]+$ ]] && [ "$2" -gt 128 ]; then why="stopped (signal $(($2 - 128)))"
	fi
	echo "$(date -u +%FT%TZ) $why" >"$1/stopped" 2>/dev/null || true
}

# ended <dir> <saw>: a recorded session is gone; report how it ended and clear its pid file. The end's checks share one answer to limit_exit
# (lim_dir), and the session's stuck_check cache goes (a pid can be taken again by a later session); a PR's end drops pr-review too (S19, Change 6).
ended() {
	local rc_ended
	unset "sc_pid[$1]" "sc_launch[$1]" "sc_hang[$1]" "sc_log[$1]" "sc_stop[$1]" "sc_win[$1]"
	lim_dir=$1 lim_rc=''
	ended_body "$@"
	rc_ended=$?
	lim_dir='' lim_rc=''
	return "$rc_ended"
}
# ended_body <dir> <saw>: the end of ended, see there.
ended_body() {
	local d=$1 saw=$2 id rc p oo why hp stop=''
	id=$(basename "$d")
	p=$(cat "$d/session.pid"); wait "$p" 2>/dev/null
	if [ -e "$d/finished" ]; then   # S38-AC-1: a finished session the loop stopped had no session.rc: the marker gives its exit-0 end
		rc=0
		rm -f "$d/finished"
		say "$saw; session $(task_name "$d") had finished (its log holds its final result) and the loop stopped it; ended as an exit-0 end"
	else
		rc=$(cat "$d/session.rc" 2>/dev/null || echo '?')
	fi
	rm -f "$d/session.pid"
	hp=''
	# A catalog-only resume can outlive the policy that admitted it.
	if [ -f "$d/resume.pool" ] && [ -s "$d/resume.pool" ]; then
		hp=$(cat "$d/resume.pool")
	elif [ -n "$cap_order" ] || [ -e "$d/route.json" ] || { [ "$route_on" = 1 ] && [ -e "$d/resume.starts" ]; }; then
		if [ -e "$d/route.json" ]; then hp=$(cat "$d/profile" 2>/dev/null); else hp=$(hev profile "$d" 2>/dev/null); fi   # the session's profile, asked once for this end
		hp=${hp:-anthropic}
	fi
	if [ -n "$hp" ]; then
		cap_end "$d" "$hp" "$d"   # its hev run brings events.jsonl up to date
		rm -f "$d/resume.pool"
	fi
	oo=$(oom_note "$d")
	if [ -e "$d/resume.starts" ]; then
		[ "$(hev starts "$d" 2>/dev/null || echo 0)" -gt "$(cat "$d/resume.starts")" ] || {
			say "$saw; session $(task_name "$d") could not be resumed: the resumed session wrote no start (rc $rc)"
			: >"$d/force-limit"
		}
		rm -f "$d/resume.starts"
	fi
	rm -f "$d/resume.size"   # left by a resume begun before this name (a byte offset then): taken as resumed
	# a failed resume is a limit exit whatever claude's exit code was
	if [ -e "$d/force-limit" ]; then [ "$rc" != 0 ] || rc=143; fi
	# S19-AC-2: a session that ended on the plan's usage limit holds its profile, whatever its kind and end; a stop of the loop's own is no limit end
	if { [ -n "$cap_order" ] || [ -e "$d/route.json" ]; } && [ ! -e "$d/force-limit" ] && [ "$rc" != 0 ] && limit_exit "$d"; then limit_hold "$d" "$saw"; fi
	# S32: a route's model that the provider refused (its last result says so, and the session ended with rc not 0) is held and its start given back
	# (route_refused). Asked before the
	# infrastructure ends below, which would hold the whole profile for a refusal of one model.
	if [ -e "$d/route.json" ] && [ "$rc" != 0 ] && refusal_end "$d" && route_refused "$d" "$saw" "$rc"; then rm -f "$d/infra"; return; fi
	# S19 (Changes 4 and 12): a provider error, a start timeout or a hang is infrastructure, whatever the kind of unit: no start used, the profile held.
	# A hang whose log holds no provider_error is the unit's own failed start instead (S38-AC-2): its start stays counted, no profile is held, and it ends
	# below as any failed start (a second hang in a row writes FAILED). infra_why is asked only when the loop stopped the session (the infra file) or its
	# events hold a provider_error: with neither, it finds no infrastructure end whatever the exit code. The loop's own stop (start or hang) is kept in
	# stop past the rm below: a node's PR end takes it as a stranded end (stranded_end), where infra_why says no infrastructure end.
	stop=$(cat "$d/infra" 2>/dev/null)
	if [ "$stop" = hang ] && ! hev perr "$d" >/dev/null 2>&1; then
		rm -f "$d/infra"
		say "$saw; session $(task_name "$d") stopped by the loop: a hang (its log silent for SCHED_HANG $hang_s s, no live child); start counted; no profile held"
	elif [ -e "$d/infra" ] || grep -q provider_error "$d/events.jsonl" 2>/dev/null; then
		if why=$(infra_why "$d" "$id"); then rm -f "$d/infra"; infra_end "$d" "$saw" "$rc" "$why"; return; fi
	fi
	rm -f "$d/infra"
	# S19-AC-14: a session that ended successfully on a profile ends its balance hold (no hev run unless the record holds a balance hold)
	if { [ -n "$cap_order" ] || [ -e "$d/route.json" ]; } && [ "$rc" = 0 ] && grep -q '"balance_hold": true' "$root/state/capacities.json" 2>/dev/null &&
		hev result "$d" >/dev/null 2>&1; then
		balance_clear "$hp" "$saw"
	fi
	if [ "$(cat "$d/session.kind" 2>/dev/null)" = feedback ]; then feedback_ended "$d" "$saw" "$rc"; return; fi
	if [ "$(basename "$(dirname "$d")")" = issue ]; then triage_ended "$d" "$saw" "$rc"; return; fi
	if [ "$(basename "$(dirname "$d")")" = pr ]; then update_ended "$d" "$saw" "$rc"; return; fi
	if [ "$(basename "$(dirname "$d")")" = adopt ]; then adopt_ended "$d" "$saw" "$rc"; return; fi
	if [ "$(basename "$(dirname "$d")")" = review ]; then review_ended "$d" "$saw" "$rc"; return; fi
	if [ -e "$d/FAILED" ]; then record_stop "$d" "$rc"; say "$saw; session $id ended (rc $rc)$oo, held by FAILED"
	elif [ -e "$d/QUESTION.md" ]; then rm -f "$d/stopped"; say "$saw; session $id ended (rc $rc) with QUESTION.md"
	elif [ -e "$d/WAITING-PR" ]; then rm -f "$d/stopped"; say "$saw; session $id ended (rc $rc) waiting for spec PR #$(cat "$d/WAITING-PR")"
	elif has_pr "$d" "$id"; then rm -f "$d/stopped" "$d/stranded" "$d/pr-review"; stranded_end "$d" "$id" "$rc" "$saw" "$stop" || say "$saw; session $id ended (rc $rc) with a PR"
	elif bg_cut_off "$d"; then
		record_stop "$d" "$rc"
		not_counted "$d"
		say "$saw; session $id ended (rc $rc)$oo with its background work cut off; start not counted"
	elif [ "$rc" != 0 ] && limit_exit "$d"; then
		record_stop "$d" "$rc"
		not_counted "$d"
		say "$saw; session $id stopped by the usage limit (rc $rc); start not counted, it resumes when the throttle opens"
	elif record_stop "$d" "$rc"; [ "$(starts_of "$d")" -ge 2 ]; then
		echo "$(date -u +%FT%TZ) second exit (rc $rc) with no PR and no QUESTION.md" >"$d/FAILED"
		set_starts "$d" 0   # deleting FAILED gives the node 2 fresh starts
		say "$saw; session $id ended (rc $rc)$oo, no PR, no QUESTION.md, 2 starts used: wrote FAILED"
	else say "$saw; session $id ended (rc $rc)$oo, no PR, no QUESTION.md; may start again"
	fi
}

# feedback_ended <dir> <saw> <rc>: a feedback session (node/<ID> or pr/<N>) is gone. FEEDBACK.md stays while there
# is feedback work left: after a question, a failed end or a limit exit; rc 0 with no question moves it into answered/.
feedback_ended() {
	local d=$1 saw=$2 rc=$3 name ts n oo
	name=$(task_name "$d") n=$(basename "$d") oo=$(oom_note "$d")
	if [ -e "$d/FAILED" ]; then record_stop "$d" "$rc"; say "$saw; feedback session of $name ended (rc $rc)$oo, held by FAILED"
	elif [ -e "$d/QUESTION.md" ]; then rm -f "$d/stopped"; say "$saw; feedback session of $name ended (rc $rc) with QUESTION.md"
	elif bg_cut_off "$d"; then
		not_counted "$d"
		say "$saw; feedback session of $name ended (rc $rc) with its background work cut off; start not counted"
	elif [ "$rc" = 0 ]; then
		set_starts "$d" 0
		ts=$(date -u +%Y%m%dT%H%M%SZ)
		mkdir -p "$d/answered" && [ -e "$d/FEEDBACK.md" ] && mv "$d/FEEDBACK.md" "$d/answered/$ts-FEEDBACK.md"
		if [ "$(basename "$(dirname "$d")")" = pr ] && role_unit_free "$d" "$saw"; then
			git -C "$clone" worktree remove --force "$wtroot/pr-$n" 2>/dev/null
		fi
		say "$saw; feedback session of $name ended (rc 0); FEEDBACK.md moved to answered/, not started again until new feedback arrives"
	elif limit_exit "$d"; then
		record_stop "$d" "$rc"
		not_counted "$d"
		say "$saw; feedback session of $name stopped by the usage limit (rc $rc); start not counted, it starts again when the throttle opens"
	elif [ "$(starts_of "$d")" -ge 2 ]; then
		echo "$(date -u +%FT%TZ) second exit (rc $rc) of a feedback session without finishing" >"$d/FAILED"
		set_starts "$d" 0
		say "$saw; feedback session of $name ended (rc $rc)$oo, 2 starts used: wrote FAILED"
	else say "$saw; feedback session of $name ended (rc $rc)$oo; may start again"
	fi
}

# triage_ended <dir> <saw> <rc>: an issue's triage session is gone. Done (rc 0, no question): the
# label becomes noodlebot-triaged (issues.py done) and its worktree goes.
triage_ended() {
	local d=$1 saw=$2 rc=$3 n oo
	n=$(basename "$d") oo=$(oom_note "$d")
	if [ -e "$d/QUESTION.md" ]; then say "$saw; triage of #$n ended (rc $rc) with QUESTION.md"
	elif bg_cut_off "$d"; then
		not_counted "$d"
		say "$saw; triage of #$n ended (rc $rc) with its background work cut off; start not counted"
	elif [ "$rc" = 0 ]; then
		set_starts "$d" 0
		role_unit_free "$d" "$saw" && git -C "$clone" worktree remove --force "$wtroot/issue-$n" 2>/dev/null
		if python3 -I -S "$here/issues.py" done --repo "$repo" --number "$n" 2>>"$state/report.log"; then
			say "$saw; triage of #$n done (rc 0); its label is now noodlebot-triaged"
		else
			echo "$(date -u +%FT%TZ) triage done, but swapping the label failed (report.log); remove the noodlebot label, then delete this file" >"$d/FAILED"
			say "$saw; triage of #$n done (rc 0), but swapping its label failed: wrote FAILED"
		fi
	elif limit_exit "$d"; then
		not_counted "$d"
		say "$saw; triage of #$n stopped by the usage limit (rc $rc); start not counted"
	elif [ "$(starts_of "$d")" -ge 2 ]; then
		echo "$(date -u +%FT%TZ) second exit (rc $rc) without finishing" >"$d/FAILED"
		set_starts "$d" 0
		say "$saw; triage of #$n ended (rc $rc)$oo, 2 starts used: wrote FAILED"
	else say "$saw; triage of #$n ended (rc $rc)$oo; may start again"
	fi
}

# adopt_ended <dir> <saw> <rc>: an adoption unit's session is gone. Its worktree goes once the unit wrote WAITING-PR (its
# branch is pushed by then) or FAILED, so that an update or feedback session of its PR can check the branch out; on any
# other end it stays for the resume (a usage limit, a stop, a question).
adopt_ended() {
	local d=$1 saw=$2 rc=$3 k oo
	k=$(basename "$d") oo=$(oom_note "$d")
	if [ -e "$d/FAILED" ]; then record_stop "$d" "$rc"; adopt_unwt "$k" "$saw"; say "$saw; adopt/$k ended (rc $rc)$oo, held by FAILED"
	elif [ -e "$d/QUESTION.md" ]; then set_starts "$d" 0; rm -f "$d/stopped"; say "$saw; adopt/$k ended (rc $rc) with QUESTION.md"
	elif [ -s "$d/WAITING-PR" ]; then
		set_starts "$d" 0; rm -f "$d/stopped"; adopt_unwt "$k" "$saw"
		say "$saw; adopt/$k ended (rc $rc) waiting for spec PR #$(cat "$d/WAITING-PR"); its worktree is removed"
	elif bg_cut_off "$d"; then
		record_stop "$d" "$rc"; not_counted "$d"
		say "$saw; adopt/$k ended (rc $rc) with its background work cut off; start not counted"
	elif [ "$rc" != 0 ] && limit_exit "$d"; then
		record_stop "$d" "$rc"; not_counted "$d"
		say "$saw; adopt/$k stopped by the usage limit (rc $rc); start not counted, it starts again when the throttle opens"
	elif record_stop "$d" "$rc"; [ "$(starts_of "$d")" -ge 2 ]; then
		echo "$(date -u +%FT%TZ) second exit (rc $rc) with no PR and no QUESTION.md" >"$d/FAILED"
		set_starts "$d" 0; adopt_unwt "$k" "$saw"
		say "$saw; adopt/$k ended (rc $rc)$oo, no PR, no QUESTION.md, 2 starts used: wrote FAILED"
	else say "$saw; adopt/$k ended (rc $rc)$oo, no PR, no QUESTION.md; may start again"
	fi
}
# adopt_unwt <key> <saw>: remove the unit's worktree if it is free (its branch stays).
adopt_unwt() {
	role_unit_free "$state/adopt/$1" "$2" || return 0
	git -C "$clone" worktree remove --force "$wtroot/adopt-$1" 2>/dev/null; rm -rf "$wtroot/adopt-$1" 2>/dev/null; role_prune "$wtroot/adopt-$1" 2>/dev/null
	return 0
}

# update_ended <dir> <saw> <rc>: an update session (of a spec PR, or of a bot's node PR: pr/<N>/node) is
# gone. rc 0: its worktree goes if free and the main and PR-head commits it started from are kept (done); the PR
# is not started again until one moves (a commit it did not push is dropped: the branch goes back to origin). A
# node-PR update that left QUESTION.md is one event and waits for ANSWER.md (next_update); its worktree stays.
# On every end without rc 0 the worktree keeps its branch: the next start resets it to origin/<branch>
# (start_update), and a node's session takes the branch without the update's unpushed commits (free_branch).
update_ended() {
	local d=$1 saw=$2 rc=$3 n ub dropped=0 why='' oo
	n=$(basename "$d") oo=$(oom_note "$d")
	if [ -e "$d/node" ] && [ -e "$d/QUESTION.md" ]; then
		say "$saw; update of PR #$n ended (rc $rc) with QUESTION.md"
	elif bg_cut_off "$d"; then
		not_counted "$d"
		say "$saw; update of PR #$n ended (rc $rc)$oo with its background work cut off; start not counted"
	elif [ "$rc" = 0 ]; then
		set_starts "$d" 0
		if role_unit_free "$d" "$saw"; then
			# a commit it made and did not push is its own: its worktree lets go of the branch, which goes back to
			# origin (drop_update_commits), else it would hold the next update and be handed to the node's session.
			# If that fails the worktree keeps the branch: the next update, or the node's session, drops them.
			ub=$([ -d "$wtroot/pr-$n" ] && git -C "$wtroot/pr-$n" symbolic-ref -q --short HEAD 2>/dev/null)
			if [ -n "$ub" ] && git -C "$wtroot/pr-$n" checkout -q --detach 2>/dev/null && ! drop_update_commits "$ub"; then
				git -C "$wtroot/pr-$n" checkout -q "$ub" 2>/dev/null
				why="; dropping its unpushed commits on $ub failed (fetch or reset), its worktree keeps them"
			else
				[ "$dropped" = 0 ] || why="; its unpushed commits on $ub are dropped"
				git -C "$clone" worktree remove --force "$wtroot/pr-$n" 2>/dev/null
			fi
		fi
		[ -e "$d/from" ] && mv "$d/from" "$d/done"
		say "$saw; update of PR #$n ended (rc 0)$why; not started again until main or the PR's head moves"
	elif limit_exit "$d"; then
		not_counted "$d"
		say "$saw; update of PR #$n stopped by the usage limit (rc $rc); start not counted"
	elif [ "$(starts_of "$d")" -ge 2 ]; then
		echo "$(date -u +%FT%TZ) second exit (rc $rc) without finishing the update" >"$d/FAILED"
		set_starts "$d" 0
		say "$saw; update of PR #$n ended (rc $rc)$oo, 2 starts used: wrote FAILED"
	else say "$saw; update of PR #$n ended (rc $rc)$oo; may start again"
	fi
}

# stop_group <pid>: end a session's process group (setsid made its pid the pgid): SIGTERM, SIGKILL
# after a grace of 3 s, and return once the group is gone, with the leader reaped.
stop_group() {
	local p=$1 i st
	kill -TERM -- "-$p" 2>/dev/null
	for i in $(seq 1 40); do
		[ "$i" = 15 ] && kill -KILL -- "-$p" 2>/dev/null
		st=$(sed 's/.*) //' "/proc/$p/stat" 2>/dev/null | cut -c1)
		[ "$st" = Z ] && wait "$p" 2>/dev/null
		kill -0 -- "-$p" 2>/dev/null || return 0
		sleep 0.2
	done
	return 1
}

# task_name <dir>: how the status log names a session: its node ID, #N (triage) or PR #N (update).
task_name() {
	case $(basename "$(dirname "$1")") in
	issue) echo "#$(basename "$1")" ;;
	pr) echo "PR #$(basename "$1")" ;;
	adopt) echo "adopt/$(basename "$1")" ;;
	*) basename "$1" ;;
	esac
}

# stop_idle <dir> <pid>: stop a session that is idle by the usage limit: its claude gets SIGTERM so that
# run-session.sh writes session.rc, then whatever is left of the process group goes.
stop_idle() {
	local d=$1 p=$2 c i st
	for c in $(pgrep -P "$p"); do kill -TERM "$c" 2>/dev/null; done
	for i in $(seq 1 50); do
		[ -e "$d/session.rc" ] && break
		# a session process that is gone (or a zombie) writes no more: run-session.sh writes its rc before it exits
		st=$(sed 's/.*) //' "/proc/$p/stat" 2>/dev/null | cut -c1); { [ -z "$st" ] || [ "$st" = Z ]; } && break
		sleep 0.2
	done
	stop_group "$p"
}

# resume_idle <saw>: after the throttle is known. A running session idle by the usage limit, whose reset
# was over 2 minutes ago and has not been resumed for that reset time, is stopped and its conversation
# resumed (claude -p --resume) in the same worktree, appending to the same log; no start is counted.
# With no session id to resume, it is stopped and ends as a limit exit (ended); live is kept in step.
# A session recorded on another profile than the loop's selected one is never resumed: it is stopped as a limit
# exit (ended, its start given back) and the selected profile's fresh start takes it with the usage-limit prompt
# (S18-AC-11). With profiles (T06) the loop's profiles are the order, and a session of one of them resumes under its own.
# With the start queue (SCHED_RAMP=1) such a session is a waiting unit (want, kind resumed) and is left
# untouched; resume_idle <saw> <dir> then does it, when turn.py grants the turn (returns 1 if it failed).
# With profiles of more than one (S19-AC-2, slice H) a session whose reset is still ahead is not left until the reset when its own
# profile is held and another profile of the order is eligible: it is stopped and restarts fresh there at once, by the same code as
# below. Its own profile is asked alone first (cap_sel_in, a priority selection: only a hard hold counts): a free one leaves the session
# as it is, one held asks cap_sel for another.
# No other eligible profile: the session stays as it is, one status line per streak. A reset ahead is never a waiting unit (the stop
# needs no turn; the restart does). One profile in the order: nothing before the reset, as before.
resume_idle() {
	local saw=$1 only=${2:-} k f d p id rs reset sid a wt nl e name pr why sp mrole new pre rsp kd rl order outfd errfd
	# Every running session's unit exists this tick, its scope gate asked or not: the early returns below (a throttled
	# tick without the queue, a policy hold) then keep a held unit's streak. live is the tick's pass over the
	# session.pid files (tick_run), so this adds no process.
	for e in "${live[@]}"; do
		k=${e#* }
		case $k in
		/*) sseen["adopt-${k##*/}"]=1 ;;   # an adoption unit's entry is its state folder
		*)
			[ -e "$state/issue/$k/session.pid" ] && sseen["#$k"]=1
			[ -e "$state/pr/$k/session.pid" ] && sseen["PR#$k"]=1
			[ -e "$state/node/$k/session.pid" ] && sseen["$k"]=1
			;;
		esac
	done
	[ "$throttled" = 1 ] && [ "$ramp" != 1 ] && return
	# S23: under a policy hold no limit-idle session is stopped, resumed or handed to the queue (running ones go on)
	if [ "$pol_hold" = 1 ]; then [ -n "$only" ] && return 1; return 0; fi
	for f in "$state"/node/*/session.pid "$state"/issue/*/session.pid "$state"/pr/*/session.pid "$state"/adopt/*/session.pid; do
		[ -e "$f" ] || continue
		d=$(dirname "$f") id=$(basename "$d") p=$(cat "$f")
		[[ $f == */adopt/* ]] && id=$d   # an adoption unit is found by its state folder
		alive "$p" "$id" || continue
		rs=$(idle_by_limit "$d") || continue
		read -r reset sid <<<"$rs"
		# S19-AC-2 (slice H): a reset still ahead is a move candidate only when the order has two or more profiles; the reset gate
		# (over 2 minutes past the reset) is S06's and applies to every other session
		pre=0 new=''
		if [ "$reset" -gt "$(date +%s)" ]; then
			[[ $cap_order == *,* ]] || continue
			pre=1
		else
			[ $(($(date +%s) - reset)) -gt 120 ] || continue
		fi
		[ "$(cat "$d/resumed" 2>/dev/null)" = "$reset" ] && continue
		# without resume the session is not a waiting unit: it is ended below as a limit exit, restarting as a new start.
		# The scope holds it before it is handed to the start queue or resumed directly (S20-AC-11): left exactly as it
		# is, not stopped, not ended, no FAILED, one status line per streak.
		case $d in "$state"/issue/*) k="#$id" ;; "$state"/pr/*) k="PR#$id" ;; "$state"/adopt/*) k="adopt-$(basename "$d")" ;; *) k=$id ;; esac
		sseen[$k]=1   # an idle session this tick exists, its gate asked or not (a skip below keeps its streak)
		name=$(task_name "$d")
		scope_check "$k" "$name" "resume|$d" || continue
		case $d in "$state"/node/* | "$state"/pr/*) [ "$roles_on" = 1 ] || continue ;; esac   # S25 D7: stays idle without roles (S28: roles_held never holds an idle session; its own profile and kind decide below)
		role_start_held "$d" "$saw" "$(readlink "/proc/$p/cwd" 2>/dev/null)" && continue   # S60: also by the folder it runs in, where it would resume
		if [ "$ramp" = 1 ] && [ -z "$only" ] && [ "$pre" = 0 ] && has_cap resume; then
			# Do not ask for a turn the session cannot use. Check again at the grant.
			fresh_log "$d" append || continue
			exec {outfd}>&- {errfd}>&-
			want "$k" resumed - "$d" "resume|$d"
			continue
		fi
		[ -z "$only" ] || [ "$d" = "$only" ] || continue
		# S18-AC-11: a conversation recorded on another profile than the loop's selected one is not resumed: it is
		# stopped as a limit exit (its start given back), and S04's fresh-start path then starts it on the selected
		# profile with the usage-limit resume prompt; one status line names it and both profiles.
		sp=$(hev profile "$d" 2>/dev/null) || sp=anthropic
		if ! on_profile "$sp"; then
			[ "$pre" = 1 ] && continue   # S19-AC-2 (slice H): recorded on another profile, a session whose reset is ahead waits for it, as before
			stop_idle "$d" "$p" || { note "$saw; session $name (pid $p) survived SIGKILL"; [ -n "$only" ] && return 1; continue; }
			wait "$p" 2>/dev/null
			nl=()
			for e in "${live[@]}"; do [ "${e#* }" = "$id" ] || nl+=("$e"); done
			live=("${nl[@]}")
			say "$saw; session $name was recorded on profile $sp but the loop selects profile ${cap_order:-$sel_profile}: not resumed; it restarts fresh on ${cap_order:-$sel_profile}"
			: >"$d/force-limit"
			ended "$d" "$saw"
			{ [ "$triaging" = "$id" ] || [ "$triaging" = "adopt-$(basename "$d")" ]; } && triaging=''
			[ -n "$only" ] && return 1
			continue
		fi
		# S19-AC-2 (slice H): a reset still ahead. The session's own profile is asked alone (cap_sel_in, one call a tick, as a priority selection:
		# only a hard hold counts, S19-AC-2's "hard-held"): free, the session is left as it is; held, cap_sel gives another eligible profile of
		# the order and the session moves below, after the policy check; none, one status line per streak says why. The stop needs no turn:
		# the restart it leads to is an ordinary start.
		kd=$(unit_kind "$d")   # S28: every selection of this resume is for the unit's kind (a node never moves to a profile that lacks roles)
		if [ "$pre" = 1 ]; then
			if cap_kind=$kd cap_sel_in "$sp" "$d" priority; then unset "cap_said[resume|$d]"; continue; fi
			if ! cap_kind=$kd cap_sel "$d"; then
				[ "${cap_said[resume|$d]:-}" = "$cap_why" ] || { cap_said[resume|$d]=$cap_why; say "$saw; $name was idle by the usage limit on $sp: not resumed, no profile can take it: $cap_why"; }
				[ -n "$only" ] && return 1
				continue
			fi
			if [ "$cap_prof" = "$sp" ]; then unset "cap_said[resume|$d]"; continue; fi
			new=$cap_prof
			cap_release "$d" "$new"
		fi
		# S7 (S23-AC-7, T06-AC-14): with profiles the owner's policy file is checked under the session's own profile before the session is stopped or
		# resumed. A file not valid under it leaves the session as it is (still idle, not stopped, not resumed, no start used) and one line says so
		if [ -n "$cap_order" ] && [ -e "$HOME/.config/noodlebot/models.json" ] && ! mcheck "$HOME/.config/noodlebot/models.json" "$sp" >/dev/null 2>&1; then
			pol_held "$d" "$sp" "$(unit_role "$d")" "$saw; session $name was idle by the usage limit and is not resumed"
			[ -n "$only" ] && return 1
			continue
		fi
		if [ "$pre" = 0 ] && ! fresh_log "$d" append; then
			[ -n "$only" ] && return 1
			continue
		fi
		# S19-AC-2, S19-AC-4: with profiles the first eligible profile of the order is selected (cap_sel, claimed under the unit's folder). When it
		# is the session's own, S06's resume below goes on (the claim the session has stays). When it is another one, the session's own profile
		# is asked alone (cap_sel_in): while that is eligible the conversation goes on there; else the session is stopped as a limit exit (its
		# start given back, its conversation not resumed) and the fresh start takes that profile (launch). No eligible profile: the session stays
		# as it is (not stopped, not resumed, no start used), one line per streak says why, and the next tick asks again.
		if [ -n "$cap_order" ] || [ "$route_on" = 1 ]; then
			if [ "$pre" = 0 ]; then
				order=${cap_order:-$sp}
				# The implicit default is not a failover order. A routed conversation stays on its catalog pool.
				if [ "$implicit_codex" = 1 ] && [ "$route_on" = 1 ]; then order=$sp; fi
				if ! cap_kind=$kd cap_sel_in "$order" "$d" '' resume; then
					exec {outfd}>&- {errfd}>&-
					[ "${cap_said[resume|$d]:-}" = "$cap_why" ] || { cap_said[resume|$d]=$cap_why; say "$saw; $name was idle by the usage limit on $sp: not resumed, no profile can take it: $cap_why"; }
					[ -n "$only" ] && return 1
					continue
				fi
				unset "cap_said[resume|$d]"
				if [ "$cap_prof" != "$sp" ]; then
					new=$cap_prof
					cap_release "$d" "$new"
					cap_kind=$kd cap_sel_in "$sp" "$d" && [ "$cap_prof" = "$sp" ] && new=''
				fi
			fi
			if [ -n "$new" ]; then
				[ "$pre" = 1 ] || exec {outfd}>&- {errfd}>&-
				stop_idle "$d" "$p" || { note "$saw; session $name (pid $p) survived SIGKILL"; [ -n "$only" ] && return 1; continue; }
				wait "$p" 2>/dev/null
				nl=()
				for e in "${live[@]}"; do [ "${e#* }" = "$id" ] || nl+=("$e"); done
				live=("${nl[@]}")
				say "$saw; session $name, idle by the usage limit on $sp, is not resumed: it restarts fresh on $new (a new conversation; start not counted)"
				: >"$d/force-limit"
				ended "$d" "$saw"
				{ [ "$triaging" = "$id" ] || [ "$triaging" = "adopt-$(basename "$d")" ]; } && triaging=''
				[ -n "$only" ] && return 1
				continue
			fi
		fi
		unset "pol_unit_said[$d]"
		mapfile -d '' -t a <"/proc/$p/cmdline"
		wt=$(readlink "/proc/$p/cwd")
		stop_idle "$d" "$p" || {
			exec {outfd}>&- {errfd}>&-
			note "$saw; session $name (pid $p) survived SIGKILL"; [ -n "$only" ] && return 1; continue
		}
		wait "$p" 2>/dev/null
		nl=()
		for e in "${live[@]}"; do [ "${e#* }" = "$id" ] || nl+=("$e"); done
		live=("${nl[@]}")
		if ! has_cap resume || [ "$sid" = - ] || [ -z "${a[4]:-}" ] || [ ! -d "$wt" ]; then
			exec {outfd}>&- {errfd}>&-
			if ! has_cap resume; then why='the harness cannot resume; it restarts as a new start'
			elif [ "$sid" = - ]; then why='no session id in its log'
			elif [ -z "${a[4]:-}" ]; then why='its command line could not be read'
			else why='its worktree is missing'; fi
			say "$saw; session $name was idle by the usage limit and could not be resumed: $why"
			: >"$d/force-limit"
			ended "$d" "$saw"
			{ [ "$triaging" = "$id" ] || [ "$triaging" = "adopt-$(basename "$d")" ]; } && triaging=''
			[ -n "$only" ] && return 1
			continue
		fi
		echo "$reset" >"$d/resumed"
		{ cat "$here/limit-resume.md"; printf '\nThe limit window reset at %s UTC (epoch %s).\n' "$(date -u -d "@$reset" +%H:%M:%S)" "$reset"; } >"$d/resume-prompt.md"
		hev starts "$d" >"$d/resume.starts"
		rm -f "$d/session.rc" "$d/session.unit"
		mrole=; [ -e "$HOME/.config/noodlebot/models.json" ] && mrole=$(unit_role "$d")   # S23: the session keeps its role
		rsp=(); if [ -n "$cap_order" ] || [ "$route_on" = 1 ] || [ -e "$d/route.json" ]; then rsp=("SCHED_PROFILE=$sp"); fi   # S32: a routed session resumes on its own pool
		role_env "$d" "$(route_kind "$d")"   # S33: and keeps the role words its start gives (role_env)
		quota_context_record "$d" "$sp" "$(cat "$d/resume.starts" 2>/dev/null)"
		env "${rsp[@]}" "${rl[@]}" SCHED_UNITS=$units SCHED_MODEL_ROLE=$mrole NOODLEBOT_VERSION=$version setsid "$here/run-session.sh" "$wt" "${a[3]}" "${a[4]}" "$sid" </dev/null 9>&- >&"$outfd" 2>&"$errfd" {outfd}>&- {errfd}>&- &
		pr=$!
		exec {outfd}>&- {errfd}>&-
		echo "$pr" >"$d/session.pid"
		live+=("$pr $id")
		say "$saw; resuming session $name (pid $pr) after the usage limit: the window reset at $(date -u -d "@$reset" +%H:%M:%S) UTC (epoch $reset); start not counted${turn_note:+; $turn_note}"
		[ -n "$only" ] && return 0
	done
	[ -z "$only" ]
}

# T09 (Change 4): resume_paused <saw>: a paused session (its folder holds a paused record) is resumed, the oldest pause first, at most one a tick,
# when the throttle is open, no policy hold applies, its unit is in scope, SCHED_MAX has room and turn.py took grants the unit a slot (a session
# paused before a restart with SCHED_RAMP=0 is resumed too; no pause happens with SCHED_RAMP=0). It runs after the tick's node starts and before the queue's asks, so a no-throttle unit wanted this tick goes
# first (it holds the resume back), and the other units come after the resume (queue_round lists only resumed units while SCHED_MAX is full).
# It is resumed as resume_idle resumes a session: run-session.sh in resume mode in the same worktree and state folder, claude -p with
# pause-resume.md (and the unit and the time) and --resume <session id from its log> under its own profile and role, the output appended to the
# same session.jsonl, the new pid in session.pid. No start is counted, no leftover step runs and the paused record goes. A resumed process that
# writes no start is S06's failed resume (ended, as resume_idle's). Its capacity claim (T06) is left as resume_idle leaves it, and a resume
# that turn.py took refuses leaves it too: the claim was held across the pause and cap_sel_in re-makes it under the same key (a refusal keeps it).
declare -A rsaid=()   # the paused sessions whose resume waits: one status line per streak (unset when resumed)
# resume_wait <saw> <dir> <name> <unit> <text>: the resume of a paused session waits (one status line per streak)
resume_wait() { [ -n "${rsaid[$2]:-}" ] || { rsaid[$2]=1; say "$1; session $3 paused for $4 waits to resume: $5"; }; }
resume_paused() {
	local saw=$1 f k id d name sp wt prompt mrole pr unit ep sid trc rsp rl outfd errfd
	local -a plist=()
	for f in "$state"/node/*/paused "$state"/issue/*/paused "$state"/pr/*/paused "$state"/adopt/*/paused; do
		[ -e "$f" ] || continue
		ep=$(awk '{ print $2; exit }' "$f" 2>/dev/null); [[ $ep =~ ^[0-9]+$ ]] || ep=0
		d=$(dirname "$f")
		# a paused unit this tick exists, its gate asked or not (a full or held tick returns below)
		case $d in
		"$state"/issue/*) sseen["#$(basename "$d")"]=1 ;;
		"$state"/pr/*) sseen["PR#$(basename "$d")"]=1 ;;
		"$state"/adopt/*) sseen["adopt-$(basename "$d")"]=1 ;;
		*) sseen["$(basename "$d")"]=1 ;;
		esac
		plist+=("$ep $d")
	done
	[ "${#plist[@]}" -gt 0 ] || return 0
	{ [ "$starthold" = 1 ] || [ "$pol_hold" = 1 ]; } && return 0
	has_cap resume || return 0
	full && return 0
	for k in "${!wspec[@]}"; do unit_home "${wspec[$k]}"; prio_nt "$REPLY" && return 0; done   # a no-throttle unit wanted this tick goes first
	while read -r ep d; do
		id=$(basename "$d"); [[ $d == */adopt/* ]] && id=$d
		case $d in
		"$state"/issue/*) k="#$(basename "$d")" ;;
		"$state"/pr/*) k="PR#$(basename "$d")" ;;
		"$state"/adopt/*) k="adopt-$(basename "$d")" ;;
		*) k=$(basename "$d") ;;
		esac
		name=$(task_name "$d")
		{ read -r unit ep sid; } 2>/dev/null <"$d/paused"; [ -n "$sid" ] || continue
		scope_check "$k" "$name" "resume|$d" || continue
		case $d in "$state"/node/* | "$state"/pr/*) [ "$roles_on" = 1 ] || continue ;; esac
		sp=$(hev profile "$d" 2>/dev/null) || sp=anthropic
		on_profile "$sp" || continue
		{ IFS= read -r wt; IFS= read -r prompt; } 2>/dev/null <"$d/paused.run"
		role_start_held "$d" "$saw" "$wt" && continue   # S60
		if [ ! -d "$wt" ] || [ -z "$prompt" ]; then
			say "$saw; session $name paused for $unit cannot be resumed (its worktree or its command is gone): the pause is dropped"
			rm -f "$d/paused" "$d/paused.run"; unset "rsaid[$d]"; continue
		fi
		if [ -n "$cap_order" ] && [ -e "$HOME/.config/noodlebot/models.json" ] && ! mcheck "$HOME/.config/noodlebot/models.json" "$sp" >/dev/null 2>&1; then
			pol_held "$d" "$sp" "$(unit_role "$d")" "$saw; session $name is paused and is not resumed"; continue
		fi
		fresh_log "$d" append || continue
		if { [ -n "$cap_order" ] || [ "$route_on" = 1 ]; } && ! cap_kind=$(unit_kind "$d") cap_sel_in "$sp" "$d" priority resume; then
			exec {outfd}>&- {errfd}>&-
			resume_wait "$saw" "$d" "$name" "$unit" "$cap_why"; continue
		fi
		if [ "$ramp" = 1 ]; then
			nt_took "$k"; trc=$?
			if [ "$trc" != 0 ]; then
				exec {outfd}>&- {errfd}>&-
				# T09: a refused resume keeps the claim the pause left (cap_sel_in re-made it under this key): no cap_release on this path
				if [ "$trc" = 3 ]; then resume_wait "$saw" "$d" "$name" "$unit" "$(printf '%s' "$ntout" | tr '\n' ' ' | sed 's/ *$//') (machine budget)"
				else note "$saw; session $name paused for $unit: turn.py took failed ($(printf '%s' "$ntout" | tr '\n' ' '))"; fi
				return 0
			fi
		fi
		rm -f "$d/session.rc" "$d/session.unit"
		hev starts "$d" >"$d/resume.starts"
		{ cat "$here/pause-resume.md"; printf '\nThe loop paused this session at %s UTC (epoch %s) for the no-throttle unit %s.\n' "$(date -u -d "@$ep" +%H:%M:%S)" "$ep" "$unit"; } >"$d/resume-prompt.md"
		mrole=; [ -e "$HOME/.config/noodlebot/models.json" ] && mrole=$(unit_role "$d")
		rsp=(); if [ -n "$cap_order" ] || [ "$route_on" = 1 ] || [ -e "$d/route.json" ]; then rsp=("SCHED_PROFILE=$sp"); fi   # S32: a routed session resumes on its own pool
		role_env "$d" "$(route_kind "$d")"   # S33: and keeps the role words its start gives (role_env)
		quota_context_record "$d" "$sp" "$(cat "$d/resume.starts" 2>/dev/null)"
		env "${rsp[@]}" "${rl[@]}" SCHED_UNITS=$units SCHED_MODEL_ROLE=$mrole NOODLEBOT_VERSION=$version setsid "$here/run-session.sh" "$wt" "$d" "$prompt" "$sid" </dev/null 9>&- >&"$outfd" 2>&"$errfd" {outfd}>&- {errfd}>&- &
		pr=$!
		exec {outfd}>&- {errfd}>&-
		echo "$pr" >"$d/session.pid"
		live+=("$pr $id")
		rm -f "$d/paused" "$d/paused.run"; unset "rsaid[$d]"
		say "$saw; resuming session $name (pid $pr) paused for $unit; start not counted"
		return 0
	done < <(printf '%s\n' "${plist[@]}" | sort -s -n -k1,1)
	return 0
}

# pr_done <ID> <start>: a node's session started at <start> (epoch s) has no more use: sets why to the
# reason ("merged"/"closed") and prn to the PR. Merged; or no open PR and a PR on node/<ID>-* closed
# without merging at or after <start>. For a follow-up (FOLLOWUP marker) only a PR on its follow-up
# branch counts: the node's earlier merged PR is no reason to stop it.
pr_done() {
	local id=$1 start=$2 n br t m fb=''
	if fb=$(fu_branch "$state/node/$id"); then
		prn=$(awk -v b="$fb" '$2 == b { print $1 }' "$state/merged-prs.tsv" | sort -n | tail -n1)
		[ -n "$prn" ] && { why=merged; return 0; }
	elif [[ " $merged " == *" $id "* ]]; then
		prn=$(awk -v b="node/$id-" 'index($2, b) == 1 { print $1 }' "$state/merged-prs.tsv" | sort -n | tail -n1)
		why=merged; return 0
	fi
	[[ " $open " == *" $id "* ]] && return 1
	while read -r n br t m; do
		[ "$m" = false ] || continue
		if [ -n "$fb" ]; then [ "$br" = "$fb" ] || continue; else [[ $br == node/$id-* ]] || continue; fi
		t=$(date -d "$t" +%s 2>/dev/null) || continue
		[ "$t" -ge "$start" ] && { prn=$n why=closed; return 0; }
	done <"$state/closed-prs.tsv"
	return 1
}

# stop_done <dir> <pid> <saw>: stop a session whose PR is done, wait until its group is gone, say so once, and reap it. A closed PR
# holds the node (FAILED naming the PR, starts 0: deleting FAILED gives it 2 fresh starts).
stop_done() {
	local d=$1 p=$2 saw=$3 id prn why
	id=$(basename "$d")
	pr_done "$id" "$(stat -c %Y "$d/session.pid" 2>/dev/null || echo 0)" || return 1
	if [ "$why" = closed ]; then
		echo "$(date -u +%FT%TZ) PR #$prn was closed without merging; delete this file to start the node again" >"$d/FAILED"
		set_starts "$d" 0
	fi
	# a group that survived SIGKILL is not reaped and no event is written: it stays live, retried next tick
	stop_group "$p" || { note "$saw; session $id (pid $p) survived SIGKILL"; return 1; }
	say "$saw; stopped session $id: its PR #$prn is $why"
	ended "$d" "$saw"
}

# profile_block <unit dir> <old profile> <new profile>: the profile-switch block of the node prompt rendered in <dir>/unattended.md (S19-AC-4).
# start_node leaves it in place (inside the resume section, between @PROFILE-BEGIN@ and @PROFILE-END@) and launch settles it here, once the
# profile is chosen: a session that starts on another profile than the unit's last attempt ran under keeps the line, with @OLDPROFILE@ and
# @NEWPROFILE@ filled in; otherwise the block goes with its markers. Only profile names are written (never text of a profile file). A file with
# no block is left alone (the other prompts have none).
profile_block() {
	local f=$1/unattended.md o=$2 n=$3
	grep -q '^@PROFILE-BEGIN@$' "$f" 2>/dev/null || return 0
	if [[ $o =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && $n =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && $o != "$n" ]]; then
		sed -e '/^@PROFILE-\(BEGIN\|END\)@$/d' -e "s|@OLDPROFILE@|$o|g" -e "s|@NEWPROFILE@|$n|g" <"$f"
	else
		sed '/^@PROFILE-BEGIN@$/,/^@PROFILE-END@$/d' <"$f"
	fi >"$f.tmp" && mv -f "$f.tmp" "$f" || rm -f "$f.tmp"
	return 0
}

# mcheck <file> <profile>: models.py check of a policy file under the profile, with --catalog when the catalog file exists (S32: a version 2
# file is checked against its catalog). Its status is returned; its output is on stdout (the caller keeps or drops it); timeout 10 as the backstop.
mcheck() {
	if [ -e "$HOME/.config/noodlebot/catalog.json" ]; then
		timeout 10 python3 -I "$here/models.py" check "$1" --profile "$2" --catalog "$HOME/.config/noodlebot/catalog.json"
	else
		timeout 10 python3 -I "$here/models.py" check "$1" --profile "$2"
	fi
}
# policy_v2: 0 when the owner's policy file is a version 2 file (models.py's version_2: the number 2), else 1 (also when it cannot be read).
policy_v2() {
	timeout 10 python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if type(d) is dict and type(d.get("version")) is int and d["version"] == 2 else 1)' "$HOME/.config/noodlebot/models.json" 2>/dev/null
}
# route_pool <profile>: 0 when the owner's catalog lists the profile as one of its pools (S32: on_profile, with routed starts and no S19 order).
route_pool() {
	timeout 10 python3 -I "$here/catalog.py" list "$HOME/.config/noodlebot/catalog.json" --json 2>/dev/null |
		timeout 10 python3 -I -c 'import json, sys
sys.exit(0 if any(r.get("pool") == sys.argv[1] for r in json.load(sys.stdin)) else 1)' "$1" 2>/dev/null
}
# route_kind <unit dir>: the kind of a start of the unit for the router (S32): a node folder gives node, or followup when it holds the FOLLOWUP
# marker; a PR folder update; an issue folder triage; an adoption folder adopt; a review folder review (S17). A feedback start passes feedback
# (launch's fifth argument).
route_kind() {
	case $1 in
	"$state"/node/*) if [ -e "$1/FOLLOWUP" ]; then echo followup; else echo node; fi ;;
	"$state"/pr/*) echo update ;;
	"$state"/issue/*) echo triage ;;
	"$state"/adopt/*) echo adopt ;;
	"$state"/review/*) echo review ;;
	*) echo node ;;
	esac
}
# unit_kind <unit dir>: the kind of a unit's selection when it is resumed or moved (S28): feedback when its session.kind says so (a feedback
# session of a node or a PR), else route_kind's.
unit_kind() {
	if [ "$(cat "$1/session.kind" 2>/dev/null)" = feedback ]; then echo feedback; else route_kind "$1"; fi
}
# role_env <unit dir> <kind>: S33: rl becomes the words a role-dispatching session gets: NOODLEBOT_STATE (the unit folder) and NOODLEBOT_ROLES (python3 -I
# <scheduler>/roles.py, the command the role requests run as), for a node, follow-up, update or feedback kind, under route_on and for a unit with a
# route.json (its routed start's pick). Launch and both resumes set it; the caller declares rl local. Otherwise rl is empty.
role_env() {
	rl=()
	[ "$route_on" = 1 ] && [ -e "$1/route.json" ] || return 0
	case $2 in node | followup | update | feedback) rl=(NOODLEBOT_STATE="$1" NOODLEBOT_FORGE_REPO="$repo" "NOODLEBOT_ROLES=python3 -I $here/roles.py") ;; esac
}
# router_call <router.py arguments>: one router.py call under the loop's runtime root: its stdout in rt_out, its status returned. Its stderr
# lines go to the status log as capacity()'s do (each line once, and again after $quiet_s seconds).
router_call() {
	local rc l now t
	rt_out=$(NOODLEBOT_DATA=$root USAGE_7D_PACE=${USAGE_7D_PACE:-1} timeout 60 python3 -I "$here/router.py" "$@" 2>"$state/router.err")
	rc=$?
	while IFS= read -r l; do
		[ -n "$l" ] || continue
		now=$(date +%s)
		t=${cap_said_t[$l]:-}
		if [ -z "$t" ] || [ $((now - t)) -ge "$quiet_s" ]; then say "${saw:+$saw; }$l"; cap_said_t[$l]=$now; fi
	done <"$state/router.err"
	return $rc
}
# route_rung <unit dir> <role>: the rung a start of the unit asks for (S32, router.py start's): its failed starts plus one, capped at the role's
# ladder length when the owner's file can be read (not capped when it cannot).
route_rung() {
	local s k n
	s=$(starts_of "$1"); if [[ $s =~ ^[0-9]+$ ]]; then k=$((s + 1)); else k=1; fi
	n=$(timeout 10 python3 -I -c 'import json, sys
print(len(json.load(open(sys.argv[1]))[sys.argv[2]]["ladder"]))' "$HOME/.config/noodlebot/models.json" "$2" 2>/dev/null) || n=''
	if [[ $n =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$k" -gt "$n" ]; then k=$n; fi
	echo "$k"
}
# route_start <unit dir> <role> <kind> [<priority>]: S32: the router's pick for a start of the unit (router.py start; its claim is keyed by the unit
# dir, as cap_sel's). A pick: <dir>/route.json is the pick (a temporary file renamed over it) and <dir>/profile its pool; lprof is the pool and
# lnote the started line's "model <name> (<id>) on pool <pool>"; returns 0. No model can take it (exit 1): nothing is claimed or started, and one
# status line says why, once per change of its text: "<unit>: not started, no model can take it: role <role>, rung <k>: <model> <reason>; ...".
# S17: a review start (kind review) asks the router for a read-only-capable OAuth pool (--read-only).
# Any other failure (exit 2, a timeout, a pick that cannot be recorded, whose claim is then given back) is one line per change too; returns 1.
route_start() {
	local dir=$1 role=$2 kind=$3 pri=${4:-} u rc name pool model effort text k l
	local -a rl=() ua=() pa=() ro=()
	u=${dir#"$state"/}
	if [[ $u =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then ua=(--unit "$u"); fi
	if [ -n "$pri" ]; then pa=(--priority); fi
	[ "$kind" != review ] || ro=(--read-only)   # S17: a review session starts read-only
	rc=0
	router_call start --state "$dir" --role "$role" --kind "$kind" "${ro[@]}" "${pa[@]}" "${ua[@]}" || rc=$?
	case $rc in
	0)
		IFS=$'\t' read -r name pool model effort <<<"$(python3 -I -c 'import json, sys
r = json.loads(sys.argv[1])
print("\t".join(str(r[k]) for k in ("name", "pool", "model", "effort")))' "$rt_out" 2>/dev/null)"
		if [ -z "$name" ] || [ -z "$pool" ] || [ -z "$model" ] || [ -z "$effort" ]; then
			# router.py start took the claim on the pick's pool: that pool is read as well as the text allows (its "pool" key) and the claim is
			# released there; with no pool readable the claim is left to expire (a pending claim counts for SCHED_START_GAP seconds only)
			[ -n "$pool" ] || pool=$(printf '%s\n' "$rt_out" | sed -n 's/.*"pool" *: *"\([A-Za-z0-9][A-Za-z0-9._-]*\)".*/\1/p' | head -n 1)
			[ -z "$pool" ] || cap_release "$dir" "$pool"
			say "${saw:+$saw; }$(task_name "$dir"): not started: the router's pick is not readable"; return 1
		fi
		if ! { printf '%s\n' "$rt_out" >"$dir/route.json.tmp" && mv -f "$dir/route.json.tmp" "$dir/route.json" && printf '%s\n' "$pool" >"$dir/profile"; } 2>/dev/null; then
			rm -f "$dir/route.json.tmp" "$dir/route.json"; cap_release "$dir" "$pool"
			say "${saw:+$saw; }$(task_name "$dir"): not started: the route cannot be recorded in its folder"; return 1
		fi
		lprof=$pool lnote="model $name ($model) on pool $pool"
		unset "route_said[$dir]" "route_said[$dir|err]"
		return 0 ;;
	1)
		k=$(route_rung "$dir" "$role")
		mapfile -t rl <<<"$rt_out"
		text=''
		for l in "${rl[@]:1}"; do text+=${text:+; }$l; done
		[ -n "$text" ] || text="no model of the catalog has the rung's tier and effort"
		text="role $role, rung $k: $text"
		if [ "${route_said[$dir]:-}" != "$text" ]; then
			route_said[$dir]=$text; say "${saw:+$saw; }$(task_name "$dir"): not started, no model can take it: $text"
		fi
		return 1 ;;
	*)
		if [ "${route_said[$dir|err]:-}" != "$rc" ]; then
			route_said[$dir|err]=$rc; say "${saw:+$saw; }$(task_name "$dir"): not started: router.py could not pick a model (exit $rc)"
		fi
		return 1 ;;
	esac
}
# route_refused <unit dir> <saw> <rc>: S32: the session of the route in <dir> ended on its model's refusal (ended_body asked). router.py refused
# holds that model for its pool's COOLDOWN and writes the refusal at the route's rung; the start is given back (not_counted), the end is recorded as
# stopped with no FAILED, and one status line names the unit, the model and the pool. Returns 1 and changes nothing when the hold is not recorded:
# the end is then a failed start, as before.
route_refused() {
	local d=$1 saw=$2 rc=$3 nm pl
	IFS=$'\t' read -r nm pl <<<"$(python3 -I -c 'import json, sys
r = json.load(open(sys.argv[1]))
print("\t".join((str(r["name"]), str(r["pool"]))))' "$d/route.json" 2>/dev/null)"
	[ -n "$nm" ] && [ -n "$pl" ] || return 1
	router_call refused --state "$d" --catalog "$HOME/.config/noodlebot/catalog.json" >/dev/null || return 1
	not_counted "$d"
	record_stop "$d" "$rc"
	say "$saw; $(task_name "$d"): model $nm on pool $pl refused: start not counted; its next start takes another model of its rung"
}
# refusal_end <dir>: the session of the route in <dir> ended on its model's refusal (S32): the last result of its last attempt holds the provider's
# refusal phrase (hev refusal reads the result's text, never a tool's result or the assistant's text), and the session left no FAILED, QUESTION.md
# or WAITING-PR. The grep is a first look only: the events run is made for the sessions whose logs hold the phrase.
refusal_end() {
	if [ -e "$1/FAILED" ] || [ -e "$1/QUESTION.md" ] || [ -e "$1/WAITING-PR" ]; then return 1; fi
	grep -qF 'issue with the selected model' "$1/session.jsonl" "$1/events.jsonl" 2>/dev/null || return 1
	hev refusal "$1"
}
# launch <worktree> <dir> <prompt> <role>: start a session in the background; sets pid and node (the
# prompt's last word: a node ID or an issue number). S23: <role> is the session's model role (orchestrator or triage); with the
# policy file it is recorded in <dir>/model.role for a resume and handed to run-session.sh, without the file it is not.
# With profiles (T06) the unit first claims a profile from capacity.py (a priority
# selection while the throttle holds: a released or no-throttle start), sets lprof to it and runs under it; with none eligible nothing
# starts, the reasons are said once per streak, and launch returns 1 (the callers fail the start like any other). Once the session is
# launched it returns 0: a start count that cannot be written does not undo the start. S7: with profiles, a role and the policy file, the
# claimed profile is checked against the owner's file before the start is counted; a file not valid under it releases the claim, removes the
# profile record and returns 1 the same way (pol_held says one line per change), so no start is used and no FAILED is written.
# S32: with route_on the claim is the router's pick instead (route_start: route.json, the profile, lprof and lnote), the kind is the unit
# folder's (route_kind) or <kind> when given (launch <wt> <dir> <prompt> <role> <kind>: a feedback start passes feedback), and the S7 check and
# the give-back are the same. Without route_on the start is as above, with no route.json.
launch() {
	local mrole=${4:-} oldprof pri=${launch_priority:-} rk='' rl=() replacement=''
	local outfd='' errfd='' job=() gate=''
	lprof='' lnote=''
	# Scope the candidate to this selection, including the router's calls to capacity.py.
	# The loop holds the replacement claim until the staged PID becomes session.pid.
	if [ -n "${6:-}" ]; then
		nt_pending=$2/session.pid.$BASHPID
		[ -x "$here/run-session.sh" ] && command -v setsid >/dev/null && rm -f "$nt_pending" && : >"$nt_pending" ||
			{ say "could not stage session launch for ${2##*/}"; return 1; }
		replacement="$BASHPID $nt_pid $6"
	fi
	oldprof=$(tail -n 1 "$2/profiles" 2>/dev/null | awk '{ print $2 }')   # S19-AC-4: the profile of the unit's last attempt, read before $2/profile is written
	rm -f "$2/route.json"   # S32: a start never keeps the route of an earlier one; a routed start writes its own (route_start) below
	if [ "$route_on" = 1 ]; then
		rk=${5:-$(route_kind "$2")}   # S33: the kind says whether the session names its role requests (below)
		NOODLEBOT_REPLACE="$replacement" route_start "$2" "$mrole" "$rk" "$pri" || return 1
	elif [ -n "$cap_order" ]; then
		NOODLEBOT_REPLACE="$replacement" cap_kind=${5:-$(route_kind "$2")} cap_sel "$2" $pri || {
			unset "pol_unit_said[$2]"   # S7: no claim is made, so the next held check says its line again
			[ "${cap_said[$2]:-}" = "$cap_why" ] || { cap_said[$2]=$cap_why; say "${saw:+$saw; }$(task_name "$2"): not started, no profile can take it: $cap_why"; }
			return 1
		}
		unset "cap_said[$2]"
		lprof=$cap_prof lnote="profile $lprof"
		printf '%s\n' "$lprof" >"$2/profile" || {
			say "could not record session profile for $(task_name "$2")"; cap_release "$2" "$lprof"; return 1
		}
	fi
	if [ -n "$lprof" ]; then
		# S7 (S23-AC-7, T06-AC-14): the owner's policy file under the profile just claimed, before the start is counted (run-session.sh checks its own
		# copy under the same profile when the session starts). A file not valid under it releases the claim, removes the profile record and starts
		# nothing: the unit waits with no start used and no FAILED, and one line names the profile and the role's tier. S32: a routed start is
		# given back the same way (its route.json goes too), and the file is checked with the catalog
		if [ -n "$mrole" ] && [ -e "$HOME/.config/noodlebot/models.json" ] && ! mcheck "$HOME/.config/noodlebot/models.json" "$lprof" >/dev/null 2>&1; then
			rm -f "$2/profile" "$2/route.json"; cap_release "$2" "$lprof"
			pol_held "$2" "$lprof" "$mrole" "${saw:+$saw; }$(task_name "$2"): not started"; lprof='' lnote=''
			return 1
		fi
		unset "pol_unit_said[$2]"
	fi
	[ -e "$HOME/.config/noodlebot/models.json" ] || mrole=
	# 9>&-: the session must not hold the loop's lock.
	# S33: a role-dispatching session of a routed start names its unit folder and the run's roles.py (role_env; rk is set only under route_on)
	role_env "$2" "$rk"
	# S17: a review session (state/review/<N>) starts read-only
	local -a ro=()
	case $2 in "$state"/review/*) ro=(SCHED_READ_ONLY=1) ;; esac
	job=(env ${lprof:+SCHED_PROFILE=$lprof} "${ro[@]}" "${rl[@]}" SCHED_UNITS=$units SCHED_MODEL_ROLE=$mrole NOODLEBOT_VERSION=$version setsid "$here/run-session.sh" "$1" "$2" "$3")
	# Prepare the log before displacing a session or taking its machine turn.
	# A replacement publishes its PID in nt_slot before replacing the old evidence.
	if ! fresh_log "$2" stage || { [ -n "$replacement" ] && ! nt_slot "${2##*/}" "$6" "$7"; } ||
		! fresh_log "$2" publish; then
		if [ -n "$gate" ]; then exec {gate}>&-; wait "$pid" 2>/dev/null; fi
		[ -z "$outfd" ] || exec {outfd}>&-
		[ -z "$errfd" ] || exec {errfd}>&-
		rm -f "$2/session.jsonl.tmp" "$2/session.stderr.tmp" 2>/dev/null
		if [ -n "$lprof" ]; then rm -f "$2/profile" "$2/route.json"; cap_release "$2" "$lprof"; fi
		return 1
	fi
	profile_block "$2" "$oldprof" "$lprof"   # S19-AC-4: the node prompt's profile-switch block: kept for a switch of profile only
	rm -f "$2/session.rc" "$2/session.unit" "$2/resumed" "$2/resume.starts" "$2/resume.pool" "$2/resume.size" "$2/force-limit" "$2/session.kind" "$2/claim.starts" "$2/model.role"
	[ -z "$mrole" ] || echo "$mrole" >"$2/model.role"
	# with a claim (T06): the starts of the unit's earlier sessions that its log still holds (a backend may keep their events; a fresh start
	# of Claude Code's clears them), counted once the raw log is emptied as the start below empties it, so that its end settles this
	# session's attempts only (cap_end)
	[ -z "$lprof" ] || hev starts "$2" >"$2/claim.starts" 2>/dev/null
	quota_context_record "$2" "$lprof"
	if [ -n "$replacement" ]; then
		# Only the loop can commit the launch. Closing the pipe without a word aborts it.
		if ! (echo start >&"$gate"); then
			exec {gate}>&- {outfd}>&- {errfd}>&-
			rm -f "$2/session.pid"
			say "could not start session for ${2##*/}"
			if [ -n "$lprof" ]; then rm -f "$2/profile" "$2/route.json"; cap_release "$2" "$lprof"; fi
			return 1
		fi
		exec {gate}>&-
	else
		"${job[@]}" </dev/null 9>&- >&"$outfd" 2>&"$errfd" {outfd}>&- {errfd}>&- &
		pid=$!
		echo "$pid" >"$2/session.pid"
	fi
	exec {outfd}>&- {errfd}>&-
	node=${3##* }
	set_starts "$2" $(($(starts_of "$2") + 1))
	return 0
}
# S33: role requests (roles/<n> of a unit's state folder, written by roles.py start). role_tick serves them at each tick: a request of a live
# unit with no route yet is picked and started (role_serve), and a request whose role session is gone is ended (role_end). Neither takes a
# start, a queue turn or a SCHED_MAX slot, and neither touches the unit's own session.
# role_live <request dir>: 0 while the request's role session runs (its session.pid names a live run-session.sh whose command line has the
# request folder as one of its words: role_serve starts it with that folder as its second argument, so a reused pid of another session is never signalled).
role_live() {
	local p c
	p=$(cat "$1/session.pid" 2>/dev/null) && [[ $p =~ ^[0-9]+$ ]] && [ "$p" -gt 1 ] && kill -0 "$p" 2>/dev/null || return 1
	c=$(tr '\0' '\n' 2>/dev/null <"/proc/$p/cmdline") || return 1
	grep -q 'run-session\.sh' <<<"$c" && grep -qxF -- "$1" <<<"$c"
}
# role_names <file> <path>...: 0 when an entry of <file> (a process's NUL-separated command line or environment) holds one of the paths as a whole path (S36
# rework R3): the entry, or what follows its first `=` (VAR=path), is the path or lies under it (path/...). A sibling such as <path>-spec or <path>0, or a
# folder whose name extends the request's (roles/12 for roles/1), is another path.
role_names() {
	local f=$1 e v p
	shift
	while IFS= read -r -d '' e || [ -n "$e" ]; do
		v=${e#*=}
		for p; do
			case $e in "$p" | "$p"/*) return 0 ;; esac
			case $v in "$p" | "$p"/*) return 0 ;; esac
		done
	done 2>/dev/null <"$f"
	return 1
}
# role_group_own <pid> <request dir> <worktree>: 0 while the process group <pid> is the request's own (S36 rework R1, R3): the group a run-session.sh that is
# gone left. Its leader is gone or a zombie (the kernel never reuses a pid while it is a live process's group id, so a live process with that pid is a
# stale or reused session.pid, never the leader), and one of its members (a process whose pgrp field in /proc/<n>/stat is <pid>) holds the request folder
# or the worktree as a whole path (role_names) in its command line or its environment, or runs in one of them. The harness and the role call of run-session.sh
# do (the harness's arguments name both, and the role call runs in the worktree). A group that a stale session.pid names (a reused pid, a pid from before a
# reboot) has a live leader, or names neither, so it is never signalled, as role_live never signals a reused pid.
role_group_own() {
	local p=$1 q=$2 wt=$3 s st id f cwd wtp
	[ -n "$q" ] && [ -n "$wt" ] || return 1
	{ read -r st <"/proc/$p/stat"; } 2>/dev/null && { set -- ${st##*) }; [ "${1:-Z}" = Z ] || return 1; }   # a live leader: not run-session.sh's group
	wtp=$(cd "$wt" 2>/dev/null && pwd -P) || wtp=$wt
	for s in /proc/[0-9]*/stat; do
		{ read -r st <"$s"; } 2>/dev/null || continue
		set -- ${st##*) }   # the fields after the command name: the state, the parent, then the process group
		[ "${3:-}" = "$p" ] || continue
		id=${s#/proc/}; id=${id%/stat}
		for f in cmdline environ; do
			role_names "/proc/$id/$f" "$q" "$wt" && return 0
		done
		cwd=$(readlink "/proc/$id/cwd" 2>/dev/null)
		case $cwd in "$q" | "$q"/* | "$wt" | "$wt"/* | "$wtp" | "$wtp"/*) return 0 ;; esac
	done
	return 1
}
# role_put <file> <line>: the file becomes the line, by a temporary file renamed over it (roles.py reads the file's first line)
role_put() { printf '%s\n' "$2" >"$1.tmp" && mv -f "$1.tmp" "$1"; }
# S60: one durable owner per physical worktree. The symlink's target is the request folder; ln creates the claim atomically,
# and the canonical-path hash makes linked or symlinked spellings of the same worktree share it. The claim stays through
# route retries and fallback cleanup, and is removed only after a terminal result.
role_worktree_path() {
	local real
	if real=$(cd "$1" 2>/dev/null && pwd -P); then printf '%s\n' "$real"; else printf '%s\n' "$1"; fi
}
# role_lock_path <canonical worktree>: sets role_lock, the tree's marker. No command substitution around it: it keeps the hash.
role_lock_path() {
	local key
	declare -gA role_locks
	role_lock=${role_locks[$1]:-}
	[ -z "$role_lock" ] || return 0
	key=$(printf '%s' "$1" | sha256sum) || return 1
	key=${key%% *}
	[ -n "$key" ] || return 1
	role_lock=$state/role-worktrees/$key
	role_locks[$1]=$role_lock
}
role_lock_release() {
	local owner
	role_lock_path "$2" || return 0
	[ -L "$role_lock" ] || return 0
	owner=$(readlink "$role_lock" 2>/dev/null) || return 0
	[ "$owner" != "$1" ] || rm -f "$role_lock"
}
# role_lock_held <request dir> <canonical worktree>: 0 while another unfinished request owns the tree. A read only, so that a
# queued contender costs a tick no parsing of its request.
role_lock_held() {
	local owner
	[ -d "$2" ] && role_lock_path "$2" && [ -L "$role_lock" ] || return 1
	owner=$(readlink "$role_lock" 2>/dev/null) && [ "$owner" != "$1" ] && [ -e "$owner/request.json" ] && [ ! -e "$owner/result.json" ]
}
# role_in_turn <request dir>: 0 once the request started, or has an outcome to hand off. Only such a request keeps its tree's marker
# from one tick to the next.
role_in_turn() { [ -e "$1/route.json" ] || [ -e "$1/session.pid" ] || [ -e "$1/snapshot" ] || [ -e "$1/handoff.json" ]; }
# role_lock_acquire <request dir> <canonical worktree>: 0 when the request owns the tree, 1 when another one does, 2 when the tree or its
# marker cannot be reached. The marker of a request that is gone, done or not in its turn (a loop that died during its pick) is taken over:
# a pending handoff holds back every request that is not in its turn, so waiting for that one would never end.
role_lock_acquire() {
	local q=$1 lock owner
	[ -d "$2" ] && role_lock_path "$2" || return 2
	lock=$role_lock
	[ -d "${lock%/*}" ] || mkdir -p "${lock%/*}" || return 2
	if ln -sT "$q" "$lock" 2>/dev/null; then return 0; fi
	owner=$(readlink "$lock" 2>/dev/null) || return 1
	[ "$owner" = "$q" ] && return 0
	if [ ! -e "$owner/request.json" ] || [ -e "$owner/result.json" ] || ! role_in_turn "$owner"; then
		[ "$(readlink "$lock" 2>/dev/null)" = "$owner" ] && rm -f "$lock"
		ln -sT "$q" "$lock" 2>/dev/null && return 0
	fi
	return 1
}
# role_wait <request dir> <unit name> <id> <reason>: the request waits for the reason: its status says "waiting: <reason>" and one status line
# says "role request <id>: not started, <reason>" per change of the reason (role_said keeps the one said last; unset when the request starts).
# A fifth argument replaces "not started". A status that could not be written is written at a later tick, with no second line.
role_wait() {
	local now=''
	{ read -r now <"$1/status"; } 2>/dev/null
	[ "$now" = "waiting: $4" ] || role_put "$1/status" "waiting: $4"
	[ "${role_said[$1]:-}" = "$4" ] && return 0
	role_said[$1]=$4
	say "${saw:+$saw; }$2: role request $3: ${5:-not started}, $4"
}
# role_unit_tree <unit dir>: sets role_wt to the unit's worktree path.
role_unit_tree() {
	local kind=${1%/*}
	case $kind in */node) role_wt=$wtroot/${1##*/} ;; *) role_wt=$wtroot/${kind##*/}-${1##*/} ;; esac
}
# role_turns: S60: sets role_turn to the requests in their turn that have no result; 1 when there is none. They are read from their folders at each
# call: a restarted loop ends sessions and cleans up before its first role_tick. What is left of such a request (its session, a restore, a publication)
# writes its worktree and may move its branch.
role_turns() {
	local rf q
	role_turn=()
	for rf in "$state"/node/*/roles/*/request.json "$state"/pr/*/roles/*/request.json; do
		q=${rf%/request.json}
		[ -e "$rf" ] && [ ! -e "$q/result.json" ] && role_in_turn "$q" && role_turn+=("$q")
	done
	[ "${#role_turn[@]}" -gt 0 ]
}
# role_tree_owner <worktree>: 0, with role_own set to it, when a request of role_turn owns the worktree: it is the worktree of the request's unit, by
# any path (-ef follows links), or its marker names the request (the unit's own path may have changed since).
role_tree_owner() {
	local q own=''
	[ -n "$1" ] || return 1
	role_lock_path "$(role_worktree_path "$1")" && own=$(readlink "$role_lock" 2>/dev/null)
	for q in "${role_turn[@]}"; do
		role_unit_tree "${q%/roles/*}"
		[ "$q" = "$own" ] || [ "$role_wt" = "$1" ] || [ "$role_wt" -ef "$1" ] || continue
		role_own=$q
		return 0
	done
	return 1
}
# role_branch_owner <ref>: 0, with role_own set to it, when the snapshot of a request of role_turn names the branch (refs/heads/...), or its worktree has
# the branch checked out and the snapshot is still to come. A record that is not JSON names none: the restore reads the same record before it moves
# anything. A reader that fails shows no branch free.
role_branch_owner() {
	local q
	local -a snaps=()
	for q in "${role_turn[@]}"; do
		if [ -e "$q/snapshot/record.json" ]; then snaps+=("$q"); continue; fi
		role_unit_tree "${q%/roles/*}"
		[ "$(git -C "$role_wt" symbolic-ref -q HEAD 2>/dev/null)" != "$1" ] || { role_own=$q; return 0; }
	done
	[ "${#snaps[@]}" -gt 0 ] || return 1
	role_own=$(timeout 10 python3 -I -B -c 'import json, sys
for q in sys.argv[2:]:
    try:
        with open(q + "/snapshot/record.json", encoding="ascii") as f:
            rec = json.load(f)
    except ValueError:
        continue
    if isinstance(rec, dict) and rec.get("branch") == sys.argv[1]:
        print(q)
        break' "$1" "${snaps[@]}" 2>/dev/null) || role_own=${snaps[0]}
	[ -n "$role_own" ]
}
# role_own_say <key> <text>: one status line per key and request role_own: <text> is not free.
role_own_say() {
	[ "${role_said[$1]:-}" = "$role_own" ] || say "$2 is not free, role request ${role_own##*/} of $(task_name "${role_own%/roles/*}") is not finished there"
	role_said[$1]=$role_own
}
# role_unit_free <unit dir> <saw> [<worktree>]: S60: 1, with one status line per request, while a request owns the unit's worktree, or <worktree>
# (where a session of the unit ran). Until then free_branch does not take the branch checked out there, and an end or a cleanup leaves the worktree and
# its evidence in place.
role_unit_free() {
	local wt
	if role_turns; then
		role_unit_tree "$1"
		for wt in "$role_wt" "${3:-}"; do
			role_tree_owner "$wt" || continue
			role_own_say "$1" "$2; $(task_name "$1"): its worktree"
			return 1
		done
	fi
	unset "role_said[$1]"
}
# role_branch_held <branch> <saw>: S60: 0, with one status line per request, while a request owns the branch: nothing else takes it, moves it or puts a
# session on it, since the restore would drop that session's commits.
role_branch_held() {
	if role_turns && role_branch_owner "refs/heads/$1"; then
		role_own_say "refs/heads/$1" "$2; branch $1"
		return 0
	fi
	role_said[refs/heads/$1]=''   # no unset: it would evaluate the branch's name as a subscript
	return 1
}
# role_start_held <unit dir> <saw> [<worktree>]: S60: 0 while no session of the unit may start or resume: a request owns its worktree
# (role_unit_free), or the branch checked out there.
role_start_held() {
	local wt ref
	role_unit_free "$@" || return 0
	[ "${#role_turn[@]}" -gt 0 ] || return 1
	role_unit_tree "$1"
	for wt in "$role_wt" "${3:-}"; do
		[ -n "$wt" ] && ref=$(git -C "$wt" symbolic-ref -q HEAD 2>/dev/null) || continue
		role_branch_held "${ref#refs/heads/}" "$2; $(task_name "$1")" && return 0
	done
	return 1
}
# role_unlinked: S60: 0 while a request owns a worktree whose .git file is missing (its role removed it). `git worktree prune` would then drop the HEAD and
# index of that worktree, which its restore needs.
role_unlinked() {
	local q
	role_turns || return 1
	for q in "${role_turn[@]}"; do
		role_unit_tree "${q%/roles/*}"
		[ -d "$role_wt" ] && [ ! -e "$role_wt/.git" ] && return 0
	done
	return 1
}
# role_prune <worktree>: git forgets the worktree, which is gone, with every other one that is gone (only that one under role_unlinked).
role_prune() {
	if role_unlinked; then git -C "$clone" worktree remove --force "$1"; else git -C "$clone" worktree prune; fi
}
# held_models: the models router.py holds (state/model-holds.json: a hold that has not ended), one name a line. router.py pick does not exclude them
# (router.py start does, for a unit's start): a role request's pick excludes them as well (role_serve).
held_models() {
	timeout 10 python3 -I -c 'import json, sys, time
try:
    v = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    sys.exit(0)
for k, h in (v.items() if isinstance(v, dict) else []):
    if isinstance(h, dict) and isinstance(h.get("until"), (int, float)) and h["until"] > time.time():
        print(k)' "$root/state/model-holds.json" 2>/dev/null
}
# role_serve <request dir> <unit dir> <unit KIND/ID> <worktree>: the router's pick for the request and its start (S33). router.py pick takes its claim
# under its --unit, the unit's ID, which is no folder: that claim is released and the pool is claimed again under the request folder, the role
# session's own key (capacity.py counts it while its session.pid runs). A pick is route.json and profile (its pool), and run-session.sh starts the
# role session in the unit's worktree with SCHED_PROFILE only: no SCHED_MODEL_ROLE, so no policy copy (the backend takes the model from route.json
# and the agent from request.json). The pick reads the unit's policy copy when the unit has an entry of that name, and excludes the models the request was
# refused on at its rung (its refused file, "<rung> <name>" lines, which router.py refused writes at a sideways restart) and the models held by a refusal
# (held_models).
# S61: before the pick, the request's rung is checked against the ladder of that same policy (roles.py check, one python run): exit 3 (no such rung) and
# exit 4 (the policy is unavailable) wait with the check's line and nothing else (no pick, claim or route; the request folder is left as written); any
# other exit goes on to the pick. The unit's entry is the policy whatever its kind: a folder, a FIFO or a dangling symlink is unavailable (exit 4), and the
# owner's policy is read only when the unit has no entry. Neither the check nor the pick blocks on such an entry: the check stats a file before it opens
# it, and the pick refuses a FIFO or device before it opens it and cannot open a folder or a dangling link (models.read_policy: exit 2, "the router could
# not pick"), so a check that does not finish (a timeout, a crash) launches nothing from it either.
# Returns 0 when the session started.
role_serve() {
	local q=$1 d=$2 u=$3 wt=$4 n role rung guard pol rr nm rc=0 ck=0 ckt name pool model effort l text ref billed
	local -a pa=() ex=() rl=()
	# S60: a first role session does not start on a branch that another request's snapshot names (a restart keeps its own snapshot)
	if [ ! -e "$q/snapshot" ] && role_turns && ref=$(git -C "$wt" symbolic-ref -q HEAD 2>/dev/null) && role_branch_owner "$ref"; then
		role_wait "$q" "$(task_name "$d")" "${q##*/}" 'another role request owns its branch'
		return 1
	fi
	IFS=$'\t' read -r n role rung guard <<<"$(python3 -I -c 'import json, sys
r = json.load(open(sys.argv[1]))
print("\t".join(str(r[k]) for k in ("id", "role", "rung", "guard")))' "$q/request.json" 2>/dev/null)"
	[ -n "$role" ] && [[ $rung =~ ^[0-9]+$ ]] && [ "$rung" -ge 1 ] && [[ $guard =~ ^(tester|implementer|reviewer)$ ]] ||
		{ role_wait "$q" "$(task_name "$d")" "${n:-${q##*/}}" "its request.json is unreadable or has no valid role, rung and guard role"; return 1; }
	# S61: the unit's entry is the policy when there is one, of any kind: -e, or -L for a dangling symlink (-e follows a link). A folder, a FIFO or a
	# dangling symlink there is unavailable (the check exits 4); the owner's policy is read only when the unit has no entry at all.
	pol=$d/models.json; [ -e "$pol" ] || [ -L "$pol" ] || pol=$HOME/.config/noodlebot/models.json
	# S61: the rung against the ladder of that policy: roles.py check exits 0 when the rung exists, 3 when it does not, 4 when the policy is unavailable.
	# 3 and 4 wait with the check's line; any other exit (also a check that does not run) goes on to the pick, which refuses a FIFO or device before it opens
	# it and cannot open a folder or a dangling link, so such an entry blocks nothing and launches nothing (the pick exits 2: the router's reason waits).
	ck=0; ckt=$(timeout 10 python3 -I "$here/roles.py" check --role "$role" --rung "$rung" --policy "$pol" 2>/dev/null) || ck=$?
	case $ck in 3 | 4) role_wait "$q" "$(task_name "$d")" "$n" "$ckt"; return 1 ;; esac
	[ -z "$cap_order" ] || [ "$implicit_codex" = 1 ] || pa=(--pools "$cap_order")
	{ while read -r rr nm; do [ "$rr" = $((rung - 1)) ] && ex+=(--exclude-model "$nm"); done <"$q/refused"; } 2>/dev/null
	while IFS= read -r nm; do [ -n "$nm" ] && ex+=(--exclude-model "$nm"); done < <(held_models)   # S33-AC-5: the models held by a refusal
	router_call pick --policy "$pol" --catalog "$HOME/.config/noodlebot/catalog.json" --role "$role" --rung $((rung - 1)) \
		--needs role_sessions --needs "role_session:$guard" --unit "$u" "${pa[@]}" "${ex[@]}" || rc=$?
	case $rc in
	0) ;;
	1)
		text=''
		mapfile -t rl <<<"$rt_out"
		for l in "${rl[@]:1}"; do text+=${text:+; }$l; done
		[ -n "$text" ] || text="no catalog model qualifies (its tier and effort, a harness with role_sessions, a pool with capacity)"
		role_wait "$q" "$(task_name "$d")" "$n" "no model can take it: role $role, rung $rung: $text"
		return 1 ;;
	*)
		role_wait "$q" "$(task_name "$d")" "$n" "the router could not pick (exit $rc)"
		return 1 ;;
	esac
	IFS=$'\t' read -r name pool model effort <<<"$(python3 -I -c 'import json, sys
r = json.loads(sys.argv[1])
print("\t".join(str(r[k]) for k in ("name", "pool", "model", "effort")))' "$rt_out" 2>/dev/null)"
	if [ -z "$name" ] || [ -z "$pool" ] || [ -z "$model" ] || [ -z "$effort" ]; then
		[ -z "$pool" ] || cap_release "$u" "$pool"
		role_wait "$q" "$(task_name "$d")" "$n" "the router's pick is not readable"
		return 1
	fi
	cap_release "$u" "$pool"   # the pick's claim, under the unit's ID, is given up here: the pool is claimed under the request below
	if ! cap_sel_in "$pool" "$q" || [ "$cap_prof" != "$pool" ]; then
		role_wait "$q" "$(task_name "$d")" "$n" "pool $pool refuses the claim: ${cap_why:-no profile}"
		return 1
	fi
	role_close "$q"   # before the next route and its fresh log replace what an earlier launch left
	# C07: the picked catalog entry's own words are the launch's billing basis: "subscription" is recorded, anything else (a price, an entry that is
	# not found or cannot be read) leaves the basis unknown. It is evidence only: no price, claim or limit reads it.
	billed=$(timeout 10 python3 -I -c 'import json, sys
r = json.loads(sys.argv[1])
found = [m for m in json.load(open(sys.argv[2], encoding="utf-8"))["models"] if m["name"] == r["name"]]
if len(found) == 1 and all(found[0][k] == r[k] for k in ("pool", "model")) and found[0]["cost"] == "subscription":
    print(json.dumps(dict(r, billing={"basis": "subscription"})))' "$rt_out" "$HOME/.config/noodlebot/catalog.json" 2>/dev/null) || billed=''
	if ! { printf '%s\n' "${billed:-$rt_out}" >"$q/route.json.tmp" && mv -f "$q/route.json.tmp" "$q/route.json" && printf '%s\n' "$pool" >"$q/profile"; } 2>/dev/null; then
		rm -f "$q/route.json.tmp" "$q/route.json"; cap_release "$q" "$pool"
		role_wait "$q" "$(task_name "$d")" "$n" "the route cannot be recorded in its folder"
		return 1
	fi
	unset "role_said[$q]"
	if ! fresh_log "$q"; then
		rm -f "$q/route.json" "$q/profile"; cap_release "$q" "$pool"; return 1
	fi
	local launch_note prompt
	prompt=$(cat "$q/prompt.md" 2>/dev/null)
	# C07: a missing or non-executable run-session.sh, or a prompt too long for one argument, is never entered, so it is no start; the spawn below
	# fails the same way, into session.stderr
	if [ -f "$here/run-session.sh" ] && [ -x "$here/run-session.sh" ] && env true "$prompt" >/dev/null 2>&1; then
		launch_note=$(python3 -I "$here/role_runs.py" launch "$q" --repo "${repo:-}" --unit-kind "${u%%/*}" --unit-key "${u#*/}" 2>&1) ||
			say "${saw:+$saw; }$(task_name "$d"): role request $n: launch evidence could not be recorded${launch_note:+ ($launch_note)}"
	fi
	rm -f "$q/session.rc"
	role_put "$q/status" running
	quota_context_record "$q" "$pool"
	env SCHED_ROLE_LOOP_HANDOFF=1 SCHED_PROFILE=$pool SCHED_MODEL_ROLE= SCHED_UNITS=$units NOODLEBOT_VERSION=$version setsid "$here/run-session.sh" "$wt" "$q" "$prompt" </dev/null 9>&- >>"$q/session.jsonl" 2>"$q/session.stderr" &
	echo "$!" >"$q/session.pid"
	say "${saw:+$saw; }$(task_name "$d"): role session of role request $n (role $role, rung $rung) started as $name ($model) on pool $pool"
	return 0
}
# role_finish <request dir> <outcome> <route outcome> [<reason>]: the request's files, each written to a temporary file that is renamed over it: report.md (the
# last result's text, when there is one, and only when an outcome is given); routes.json (when a route outcome is given: the route.json the request ran
# on, with that outcome, is appended to its routes); result.json (when an outcome is given, with the routes, renamed last). Returns 1 when a file
# cannot be written: a failed write renames nothing, so a retry adds no route. A reason (S36-AC-5: `role violation: <reason>`) makes it a violation's
# end: no report is written, report.md is removed (the result's report is the empty string) and result.json has the reason as its "reason".
role_finish() {
	local q=$1 rep='' t
	if [ -n "${4:-}" ]; then
		rm -f "$q/report.md" || return 1
	elif [ -n "$2" ]; then
		t=$(hev report "$q" 2>/dev/null) || t=''
		if [ -n "$t" ]; then
			printf '%s\n' "$t" >"$q/report.md.tmp" && mv -fT "$q/report.md.tmp" "$q/report.md" || return 1
			rep=$q/report.md
		fi
	fi
	python3 -I -c 'import json, os, sys
q, outcome, ro, rep, why = sys.argv[1:6]
def load(name, default):
    try:
        with open(os.path.join(q, name), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default
routes = load("routes.json", [])
if not isinstance(routes, list):
    routes = []
files = []
if ro:
    r = load("route.json", {})
    if not isinstance(r, dict):
        r = {}
    route = {k: str(r.get(k, "")) for k in ("name", "pool", "model", "effort")}
    if r.get("launch_id"):
        route["launch_id"] = str(r["launch_id"])
    route["outcome"] = ro
    # A terminal retry can find routes.json already replaced while result.json is still missing.
    if not outcome or not routes or routes[-1] != route:
        routes.append(route)
        files.append(("routes.json", routes))
if outcome:
    result = {"outcome": outcome, "report": rep, "routes": routes}
    if why:
        result["reason"] = why
    files.append(("result.json", result))
tmps = []
try:
    for name, value in files:   # each goes to a temporary file first: a failed write renames nothing, so a retry adds no route
        tmps.append(os.path.join(q, name) + ".%d.tmp" % os.getpid())
        with open(tmps[-1], "w", encoding="utf-8") as f:
            f.write(json.dumps(value) + "\n")
    for (name, _), tmp in zip(files, tmps):   # result.json is renamed last
        os.replace(tmp, os.path.join(q, name))
except OSError:
    for tmp in tmps:
        try:
            os.unlink(tmp)
        except OSError:
            pass
    sys.exit(1)' "$q" "$2" "$3" "$rep" "${4:-}"
}
# role_recheck <request dir> <worktree>: S36-AC-5: the result check of a role session that run-session.sh did not end by itself. Its own check comes before
# session.rc, so a session that was killed with run-session.sh (role_end finds it gone) or stopped with its unit's session (role_stop ends its process group)
# leaves no session.rc and no violation, and its worktree would never be checked or put back. The worktree is judged as run-session.sh judges it: from the
# request's snapshot, by the guard role of request.json (role_check.py check, with the guard of this checkout's plugin). A change the rule forbids, or a
# check that cannot run, is the one line in <request dir>/violation (renamed into place); role_handoff puts the worktree back (role_restore). A violation
# that cannot be recorded returns 1: nothing is restored or handed off, and the next tick checks again. The caller waits until the role session's own
# group is gone. A leftover process that left the session's process group is outside both checks.
# S60: a complete snapshot with route.json or profile shows that the session ran: one that lost its route.json is checked too.
role_recheck() {
	local q=$1 wt=$2 guard chk='' chkrc=1 reason
	[ -d "$wt" ] && [ -e "$q/snapshot/complete" ] && [ ! -e "$q/session.rc" ] && [ ! -s "$q/violation" ] || return 0
	[ -e "$q/route.json" ] || [ -e "$q/profile" ] || return 0
	guard=$(python3 -I -c 'import json, sys
g = json.load(open(sys.argv[1])).get("guard")
print(g if g in ("tester", "implementer", "reviewer") else "")' "$q/request.json" 2>/dev/null)
	if [ -n "$guard" ]; then
		chk=$(python3 -I "$here/role_check.py" check --worktree "$wt" --dir "$q/snapshot" --role "$guard" --guard "$here/../plugin/hooks/guard.py" 2>&1 >/dev/null)
		chkrc=$?
	fi
	[ "$chkrc" != 0 ] || return 0
	reason=$(printf '%s\n' "$chk" | head -n 1)
	reason=${reason#"${reason%%[![:space:]]*}"} reason=${reason%"${reason##*[![:space:]]}"}
	[ "$chkrc" = 2 ] && [ -n "$reason" ] || reason='the result check could not run'
	role_put "$q/violation" "$reason" && return 0
	role_wait "$q" "$(task_name "${q%/roles/*}")" "${q##*/}" 'the violation of its role session cannot be recorded, its result check is tried again at each tick' 'its handoff waits'
	return 1
}
# role_violation <request dir>: the reason of the recorded violation. The runner's note of a failed restore is left out: role_restore decides.
role_violation() { sed '1s/; the worktree could not be restored$//;1q' "$1/violation"; }
# role_restore <request dir> <worktree>: S60: 0 once the worktree of a request with a violation is known to be back at its snapshot:
# <request dir>/restored exists, written by run-session.sh or here after a restore that succeeded (a restore without it is made again, which changes
# nothing in a restored worktree), or the worktree is gone. Else 1: the request waits with the reason, and the next tick tries again.
role_restore() {
	local q=$1 wt=$2 err
	[ ! -e "$q/restored" ] && [ -d "$wt" ] || return 0
	if err=$(python3 -I "$here/role_check.py" restore --worktree "$wt" --dir "$q/snapshot" 2>&1 >/dev/null); then
		{ : >"$q/restored"; } 2>/dev/null && return 0
		err='the restore succeeded, but that cannot be recorded'
	fi
	err=${err##*$'\n'}
	role_wait "$q" "$(task_name "${q%/roles/*}")" "${q##*/}" 'its worktree could not be restored after a violation, the restore is tried again at each tick' \
		"its handoff waits${err:+ ($err)}"
	return 1
}
# Publish only for a terminal request, after the ordinary check or the fallback.
# A write that acquires the store lock first is included; a later one is refused.
role_publish_notes() {
	python3 -I "$here/role_check.py" publish-notes --worktree "$2" --dir "$1" ||
		{ say "${saw:+$saw; }$(task_name "${1%/roles/*}"): role request ${1##*/}: orchestrator notes could not be published"; return 1; }
}
# role_close <request dir> [<status>]: C07: a launch still recorded as started although its session is over (its finish failed, or the runner was killed or
# refused to start) is closed: the one route.json names with the status, an earlier one with its outcome of routes.json. A launch that has an end is never
# touched. A failure is one status line; the fill tries again once the request is over.
role_close() {
	grep -q '"status":"started"' "$1/launches.jsonl" 2>/dev/null || return 0
	python3 -I "$here/role_runs.py" close "$1" ${2:+--status "$2"} >/dev/null 2>&1 ||
		say "${saw:+$saw; }$(task_name "${1%/roles/*}"): role request ${1##*/}: its open launch could not be closed"
}
# role_pending_store <request dir> <outcome> <route outcome> <reason>: the checked outcome, one per line, renamed into
# <request dir>/handoff.json before the notes are published. It stays until the claim is settled, so a restarted loop finishes
# the same handoff without checking partially published staged bytes as role output.
role_pending_store() {
	{ printf '%s\n' "$2" "$3" "$4" >"$1/handoff.json.tmp"; } 2>/dev/null && mv -fT "$1/handoff.json.tmp" "$1/handoff.json" && return 0
	rm -f "$1/handoff.json.tmp"
	return 1
}
# role_claim_open <request dir> <pool>: 0 while the pool's record holds the request's claim, 3 when a ledger that capacity.py
# reads as ok has the pool's claims without it (it is settled: capacity.py settle charges again on a second call). Any other
# status, a crash of this reader included, proves neither.
role_claim_open() {
	python3 -I -B -c 'import sys
sys.path.insert(0, sys.argv[1])
import capacity
led, st = capacity.load(sys.argv[2])
claims = led["profiles"].get(sys.argv[4], {}).get("claims") if st == "ok" else None
sys.exit(2 if claims is None else 0 if sys.argv[3] in claims else 3)' "$here" "$root/state" "$1" "$2"
}
# role_handoff <request dir> <worktree> [<outcome> <route outcome> <reason>]: publish, write the terminal result, release the
# worktree and settle the claim. A failed step is tried again at the next tick from the recorded outcome (role_pending, and
# handoff.json after a loop restart). With a result.json already written only the release and the settlement are left.
# The request owns its worktree from before the publication until its result is written: while another request owns it, the handoff
# stays pending (a stopped request that waited has no marker of its own). With a violation (the reason) nothing is published, written, released or
# settled before the worktree is known to be restored (role_restore), and nothing is restored once it is. A worktree that is gone has no owner to
# wait for, nothing to restore and no place for the notes (the request's note store keeps them).
role_handoff() {
	local q=$1 wt=$2 d=${1%/roles/*} n=${1##*/} outcome=${3:-} ro=${4:-} why=${5:-} pool rc nm g st published=0
	local -a pending=()
	[ -z "$outcome" ] || role_pending[$q]=$outcome$'\n'$ro$'\n'$why
	if [ -n "${role_pending[$q]:-}" ]; then
		mapfile -t pending <<<"${role_pending[$q]}"
	else
		{ mapfile -t pending <"$q/handoff.json"; } 2>/dev/null
	fi
	outcome=${pending[0]:-} ro=${pending[1]:-} why=${pending[2]:-}
	if [ -z "$outcome" ]; then
		say "${saw:+$saw; }$(task_name "$d"): role request $n: its checked handoff cannot be read, it is tried again at the next tick"
		return 1
	fi
	# C07: close a launch left open, with the status of this end
	st=$ro
	if [ "$ro" = stopped ]; then st=cancelled; elif [ -n "$ro" ] && [ -n "$why" ]; then st=violation; fi
	role_close "$q" "$st"
	if [ -e "$q/result.json" ]; then
		published=1
	else
		if [ ! -e "$q/handoff.json" ] && ! role_pending_store "$q" "$outcome" "$ro" "$why"; then
			say "${saw:+$saw; }$(task_name "$d"): role request $n: its checked handoff cannot be recorded, it is tried again at the next tick"
			return 1
		fi
		if [ -d "$wt" ] && ! role_lock_acquire "$q" "$wt"; then
			note "${saw:+$saw; }$(task_name "$d"): role request $n: its handoff waits, its worktree is not free"
			return 1
		fi
		[ -z "$why" ] || role_restore "$q" "$wt" || return 1
		if [ -d "$wt" ]; then
			role_publish_notes "$q" "$wt" || return 1
		else
			say "${saw:+$saw; }$(task_name "$d"): role request $n: its worktree is gone, any staged notes remain in the request's store (orchestrator-notes.json)"
		fi
		if ! role_finish "$q" "$outcome" "$ro" "$why"; then
			say "${saw:+$saw; }$(task_name "$d"): role request $n: its result cannot be written, it is tried again at the next tick"
			return 1
		fi
		role_evidence "$d" "$wt"   # it writes the worktree's record: before the tree is given up
	fi
	role_lock_release "$q" "$wt"
	pool=
	{ read -r pool <"$q/profile"; } 2>/dev/null
	[ -n "$pool" ] || pool=$(python3 -I -B -c 'import json, sys
print(json.load(open(sys.argv[1]))["pool"])' "$q/route.json" 2>/dev/null)
	[ "$outcome" != stopped ] || rm -f "$q/session.pid"
	cap_rc=0
	if [ "$outcome" != stopped ] || [ -n "$ro" ]; then
		rc=0
		[ "$published" = 0 ] || role_claim_open "$q" "$pool" || rc=$?
		# Settle only on the claim's own pool. A session that ran has a log: without it its cost would read as never started.
		[ -n "$pool" ] || rc=2
		if [ "$rc" = 0 ] && { [ "$published" = 1 ] || [ -e "$q/session.rc" ]; } && ! [ -f "$q/session.jsonl" -a -r "$q/session.jsonl" ]; then
			rc=2
		fi
		case $rc in
		0) cap_end "$q" "$pool" "$q" ;;
		3) ;;
		*) cap_rc=1; note "${saw:+$saw; }$(task_name "$d"): role request $n: its capacity record, pool or session log cannot be read, its claim is settled at a later tick" ;;
		esac
	fi
	[ "$cap_rc" = 0 ] || return 0   # handoff.json stays: the settlement is tried again
	rm -f "$q/handoff.json" "$q/stopping"
	unset "role_pending[$q]"
	if [ "$outcome" = stopped ]; then
		unset "role_said[$q]" "role_survived[$q]"
		say "${saw:+$saw; }$(task_name "$d"): role request $n stopped: its unit's session has ended${why:+; $why}"
	else
		if [ -n "$why" ]; then
			nm=$(python3 -I -c 'import json, sys
print(json.load(open(sys.argv[1])).get("name", ""))' "$q/route.json" 2>/dev/null)
			g=$(python3 -I -c 'import json, sys
print(json.load(open(sys.argv[1])).get("guard", ""))' "$q/request.json" 2>/dev/null)
			say "${saw:+$saw; }$(task_name "$d"): role request $n failed: $why (guard $g, route $nm)"
		else
			rc=$(cat "$q/session.rc" 2>/dev/null || echo '?')
			say "${saw:+$saw; }$(task_name "$d"): role session of role request $n ended (rc $rc): $outcome"
		fi
	fi
}
# role_evidence <unit state dir> <worktree>: C07: the unit's session ran its fill before its role sessions settled, and a guard's restore
# can put the worktree's record back to an older copy. Once the unit's session is gone and no role session of it is left without a result
# (a request that never started has none, and no restore to come), the evidence is filled again from the request folders. A failure is one
# status line.
role_evidence() {
	local d=$1 wt=$2 p rf
	p=$(cat "$d/session.pid" 2>/dev/null)
	[ -z "$p" ] || ! alive "$p" "${d##*/}" || return 0
	for rf in "$d"/roles/*/request.json; do
		[ -e "${rf%/request.json}/result.json" ] || [ ! -e "${rf%/request.json}/session.pid" ] || return 0
	done
	timeout -k 1 30 python3 -I "$here/role_runs.py" fill "$wt" "$d" --repo "${repo:-}" </dev/null >/dev/null 2>&1 9>&- ||
		say "${saw:+$saw; }$(task_name "$d"): the role request evidence could not be filled"
}
# role_end <request dir> <worktree>: the request's role session is gone (its session.pid names no live run-session.sh). A session that left no session.rc
# was not ended by run-session.sh: its process group is ended first when it is the request's own (stop_group, so a role call still alive writes nothing
# after the check; the group a stale session.pid names is left alone: role_group_own), then its result is checked here (role_recheck) and its pid goes. A violation (the violation
# file: run-session.sh's result check found a change its guard role forbids, S36-AC-5) is the end whatever the rc: role_finish writes it failed, with
# the reason `role violation: <the file's first line>` and no report; its claim is settled (cap_end); one status line names the unit, the request, the
# guard role, the route and the reason. No refusal, limit or provider error restarts it. Otherwise a model refusal (rc not 0, and the last result says
# so: refusal_end), a usage limit (limit_exit) or a provider error (hev perr), each with rc not 0 and a route, is no end: role_refused or
# role_sideways records it and the request is served again at the next tick. Otherwise the end is written (role_finish): the report, and result.json
# with its routes, the route it ran on with outcome ended for rc 0, else failed; then its claim is settled on its pool (cap_end, as a unit's end is).
# A request with a result is never ended again (role_tick), so a repeat is only a failed write.
role_end() {
	local q=$1 wt=$2 d=${1%/roles/*} n=${1##*/} p rc outcome why=''
	p=$(cat "$q/session.pid" 2>/dev/null)
	[ -z "$p" ] || wait "$p" 2>/dev/null
	rc=$(cat "$q/session.rc" 2>/dev/null || echo '?')
	# S36 (second review, finding 4): run-session.sh was killed, so the group it led (its role call) may still run: the group is ended before the check.
	# S36 (rework R1, R2): only the request's own group is signalled (role_group_own: a group that a stale session.pid names is left alone), and a group
	# that survives SIGKILL is tried again at most once per 30 s (role_survived, as role_stop does)
	if [ ! -e "$q/session.rc" ] && [[ $p =~ ^[0-9]+$ ]] && [ "$p" -gt 1 ] && kill -0 -- "-$p" 2>/dev/null && role_group_own "$p" "$q" "$wt"; then
		[ $(( $(date +%s) - ${role_survived[$q]:-0} )) -ge 30 ] || return 1
		stop_group "$p" || { role_survived[$q]=$(date +%s); note "${saw:+$saw; }$(task_name "$d"): role request $n: its role session's group (pid $p) survived SIGKILL, its end is tried again at the next tick"; return 1; }
		unset "role_survived[$q]"
	fi
	role_recheck "$q" "$wt" || return 1   # session.pid stays: the next tick ends the request again, whatever became of its route.json
	rm -f "$q/session.pid"
	outcome=failed; [ "$rc" = 0 ] && outcome=ended
	if [ -s "$q/violation" ]; then   # S36-AC-5: the request ends failed, and no restart is taken (the branches below are skipped)
		outcome=failed
		why="role violation: $(role_violation "$q")"
		python3 -I "$here/role_runs.py" finish "$q" --status violation >/dev/null 2>&1 || say "${saw:+$saw; }$(task_name "$d"): role request $n: violation evidence could not be recorded"
	elif [ "$rc" != 0 ] && [ -e "$q/route.json" ]; then
		if refusal_end "$q" && role_refused "$q"; then return 0; fi
		if limit_exit "$q" && role_sideways "$q" limit; then return 0; fi
		if hev perr "$q" >/dev/null 2>&1 && role_sideways "$q" error; then return 0; fi
	fi
	role_handoff "$q" "$wt" "$outcome" "$outcome" "$why"
}
# role_refused <request dir>: S33-AC-5: the request's role session ended on its route's model refusal (role_end asked). router.py refused holds that
# model for its pool's COOLDOWN and writes the refusal at the route's rung to the request's refused file, which role_serve excludes at that rung. The
# route goes into routes.json with outcome refused, route.json and profile go (no route is live once it is recorded, before its claim is settled), and
# the claim is settled: the request has no route, so the next tick's role_serve picks another model of the same rung for a fresh session. Its rung
# never changes, no result is written and no start of the unit is used. Returns 1 when the route cannot be read or the refusal cannot be recorded:
# the end is then a failed one, as before.
role_refused() {
	local q=$1 d n nm pl
	d=${1%/roles/*} n=${1##*/}
	IFS=$'\t' read -r nm pl <<<"$(python3 -I -c 'import json, sys
r = json.load(open(sys.argv[1]))
print("\t".join((str(r["name"]), str(r["pool"]))))' "$q/route.json" 2>/dev/null)"
	[ -n "$nm" ] && [ -n "$pl" ] || return 1
	python3 -I "$here/role_runs.py" finish "$q" --status refused >/dev/null 2>&1 || say "${saw:+$saw; }$(task_name "$d"): role request $n: refusal evidence could not be recorded"
	router_call refused --state "$q" --catalog "$HOME/.config/noodlebot/catalog.json" >/dev/null || return 1
	role_finish "$q" '' refused || return 1
	rm -f "$q/route.json" "$q/profile"   # the route is gone before its claim is settled: a crash after this leaves the claim unsettled; one between the record above and this line repeats it (a few ms)
	cap_end "$q" "$pl" "$q"
	role_put "$q/status" "waiting: restarting after a refusal"
	say "${saw:+$saw; }$(task_name "$d"): role request $n: model $nm on pool $pl refused, it restarts on another model of its rung"
}
# role_sideways <request dir> <limit|error>: S33-AC-5 (Change 5): the request's role session ended by the plan's usage limit (limit) or by a provider
# error (error) (role_end asked: rc not 0, with its route). The route's model is excluded at its rung for this request: its "<rung> <name>" line goes to
# the request's refused file, which role_serve honours. router.py refused is not called: it holds the model for its pool's COOLDOWN, which a refusal
# earns and a limit or an error does not. A limit holds the pool until its reset, as a unit's session does (limit_hold: a reset already past holds
# nothing); an error holds nothing. The route goes into routes.json with outcome limit or error (role_recorded: not twice, after a crash between that
# record and the removal below), route.json and profile go, and the claim is settled (cap_end): role_refused's order, so a crash between the record and
# the removal repeats nothing, and one between the removal and the settlement leaves the claim unsettled, never settled twice. The request has no route,
# so the next tick's role_serve picks another model of the same rung for a fresh session. Its rung never changes, no result is written and no start of
# the unit is used. Returns 1 when the route cannot be read or recorded: the end is then a failed one, as before.
role_sideways() {
	local q=$1 kind=$2 d n nm pl rung why
	d=${1%/roles/*} n=${1##*/}
	IFS=$'\t' read -r nm pl rung <<<"$(python3 -I -c 'import json, sys
r = json.load(open(sys.argv[1]))
print("\t".join((str(r["name"]), str(r["pool"]), str(r["rung"]))))' "$q/route.json" 2>/dev/null)"
	[ -n "$nm" ] && [ -n "$pl" ] && [[ $rung =~ ^[0-9]+$ ]] || return 1
	python3 -I "$here/role_runs.py" finish "$q" --status "$kind" >/dev/null 2>&1 || say "${saw:+$saw; }$(task_name "$d"): role request $n: $kind evidence could not be recorded"
	if [ "$kind" = limit ]; then why='the usage limit'; limit_hold "$q" "${saw:-}" "$(task_name "$d")"; else why='a provider error'; fi
	grep -qxF -- "$rung $nm" "$q/refused" 2>/dev/null || printf '%s %s\n' "$rung" "$nm" >>"$q/refused" || return 1
	role_recorded "$q" "$kind" || role_finish "$q" '' "$kind" || return 1
	rm -f "$q/route.json" "$q/profile"   # the route is gone before its claim is settled (see above)
	cap_end "$q" "$pl" "$q"
	role_put "$q/status" "waiting: restarting after $why"
	say "${saw:+$saw; }$(task_name "$d"): role request $n: model $nm on pool $pl ended by $why, it restarts on another model of its rung"
}
# role_recorded <request dir> <outcome>: 0 when the last route of routes.json is the route of route.json with that outcome, which a repeat of
# role_sideways after a crash finds (its record made, its route.json not yet removed): the route is then not written twice.
role_recorded() {
	python3 -I -c 'import json, sys
q, outcome = sys.argv[1:3]
try:
    with open(q + "/route.json", encoding="utf-8") as f:
        r = json.load(f)
    with open(q + "/routes.json", encoding="utf-8") as f:
        routes = json.load(f)
except (OSError, ValueError):
    sys.exit(1)
last = routes[-1] if isinstance(routes, list) and routes else None
ok = isinstance(last, dict) and isinstance(r, dict) and last.get("outcome") == outcome and \
    all(str(last.get(k, "")) == str(r.get(k, "")) for k in ("name", "pool", "model", "effort"))
sys.exit(0 if ok else 1)' "$1" "$2" 2>/dev/null
}
# role_stop <request dir> <worktree>: S33-AC-5: the unit's session has ended, so the request is stopped. Its stopping file goes first: role_tick stops a request with
# one at each tick until its result is written, so a stop that did not finish (its kill, or its result) is finished at the next tick, never taken for a
# role session's end. A running role session (session.pid names a live run-session.sh) is stopped as a unit's session is (stop_group: its process group,
# TERM and then KILL). When its runner is gone (a loop that died during the stop), what is left of its own group is ended the same way, as role_end
# does (role_group_own). The route it runs on (route.json) is recorded with outcome stopped. A request that waits has no route of its own; its
# routes.json (the refused routes) stays in its result. S36-AC-5: the stopped session's own check never ran (run-session.sh was ended with its group), so once
# the group is gone its worktree is checked (role_recheck) and, on a violation, put back (role_handoff); the result stays stopped, carries `role violation: <reason>` as its
# reason and has no report, and the one status line says the violation. result.json says stopped (role_finish, written last of the files), then session.pid
# goes, the claim of the route is settled (cap_end, as role_end does), and the stopping file goes. A group that survives SIGKILL is tried again 30 s later,
# and its line is said once per 10 minutes (note, as a unit's survivor's is).
role_stop() {
	local q=$1 wt=$2 d n p ro='' why=''
	d=${1%/roles/*} n=${1##*/}
	role_put "$q/stopping" "its unit's session has ended" || { say "${saw:+$saw; }$(task_name "$d"): role request $n: its stop cannot be written, it is tried again at the next tick"; return 1; }
	p=$(cat "$q/session.pid" 2>/dev/null)
	if [[ $p =~ ^[0-9]+$ ]] && [ "$p" -gt 1 ] && { role_live "$q" || { kill -0 -- "-$p" 2>/dev/null && role_group_own "$p" "$q" "$wt"; }; }; then
		[ $(( $(date +%s) - ${role_survived[$q]:-0} )) -ge 30 ] || return 1
		stop_group "$p" || { role_survived[$q]=$(date +%s); note "${saw:+$saw; }$(task_name "$d"): role request $n: its role session (pid $p) survived SIGKILL, it is stopped again at the next tick"; return 1; }
	fi
	{ [ -e "$q/route.json" ] || [ -e "$q/profile" ]; } && ro=stopped   # either one: the route may hold a claim (none before launch)
	role_recheck "$q" "$wt" || return 1   # the group is gone (stop_group has returned, or nothing of it was found)
	[ -z "$ro" ] || python3 -I "$here/role_runs.py" finish "$q" --status cancelled >/dev/null 2>&1 || say "${saw:+$saw; }$(task_name "$d"): role request $n: cancellation evidence could not be recorded"
	[ ! -s "$q/violation" ] || why="role violation: $(role_violation "$q")"
	role_handoff "$q" "$wt" stopped "$ro" "$why"
}
# role_tick: S33's pass of each tick. It is not held by the start hold for its stops and ends: a request whose role session runs while its unit's
# session has ended is stopped (role_stop); a request whose role session is gone is ended (role_end: its result, or the restart after a refusal,
# a limit or an error, which the next tick serves); a request with no route and no session of a unit whose session has ended is stopped (role_stop). A unit's liveness is
# read from its folder (session.pid), never from memory, so a restarted loop stops them too. A request with a stopping file is stopped again, under
# any unit state, until its result is written. A request with no route of a live unit is served (role_serve) unless the start hold stands (the
# throttle, the disk hold) or the routed starts are off (route_on). A request that has a result and no handoff.json is done.
role_tick() {
	local rf q d id p live wt rc text
	local -a unfinished=()
	local -A tree=() busy=()
	# S60: a request with a result and no unfinished handoff is done, and is skipped before anything forks. Each role already
	# in its turn holds its tree's marker before any request is served: one started before the markers has none yet.
	for rf in "$state"/node/*/roles/*/request.json "$state"/pr/*/roles/*/request.json; do
		[ -e "$rf" ] || continue
		q=${rf%/request.json}
		[ ! -e "$q/result.json" ] || [ -e "$q/handoff.json" ] || continue
		unfinished+=("$q")
		d=${q%/roles/*}
		role_unit_tree "$d"   # where its role sessions run
		tree[$q]=$(role_worktree_path "$role_wt")
		[ ! -e "$q/result.json" ] || continue
		role_in_turn "$q" || continue
		role_lock_acquire "$q" "${tree[$q]}" || busy[${tree[$q]}]=1   # a second role already in that tree
	done
	for q in "${unfinished[@]}"; do
		d=${q%/roles/*} id=${d##*/} wt=${tree[$q]}
		[ ! -e "$q/handoff.json" ] || { role_handoff "$q" "$wt"; continue; }
		[ -z "${role_pending[$q]:-}" ] || { role_handoff "$q" "$wt"; continue; }
		live=0 p=$(cat "$d/session.pid" 2>/dev/null)
		[ -n "$p" ] && alive "$p" "$id" && live=1
		[ -e "$q/stopping" ] && { role_stop "$q" "$wt"; continue; }   # a stop that did not finish (its kill or its result) is finished, whatever the unit's state
		if [ -s "$q/session.pid" ] && role_live "$q"; then
			[ "$live" = 1 ] || role_stop "$q" "$wt"
			continue
		fi
		if [ -s "$q/session.pid" ] || [ -e "$q/route.json" ] || [ -s "$q/violation" ]; then   # a violation is an end: never served again
			role_end "$q" "$wt"
			continue
		fi
		[ "$live" = 1 ] || { role_stop "$q" "$wt"; continue; }
		[ "$route_on" = 1 ] && [ "$starthold" = 0 ] || continue
		if [ -n "${busy[$wt]:-}" ] && [ ! -e "$q/snapshot" ]; then
			role_wait "$q" "$(task_name "$d")" "${q##*/}" "another role request owns its worktree"
			continue
		fi
		if role_lock_held "$q" "$wt"; then
			case ${role_said[$q]:-} in
			'another role request owns its worktree' | 'no model can take it'* | *'can never start' | 'the policy is unavailable'*) ;;   # a reason of the request's own stands while the tree is taken
			*) role_wait "$q" "$(task_name "$d")" "${q##*/}" 'another role request owns its worktree' ;;
			esac
			continue
		fi
		rc=0; role_lock_acquire "$q" "$wt" || rc=$?
		if [ "$rc" != 0 ]; then
			text='another role request owns its worktree'
			[ "$rc" != 2 ] || text='its worktree cannot be identified for exclusive access'
			role_wait "$q" "$(task_name "$d")" "${q##*/}" "$text"
			continue
		fi
		# A request that did not start and has no snapshot has not had its turn: it gives the tree up to the next one.
		case ${d%/*} in
		*/node) role_serve "$q" "$d" "node/$id" "$wt" ;;
		*/pr) role_serve "$q" "$d" "pr/$id" "$wt" ;;
		esac || [ -e "$q/snapshot" ] || role_lock_release "$q" "$wt"
	done
}
# unit_role <unit dir>: S23: the role a resumed session of the unit keeps: the one launch recorded in <dir>/model.role; a unit started
# before that record existed has its kind's role (an issue's triage, else the orchestrator, as its start gives).
unit_role() {
	local r
	r=$(cat "$1/model.role" 2>/dev/null)
	if [ -n "$r" ]; then echo "$r"; return 0; fi
	case $1 in "$state"/issue/*) echo triage ;; *) echo orchestrator ;; esac
}

# The adoption (A07). Each tick adopt_step reads docs/graph.yaml at origin/main: origin/main not resolving starts nothing (said
# once); no graph is the unit adopt/scaffold; `adoption` with areas the unit of the first area; `adoption` with no area
# the unit adopt/plan; otherwise there is no adoption. adopt_on=1 while there is one (a triage then waits).
declare -A adopt_said=()
# asay <tag> <text>: say it once until asay_clear <tag> (not note: that would alternate with the other notes).
asay() { [ -z "${adopt_said[$1]:-}" ] || return 0; say "$2"; adopt_said[$1]=1; }
asay_clear() { unset "adopt_said[$1]"; return 0; }
# adopt_graph: sets adopt_mode (nogo: origin/main does not resolve; scaffold; area; plan; none; bad: the graph cannot be read),
# adopt_key (scaffold, the area's name or plan), adopt_br (the unit's branch) and adopt_globs (an area's globs, tab separated).
adopt_graph() {
	local out
	adopt_mode=none adopt_key='' adopt_globs='' adopt_br=''
	git -C "$clone" rev-parse -q --verify 'origin/main^{commit}' >/dev/null 2>&1 || { adopt_mode=nogo; return 0; }
	if ! git -C "$clone" cat-file -e origin/main:docs/graph.yaml 2>/dev/null; then
		# only a missing file means scaffold; a git failure starts nothing
		if [ -z "$(git -C "$clone" ls-tree --name-only origin/main -- docs/graph.yaml 2>/dev/null || echo ERR)" ]; then
			adopt_mode=scaffold adopt_key=scaffold adopt_br=spec/adopt
		else adopt_mode=giterr; fi
		return 0
	fi
	git -C "$clone" show origin/main:docs/graph.yaml >"$state/graph.adopt.yaml" 2>/dev/null || { adopt_mode=giterr; return 0; }
	grep -q '^adoption:' "$state/graph.adopt.yaml" || return 0
	out=$(python3 -I -c '
import sys, yaml
a = (yaml.safe_load(open(sys.argv[1])) or {}).get("adoption") or {}
areas = a.get("areas") or [] if isinstance(a, dict) else []
if areas:
    x = areas[0]
    print("\t".join(["area", str(x["name"])] + [str(g) for g in (x.get("globs") or [])]))
else:
    print("plan")' "$state/graph.adopt.yaml" 2>/dev/null) || { adopt_mode=bad; return 0; }
	case $out in
	area*) adopt_mode=area adopt_key=$(printf '%s' "$out" | cut -f2) adopt_globs=$(printf '%s' "$out" | cut -f3-) adopt_br=spec/adopt-$adopt_key
		# an area named plan or scaffold would share the folder (and branch) of the plan or scaffold unit: refused
		case $adopt_key in plan | scaffold) adopt_mode=refuse ;; esac ;;
	plan) adopt_mode=plan adopt_key=plan adopt_br=spec/adopt-plan ;;
	*) adopt_mode=bad ;;
	esac
}

# adopt_fail <dir> <key> <saw> <text>: hold the unit by FAILED; its WAITING-PR and MERGE-SEEN move into answered/, so that
# deleting FAILED starts it again.
adopt_fail() {
	local ts
	ts=$(date -u +%Y%m%dT%H%M%SZ)
	echo "$(date -u +%FT%TZ) $4; delete this file to start the unit again" >"$1/FAILED"
	mkdir -p "$1/answered"
	if [ -e "$1/WAITING-PR" ]; then   # as release-markers.sh names it: closed without merging, else merged
		if grep -qxF "$(tr -d '[:space:]' <"$1/WAITING-PR")" "$state/closed-unmerged-prs.txt" 2>/dev/null; then mv "$1/WAITING-PR" "$1/answered/$ts-SPEC-PR-CLOSED"
		else mv "$1/WAITING-PR" "$1/answered/$ts-SPEC-PR"; fi
	fi
	rm -f "$1/MERGE-SEEN" "$1/SPEC-PR-CHECKED"
	say "$3; adopt/$2: $4; wrote FAILED"
}

# adopt_release_done <current key>: a unit the adoption has moved past (its step taken) keeps no WAITING-PR or MERGE-SEEN:
# they move into answered/ (as SPEC-PR) unless the unit is running or held by FAILED.
adopt_release_done() {
	local u ts
	ts=$(date -u +%Y%m%dT%H%M%SZ)
	for u in "$state"/adopt/*/; do
		u=${u%/}
		[ -d "$u" ] && [ "$(basename "$u")" != "$1" ] || continue
		[ -e "$u/session.pid" ] || [ -e "$u/paused" ] || [ -e "$u/FAILED" ] && continue
		[ -e "$u/WAITING-PR" ] || [ -e "$u/MERGE-SEEN" ] || continue
		if [ -e "$u/WAITING-PR" ]; then
			grep -qxF "$(tr -d '[:space:]' <"$u/WAITING-PR")" "$state/merged-prs.txt" 2>/dev/null || continue   # open or closed PR: not released as merged
			mkdir -p "$u/answered"; mv "$u/WAITING-PR" "$u/answered/$ts-SPEC-PR"
		fi
		rm -f "$u/MERGE-SEEN" "$u/SPEC-PR-CHECKED"
	done
	return 0
}

# adopt_step <saw>: the adoption's state of this tick, and the unit that is due (wanted in the start queue, or started
# when there is none), in the triage's slot.
adopt_step() {
	local saw=$1 d br key pr what
	adopt_on=0
	adopt_graph
	case $adopt_mode in
	nogo) asay nogo "$saw; adoption not started: origin/main does not resolve"; return 0 ;;
	giterr) asay giterr "$saw; adoption not started: git could not tell whether origin/main has docs/graph.yaml"; return 0 ;;
	bad) adopt_on=1; key=$adopt_key; sseen[adopt-$key]=1; asay bad "$saw; adoption not started: docs/graph.yaml on origin/main cannot be read"; return 0 ;;
	refuse) adopt_on=1; key=$adopt_key; sseen[adopt-$key]=1; asay refuse "$saw; adoption not started: the area '$adopt_key' in docs/graph.yaml has a name the adoption uses for its own unit (plan, scaffold); rename it"; return 0 ;;
	none) asay_clear nogo; asay_clear giterr; asay_clear bad; asay_clear refuse; asay_clear tpl; adopt_release_done ''; return 0 ;;
	esac
	asay_clear nogo; asay_clear giterr; asay_clear bad; asay_clear refuse
	adopt_on=1
	key=$adopt_key br=$adopt_br d=$state/adopt/$key
	adopt_release_done "$key"
	sseen[adopt-$key]=1   # the adoption unit exists this tick, its gate asked or not (a full tick skips it below)
	{ [ -e "$d/session.pid" ] || [ -e "$d/paused" ]; } && return 0   # running, or paused (T09)
	[ -e "$d/FAILED" ] && return 0
	[ -e "$d/QUESTION.md" ] && [ ! -e "$d/ANSWER.md" ] && return 0
	awk -v b="$br" '$2 == b { f = 1 } END { exit !f }' "$state/open-prs.tsv" && return 0   # its PR is open
	if [ -s "$d/WAITING-PR" ]; then
		pr=$(tr -d '[:space:]' <"$d/WAITING-PR")
		if grep -qxF "$pr" "$state/merged-prs.txt"; then
			case $adopt_mode in scaffold) what="origin/main has no graph" ;; area) what="the area is still listed" ;; *) what="adoption is still present" ;; esac
			if [ "$(cat "$d/MERGE-SEEN" 2>/dev/null)" = "$pr" ]; then
				adopt_fail "$d" "$key" "$saw" "PR #$pr did not take its step ($what on the fetched origin/main)"
			else
				echo "$pr" >"$d/MERGE-SEEN"
				say "$saw; adopt/$key: PR #$pr merged, but the fetched origin/main does not show it yet ($what); held for this tick"
			fi
		elif grep -qxF "$pr" "$state/closed-unmerged-prs.txt"; then
			adopt_fail "$d" "$key" "$saw" "PR #$pr was closed without merging"
		fi
		return 0
	fi
	[ -r "$here/unattended-adopt.md" ] || { asay tpl "$saw; adoption not started: no unattended-adopt.md in this checkout, nothing to start a session from"; return 0; }
	asay_clear tpl
	[ "$pol_hold" = 1 ] && return 0   # S23: a policy hold starts no adoption
	[ -z "$triaging" ] && ! full || return 0
	if [ "$ramp" = 1 ]; then want "adopt-$key" adopt - "$d" "adopt|$key"
	else start_adopt "$key" "$saw" && { live+=("$pid $d"); triaging=adopt-$key; }; fi
	return 0
}

# start_adopt <key> <saw>: the adoption unit's session (/noodlebot:adopt in worktrees/<name>/adopt-<key>, on spec/adopt or
# spec/adopt-<key> from origin/main); a worktree an earlier session left is kept for its resume. Uses adopt_mode, adopt_br and
# adopt_globs of this tick.
start_adopt() {
	local key=$1 saw=$2 d=$state/adopt/$1 wt=$wtroot/adopt-$1 br=$adopt_br released skill tag inv='' g
	scope_check "adopt-$key" "adopt/$key" "adopt|$key" || return 1
	role_start_held "$d" "$saw" && return 1
	[ -r "$here/unattended-adopt.md" ] || { asay tpl "$saw; adoption not started: no unattended-adopt.md in this checkout, nothing to start a session from"; return 1; }
	mkdir -p "$d"
	released=$(sh "$here/release-markers.sh" "$d" "$state/closed-unmerged-prs.txt") || { note "$saw; releasing adopt/$key's markers failed"; return 1; }
	if [ -n "$released" ]; then set_starts "$d" 0; rm -f "$d/MERGE-SEEN"; say "$saw; adopt/$key: $(echo "$released" | paste -sd';')"; fi
	[ "$(starts_of "$d")" -lt 2 ] || { note "$saw; adopt/$key has used 2 starts; nothing started"; return 1; }
	if [ ! -d "$wt" ]; then
		free_branch "$br" "$wt" "$saw; adopt/$key" 'pr-*' || return 1
		git -C "$clone" worktree add -q -B "$br" "$wt" origin/main || { note "$saw; worktree for adopt/$key failed"; return 1; }
	elif role_branch_held "$br" "$saw; adopt/$key"; then return 1
	fi
	case $adopt_mode in
	scaffold) tag=SCAFFOLD; skill=$(python3 -I -B "$here/harness.py" skill-command adopt "$repo") ;;
	area) tag=AREA; skill=$(python3 -I -B "$here/harness.py" skill-command adopt "--area $key") ;;
	*) tag=PLAN; skill=$(python3 -I -B "$here/harness.py" skill-command adopt "--plan") ;;
	esac || { note "$saw; adopt/$key: the harness gave no skill command; not started"; return 1; }
	while IFS= read -r g; do
		[ -z "$g" ] || inv="$inv${inv:+; }python3 -I $nb/plugin/skills/adopt/inventory.py --json --glob '${g//\'/\'\\\'\'}' $wt"
	done < <(printf '%s\n' "$adopt_globs" | tr '\t' '\n')
	site_sed
	sed "${ssed[@]}" -e "s|^@$tag@ ||" -e '/^@\(SCAFFOLD\|AREA\|PLAN\)@ /d' \
		-e "s|@CMD@|$(sedesc "$skill")|g" -e "s|@UNIT@|$(sedesc "$key")|g" -e "s|@AREA_NAME@|$(sedesc "$key")|g" \
		-e "s|@GLOBS@|$(sedesc "$(printf '%s' "$adopt_globs" | sed 's/\t/, /g')")|g" -e "s|@INVENTORY@|$(sedesc "$inv")|g" \
		-e "s|@PLUGIN@|$(sedesc "$nb/plugin")|g" -e "s|@BRANCH@|$(sedesc "$br")|g" -e "s|@REPO@|$(sedesc "$repo")|g" \
		-e "s|@DIR@|$(sedesc "$d")|g" -e "s|@WT@|$(sedesc "$wt")|g" \
		-e "s|@LOOP@|$here/loop.sh|g" -e "s|@VERSION@|$vsub|g" -e "s|@SIGNATURE@|$ssub|g" "$here/unattended-adopt.md" >"$d/unattended.md"
	launch "$wt" "$d" "$skill" orchestrator || return 1
	say "$saw; started adopt/$key in $wt, pid $pid, start $(starts_of "$d") of 2${lnote:+, $lnote}${turn_note:+; $turn_note}"
}

# start_triage <N> <saw>: triage issue N (/noodlebot:triage) in a worktree of origin/main.
start_triage() {
	local n=$1 saw=$2 d=$state/issue/$1 wt=$wtroot/issue-$1 released skill
	scope_check "#$n" "#$n" "triage|$n" || return 1
	role_start_held "$d" "$saw" && return 1
	mkdir -p "$d"
	released=$(sh "$here/release-markers.sh" "$d") || { note "$saw; releasing #$n's markers failed"; return 1; }
	if [ -n "$released" ]; then set_starts "$d" 0; say "$saw; #$n: $(echo "$released" | paste -sd';')"; fi
	[ "$(starts_of "$d")" -lt 2 ] || { note "$saw; #$n is labelled but has used 2 starts; nothing started"; return 1; }
	[ -d "$wt" ] || git -C "$clone" worktree add -q --detach "$wt" origin/main || { note "$saw; worktree for #$n failed"; return 1; }
	site_sed
	skill=$(python3 -I -B "$here/harness.py" skill-command triage "$n") || { note "$saw; #$n: the harness gave no skill command; not started"; return 1; }
	sed "${ssed[@]}" -e "s|@CMD@|$(sedesc "$skill")|g" -e "s|@N@|$n|g" -e "s|@REPO@|$repo|g" -e "s|@DIR@|$d|g" -e "s|@WT@|$wt|g" \
		-e "s|@LOOP@|$here/loop.sh|g" -e "s|@VERSION@|$vsub|g" -e "s|@SIGNATURE@|$ssub|g" "$here/unattended-triage.md" >"$d/unattended.md"
	launch "$wt" "$d" "$skill" triage || return 1
	say "$saw; started triage of #$n in $wt, pid $pid, start $(starts_of "$d") of 2${lnote:+, $lnote}${turn_note:+; $turn_note}"
}

# free_branch <branch> <worktree> <saw> <glob>: no other worktree of the loop (under $wtroot, named like <glob>) has
# <branch> checked out, so <worktree> can take it (git allows a branch in one worktree only). An idle one holding
# it is detached where it is (its files and uncommitted work stay); one with a running session makes this fail
# with a note. A worktree elsewhere or of another name is left alone: the checkout then fails as before.
# A node worktree it detaches gets the marker node/<ID>/detached (the branch), so start_node puts it back on the
# branch; an update's worktree (pr-<N>) it detaches gives the branch back without that update's own unpushed
# commits (drop_update_commits), and first loses a merge in progress and its uncommitted changes (an update cut
# off mid-merge leaves unmerged paths, which a checkout refuses): they are that update's own, dropped anyway.
# Paths are compared resolved (as git worktree list prints them). S60: the branch of a role request's snapshot is not free, also when no worktree
# has it checked out (the role detached HEAD): this fails before it changes anything.
free_branch() {
	local br=$1 keep=$wtroot_p/${2##*/} saw=$3 line p='' base k d dropped
	role_branch_held "$br" "$saw" && return 1
	while read -r line; do
		case $line in
		"worktree "*) p=${line#worktree } ;;
		"branch refs/heads/$br")
			[ "$p" = "$keep" ] || [ "$(dirname "$p")" != "$wtroot_p" ] && continue
			base=$(basename "$p"); case $base in $4) ;; *) continue ;; esac; k=$base d=$state/node/$base
			case $base in pr-*) k=${base#pr-} d=$state/pr/$k ;; issue-*) k=${base#issue-} d=$state/issue/$k ;; esac
			# a name that maps to no state folder (e.g. <ID>-spec) is not an idle worktree of ours: never detached
			[ -d "$d" ] || continue
			if [ -e "$d/paused" ] || { [ -e "$d/session.pid" ] && alive "$(cat "$d/session.pid" 2>/dev/null)" "$k"; }; then
				note "$saw; $br is checked out in $p, where a session runs"; return 1
			fi
			role_unit_free "$d" "$saw" || return 1
			case $base in pr-*|issue-*) ;; *) echo "$br" >"$d/detached" || { note "$saw; cannot write $d/detached; $p keeps $br"; return 1; } ;; esac
			case $base in pr-*) { git -C "$p" merge --abort; git -C "$p" reset -q --hard; } >/dev/null 2>&1 ;; esac
			git -C "$p" checkout -q --detach 2>/dev/null || { note "$saw; detaching $p from $br failed"; return 1; }
			case $base in pr-*)
				# on failure the update's worktree takes the branch again, so a later tick finds it there and retries
				if ! drop_update_commits "$br"; then
					git -C "$p" checkout -q "$br" 2>/dev/null; note "$saw; dropping the unpushed commits the update in $p left on $br failed (fetch or reset); not taken"; return 1
				fi
				[ "$dropped" = 0 ] || say "$saw; dropped the unpushed commits the update in $p left on $br: it is back at origin/$br" ;;
			esac ;;
		esac
	done < <(git -C "$clone" worktree list --porcelain 2>/dev/null)
	return 0
}

# drop_update_commits <branch>: refs/heads/<branch>, checked out nowhere, was last held by an update's worktree
# (pr-<N>), which took it at origin/<branch>: any commits of it origin/<branch> lacks are that update's own
# unpushed work (a merge committed before its tests, then a limit exit, a crash, a question or a rejection), never
# a node's. They are dropped: the branch goes back to origin/<branch>, so no node session continues on an
# unreviewed merge and the next update starts from the PR's head. origin/<branch> is fetched again first (the
# update may have pushed after this tick's fetch). Sets dropped=1 when it moved the branch; fails, moving
# nothing, when that fetch or the reset fails, or while a role request owns the branch (S60).
drop_update_commits() {
	dropped=0
	git -C "$clone" rev-parse -q --verify "refs/heads/$1" >/dev/null &&
		git -C "$clone" rev-parse -q --verify "refs/remotes/origin/$1" >/dev/null || return 0
	git -C "$clone" merge-base --is-ancestor "refs/heads/$1" "origin/$1" && return 0
	git -C "$clone" fetch -q origin "+refs/heads/$1:refs/remotes/origin/$1" 2>/dev/null || return 1
	git -C "$clone" merge-base --is-ancestor "refs/heads/$1" "origin/$1" && return 0
	role_branch_held "$1" "$saw" && return 1
	git -C "$clone" branch -q -f "$1" "origin/$1" 2>/dev/null || return 1
	dropped=1
}

# branch_behind_origin <branch>: nothing local of <branch> would be lost by resetting it to origin/<branch>:
# refs/heads/<branch> and the HEAD of the worktree holding it are ancestors of origin/<branch>, or the worktree
# holding it is an update's (pr-<N> under $wtroot, compared resolved), which took it at origin/<branch> after this
# same check: its commits origin lacks are that update's own (G01's reset of pr-<N> drops them). A node's unpushed
# commits (its worktree holds the branch, or nothing does) make it fail, with no output.
branch_behind_origin() {
	local br=$1 line p='' holder='' h
	while read -r line; do
		case $line in
		"worktree "*) p=${line#worktree } ;;
		"branch refs/heads/$br") holder=$p ;;
		esac
	done < <(git -C "$clone" worktree list --porcelain 2>/dev/null)
	if [ -n "$holder" ] && [ "$(dirname "$holder")" = "$wtroot_p" ] && [[ $(basename "$holder") == pr-* ]]; then return 0; fi
	if git -C "$clone" rev-parse -q --verify "refs/heads/$br" >/dev/null &&
		! git -C "$clone" merge-base --is-ancestor "refs/heads/$br" "origin/$br"; then return 1; fi
	if [ -n "$holder" ]; then
		h=$(git -C "$holder" rev-parse -q --verify HEAD 2>/dev/null) || return 0
		git -C "$clone" merge-base --is-ancestor "$h" "origin/$br" || return 1
	fi
	return 0
}

# on_branch <worktree> <branch> <dir>: the worktree is on <branch>, or free_branch detached it from <branch>
# (<dir>/detached names it) at an ancestor of it (an update took the branch).
on_branch() {
	[ "$(git -C "$1" rev-parse --abbrev-ref HEAD 2>/dev/null)" = "$2" ] && return 0
	git -C "$1" symbolic-ref -q HEAD >/dev/null && return 1
	[ "$(cat "$3/detached" 2>/dev/null)" = "$2" ] && git -C "$1" merge-base --is-ancestor HEAD "refs/heads/$2" 2>/dev/null
}

# is_adopt_br <branch>: the branch of the adoption's PR (spec/adopt for the scaffold, spec/adopt-<key> for an area or the plan).
is_adopt_br() { [ "$1" = spec/adopt ] || [[ $1 == spec/adopt-* ]]; }

# answers_sed <branch>: sets ased, the sed arguments that render a template's @ANSWERS@ line: for an adoption PR's branch,
# the scaffold unit's folder of the owner's answers (when it exists); removed for any other branch.
answers_sed() {
	local sc=$state/adopt/scaffold/answered
	if is_adopt_br "$1" && [ -d "$sc" ]; then
		ased=(-e "s|^@ANSWERS@\$|The owner's answers to the first adoption PR's questions are kept in $(sedesc "$sc")/ (read them with the replies on the \"Adopt $(sedesc "${repo##*/}")\" issue).|")
	else ased=(-e '/^@ANSWERS@$/d'); fi
}

# start_update <N> <branch> <main> <head> <saw> [<node ID>]: update spec PR N (/noodlebot:triage --update N); /noodlebot:adopt --update N for a spec/adopt* branch
# in a worktree on its branch (by name: nodes.py recognises a spec branch by name). <main> and <head> are the
# commits it starts from. With a node ID, N is the bot's node PR of that node (/noodlebot:node --update N,
# unattended-node-update.md) and the ID is written to pr/N/node.
start_update() {
	local n=$1 br=$2 mainc=$3 head=$4 saw=$5 nid=${6:-} d=$state/pr/$1 wt=$wtroot/pr-$1 released cmd
	local tmpl=unattended-update.md skill=triage
	scope_check "PR#$n" "PR #$n" "update|$n|$br|$mainc|$head|$nid" || return 1
	[ -z "$nid" ] || { tmpl=unattended-node-update.md skill=node; }
	# the adoption's own PR (spec/adopt, spec/adopt-<key>): the same template, run as /noodlebot:adopt --update
	{ [ -n "$nid" ] || ! is_adopt_br "$br"; } || skill=adopt
	[ -r "$here/$tmpl" ] || { note "$saw; no $tmpl; PR #$n not started"; return 1; }
	role_start_held "$d" "$saw" && return 1
	mkdir -p "$d"
	released=$(sh "$here/release-markers.sh" "$d") || { note "$saw; releasing PR #$n's markers failed"; return 1; }
	if [ -n "$released" ]; then set_starts "$d" 0; say "$saw; PR #$n: $(echo "$released" | paste -sd';')"; fi
	[ "$(starts_of "$d")" -lt 2 ] || { note "$saw; PR #$n needs an update but has used 2 starts; nothing started"; return 1; }
	branch_behind_origin "$br" || { note "$saw; PR #$n: $br holds commits origin/$br lacks; not started"; return 1; }
	free_branch "$br" "$wt" "$saw; PR #$n" '*' || return 1
	if [ -d "$wt" ]; then
		# left by an earlier end without rc 0: bring it to the PR's current head, not mid-merge
		{ git -C "$wt" merge --abort; git -C "$wt" checkout -q -f -B "$br" "origin/$br" &&
			git -C "$wt" reset -q --hard "origin/$br" && git -C "$wt" clean -qfd; } 2>/dev/null ||
			{ note "$saw; resetting the worktree of PR #$n failed"; return 1; }
	else
		git -C "$clone" worktree add -q -B "$br" "$wt" "origin/$br" || { note "$saw; worktree for PR #$n failed"; return 1; }
	fi
	site_sed
	answers_sed "$br"; [ -z "$nid" ] || ased=()
	cmd=$(python3 -I -B "$here/harness.py" skill-command "$skill" "--update $n") || { note "$saw; PR #$n: the harness gave no skill command; not started"; return 1; }
	sed "${ssed[@]}" "${ased[@]}" -e "s|@CMD@|$(sedesc "$cmd")|g" -e "s|@N@|$n|g" -e "s|@REPO@|$repo|g" -e "s|@DIR@|$d|g" -e "s|@WT@|$wt|g" \
		-e "s|@LOOP@|$here/loop.sh|g" -e "s|@VERSION@|$vsub|g" -e "s|@SIGNATURE@|$ssub|g" "$here/$tmpl" >"$d/unattended.md"
	echo "$mainc $head" >"$d/from"
	[ -z "$nid" ] || echo "$nid" >"$d/node"
	launch "$wt" "$d" "$cmd" orchestrator || return 1
	say "$saw; started update of PR #$n in $wt, pid $pid, start $(starts_of "$d") of 2${lnote:+, $lnote}${turn_note:+; $turn_note}"
}

# fb_blocked <unit dir> <PR>: feedback for the unit's PR must wait: its own session runs, or a session of pr/<PR>/
# (an update of the same PR), or it has FAILED, WAITING-PR or a QUESTION.md without ANSWER.md, or (a node's PR) its
# node-PR update (pr/<PR>/node) asked a QUESTION.md that has no ANSWER.md yet.
fb_blocked() {
	[ -e "$1/session.pid" ] || [ -e "$state/pr/$2/session.pid" ] || [ -e "$1/paused" ] || [ -e "$state/pr/$2/paused" ] || [ -e "$1/FAILED" ] || [ -e "$1/WAITING-PR" ] ||
		{ [ -e "$1/QUESTION.md" ] && [ ! -e "$1/ANSWER.md" ]; } ||
		{ [ "$1" != "$state/pr/$2" ] && [ -e "$state/pr/$2/node" ] && [ -e "$state/pr/$2/QUESTION.md" ] && [ ! -e "$state/pr/$2/ANSWER.md" ]; }
}

# fbsay <name> <text>: a failure of start_feedback, said once per streak of the same failure of a unit (not note: that
# would alternate with "nothing ready" and break the idle loop's one-line-per-10-minutes rule).
declare -A fb_said=()
fbsay() { [ "${fb_said[$1]:-}" = "${2#*; }" ] || { say "$2"; fb_said[$1]=${2#*; }; }; }

# start_feedback <node|spec> <node ID, or PR number for spec> <PR> <branch> <saw>: start the feedback session of a PR's
# unit (/noodlebot:node --feedback <PR> in the node's worktree, /noodlebot:triage --feedback <PR> (/noodlebot:adopt --feedback <PR> for a spec/adopt* PR) in worktrees/<name>/pr-<PR>,
# in the triage's slot). Nothing is handed over (the PR's feedback is not appended and its record not advanced) unless
# the session starts; a unit that already has a FEEDBACK.md (a restart, or the start after an answer) keeps it as it is.
# A node's branch may be held by a leftover update worktree (pr-<N>): free_branch detaches it, as for start_node, before
# anything is handed over, and node/<ID>/detached is removed once the node's worktree is back on the branch.
# fbnew (set by tick_run) says which PRs have new feedback this tick.
start_feedback() {
	local t=$1 key=$2 n=$3 br=$4 saw=$5 d wt name skill cmd released list u ni pn='' ans blk ansed aline
	if [ "$t" = node ]; then
		scope_check "$key" "$key" "fbnode|$key|$n|$br" || return 1
		d=$state/node/$key wt=$wtroot/$key name=$key skill=node
	else
		scope_check "PR#$n" "PR #$n" "fbspec|$n|$br" || return 1
		d=$state/pr/$n wt=$wtroot/pr-$n name="PR #$n" skill=triage; is_adopt_br "$br" && skill=adopt
	fi
	cmd=$(python3 -I -B "$here/harness.py" skill-command "$skill" "--feedback $n") || { fbsay "$name" "$saw; $name: the harness gave no skill command; feedback not started"; return 1; }
	mkdir -p "$d"
	fb_blocked "$d" "$n" && return 1
	role_start_held "$d" "$saw" && return 1
	[ "$t" = node ] || [ -z "$triaging" ] || return 1
	[ -r "$here/unattended-feedback.md" ] || { fbsay "$name" "$saw; $name: no unattended-feedback.md; feedback not started"; return 1; }
	# a leftover update worktree (pr-<N>) may still have the node's branch: freed first (as start_node does), so a failure hands nothing over
	if [ "$t" = node ]; then free_branch "$br" "$wt" "$saw; $name" 'pr-*' || return 1
	elif role_branch_held "$br" "$saw; $name"; then return 1; fi
	released=$(sh "$here/release-markers.sh" "$d") || { fbsay "$name" "$saw; releasing $name's markers failed"; return 1; }
	if [ -n "$released" ]; then set_starts "$d" 0; say "$saw; $name: $(echo "$released" | paste -sd';')"; fi
	# A hand-over is due: no run is in flight while it happens (the run is stopped, which is not waiting on it, and a killed run
	# hands nothing over), and N.md and N.next are put back from the copies made when the whole run was read, so a run killed
	# between writing the two (or an orphan's write) cannot leave a FEEDBACK.md that `mark` does not record.
	if [ -n "${fbnew[$n]:-}" ]; then
		fb_stop
		if [ -s "$state/feedback-carry/$n.md" ] && [ -s "$state/feedback-carry/$n.next" ]; then
			cp -f "$state/feedback-carry/$n.next" "$state/feedback/$n.next" && cp -f "$state/feedback-carry/$n.md" "$state/feedback/$n.md" ||
				{ fbsay "$name" "$saw; $name: restoring the feedback of PR #$n failed; not started"; return 1; }
		else unset "fbnew[$n]"; fi
	fi
	# new items are handed over below and start the count again; a restart (pending FEEDBACK.md) keeps its 2-starts limit
	if [ -z "${fbnew[$n]:-}" ] || [ ! -s "$state/feedback/$n.md" ]; then
		[ "$(starts_of "$d")" -lt 2 ] || { fbsay "$name" "$saw; $name has feedback but has used 2 starts; not started"; return 1; }
	fi
	if [ "$t" = node ]; then
		if [ ! -d "$wt" ]; then
			git -C "$clone" worktree add -q -b "$br" "$wt" "origin/$br" 2>/dev/null ||
				git -C "$clone" worktree add -q "$wt" "$br" || { fbsay "$name" "$saw; worktree for $name failed"; return 1; }
		fi
		save_leftover "$key" "$wt" "$d" "$saw" || return 1
		# on the PR's branch, brought to origin/<branch>: unpushed commits that origin/<branch> has not got stay when it
		# is only ahead; commits that diverged from it are kept under refs/noodlebot/leftover/ and the branch is reset
		# a worktree free_branch detached (an update took the branch; node/<ID>/detached) goes back on the branch: commits of
		# its own that the branch lacks stay on it when the branch is behind them, else are kept under refs/noodlebot/leftover/
		if [ "$(cat "$d/detached" 2>/dev/null)" = "$br" ] && ! git -C "$wt" symbolic-ref -q HEAD >/dev/null &&
			git -C "$clone" rev-parse -q --verify "refs/heads/$br" >/dev/null &&
			! git -C "$wt" merge-base --is-ancestor HEAD "refs/heads/$br" 2>/dev/null; then
			if git -C "$wt" merge-base --is-ancestor "refs/heads/$br" HEAD 2>/dev/null; then
				git -C "$wt" checkout -q -B "$br" HEAD 2>/dev/null ||
					{ fbsay "$name" "$saw; $name: putting its worktree back on $br failed; feedback not started"; return 1; }
			else
				local dref=refs/noodlebot/leftover/$key/$(date -u +%Y%m%dT%H%M%SZ)-detached
				git -C "$wt" update-ref "$dref" HEAD && git -C "$wt" checkout -q "$br" 2>/dev/null ||
					{ fbsay "$name" "$saw; $name: putting its worktree back on $br failed; feedback not started"; return 1; }
				say "$saw; $name: its worktree's commits were not on $br; kept at $dref"
			fi
		fi
		{ [ "$(git -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null)" = "$br" ] || git -C "$wt" checkout -q "$br"; } 2>/dev/null ||
			{ fbsay "$name" "$saw; $name: checking out $br failed; feedback not started"; return 1; }
		rm -f "$d/detached"
		if ! { git -C "$wt" merge-base --is-ancestor "origin/$br" HEAD || git -C "$wt" merge -q --ff-only "origin/$br"; } 2>/dev/null; then
			local lref=refs/noodlebot/leftover/$key/$(date -u +%Y%m%dT%H%M%SZ)
			git -C "$wt" update-ref "$lref" HEAD && git -C "$wt" reset -q --hard "origin/$br" 2>/dev/null ||
				{ fbsay "$name" "$saw; $name: bringing its worktree to origin/$br failed; feedback not started"; return 1; }
			say "$saw; $name: its commits had diverged from origin/$br; kept at $lref, worktree reset to origin/$br"
		fi
	elif [ -d "$wt" ]; then
		{ git -C "$wt" merge --abort; git -C "$wt" checkout -q -f -B "$br" "origin/$br" &&
			git -C "$wt" reset -q --hard "origin/$br" && git -C "$wt" clean -qfd; } 2>/dev/null ||
			{ fbsay "$name" "$saw; resetting the worktree of PR #$n failed; feedback not started"; return 1; }
	else
		git -C "$clone" worktree add -q -B "$br" "$wt" "origin/$br" || { fbsay "$name" "$saw; worktree for PR #$n failed"; return 1; }
	fi
	# hand over: append the PR's new feedback to the unit's FEEDBACK.md, then advance the PR's record
	if [ -n "${fbnew[$n]:-}" ] && [ -s "$state/feedback/$n.md" ]; then
		# the file is in place before the record advances: a death in between leaves a duplicate, never a loss
		local had=0; [ -s "$d/FEEDBACK.md" ] && cp -p "$d/FEEDBACK.md" "$d/FEEDBACK.md.old" && had=1
		fb_review   # the reviewer's options (G13), read for this run of feedback.py (mark counts the rounds)
		if { [ "$had" = 0 ] || { cat "$d/FEEDBACK.md"; echo; }; cat "$state/feedback/$n.md"; } >"$d/FEEDBACK.md.tmp" &&
			mv -f "$d/FEEDBACK.md.tmp" "$d/FEEDBACK.md" &&
			python3 -I "$here/feedback.py" --repo "$repo" --state "$state" --owner "$owner" --prs "$state/open-prs.tsv" --limit "$open_limit" "${fbrv[@]}" mark "$n"; then
			rm -f "$d/FEEDBACK.md.old"
		else
			rm -f "$d/FEEDBACK.md.tmp"
			if [ "$had" = 1 ]; then mv -f "$d/FEEDBACK.md.old" "$d/FEEDBACK.md"; else rm -f "$d/FEEDBACK.md"; fi
			fbsay "$name" "$saw; $name: handing over the feedback of PR #$n failed; not started"; return 1
		fi
		unset "fbcarry[$n]" "fbnew[$n]"; rm -f "$state/feedback-carry/$n.md" "$state/feedback-carry/$n.next"
		set_starts "$d" 0
	fi
	[ -s "$d/FEEDBACK.md" ] || { fbsay "$name" "$saw; $name: no FEEDBACK.md; feedback not started"; return 1; }
	[ "$t" = node ] && [[ $br == node/$key-followup-* ]] && ! fu_branch "$d" >/dev/null && echo "$br" >"$d/FOLLOWUP"
	ni=$(grep -c '^kind: ' "$d/FEEDBACK.md")
	while read -r u; do list+="${list:+\n}- $(sedesc "$u")"; done < <(sed -n 's/^url: //p' "$d/FEEDBACK.md")
	# a spec PR's start that released the owner's answer carries it: the template's @ANSWER@ line becomes a block written from
	# ANSWER.md's lines by read, not by sed, so & | \ and @N@ in the answer stay as written; otherwise the line is deleted
	ans=$(printf '%s\n' "$released" | sed -n "s/^released the owner's answer (\(.*\))\$/\1/p")
	blk=$d/answer.block
	ansed=(-e '/^@ANSWER@$/d')
	if [ "$t" = spec ] && [ -n "$ans" ]; then
		{ printf '%s\n' "The owner answered this run's earlier question, $d/answered/$ans-QUESTION.md. The owner's answer, every line of it as written, is the answer to apply in this run:" &&
			while IFS= read -r aline || [ -n "$aline" ]; do printf '%s\n' "$aline"; done <"$d/answered/$ans-ANSWER.md"; } >"$blk" &&
			ansed=(-e "/^@ANSWER@\$/{r $blk" -e 'd}') ||
			{ rm -f "$blk"; fbsay "$name" "$saw; $name: rendering unattended-feedback.md failed; not started"; return 1; }
	fi
	site_sed
	answers_sed "$br"
	sed "${ssed[@]}" "${ased[@]}" "${ansed[@]}" -e "s|^@ITEMS@\$|${list:-- (none)}|" -e "s|@N@|$n|g" -e "s|@REPO@|$repo|g" -e "s|@DIR@|$(sedesc "$d")|g" -e "s|@WT@|$(sedesc "$wt")|g" \
		-e "s|@BR@|$(sedesc "$br")|g" -e "s|@FB@|$(sedesc "$d/FEEDBACK.md")|g" -e "s|@CMD@|$(sedesc "$cmd")|g" -e "s|@LOOP@|$here/loop.sh|g" \
		-e "s|@VERSION@|$vsub|g" -e "s|@SIGNATURE@|$ssub|g" "$here/unattended-feedback.md" >"$d/unattended.md" ||
		{ rm -f "$blk"; fbsay "$name" "$saw; $name: rendering unattended-feedback.md failed; not started"; return 1; }
	rm -f "$blk"
	unset "fb_said[$name]"
	launch "$wt" "$d" "$cmd" orchestrator feedback || return 1
	echo feedback >"$d/session.kind"
	if [ "$t" = node ]; then live+=("$pid $key"); pn="feedback session of $name on PR #$n"
	else live+=("$pid $n"); triaging=$n; pn="feedback session of $name"; fi
	say "$saw; started $pn ($ni items) in $wt, pid $pid, start $(starts_of "$d") of 2${lnote:+, $lnote}${turn_note:+; $turn_note}"
}

# graph_clash <branch>: origin/<branch>'s graph gives an ID of origin/main's graph to a node of another name.
graph_clash() {
	git -C "$clone" show "origin/main:docs/graph.yaml" >"$state/graph.main.yaml" 2>/dev/null &&
		git -C "$clone" show "origin/$1:docs/graph.yaml" >"$state/graph.pr.yaml" 2>/dev/null &&
		python3 -I -c '
import sys, yaml
def pairs(f):
    return {n["id"]: n["name"] for n in (yaml.safe_load(open(f)) or {}).get("nodes", [])}
try:
    m, b = pairs(sys.argv[1]), pairs(sys.argv[2])
except Exception:
    sys.exit(1)
sys.exit(0 if any(i in m and m[i] != nm for i, nm in b.items()) else 1)' "$state/graph.main.yaml" "$state/graph.pr.yaml"
}

# next_update: every bot spec/* PR and node/* PR (one line each: number, branch, main, head, and for a node
# PR its node ID) that needs an update (a spec PR: CONFLICTING, or a clash of IDs with main; a node PR:
# CONFLICTING; UNKNOWN waits), has no FAILED and is not held by a finished update of the same main and head.
# A node PR whose node has a running session, or whose update runs or asked a question not yet answered
# (QUESTION.md without ANSWER.md), is left out. With ~/.config/noodlebot/spec-update-approved (G17) a spec PR is listed only when
# spec_update.py check says update (approved at its head, nothing outstanding); a held spec PR with feedback gets its feedback
# session in the feedback step.
next_update() {
	local n br oid bot mg mainc nid sfb rlogin out
	mainc=$(git -C "$clone" rev-parse -q --verify origin/main) || return 1
	while read -r n br oid bot mg; do
		[ "$bot" = true ] || continue
		[ -e "$state/pr/$n/FAILED" ] && continue
		[ -e "$state/pr/$n/paused" ] && continue   # T09: a paused update is its session's, not listed
		if [[ $br == spec/* ]]; then
			[ "$(cat "$state/pr/$n/done" 2>/dev/null)" = "$mainc $oid" ] && continue
			if [ "$mg" = CONFLICTING ] || { [ "$mg" = MERGEABLE ] && graph_clash "$br"; }; then
				# G17: with spec-update-approved, only a PR that spec_update.py finds approved at its head, nothing outstanding, is listed
				if [ -e "$HOME/.config/noodlebot/spec-update-approved" ]; then
					sfb=(); rlogin=''
					[ -z "${fbcarry[$n]:-}" ] || sfb+=(--feedback)   # new feedback not yet handed over (fbcarry)
					{ IFS= read -r rlogin <"$HOME/.config/noodlebot/reviewer-login"; } 2>/dev/null
					rlogin=${rlogin%"${rlogin##*[![:space:]]}"}   # trailing blanks and CR trimmed, as fb_review does
					[ -z "$rlogin" ] || sfb+=(--reviewer "$rlogin")
					out=$(python3 -I "$here/spec_update.py" --repo "$repo" --state "$state" --owner "$owner" "${sfb[@]}" \
						check "$n" "$oid" 2>>"$state/report.log") && [ "$out" = update ] || continue
				fi
				echo "$n $br $mainc $oid"
			fi
		elif [[ $br == node/* ]] && [ "$mg" = CONFLICTING ]; then
			nid=${br#node/}; nid=${nid%%-*}
			[ -e "$state/pr/$n/session.pid" ] && continue
			[ -e "$state/pr/$n/QUESTION.md" ] && [ ! -e "$state/pr/$n/ANSWER.md" ] && continue
			[ -e "$state/node/$nid/session.pid" ] && alive "$(cat "$state/node/$nid/session.pid")" "$nid" && continue
			[ -e "$state/node/$nid/paused" ] && continue   # T09: the node's own session is paused
			# only an answered question (QUESTION.md and ANSWER.md) lifts the hold of a finished update
			{ [ ! -e "$state/pr/$n/QUESTION.md" ] || [ ! -e "$state/pr/$n/ANSWER.md" ]; } &&
				[ "$(cat "$state/pr/$n/done" 2>/dev/null)" = "$mainc $oid" ] && continue
			echo "$n $br $mainc $oid $nid"
		fi
	done <"$state/open-prs.tsv"
}

# followup_done <saw>: a follow-up whose PR (on its follow-up branch) is merged is done: its FOLLOWUP
# marker moves into answered/ (a running session was stopped by stop_done before).
followup_done() {
	local f d id br prn ts
	for f in "$state"/node/*/FOLLOWUP; do
		d=$(dirname "$f") id=$(basename "$d")
		br=$(fu_branch "$d") || continue
		prn=$(awk -v b="$br" '$2 == b { print $1 }' "$state/merged-prs.tsv" | sort -n | tail -n1)
		[ -n "$prn" ] || continue
		ts=$(date -u +%Y%m%dT%H%M%SZ)
		mkdir -p "$d/answered"
		mv "$f" "$d/answered/$ts-FOLLOWUP" && say "$1; $id: its follow-up PR #$prn is merged, the follow-up is done"
	done
}

# pr_gone <saw>: a node-PR update's question (pr/<N>/ with a node file) whose PR is no longer open (the owner
# merged, closed or fixed it by hand) holds nothing more: QUESTION.md and ANSWER.md, whichever exist, move into
# pr/<N>/answered/<UTC timestamp>-*, one status-log event each PR. Only from the whole open-PR list (every author,
# every state of mergeable): a list as long as its --limit may be cut short, and then nothing moves. A pr/<N>/
# with a session running keeps its files until the session's end is handled.
pr_gone() {
	local d n ts f moved
	[ "$(wc -l <"$state/open-prs.tsv")" -lt "$open_limit" ] || return 0
	for d in "$state"/pr/*/; do
		d=${d%/} n=$(basename "$d")
		[ -e "$d/node" ] && [ ! -e "$d/session.pid" ] && [ ! -e "$d/paused" ] || continue
		[ -e "$d/QUESTION.md" ] || [ -e "$d/ANSWER.md" ] || continue
		cut -d' ' -f1 "$state/open-prs.tsv" | grep -qxF "$n" && continue
		ts=$(date -u +%Y%m%dT%H%M%SZ) moved=''
		mkdir -p "$d/answered" || continue
		for f in QUESTION.md ANSWER.md; do
			[ -e "$d/$f" ] && mv "$d/$f" "$d/answered/$ts-$f" && moved="$moved${moved:+ and }$f"
		done
		[ -z "$moved" ] || say "$1; PR #$n is no longer open: released its $moved into answered/ ($ts)"
	done
}

# cleanup_merged: a merged node's worktree is not needed again. Keep its evidence (out/node/<ID>)
# under $NOODLEBOT_DATA/state/archive/<ID>-out (a follow-up's, when that exists, under <ID>-out-<UTC time>) and remove the worktree;
# files a container made belong to podman's subordinate ids, so plain rm may need podman unshare.
# A follow-up in progress (FOLLOWUP marker) keeps its worktree.
cleanup_merged() {
	local id wt arch
	for id in $merged; do
		wt=$wtroot/$id
		[ -d "$wt" ] && [ ! -e "$state/node/$id/session.pid" ] && [ ! -e "$state/node/$id/paused" ] && ! fu_branch "$state/node/$id" >/dev/null || continue
		role_unit_free "$state/node/$id" "merged worktree cleanup" || continue
		mkdir -p "$state/archive"
		arch=$id-out
		[ -e "$state/archive/$arch" ] && arch=$id-out-$(date -u +%Y%m%dT%H%M%SZ)
		[ -d "$wt/out/node/$id" ] && [ ! -e "$state/archive/$arch" ] && mv "$wt/out/node/$id" "$state/archive/$arch"
		rm -rf "$wt" 2>/dev/null || podman unshare rm -rf "$wt" 2>/dev/null
		role_prune "$wt"
		if [ -d "$wt" ]; then note "$id merged, but removing its worktree failed"
		else say "$id merged: removed its worktree, evidence kept in state/archive/$arch"; fi
	done
}

# report: after each tick (reusing its token, so no extra token request), mirror the state to the GitHub status issue and take the owner's answers
# from it (report.py). Returns 3 when it wrote an ANSWER.md, so the loop ticks again at once. Its
# failures go to report.log only: the scheduler never depends on it.
report() {
	local p
	[ "${SCHED_REPORT:-1}" = 1 ] || return 0
	[ -n "$tick_forge" ] || return 0   # the tick had no token or did not reach GitHub
	site_links
	# S19-AC-6: report.py's start clause reads the auth holds as their records stand (<root>/state/auth-hold/), so a hold whose credential file has
	# changed ends first (auth_held: its record goes, and the change is said once); a profile still held stands, and no path is printed.
	for p in ${cap_order//,/ }; do auth_held "$p"; done
	timeout 120 python3 -I "$here/report.py" --repo "$repo" --state "$state" --owner "$owner" --worktrees "$wtroot" \
		--version "$version" --signature "$signature" ${site_addr:+--site "$site_addr"} $([ "$pickup_on" = 1 ] && echo --pickup) \
		2>&1 | sed "s/^/$(date -u +%FT%TZ) /" >>"$state/report.log"
}

# probe_age <file> [<profile>]: the age in seconds of the newest observation among the windows of usage.json (or of the profile's entry
# of capacities.json); fails when there is none.
probe_age() {
	python3 -I -B -c '
import json, sys, time
try:
    d = json.load(open(sys.argv[1]))
    if len(sys.argv) > 2: d = d["profiles"][sys.argv[2]]
    t = max(w["observed"] for w in d["windows"].values() if isinstance(w.get("observed"), (int, float)))
except Exception:
    sys.exit(1)
print("%.3f" % (time.time() - t))' "$@"
}
# probe_gate [<every>]: the machine-wide interval of the probe (state/probe.last, the time of the last one, under flock on state/capacities.lock
# as the capacity record's own writes are): with <every> seconds it succeeds, and records now, only when the last probe is at least that far
# back; without it records now.
probe_gate() {
	local f=$root/state/probe.last now last=0
	{
		flock 8 || return 1
		now=$(date +%s.%N)
		if [ $# -gt 0 ]; then
			{ read -r last <"$f"; } 2>/dev/null
			[[ $last =~ ^[0-9]+([.][0-9]+)?$ ]] || last=0
			awk -v n="$now" -v l="$last" -v e="$1" 'BEGIN { exit !(n - l >= e) }' || return 1
		fi
		echo "$now" >"$f.tmp" && mv -f "$f.tmp" "$f"
	} 2>/dev/null 8>>"$root/state/capacities.lock"
}
# probe_step <saw>: the usage probe (T06; see the header), right after the throttle step. Only while the throttle holds for soft holds alone
# (usage.json says hard false; with profiles a priority selection took a profile), the newest reading of the held profile is older than
# USAGE_PROBE_AGE and no probe started within USAGE_PROBE_EVERY (any loop of the root; counted from the last one's end): one small-model
# start of usage-probe.md runs here in the foreground, in state/<name>/probe/<UTC stamp>/, with its stream in session.jsonl, where usage.py
# reads it. With profiles it takes the profile's capacity first (a claim under state/<name>/probe that the loop holds, a running session until
# cap_end settles it like a session's end: a probe that started and has no result is charged as unknown; one that never ran is released).
# It takes no start, no queue turn and no SCHED_MAX slot. A failed probe is one status line per streak; it keeps the hold and the age.
# S27: with profiles, whether the held profile's harness has the small-model start is asked under SCHED_PROFILE=<it> (harness.py small,
# once per profile: probe_small), before any claim. A profile without it gets no probe and no claim, and the status log says once per
# streak that its harness has no small-model start. The streak (probe_skipped, the profile said) is kept simple: it ends when the throttle
# releases, the profile is no longer soft-held, another profile is held, or its reading is no longer stale; the next streak says it again.
probe_step() {
	# S27: a streak ends when the throttle releases, no soft hold is on its profile, or another profile is held
	[ -z "$probe_skipped" ] || { [ "$throttled" = 1 ] && [ "$cap_soft" = 1 ] && [ "$cap_soft_prof" = "$probe_skipped" ]; } || probe_skipped=''
	[ "$pol_hold" = 1 ] && return 0   # S7 (S23-AC-7, T06-AC-14): under a policy hold no probe starts and no profile is claimed for one
	[ "$throttled" = 1 ] && [ "${USAGE_PROBE:-1}" != 0 ] && [ "$probe_on" != 0 ] || return 0
	local saw=$1 src who='' age max=${USAGE_PROBE_AGE:-900} every=${USAGE_PROBE_EVERY:-300} dir prof='' rc=0 key=$state/probe
	if [ -n "$cap_order" ]; then
		[ "$cap_soft" = 1 ] || return 0
		src=$root/state/capacities.json who=$cap_soft_prof
	else
		src=$root/state/usage.json
		grep -q '"hard": *false' "$src" 2>/dev/null || return 0   # "hard" is in usage.json with a hold only
	fi
	[[ $max =~ ^[0-9]+([.][0-9]+)?$ ]] || max=900
	[[ $every =~ ^[0-9]+([.][0-9]+)?$ ]] || every=300
	age=$(probe_age "$src" $who) && awk -v a="$age" -v m="$max" 'BEGIN { exit !(a > m) }' || { probe_skipped=''; return 0; }
	if [ -n "$cap_order" ]; then
		[ -f "$here/usage-probe.md" ] || return 0   # no prompt: no probe and no line, as before
		if [ -z "${probe_small[$who]:-}" ]; then   # S27: the held profile's harness, asked under its own profile, once per profile
			probe_small[$who]=0
			env SCHED_PROFILE=$who python3 -I -B "$here/harness.py" small >/dev/null 2>&1 && probe_small[$who]=1
		fi
		if [ "${probe_small[$who]}" = 0 ]; then
			[ "$probe_skipped" = "$who" ] || say "$saw; usage probe: profile $who's harness has no small-model start; no probe (the hold releases on the next reading or its reset)"
			probe_skipped=$who
			return 0
		fi
		probe_skipped=''
		cap_kind=probe cap_sel "$key" priority held || return 0
		prof=$cap_prof
	elif [ "$probe_on" = -1 ]; then   # once: the prompt is here and the harness has the small-model start
		probe_on=0
		[ -f "$here/usage-probe.md" ] && python3 -I -B "$here/harness.py" small >/dev/null 2>&1 && probe_on=1
		[ "$probe_on" = 1 ] || return 0
	fi
	if probe_gate "$every"; then
		dir=$state/probe/$(date -u +%Y%m%dT%H%M%SZ)
		find "$state/probe" -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} + 2>/dev/null   # usage.py reads a week of logs
		if mkdir -p "$state/probe" && mkdir "$dir"; then
			say "$saw; usage probe: the reading is ${age%.*} s old under a soft hold; probing${prof:+ under profile $prof}"
			env ${prof:+SCHED_PROFILE=$prof} timeout 120 python3 -I -B "$here/harness.py" small-start "$dir" "$here/usage-probe.md" \
				</dev/null 9>&- >"$dir/session.jsonl" 2>"$dir/session.stderr" || rc=$?
			probe_gate   # the interval counts from the end of this probe
			[ -z "$prof" ] || cap_end "$key" "$prof" "$dir"
			if [ "$rc" = 0 ]; then probe_failed=0; [ -z "$prof" ] || balance_clear "$prof" "$saw"   # S19-AC-14: a successful probe ends a balance hold
			elif [ "$probe_failed" = 0 ]; then say "$saw; usage probe failed (rc $rc, see $dir/session.stderr): the hold stays"; probe_failed=1
			fi
			return 0
		fi
	fi
	[ -z "$prof" ] || cap_release "$key" "$prof"
	return 0
}

# pickup: after report, one pickup run when report.py left items for it (pickup.py run; its budget and ceiling decide whether it starts). Each
# stdout line is one status event; its stderr goes to report.log. Returns 3 when the run recorded an answer, so the loop ticks again
# at once. A failure never stops the tick. S23: with the owner's policy file the run takes the pickup role (see the header). With profiles
# (T06) the run first takes a profile's capacity (a priority selection: a soft hold does not
# refuse it; with none eligible no run starts and the item stays pending; the loop holds the claim, a running session until its end), runs
# under that profile and is settled at its end like a session (a run that started and has no result is charged as unknown).
# With the policy file, its copy is checked under that profile too when it is not the selected one; a copy not valid under it
# releases the claim and starts no run (S23-AC-5 with T06-AC-14).
pickup() {
	[ "$pol_hold" = 1 ] && return 0   # S23: under a policy hold no small session runs
	[ "$pickup_on" = 1 ] && [ "${SCHED_REPORT:-1}" = 1 ] && [ -n "$tick_forge" ] || return 0
	local out line rc=0 prof='' key=$state/pickup mark=$state/pickup.mark run='' d pm pmt mrc pmenv=()
	compgen -G "$state/pickup/pending/*.json" >/dev/null || return 0   # report.py left nothing for it (a pending file stays until its item is handled)
	if [ -e "$HOME/.config/noodlebot/models.json" ]; then   # S23: the copy is made and checked here; pickup.py reads only the copy
		pm=$state/pickup/models.json pmt=$state/pickup/models.json.$$.tmp
		{ [ -f "$HOME/.config/noodlebot/models.json" ] && cp "$HOME/.config/noodlebot/models.json" "$pmt" && mv -f "$pmt" "$pm"; } 2>/dev/null; mrc=$?   # a regular file only: cp would block on a FIFO
		if [ "$mrc" != 0 ]; then rm -f "$pmt"; echo "$(date -u +%FT%TZ) pickup: the model policy file cannot be copied to $pm (exit $mrc): no pickup run this tick" >>"$state/report.log"; return 0; fi
		mcheck "$pm" "$sel_profile" >/dev/null 2>&1; mrc=$?   # S32: with the catalog when it exists
		if [ "$mrc" != 0 ]; then echo "$(date -u +%FT%TZ) pickup: the model policy copy $pm is not valid (models.py check exit $mrc): no pickup run this tick" >>"$state/report.log"; return 0; fi
		# S32: a version 2 copy is not given to the run (S24 reads the version 1 pairs of NOODLEBOT_MODELS; a routed run has its pick instead)
		[ "$route_on" = 1 ] || pmenv=(NOODLEBOT_MODELS="$pm" NOODLEBOT_MODEL_ROLE=pickup)
	fi
	rm -f "$key/route.json"   # S32: the run's route is this tick's pick, never an earlier one; pickup.py copies it into the run's folder
	if [ "$route_on" = 1 ]; then
		route_start "$key" pickup pickup priority || return 0   # S32: the router's pick for the run; its claim is the run's (settled below, as a profile's)
		prof=$lprof
		: >"$mark"
	elif [ -n "$cap_order" ]; then
		cap_kind=pickup cap_sel "$key" priority held || {
			[ "${cap_said[$key]:-}" = "$cap_why" ] || { cap_said[$key]=$cap_why; say "pickup: no run, no profile can take it: $cap_why"; }
			return 0
		}
		unset "cap_said[$key]"
		prof=$cap_prof
		: >"$mark"
		if [ "${#pmenv[@]}" != 0 ] && [ "$prof" != "$sel_profile" ]; then   # the copy is checked under the profile the run takes (S23-AC-5)
			python3 -I "$here/models.py" check "$pm" --profile "$prof" >/dev/null 2>&1; mrc=$?
			if [ "$mrc" != 0 ]; then cap_release "$key" "$prof"; rm -f "$mark"; echo "$(date -u +%FT%TZ) pickup: the model policy copy $pm is not valid (models.py check exit $mrc): no pickup run this tick" >>"$state/report.log"; return 0; fi
		fi
	fi
	if [ "$route_on" = 1 ] && [ -n "${pm:-}" ] && [ -n "$prof" ] && [ "$prof" != "$sel_profile" ]; then   # S32: the copy is checked under the pool its pick takes, as the S23 branch does
		mcheck "$pm" "$prof" >/dev/null 2>&1; mrc=$?
		if [ "$mrc" != 0 ]; then cap_release "$key" "$prof"; rm -f "$mark" "$key/route.json"; echo "$(date -u +%FT%TZ) pickup: the model policy copy $pm is not valid (models.py check exit $mrc): no pickup run this tick" >>"$state/report.log"; return 0; fi
	fi
	rm -f "$state/pickup/answered"
	out=$(env NOODLEBOT_DATA="$root" ${prof:+SCHED_PROFILE=$prof} "${pmenv[@]}" timeout 150 python3 -I "$here/pickup.py" --repo "$repo" --state "$state" --owner "$owner" --clone "$clone" \
		--worktrees "$wtroot" --version "$version" --signature "$signature" run 2>>"$state/report.log") || rc=$?
	if [ -n "$prof" ]; then   # the run's folder is the one whose items.json is newer than the marker; none: no run was made
		for d in "$state"/pickup/[0-9]*/; do [ "${d}items.json" -nt "$mark" ] && run=${d%/}; done
		if [ -n "$run" ]; then cap_end "$key" "$prof" "$run"; else cap_release "$key" "$prof"; fi
		rm -f "$mark"
	fi
	while IFS= read -r line; do [ -z "$line" ] || say "$line"; done <<<"$out"
	[ "$rc" = 0 ] || [ "$rc" = 1 ] || echo "$(date -u +%FT%TZ) pickup.py exited $rc" >>"$state/report.log"
	[ ! -e "$state/pickup/answered" ] || return 3
	return 0
}

# publish: after report, send the status site to the gist (site.py publish). The gist token is read
# into the one command's environment only. A failure never stops the tick: its first one after a
# success or the start is a status line, the rest go to site.log only.
site_usage='' site_state='' site_off=0
publish() {
	[ "${SCHED_SITE:-1}" != 0 ] || return 0
	forge_has site || return 0   # the forge cannot take a site: the start's "lacks site" line said so
	local cfg=$HOME/.config/noodlebot gist repos st prev
	if [ ! -s "$cfg/gist" ] || [ ! -s "$cfg/gist-token" ]; then
		[ "$site_off" = 1 ] || say "status site off: no gist configured"
		site_off=1; return 0
	fi
	gist=$(head -n1 "$cfg/gist" | tr -d '[:space:]')
	repos=$cfg/repos
	[ -r "$repos" ] || { repos=$state/site-repos; echo "$repo" >"$repos"; }
	prev=$(wc -c 2>/dev/null <"$state/site.log" || echo 0)
	if GH_TOKEN="$(cat "$cfg/gist-token")" timeout 60 python3 -I "$here/site.py" publish --data-root "$root" --repos "$repos" \
			--gist "$gist" --throttle "$site_usage" 2>>"$state/site.log"; then
		[ "$site_state" != failed ] || say "status site: publishing again"
		site_state=ok
	else
		st=$?
		if [ "$site_state" != failed ]; then
			if [ "$st" = 124 ]; then st=timeout
			else st=$(tail -c +"$((prev + 1))" "$state/site.log" 2>/dev/null | sed -n 's/.*publish failed (\([^)]*\)).*/\1/p' | tail -n1)
			fi
			say "status site: publish failed (${st:-unknown})"
		fi
		site_state=failed
	fi
	return 0
}

# followup_branch <ID>: the branch for a new follow-up of a merged node: node/<ID>-followup-<n>, n one
# more than the highest among the clone's branches, origin's and the merged and closed PRs.
followup_branch() {
	local n
	n=$({ git -C "$clone" branch -a --format='%(refname:short)'; cut -d' ' -f2 "$state/merged-prs.tsv" "$state/closed-prs.tsv"; } 2>/dev/null |
		sed -n "s#^\(origin/\)\{0,1\}node/$1-followup-\([0-9][0-9]*\)\$#\2#p" | sort -n | tail -n1)
	echo "node/$1-followup-$((${n:-0} + 1))"
}

# wt_gitpath <wt> <name>: the absolute path of <name> in the worktree's git dir (index.lock, rebase-merge, ...).
wt_gitpath() {
	local p; p=$(git -C "$1" rev-parse --git-path "$2" 2>/dev/null) || return 1
	case $p in /*) echo "$p" ;; *) echo "$1/$p" ;; esac
}

# index_only <wt> <temp index> <tmp dir> <pathspec...>: content only in the real index (a staged edit or new
# file whose worktree copy equals HEAD or is missing) goes into the temp index, which holds the worktree.
index_only() {
	local wt=$1 ti=$2 t=$3 p take=(); shift 3
	local -A wtc=()
	GIT_INDEX_FILE=$ti git -C "$wt" diff --cached --name-only -z --no-renames --diff-filter=d HEAD >"$t/wtc" &&
		git -C "$wt" diff --cached --name-only -z --no-renames --diff-filter=AMT HEAD -- "$@" >"$t/staged" || return 1
	while IFS= read -r -d '' p; do wtc[$p]=1; done <"$t/wtc"
	while IFS= read -r -d '' p; do [ -n "${wtc[$p]:-}" ] || take+=("$p"); done <"$t/staged"
	[ "${#take[@]}" -gt 0 ] || return 0
	git -C "$wt" --literal-pathspecs ls-files -s -z -- "${take[@]}" >"$t/entries" &&
		GIT_INDEX_FILE=$ti git -C "$wt" update-index -z --index-info <"$t/entries"
}

# save_leftover <ID> <wt> <dir> <saw>: uncommitted changes in an existing worktree (modified, staged,
# deleted, untracked and not ignored) are written to <dir>/leftover/<UTC timestamp>.patch, then the
# worktree is reset to HEAD and the untracked files saved are removed. Sets leftover_patch to the patch
# file name (empty when the worktree is clean) and adds it to <dir>/leftover.pending, the patches no session
# was shown yet ("<name>", or "<name> <commit>" for one saved against a rebase's HEAD). Fails, resetting
# nothing, if the patch cannot be written; a reset that fails names the patch and git's error.
# out/node/<ID>/ is never saved, reset or cleaned. A stale index.lock is removed first; a rebase in
# progress is aborted after its changes are saved. A patch equal to the newest one is not written again.
leftover_patch=''
save_leftover() {
	local id=$1 wt=$2 d=$3 saw=$4 ts patch tmpd='' ex=() addex=() g rb='' ti='' empty=0 last again='' head
	ex=(":(exclude)out/node/$id") leftover_patch=''
	# git add -A fails on an excluded path that is ignored: there it adds out/node/<ID> and the temp index drops it again
	git -C "$wt" check-ignore -q "out/node/$id/x" || addex=("${ex[@]}")
	# no session of the node is alive here, so an index.lock is a stale one left by a killed git
	g=$(wt_gitpath "$wt" index.lock)
	if [ -n "$g" ] && [ -e "$g" ]; then
		rm -f "$g" || { note "$saw; $id: cannot remove a stale index.lock in its worktree; not started"; return 1; }
		say "$saw; $id: removed a stale index.lock in its worktree"
	fi
	for g in rebase-merge rebase-apply; do g=$(wt_gitpath "$wt" $g) && [ -e "$g" ] && rb=$g; done
	head=$(git -C "$wt" rev-parse --short HEAD 2>/dev/null)
	if [ -n "$(git -C "$wt" status --porcelain -- . "${ex[@]}" 2>/dev/null)" ]; then
		ts=$(date -u +%Y%m%dT%H%M%SZ) patch=$d/leftover/$ts.patch
		# a temporary index: HEAD plus the worktree (modified, deleted, untracked and not ignored) plus what is
		# in the real index only (a force-added ignored file, a tracked file matching an ignore pattern, a
		# staged edit or new file whose worktree copy is HEAD's or gone)
		if mkdir -p "$d/leftover" && tmpd=$(mktemp -d "$d/leftover/.tmp.XXXXXX") && ti=$tmpd/index &&
			GIT_INDEX_FILE=$ti git -C "$wt" read-tree HEAD &&
			GIT_INDEX_FILE=$ti git -C "$wt" add -A -- . "${addex[@]}" &&
			GIT_INDEX_FILE=$ti git -C "$wt" reset -q HEAD -- "out/node/$id" &&
			git -C "$wt" ls-files -z -- . "${ex[@]}" | GIT_INDEX_FILE=$ti git -C "$wt" update-index --add --remove -z --stdin &&
			index_only "$wt" "$ti" "$tmpd" . "${ex[@]}" &&
			GIT_INDEX_FILE=$ti git -C "$wt" diff --binary --cached HEAD >"$tmpd/patch" &&
			{ if [ ! -s "$tmpd/patch" ]; then empty=1
			elif last=$(ls "$d/leftover" | grep '\.patch$' | tail -n1) && [ -n "$last" ] && cmp -s "$tmpd/patch" "$d/leftover/$last"; then
				ts=${last%.patch} again=1   # an earlier tick saved these very changes and could not reset
			else [ ! -e "$patch" ] && mv "$tmpd/patch" "$patch"; fi; }; then
			rm -rf "$tmpd"
		else
			[ -n "$tmpd" ] && rm -rf "$tmpd"
			note "$saw; $id: cannot write the leftover patch for its uncommitted changes; not started"; return 1
		fi
		[ "$empty" = 1 ] || leftover_patch=$ts.patch
		if [ -n "$leftover_patch" ] && ! grep -q "^$leftover_patch\( \|\$\)" "$d/leftover.pending" 2>/dev/null; then
			echo "$leftover_patch${rb:+ $head}" >>"$d/leftover.pending" ||
				{ note "$saw; $id: cannot list leftover/$leftover_patch in leftover.pending; not started"; return 1; }
		fi
	fi
	# an interrupted merge, cherry-pick or revert is dropped (its changes are in the patch); the reset below
	# then brings index and worktree back to HEAD
	git -C "$wt" merge --quit >/dev/null 2>&1; git -C "$wt" cherry-pick --quit >/dev/null 2>&1; git -C "$wt" revert --quit >/dev/null 2>&1
	[ -n "$leftover_patch" ] || [ "$empty" = 1 ] || [ -z "$(git -C "$wt" status --porcelain -- . "${ex[@]}" 2>/dev/null)" ] || empty=1
	[ -n "$leftover_patch" ] || [ "$empty" = 1 ] || [ -n "$rb" ] || return 0
	if ! g=$(git -C "$wt" restore -q --source=HEAD --staged --worktree -- . "${ex[@]}" 2>&1 &&
		git -C "$wt" clean -fdq -e "/out/node/$id/" -- . "${ex[@]}" 2>&1); then
		g=$(printf '%s' "$g" | tr -s '\n\t' '  ')
		note "$saw; $id: ${leftover_patch:+uncommitted changes saved as leftover/$leftover_patch, but }resetting the worktree failed (${g:-git gave no reason}); not started"
		return 1
	fi
	if [ -n "$leftover_patch" ]; then
		say "$saw; $id: uncommitted changes of an earlier session ${again:+already }saved as leftover/$leftover_patch${rb:+ (against $head, the HEAD of a rebase in progress)} and the worktree reset"
	elif [ "$empty" = 1 ]; then
		say "$saw; $id: the staged changes of an earlier session left nothing to save; the worktree reset"
	fi
	# a rebase in progress (HEAD detached) is aborted: HEAD goes back to the branch, its tip unchanged; an am in
	# progress (it moves the branch itself) is only dropped
	if [ -n "$rb" ]; then
		if [ -e "$rb/applying" ]; then git -C "$wt" am --quit; else git -C "$wt" rebase --abort; fi >/dev/null 2>&1 ||
			{ note "$saw; $id: aborting the rebase in progress in its worktree failed; not started"; return 1; }
		say "$saw; $id: aborted the rebase in progress in its worktree; HEAD is $(git -C "$wt" symbolic-ref -q --short HEAD || echo detached) at $(git -C "$wt" rev-parse --short HEAD 2>/dev/null)"
	fi
}

# start_node <ID> <name> <saw> [followup]: start a ready node's session (/node, or the plugin's skill).
# A merged node's answer ("followup") starts on a branch of its own, node/<ID>-followup-<n>, which the
# FOLLOWUP marker keeps until its PR is merged.
start_node() {
	local id=$1 name=$2 saw=$3 kind=${4:-} d=$state/node/$1 wt=$wtroot/$1 released shipped skill=/noodlebot:node br=node/$1-$2 prompt=unattended.md fbr
	scope_check "$id" "$id" "node|$id" || return 1
	role_start_held "$d" "$saw" && return 1
	mkdir -p "$d"
	# A follow-up with no marker yet and a worktree here: the merged node's leftover. Hold it before the
	# answer is released (markers untouched), so cleanup_merged retries and a later tick starts it.
	if [ "$kind" = followup ] && ! fu_branch "$d" >/dev/null && [ -d "$wt" ]; then
		note "$saw; $id: a worktree not on its follow-up branch is in the way; not started"; return 1
	fi
	# a leftover update worktree (pr-<N>) may still have the branch: the node's session takes it back, without
	# the update's unpushed commits. Freed before the answer is released, so a failure leaves the markers in place.
	# (A new follow-up's branch is named below, one no worktree has: freed there.)
	fbr=$br; [ "$kind" = followup ] && { fbr=$(fu_branch "$d") || fbr=''; }
	[ -z "$fbr" ] || free_branch "$fbr" "$wt" "$saw; $id" 'pr-*' || return 1
	# An answer or a merged spec PR is new information: the node gets 2 fresh starts.
	released=$(sh "$here/release-markers.sh" "$d" "$state/closed-unmerged-prs.txt") || { note "$saw; releasing $id's markers failed"; return 1; }
	if [ -n "$released" ]; then set_starts "$d" 0; say "$saw; $id: $(echo "$released" | paste -sd';')"; fi
	[ "$(starts_of "$d")" -lt 2 ] || { note "$saw; $id ready but has used 2 starts; not started"; return 1; }
	if [ "$kind" = followup ]; then
		prompt=unattended-followup.md
		if br=$(fu_branch "$d"); then
			if [ -d "$wt" ] && ! on_branch "$wt" "$br" "$d"; then
				note "$saw; $id: a worktree not on its follow-up branch is in the way; not started"; return 1
			fi
		else
			br=$(followup_branch "$id"); echo "$br" >"$d/FOLLOWUP"
		fi
	fi
	[ -n "$fbr" ] || free_branch "$br" "$wt" "$saw; $id" 'pr-*' || return 1
	if [ ! -d "$wt" ]; then
		git -C "$clone" worktree add -q -b "$br" "$wt" origin/main 2>/dev/null ||
			git -C "$clone" worktree add -q "$wt" "$br" || { note "$saw; worktree for $id failed"; return 1; }
	fi
	local ncommits reason='' resume=0 rsed=() plist='' pn pb
	[ -r "$here/$prompt" ] || { note "$saw; $id: no $prompt; not started"; return 1; }
	save_leftover "$id" "$wt" "$d" "$saw" || return 1
	# detached by free_branch (an update took its branch; node/<ID>/detached names it): back onto the branch, now at
	# the update's pushed result; the tree is clean. A worktree detached otherwise is left as it is.
	if [ "$(cat "$d/detached" 2>/dev/null)" = "$br" ] && ! git -C "$wt" symbolic-ref -q HEAD >/dev/null &&
		git -C "$clone" rev-parse -q --verify "refs/heads/$br" >/dev/null; then
		git -C "$wt" merge-base --is-ancestor HEAD "refs/heads/$br" ||
			{ note "$saw; $id: its worktree is detached at commits $br lacks; not started"; return 1; }
		git -C "$wt" checkout -q "$br" || { note "$saw; $id: checking out $br failed; not started"; return 1; }
	fi
	rm -f "$d/detached"
	ncommits=$(git -C "$wt" rev-list --count origin/main..HEAD 2>/dev/null || echo 0)
	if [ "${ncommits:-0}" -gt 0 ] || [ -d "$wt/out/node/$id" ]; then
		resume=1
		reason=$(cut -d' ' -f2- "$d/stopped" 2>/dev/null | head -n1)
		# every patch no session was shown yet, one line each; a rebase's names the commit it applies to
		[ -s "$d/leftover.pending" ] && while read -r pn pb; do
			[ -f "$d/leftover/$pn" ] || continue
			plist+="${plist:+\n}    - $(sedesc "$state/node/$id/leftover/$pn")${pb:+ (it applies to commit $(sedesc "$pb"), the HEAD of a rebase in progress when it was saved, not the branch tip)}"
		done <"$d/leftover.pending"
		rsed=(-e "s|@REASON@|$(sedesc "$reason")|g" -e "s|@COMMITS@|${ncommits:-0}|g" -e "s|^@PATCH@\$|$plist|")
	fi
	# the resume section sits between @RESUME-BEGIN@/@RESUME-END@, the patch lines between @PATCH-BEGIN@/@PATCH-END@,
	# the reason between @REASON-BEGIN@/@REASON-END@; the pending patches are shown (and their list cleared) only with it.
	# The profile-switch block (@PROFILE-BEGIN@/@PROFILE-END@, inside the resume section) keeps its markers here: launch settles it (profile_block).
	site_sed
	{ if [ "$resume" = 1 ]; then cat; else sed '/^@RESUME-BEGIN@$/,/^@RESUME-END@$/d'; fi; } 2>/dev/null <"$here/$prompt" |
	{ if [ -n "$plist" ]; then cat; else sed '/^@PATCH-BEGIN@$/,/^@PATCH-END@$/d'; fi; } |
	{ if [ -n "$reason" ]; then cat; else sed '/^@REASON-BEGIN@$/,/^@REASON-END@$/d'; fi; } |
	sed -e '/^@\(RESUME\|PATCH\|REASON\)-\(BEGIN\|END\)@$/d' "${rsed[@]}" "${ssed[@]}" \
		-e "s|@ID@|$id|g" -e "s|@NAME@|$name|g" -e "s|@STATE@|$state|g" -e "s|@WT@|$wt|g" -e "s|@REPO@|$repo|g" \
		-e "s|@BR@|$br|g" -e "s|@LOOP@|$here/loop.sh|g" -e "s|@VERSION@|$vsub|g" -e "s|@SIGNATURE@|$ssub|g" >"$d/unattended.md" || { note "$saw; $id: rendering $prompt failed; not started"; return 1; }
	# The repository's own /node skill while main still has one; the bot's plugin skill after.
	shipped=0
	git -C "$clone" cat-file -e origin/main:.claude/skills/node/SKILL.md 2>/dev/null && shipped=1
	skill=$(python3 -I -B "$here/harness.py" skill-command node "$id" "$shipped") || { note "$saw; $id: the harness gave no skill command; not started"; return 1; }
	launch "$wt" "$d" "$skill" orchestrator "" "${5:-}" "${6:-}" || return 1
	rm -f "$d/stranded"   # S19, Change 6: the stranded node's session has started
	[ "$resume" = 1 ] && rm -f "$d/leftover.pending"
	live+=("$pid $id")
	say "$saw; started $id ($name)${kind:+ as a follow-up on $br} in $wt, pid $pid, start $(starts_of "$d") of 2${lnote:+, $lnote}${turn_note:+; $turn_note}"
}

# node_size <ID> <name>: the Size in the header row of the node's spec on origin/main (S, M or L), else -.
node_size() {
	local s
	s=$(git -C "$clone" show "origin/main:nodes/$1-$2.md" 2>/dev/null | awk -F'|' '
		h == 0 && /^\|[ ]*Track[ ]*\|.*\|[ ]*Size[ ]*\|[ ]*$/ { h = 1; next }
		h == 1 { h = 2; next }
		h == 2 { gsub(/[ \t]/, "", $(NF-1)); print $(NF-1); exit }')
	case $s in S|M|L) echo "$s" ;; *) echo - ;; esac
}

# The start queue (SCHED_RAMP=1). want <key> <kind> <size> <dir> <spec>: the loop would start this unit now
# if starts were unlimited. Its waiting record in <dir> keeps the time it was first found waiting; <spec> says
# how to start it (see start_turn). Sets, in tick: wlist (the lines for turn.py), wspec, wdir (by key).
want() {
	local since
	scope_check "$1" "$(unit_name "$1")" "$5" || return 0   # an out-of-scope unit never enters the waiting list
	since=$(cat "$4/waiting" 2>/dev/null)
	[[ $since =~ ^[0-9]+$ ]] || {
		since=$(date +%s); mkdir -p "$4"
		echo "$since" >"$4/waiting.tmp" && mv "$4/waiting.tmp" "$4/waiting" || note "could not write $4/waiting"
	}
	wlist+=("$1 $2 $3 $since"); wspec[$1]=$5 wdir[$1]=$4
	[ "${#porder[@]}" -gt 0 ] || return 0
	unit_home "$5"
	if prio_idx "$REPLY"; then pwant[$1]=$REPLY; else unset "pwant[$1]"; fi
	return 0
}

# The home issue of a unit (T05). nhome_of <ID>, spec_home <branch> and unit_home <want's spec> set REPLY to the issue number ('' when none);
# prio_idx <issue> sets REPLY to its place in priority.json's order and fails when it is not a priority issue.
nhome_of() {
	if [ -n "${nhome[$1]+x}" ]; then REPLY=${nhome[$1]}; return 0; fi
	REPLY=$(git -C "$clone" grep -h -e '^\*\*Resolves:\*\*' origin/main -- "nodes/$1-*.md" 2>/dev/null | head -n1 | grep -o '#[0-9][0-9]*' | head -n1 | tr -d '#') || REPLY=''
	[ -n "$REPLY" ] || REPLY=$(head -n1 "$state/node/$1/issue" 2>/dev/null | tr -dc '0-9') || REPLY=''
	nhome[$1]=$REPLY
}
adopt_home() { REPLY=$(head -n1 "$state/adopt/scaffold/issue" 2>/dev/null | tr -dc '0-9') || REPLY=''; }
spec_home() {
	if [[ $1 =~ ^spec/triage-([0-9]+)- ]]; then REPLY=${BASH_REMATCH[1]}
	elif is_adopt_br "$1"; then adopt_home
	else REPLY=''; fi
}
unit_home() {
	local t a b c d e
	IFS='|' read -r t a b c d e <<<"$1"
	REPLY=''
	case $t in
	triage) REPLY=$a ;;
	adopt) adopt_home ;;
	node|fbnode) nhome_of "$a" ;;
	update) if [ -n "$e" ]; then nhome_of "$e"; else spec_home "$b"; fi ;;
	fbspec) spec_home "$b" ;;
	resume)
		case $a in
		"$state"/node/*) nhome_of "$(basename "$a")" ;;
		"$state"/issue/*) REPLY=$(basename "$a") ;;
		"$state"/pr/*)
			if [ -e "$a/node" ]; then nhome_of "$(cat "$a/node")"
			else
				# a spec PR: its branch (open-prs.tsv column 2, else FEEDBACK.md `Branch:`) names the home issue
				b=$(awk -v n="$(basename "$a")" '$1 == n { r = $2 } END { print r }' "$state/open-prs.tsv" 2>/dev/null) || b=''
				[ -n "$b" ] || b=$(sed -n 's/^Branch:[[:space:]]*//p' "$a/FEEDBACK.md" 2>/dev/null | head -n1) || b=''
				spec_home "$b"
			fi ;;
		"$state"/adopt/*) adopt_home ;;
		esac ;;
	esac
	return 0
}
prio_idx() { [ -n "${1:-}" ] && [ -n "${pidx[$1]+x}" ] || return 1; REPLY=${pidx[$1]}; }
# prio_nt <issue>: the issue is at the no-throttle level (T07): its priority.json entry says "level": "no-throttle"
prio_nt() { [ -n "${1:-}" ] && [ -n "${pnt[$1]:-}" ]; }

# prio_pull <saw> [now]: once a tick, AFTER the tick's starts: start priority.py sync in the background (30 s at most) and do not wait
# for it, so a slow forge never lengthens a tick, delays a start or the start queue's liveness check; a later tick's starts use the file
# it wrote (by rename). None starts while the last one runs. With "now" (the loop's first tick with no priority.json) it runs in the
# foreground. Its files are per run ($state/priority-sync.<loop pid>.<n>.*): the exit status goes to .rc, by rename, when it ends.
prio_pull() {
	local saw=$1 a
	[ "$ramp" = 1 ] || return 0   # no start queue: priority changes nothing, so no sync at all
	[ "$psync_done" = 1 ] && return 0   # at most once a tick (the loop's first tick may have synced early)
	psync_done=1
	prio_reap "$saw"
	[ -z "$psync_pid" ] || return 0   # the last sync still runs: at most one in flight
	a=(sync --repo "$repo" --state "$state" --owner "$owner"); [ "$plabel" = 1 ] && a+=(--no-label)   # the label once a run
	if [ -n "${2:-}" ]; then
		timeout 30 python3 -I "$here/priority.py" "${a[@]}" </dev/null >/dev/null 2>>"$state/report.log"
		prio_rc "$saw" $?; return 0
	fi
	psync_n=$((psync_n + 1)); psync_pre=$state/priority-sync.$$.$psync_n
	( timeout 30 python3 -I "$here/priority.py" "${a[@]}" </dev/null >/dev/null 2>>"$state/report.log"
	  echo $? >"$psync_pre.tmp" && mv -f "$psync_pre.tmp" "$psync_pre.rc" ) 9>&- &
	psync_pid=$!
	return 0
}
# prio_reap <saw>: a background sync that has ended is reaped (its wait does not block: the process is gone) and its exit status read
# (no .rc: it was killed); prio_rc <saw> <status>: a failure is said once per streak; a success means the label is ensured for this run.
prio_reap() {
	[ -n "$psync_pid" ] && ! kill -0 "$psync_pid" 2>/dev/null || return 0
	wait "$psync_pid" 2>/dev/null; psync_pid=''
	local rc=1; [ -s "$psync_pre.rc" ] && rc=$(cat "$psync_pre.rc")
	rm -f "$psync_pre".*
	prio_rc "$1" "$rc"
}
prio_rc() {
	if [ "$2" = 0 ]; then psync_failed=0 plabel=1; return 0; fi
	[ "$psync_failed" = 1 ] || say "$1; priority.py sync failed (see report.log); going on with the last priority.json"
	psync_failed=1
}
# prio_stop: kill a background sync (the subshell and its timeout, which passes the signal on to priority.py), reap it, clear its files
prio_stop() {
	[ -n "$psync_pid" ] || return 0
	local kids; kids=$(pgrep -P "$psync_pid" 2>/dev/null)
	kill $psync_pid $kids 2>/dev/null; wait "$psync_pid" 2>/dev/null; psync_pid=''
	rm -f "$psync_pre".*
}

# prio_sync <saw>: once a tick, after the throttle reading: porder, pnt and pstart from the last synced priority.json and usage.json.
prio_sync() {
	local saw=$1 n i=0 f k
	psync_done=0 psync_saw=$saw   # tick() ends this tick with prio_pull if the tick returned before it
	prio_reap "$saw"   # the last tick's background sync, when it has ended
	# the loop's first tick with no priority.json yet (no tick has written one): sync first, once, so that tick's starts have the list
	if [ "${psync_first:-0}" = 0 ]; then
		psync_first=1
		[ -e "$state/priority.json" ] || prio_pull "$saw" now
	fi
	pidx=() pnt=() pprio=() pntn=() pwant=() nhome=() porder=() pstart=0 pdone=()
	# a hold's waiting lines end with the throttle's opening (T07): with the throttle open, no "hold|<key>" streak goes on
	if [ "$throttled" != 1 ]; then for k in "${!pwait[@]}"; do [[ $k == hold\|* ]] && unset "pwait[$k]"; done; fi
	[ "$ramp" = 1 ] || return 0   # no start queue: priority changes nothing
	while read -r n; do
		[[ $n =~ ^[0-9]+$ ]] || continue
		porder+=("$n"); pidx[$n]=$i; i=$((i + 1))
	done < <(grep -o '"number": *[0-9][0-9]*' "$state/priority.json" 2>/dev/null | grep -o '[0-9][0-9]*$')
	# the no-throttle entries (T07): priority.py writes each entry as one object on the file's one line
	while read -r n; do pnt[$n]=1; done < <(grep -o '{[^{}]*"level": *"no-throttle"[^{}]*}' "$state/priority.json" 2>/dev/null | grep -o '"number": *[0-9][0-9]*' | grep -o '[0-9][0-9]*$')
	[ "${#porder[@]}" -gt 0 ] && [ "$throttled" = 1 ] || return 0
	# a soft hold only: usage.json says hold with hard false; true, or absent (unknown), starts no no-throttle unit. With profiles
	# (T06) it is what the throttle step found: a priority selection takes a profile that the plain one refused.
	if [ -n "$cap_order" ]; then [ "$cap_soft" = 1 ] && pstart=1
	else
		f=$(dirname "$state")/usage.json
		grep -q '"hold": *true' "$f" 2>/dev/null && grep -q '"hard": *false' "$f" 2>/dev/null && pstart=1
	fi
	preason=${site_usage#hold: }
	return 0
}

# unit_name <want key>: how the status log names a waiting unit
unit_name() {
	case $1 in
	PR#*) echo "PR #${1#PR#}" ;;
	adopt-*) echo "adopt/${1#adopt-}" ;;
	*) echo "$1" ;;
	esac
}

# prio_wait <key> <name> <text>: a priority unit waits (SCHED_MAX, the machine budget): one line per streak
prio_wait() {
	pseen[$1]=1
	[ -z "${pwait[$1]:-}" ] || return 0
	pwait[$1]=1; say "$saw; $2: priority start waits: $3"
}
# prio_hold <key> <name>: a priority unit the throttle holds waits (T07): one line per streak, naming the hold. Its streak key is "hold|<key>",
# apart from prio_wait's, so a hold's streak and a SCHED_MAX or machine-budget streak do not merge; prio_tidy ends it like the others.
prio_hold() {
	local h="hold|$1"
	pseen[$h]=1
	[ -z "${pwait[$h]:-}" ] || return 0
	pwait[$h]=1; say "$saw; $2: priority start waits: the throttle holds ($preason)"
}
# prio_tidy: a unit that did not wait this tick starts its next streak anew
prio_tidy() {
	local k
	for k in "${!pwait[@]}"; do [ -n "${pseen[$k]:-}" ] || unset "pwait[$k]"; done
	pseen=()
}

# prio_ready: this tick's ready list (in `ready`): the priority nodes first, in priority.json's order, the others after in graph order; sets pprio,
# and pntn for the nodes whose home issue is at the no-throttle level
prio_ready() {
	local l id first rest='' i iss
	local -a pl=()
	while read -r l; do
		[ -n "$l" ] || continue
		id=${l%% *}
		# the scope holds an out-of-scope priority node here too: it is no priority and starts nowhere
		scope_check "$id" "$id" "node|$id" || { rest+="$l"$'\n'; continue; }
		nhome_of "$id"; iss=$REPLY
		if prio_idx "$iss"; then pprio[$id]=1; prio_nt "$iss" && pntn[$id]=1; pl+=("$(printf '%06d' "$REPLY") $l"); else rest+="$l"$'\n'; fi
	done <<<"$ready"
	[ "${#pl[@]}" -gt 0 ] || return 0
	ready=$(printf '%s\n' "${pl[@]}" | sort -s -k1,1 | cut -d' ' -f2-)$'\n'$rest
}

# prio_round <saw> [place]: the throttle holds: each waiting priority unit that is not a ready node (those are the ready loop's) waits, one line
# per streak (prio_hold), unless its home issue is at the no-throttle level under a soft hold (pstart): that one takes its start with turn.py
# took, in priority.json's order; SCHED_MAX counts, the machine budget's exit 3 makes it wait. A non-node unit (triage, update, adopt, fbspec,
# fbnode, resume) that waits this way pauses no session: only a no-throttle node pauses one (the node start loop, T09).
# With a place, only the units of issues marked before it (the ready loop calls so before a priority node); each unit once a tick.
prio_round() {
	local saw=$1 lim=${2:-999999} k i t a b c d e name out trc slot
	local -a order=()
	for k in "${!pwant[@]}"; do order+=("$(printf '%06d' "${pwant[$k]}") $k"); done
	[ "${#order[@]}" -gt 0 ] || return 0
	while read -r i k; do
		[ "$((10#$i))" -lt "$lim" ] && [ -z "${pdone[$k]:-}" ] || continue
		IFS='|' read -r t a b c d e <<<"${wspec[$k]:-}"
		[ -n "$t" ] && [ "$t" != node ] || continue
		pdone[$k]=1
		name=$(unit_name "$k")
		scope_check "$k" "$name" "${wspec[$k]:-}" || continue   # no priority line and no start out of scope
		unit_home "${wspec[$k]:-}"
		if ! { [ "$pstart" = 1 ] && prio_nt "$REPLY"; }; then prio_hold "$k" "$name"; continue; fi
		slot=0
		case $t in triage|adopt|fbspec) slot=1 ;; update) [ -n "$e" ] || slot=1 ;; esac
		[ "$slot" = 0 ] || [ -z "$triaging" ] || continue
		# T09: a non-node unit waits here and pauses no session: only the node start loop pauses one
		if [ "$t" != resume ] && [ "$cap" -gt 0 ] && [ "${#live[@]}" -ge "$cap" ]; then
			prio_wait "$k" "$name" "SCHED_MAX ($cap) sessions are running"; continue
		fi
		nt_took "$k"; trc=$?; out=$ntout
		if [ "$trc" = 3 ]; then
			prio_wait "$k" "$name" "$(echo "$out" | tr '\n' ' ' | sed 's/ *$//') (machine budget)"; continue
		elif [ "$trc" != 0 ]; then
			note "$saw; $name: priority start: turn.py took failed ($(echo "$out" | tr '\n' ' ')); nothing more started"; return 0
		fi
		if launch_priority=priority start_turn "$k" "$saw"; then
			say "$saw; $name: no-throttle start despite $preason"
			rm -f "${wdir[$k]}/waiting"; mhold=0; unset "pwait[$k]" "pwait[hold|$k]"
		else
			python3 -I "$here/turn.py" giveback "$k" --root "$root" --repo "$rtname" >/dev/null 2>&1 || { note "$saw; turn.py giveback failed; nothing more started"; return 0; }
		fi
	done < <(printf '%s\n' "${order[@]}" | sort -s -k1,1)
	return 0
}

# T09 (priority-preempt): a no-throttle node that would start, but for SCHED_MAX or the machine budget, pauses the loop's youngest running session
# that is not a no-throttle unit's, and takes its slot. nt_cands lists the candidates (the loop's own sessions, not idle by the usage limit, with a
# session id, a profile resume_idle could resume, and a command line and worktree to resume in; never a no-throttle unit's); nt_pick chooses one
# (preempt.py pick: the no-thrash window); nt_pause stops it as resume_idle stops an idle session, with no ended step: its records are the pause;
# nt_start prepares the node and passes the candidate to launch. Only after admission does nt_slot pause it and take the turn.
ntout='' nt_paused=0   # the output of the last nt_took; the one pause a tick (tick_run resets nt_paused)
nt_cands() {   # one "<folder> TAB <profile>" line per candidate
	local f d id p sid sp wt
	local -a a=()
	for f in "$state"/node/*/session.pid "$state"/issue/*/session.pid "$state"/pr/*/session.pid "$state"/adopt/*/session.pid; do
		[ -e "$f" ] || continue
		d=$(dirname "$f") id=$(basename "$d") p=$(cat "$f")
		[[ $f == */adopt/* ]] && id=$d
		alive "$p" "$id" || continue
		[ -e "$d/session.rc" ] && continue                   # it has ended (run-session.sh wrote its rc): ended judges it
		unit_home "resume|$d"; prio_nt "$REPLY" && continue   # a no-throttle unit's session is never paused
		idle_by_limit "$d" >/dev/null && continue            # an idle session is resume_idle's
		sid=$(hev session "$d" 2>/dev/null) && [ -n "$sid" ] || continue
		sp=$(hev profile "$d" 2>/dev/null) || sp=anthropic
		on_profile "$sp" || continue
		mapfile -d '' -t a 2>/dev/null <"/proc/$p/cmdline"; wt=$(readlink "/proc/$p/cwd" 2>/dev/null)
		[ "${a[1]:-}" = "$here/run-session.sh" ] && [ "${a[3]:-}" = "$d" ] &&
			[ -n "${a[4]:-}" ] && [ -d "$wt" ] || continue
		printf '%s\t%s\n' "$d" "$sp"
	done
}
# nt_pick: REPLY is the folder of the session to pause (nt_cands through preempt.py pick), '' for none; status 1 on an error
nt_pick() {
	local c
	REPLY=''
	c=$(nt_cands) && [ -n "$c" ] || return 1
	REPLY=$(printf '%s\n' "$c" | python3 -I "$here/preempt.py" pick --state-root "$(dirname "$state")" 2>>"$state/report.log") ||
		{ REPLY=''; note "$saw; preempt.py pick failed (see report.log)"; return 1; }
	[ -n "$REPLY" ]
}
# nt_pause <key> <candidate> <what>: pause the session nt_pick chooses for the no-throttle unit <key>, whose start <what> (SCHED_MAX's text or the machine
# budget's) is held. The session is stopped as resume_idle stops an idle one: its claude gets SIGTERM so that run-session.sh writes session.rc,
# then its group goes. Then, with no ended step: stopped ("<UTC time> paused for <unit>"), paused ("<unit> <epoch> <session id>"), paused.run (the
# worktree and the command's prompt, for the resume) and paused.last (the epoch, for the no-thrash window). The session leaves live and nt_slot
# removes session.pid. One status line. At most one pause a tick. Returns 1 with nothing paused when no session can be paused, when one was paused
# this tick already, or when the session does not stop.
nt_pause() {
	local k=$1 d=$2 what=$3 p sid ep e id nl wt
	local -a a=()
	p=$(cat "$d/session.pid" 2>/dev/null) && [ "$p" = "$nt_pid" ] && [ ! -e "$d/session.rc" ] || return 1
	sid=$(hev session "$d" 2>/dev/null) && [ -n "$sid" ] || return 1
	mapfile -d '' -t a 2>/dev/null <"/proc/$p/cmdline"; wt=$(readlink "/proc/$p/cwd" 2>/dev/null)
	# Never displace a different session if the candidate changed during admission.
	[ "${a[1]:-}" = "$here/run-session.sh" ] && [ "${a[3]:-}" = "$d" ] &&
		[ -n "${a[4]:-}" ] && [ -d "$wt" ] || return 1
	nt_paused=1
	stop_idle "$d" "$p" || { note "$saw; session $(task_name "$d") (pid $p) survived SIGKILL; nothing paused for $k"; return 1; }
	wait "$p" 2>/dev/null
	ep=$(date +%s)
	echo "$(date -u +%FT%TZ) paused for $k" >"$d/stopped"
	echo "$k $ep $sid" >"$d/paused"
	printf '%s\n%s\n' "$wt" "${a[4]:-}" >"$d/paused.run"
	echo "$ep" >"$d/paused.last"
	id=$(basename "$d"); [[ $d == */adopt/* ]] && id=$d
	nl=(); for e in "${live[@]}"; do [ "${e#* }" = "$id" ] || nl+=("$e"); done; live=("${nl[@]}")
	say "$saw; session $(task_name "$d") paused for no-throttle $k ($what)"
	return 0
}
# nt_mfull: the machine budget is full and one session fewer would not be (mmax set; turn.py count prints "<n> of <N> sessions running on the
# machine": n at or over N, and n - 1 under N): status 0 with REPLY that line, the text turn.py took refuses with. Read before the queue, so a
# no-throttle node that would start pauses a session for its slot instead of waiting for an ask the budget refuses. Above N (sessions of loops
# with no budget) one pause frees no slot, so it is status 1 and the unit waits as before.
nt_mfull() {
	local c rest
	REPLY=''
	[ "$mmax" = 1 ] || return 1
	c=$(python3 -I "$here/turn.py" count --root "$root" --repo "$rtname" 2>/dev/null) || return 1
	rest=${c#* of }
	awk -v n="${c%% of *}" -v m="${rest%% *}" 'BEGIN { exit !(m + 0 > 0 && n + 0 >= m + 0 && n + 0 - 1 < m + 0) }' || return 1
	REPLY=$c
}
# nt_took <key>: turn.py took for a unit that starts with no queue turn. Its output is left in ntout; its status returned.
nt_took() {
	ntout=$(python3 -I "$here/turn.py" took "$1" --root "$root" --repo "$rtname" 2>&1)
}
# nt_slot <ID> <candidate> <what>: the start has passed launch's checks. Pause once, then compete for the freed slot.
nt_slot() {
	local trc dir=${nt_pending%/*} lock=$root/state/capacities.lock
	nt_pause "$@" || return 1
	# The session has stopped. Keep its PID file through the machine count so
	# turn.py can distinguish its recent start from a still-pending grant.
	nt_took "$1"; trc=$?
	rm -f "$2/session.pid"
	if [ "$trc" = 3 ]; then
		prio_wait "$1" "$1" "$(printf '%s' "$ntout" | tr '\n' ' ' | sed 's/ *$//') (machine budget)"; return 1
	elif [ "$trc" != 0 ]; then
		say "$saw; $1: priority start: turn.py took failed ($(printf '%s' "$ntout" | tr '\n' ' ')); nothing started, it keeps waiting"; return 1
	fi
	nt_turn=1
	[ -n "$lprof" ] || lock=/dev/null   # no pool claim without profiles or routing
	# Take the ledger lock while the claim's owner is still alive. The waiting
	# child inherits it until exec, so orphan cleanup cannot race the PID rename.
	# If the loop dies, mv closes the last writer of the pipe when it finishes.
	# Restore the staged name on EOF so capacity.py can reclaim the reservation.
	{
		{ [ -z "$lprof" ] || flock -w 60 7; } &&
		exec {gate}> >(exec bash -c '
			if ! read -r start; then
				if [ -f "$2/session.pid" ] && read -r p <"$2/session.pid" && [ "$p" = "$$" ]; then
					mv -fT "$2/session.pid" "$1"
				fi
				exit 1
			fi
			shift 2
			exec "$@" </dev/null 7>&- 9>&-
		' bash "$nt_pending" "$dir" "${job[@]}" >&"$outfd" 2>&"$errfd" {outfd}>&- {errfd}>&-) &&
		pid=$! && echo "$pid" >"$nt_pending" && mv -fT "$nt_pending" "$dir/session.pid"
	} 7>>"$lock" || { say "could not publish session pid for $1"; return 1; }
}
# nt_start <ID> <name> <saw> <kind> <what>: return 1 if there is no candidate, otherwise handle the start or its wait.
nt_start() {
	local nt_pid nt_turn=0 nt_pending=''
	[ "$nt_paused" = 0 ] && has_cap resume && nt_pick || return 1
	nt_pid=$(cat "$REPLY/session.pid" 2>/dev/null) && [[ $nt_pid =~ ^[0-9]+$ ]] && [ "$nt_pid" -gt 1 ] || return 1
	if launch_priority=priority start_node "$1" "$2" "$3" "$4" "$REPLY" "$5"; then
		[ "$starthold" != 1 ] || say "$3; $1: no-throttle start despite $preason"
		rm -f "$state/node/$1/waiting"; mhold=0; started[$1]=1; unset "pwait[$1]" "pwait[hold|$1]"
	else
		[ -z "$nt_pending" ] || rm -f "$nt_pending"
		if [ "$nt_turn" = 1 ]; then
			python3 -I "$here/turn.py" giveback "$1" --root "$root" --repo "$rtname" >/dev/null 2>&1 ||
				{ took_failed=1; note "$saw; turn.py giveback failed; nothing more started"; }
		fi
		want_node "$1" "$2" "$4"; say "$3; $1: priority start: it did not start (see above)"
	fi
	return 0
}

# node_updating <ID>: a node-PR update session (pr/<N>/node names the ID) of that node is running.
node_updating() {
	local f
	for f in "$state"/pr/*/node; do
		[ -e "$f" ] && [ "$(cat "$f")" = "$1" ] && { [ -e "$(dirname "$f")/session.pid" ] || [ -e "$(dirname "$f")/paused" ]; } && return 0
	done
	return 1
}

# want_node <ID> <name> <kind>: a ready node without a session; kind is ready.py's third word.
want_node() {
	local id=$1 wt=$wtroot/$1 k=fresh n
	if [ -n "$3" ]; then k=followup
	elif [ -d "$wt" ]; then
		n=$(git -C "$wt" rev-list --count origin/main..HEAD 2>/dev/null || echo 0)
		{ [ "${n:-0}" -gt 0 ] || [ -d "$wt/out/node/$id" ]; } && k=resumed
	fi
	want "$id" "$k" "$([ "$k" = fresh ] && node_size "$id" "$2" || echo -)" "$state/node/$id" "node|$id|$2|$3"
}

# start_turn <key> <saw>: start the unit of a granted turn; fails like the start functions.
start_turn() {
	local t a b c d e REPLY launch_priority=${launch_priority:-}
	IFS='|' read -r t a b c d e <<<"${wspec[$1]:-}"
	if [ "$implicit_codex" = 1 ] && [ "$route_on" = 1 ]; then
		unit_home "${wspec[$1]:-}"
		if prio_nt "$REPLY" || { [ "$t" = node ] && [ -n "${isrel[$a]:-}" ]; }; then launch_priority=priority; fi
	fi
	case $t in
	triage) start_triage "$a" "$2" && live+=("$pid $a") && triaging=$a ;;
	update) start_update "$a" "$b" "$c" "$d" "$2" "$e" && live+=("$pid $a") && { [ -n "$e" ] || triaging=$a; } ;;
	adopt) start_adopt "$a" "$2" && live+=("$pid $state/adopt/$a") && triaging=adopt-$a ;;
	review) start_review "$a" "$b" "$c" "$d" "$2" ;;
	node) start_node "$a" "$b" "$2" "$c" && started[$a]=1 ;;   # started: tick's, for the RELEASE lines
	resume) resume_idle "$2" "$a" ;;
	fbnode) start_feedback node "$a" "$b" "$c" "$2" ;;
	fbspec) start_feedback spec "$a" "$a" "$b" "$2" ;;
	*) return 1 ;;
	esac
}

# machine_hold <saw>: an ask gave no turn; with the machine budget set and the loop having a waiting unit, one line (until a start goes through)
machine_hold() {
	[ "$mmax" = 1 ] && [ "$mhold" = 0 ] && [ "${#wlist[@]}" -gt 0 ] || return 0
	local c rest
	c=$(python3 -I "$here/turn.py" count --root "$root" --repo "$rtname" 2>/dev/null) || return 0
	rest=${c#* of }; awk -v n="${c%% of *}" -v m="${rest%% *}" 'BEGIN { exit !(n + 0 >= m + 0) }' || return 0
	mhold=1; say "$1; machine budget: $c; the waiting units are held"
}

# hold_live <dir>: the unit's own state folder holds a live session (its session.pid names a live process of that unit), as an
# idle session at the usage limit does; the disk hold lists only such resumed units (queue_round).
hold_live() {
	local d=$1 p id
	[ -n "$d" ] || return 1
	p=$(cat "$d/session.pid" 2>/dev/null) && [[ $p =~ ^[0-9]+$ ]] || return 1
	case $d in "$state"/adopt/*) id=$d ;; *) id=$(basename "$d") ;; esac
	alive "$p" "$id"
}

# queue_round <saw>: list the waiting units for turn.py (also while the throttle holds); with the throttle
# open, ask for a turn and start that unit; a failed start gives the turn back and the next unit is asked for.
# A failing turn.py is logged and starts nothing. While the disk hold holds, only the resumed units with a live session
# are listed (so ask grants only those); the other waiting units keep their records and their waiting times.
queue_round() {
	local saw=$1 f d out key tries=0 targs=(--root "$root" --repo "$rtname") keep=() lines=("${wlist[@]}") l narrowed='' nxt hk hkind
	local -a rest
	local -A ptried=()
	# S23: under a policy hold the loop lists no unit and asks for no turn. tick() then drops its waiting.json, so no held
	# unit sits at the head of the machine's order; the waiting records stay, so a unit keeps the time it has waited.
	[ "$pol_hold" = 1 ] && return 0
	alive_hb   # the queue is asked at the end of a possibly slow tick: the loop is alive
	# pnext: nxt = the waiting priority unit not yet tried that comes first in priority.json's order ('' if none)
	pnext() {
		nxt=''
		for d in "${!pwant[@]}"; do
			[ -z "${ptried[$d]:-}" ] || continue
			[ -n "$nxt" ] && [ "${pwant[$d]}" -ge "${pwant[$nxt]}" ] || nxt=$d
		done
	}
	for d in "${wdir[@]}"; do keep+=("$d"); done
	for f in "$state"/node/*/waiting "$state"/issue/*/waiting "$state"/pr/*/waiting "$state"/adopt/*/waiting; do
		# a failed issues.py next says nothing about the issues: their records stay
		[ "$inext_failed" = 1 ] && [[ $f == */issue/* ]] && continue
		# S25 D7: without roles a node or PR unit is not listed, but it keeps its place: its record stays
		case $f in "$state"/node/* | "$state"/pr/*) [ "$roles_ok" = 1 ] || continue ;; esac   # S28: roles_ok is roles_on unless roles_check holds them
		[ -e "$f" ] && [[ " ${keep[*]} " != *" $(dirname "$f") "* ]] && rm -f "$f"
	done
	# the start hold off and a priority unit waiting: the turn is asked for that unit alone (the first in priority.json's order)
	if [ "$starthold" != 1 ] && [ "${#pwant[@]}" -gt 0 ]; then
		pnext
		for l in "${wlist[@]}"; do [ "${l%% *}" = "$nxt" ] && lines=("$l") && narrowed=$nxt; done
	fi
	# the disk hold: only the resumed units whose own folder holds a live session are listed (an idle session at the usage
	# limit, which the hold still resumes); ask can then grant only such a unit
	if [ "$dhold" = 1 ]; then
		lines=()
		for l in "${wlist[@]}"; do
			read -r hk hkind _ <<<"$l"
			[ "$hkind" = resumed ] && hold_live "${wdir[$hk]:-}" && lines+=("$l")
		done
	fi
	# T09 (Change 4): with SCHED_MAX full (a paused session was resumed into the last slot of this tick) only the resumed units are listed:
	# a unit that is not running yet waits, its waiting record kept, and the slot is the resume's
	if full; then
		local -a rk=()
		for l in "${lines[@]}"; do read -r hk hkind _ <<<"$l"; [ "$hkind" = resumed ] && rk+=("$l"); done
		lines=("${rk[@]}")
	fi
	out=$(printf '%s\n' "${lines[@]}" | python3 -I "$here/turn.py" list "${targs[@]}" --tick "$tick_s" 2>&1) ||
		{ note "$saw; turn.py list failed ($(echo "$out" | tr '\n' ' ')); nothing started"; return; }
	listed=1
	if [ "$throttled" = 1 ]; then prio_round "$saw"; return 0; fi
	# the disk hold with no resumed unit that has a live session: nothing is asked
	if [ "$dhold" = 1 ] && [ "${#lines[@]}" = 0 ]; then return 0; fi
	if [ "${#lines[@]}" = 0 ] && full; then return 0; fi   # T09: SCHED_MAX full and no resumed unit listed: nothing is asked
	[ "${#lines[@]}" != 0 ] || return 0   # S28: no unit is waiting (none wanted, or each held before the queue): turn.py ask is not run
	local max=$(( ${#wlist[@]} + 1 ))
	while [ $((tries += 1)) -le "$max" ]; do
		alive_hb
		out=$(python3 -I "$here/turn.py" ask "${targs[@]}" --tick "$tick_s" 2>&1) ||
			{ note "$saw; turn.py ask failed ($(echo "$out" | tr '\n' ' ')); nothing started"; return; }
		[ -n "$out" ] || { machine_hold "$saw"; return; }
		key=${out%%$'\t'*} turn_note=${out#*$'\t'}
		if start_turn "$key" "$saw"; then
			mhold=0; turn_note=''; rm -f "${wdir[$key]}/waiting"
			return
		fi
		turn_note=''
		python3 -I "$here/turn.py" giveback "$key" "${targs[@]}" >/dev/null 2>&1 || { note "$saw; turn.py giveback failed; nothing more started"; return; }
		if [ -n "$narrowed" ] && [ "$key" = "$narrowed" ]; then
			# the priority unit failed to start: the list is made again without it, and the others are asked for in the normal order
			ptried[$key]=1; pnext; narrowed=''; rest=()
			if [ -n "$nxt" ]; then
				for l in "${wlist[@]}"; do [ "${l%% *}" = "$nxt" ] && rest=("$l") && narrowed=$nxt; done
			fi
			if [ -z "$narrowed" ]; then
				for l in "${wlist[@]}"; do [ -n "${ptried[${l%% *}]:-}" ] || rest+=("$l"); done
			fi
			[ "${#rest[@]}" -gt 0 ] || return
			out=$(printf '%s\n' "${rest[@]}" | python3 -I "$here/turn.py" list "${targs[@]}" --tick "$tick_s" 2>&1) ||
				{ note "$saw; turn.py list failed ($(echo "$out" | tr '\n' ' ')); nothing started"; return; }
		fi
	done
}

# deploy: self-deploy this checkout (deploy.sh); its stdout lines are status events, its stderr goes
# to deploy.log. Never fails the tick; 9>&- keeps the loop's lock from deploy.sh and make test.
deploy() {
	[ -x "$here/deploy.sh" ] && [ -n "$start_head" ] || return 0
	local line
	NOODLEBOT_DATA="$root" "$here/deploy.sh" "$nb" </dev/null 9>&- 2>"$state/deploy.err" | while IFS= read -r line; do say "$line" >/dev/null; done
	if [ -s "$state/deploy.err" ]; then sed "s/^/$(date -u +%FT%TZ) /" "$state/deploy.err" >>"$state/deploy.log"; fi
	return 0
}

# requests: log and remove the API's request records ({"control","target","time"}), in name order.
requests() {
	local f out
	for f in "$state"/requests/*.json; do
		[ -f "$f" ] || continue
		if out=$(python3 -I -c '
import json, sys
d = json.load(open(sys.argv[1]))
c, t = d["control"], d["target"]
if not isinstance(c, str) or not isinstance(t, str) or not c or not t: raise ValueError
print(" ".join((c + " " + t).split()))' "$f" 2>/dev/null) && [ -n "$out" ]; then
			say "request: $out"
		else
			say "request record $(basename "$f") is broken; removed"
		fi
		rm -f "$f"
	done
}

# live: "<pid> <key>" for every running session (a node ID, or an issue number for a triage).
open='' merged='' tick_forge='' live=() ends_deferred=0 throttled=0 dhold=0 dfail=0 starthold=0 hwhy='the disk hold' listed=0 fb_failed=0 fb_pid='' fb_pre='' fb_n=0 fb_ok=0 open_limit=500 rels=()
# tick: one pass (tick_run). A pass that ends before queue_round listed its units (a failed fetch, token, gh
# or ready.py, or SCHED_RAMP=0) must not leave an old list in the order, holding the other loops: it goes.
# A pass that ran prio_sync and returned before its prio_pull (no graph on origin/main, ready.py failed) syncs here,
# after its starts and queue_round, so a later mark still reaches priority.json.
tick() {
	listed=0 psync_saw=''
	if [ "$ramp" != 1 ]; then   # no queue: nothing waits (S25 D7: but without roles a node or PR unit keeps its place: its record stays)
		rm -f "$state"/issue/*/waiting "$state"/adopt/*/waiting
		[ "$roles_on" != 1 ] || rm -f "$state"/node/*/waiting "$state"/pr/*/waiting
	fi
	tick_run
	if [ -n "$psync_saw" ] && [ "$psync_done" = 0 ]; then prio_pull "$psync_saw"; fi
	[ "$listed" = 1 ] || rm -f "$state/waiting.json"
}
# --- S17: the review step
# review_log <text>: one line in state/<name>/review.log (never status.log), for the review step's own notices.
review_log() { echo "$(date -u +%FT%TZ) $*" >>"$state/review.log"; }
# review_token_ok: the reviewer token script runs as the forge runs it (<script> <repo>) and prints a non-empty token. Its output
# is discarded here and never logged. timeout 10 as the backstop (a hanging script must not hold the tick long).
review_token_ok() {
	local s=$HOME/.config/noodlebot/reviewer-token out
	[ -f "$s" ] || return 1
	out=$(timeout 10 "$s" "$repo" 2>/dev/null </dev/null) || return 1
	[ -n "${out//[[:space:]]/}" ]
}
# review_on: 0 when the review step may run. The pause file $NOODLEBOT_DATA/state/review.stop (the runtime root's state folder)
# stops it first and silently; then the reviewer token script is probed, then ~/.config/noodlebot/reviewer-login must be non-empty,
# then a missing or empty ~/.config/noodlebot/login only says so and lets the owner's PRs go on. Each notice goes to review.log
# once per loop start; a success is cached for the loop run, a failure is re-probed each tick so a token script or login that
# recovers turns reviewing back on without a loop restart.
rv_tok=-1 rv_tok_said=0 rv_login=-1 rv_login_said=0 rv_bot_done=0 rv_bot_said=0
review_on() {
	local l=''
	[ ! -e "$root/state/review.stop" ] || return 1
	if [ "$rv_tok" != 1 ]; then
		if review_token_ok; then rv_tok=1; else rv_tok=0; fi
		if [ "$rv_tok" = 0 ] && [ "$rv_tok_said" = 0 ]; then
			rv_tok_said=1
			review_log "no reviewer App token; nothing reviewed"
		fi
	fi
	[ "$rv_tok" = 1 ] || return 1
	if [ "$rv_login" != 1 ]; then
		{ IFS= read -r l <"$HOME/.config/noodlebot/reviewer-login"; } 2>/dev/null
		l=${l%"${l##*[![:space:]]}"}
		if [ -n "$l" ]; then
			rv_login=1
		else
			rv_login=0
			if [ "$rv_login_said" = 0 ]; then
				rv_login_said=1
				review_log "no reviewer App login; nothing reviewed"
			fi
		fi
	fi
	[ "$rv_login" = 1 ] || return 1
	if [ "$rv_bot_done" = 0 ]; then
		rv_bot_done=1
		l=''
		{ IFS= read -r l <"$HOME/.config/noodlebot/login"; } 2>/dev/null
		l=${l%"${l##*[![:space:]]}"}
		if [ -z "$l" ] && [ "$rv_bot_said" = 0 ]; then
			rv_bot_said=1
			review_log "no bot login; only the owner's PRs are reviewed"
		fi
	fi
	return 0
}
# review_bot_login: the first line of ~/.config/noodlebot/login, trailing blanks and the CR trimmed (empty when none).
review_bot_login() {
	local l=''
	{ IFS= read -r l <"$HOME/.config/noodlebot/login"; } 2>/dev/null
	l=${l%"${l##*[![:space:]]}"}
	printf '%s' "$l"
}
# review_settle: SCHED_REVIEW_SETTLE (a non-negative integer; unset, empty or malformed: 600).
review_settle() {
	local s=${SCHED_REVIEW_SETTLE:-600}
	case $s in '' | *[!0-9]*) s=600 ;; esac
	printf '%s' "$s"
}
# review_attempts <job>: the failed review sessions so far at a job folder's head (the integer in <job>/attempts; 0 when none).
review_attempts() {
	local a=''
	{ IFS= read -r a <"$1/attempts"; } 2>/dev/null
	a=${a//[[:space:]]/}
	case $a in '' | *[!0-9]*) a=0 ;; esac
	printf '%s' "$a"
}
# review_launch: start one background review pass unless one still runs (rv_pid, and a non-blocking flock on
# state/<name>/review/pass.lock for a restarted loop or another process). review_tick calls it once the review step is on.
# The pass runs reviewer.py candidates with --settle
# and --bot-login (when the bot login is known), publishes each in-scope open PR's already computed candidate state
# ("<head sha> <state>", replaced by rename; U08): eligible, settling, CI running or session live in
# state/review/<N>/candidate; draft PR, outside author or bot login unknown in the flat state/review/candidate.<N>, which
# makes no review/<N> folder; the other file is removed. It takes the first eligible PR in PR number
# order, skips a head already prepared or a live review session, runs reviewer.py prepare and writes the pending unit
# (N, sha, job, worktree) for review_tick. All reviewer.py calls carry the reviewer profile and its token script in their own
# environment; failures go to state/<name>/review.log and start nothing. With the work scope (SCHED_SCOPE_ISSUES), each open
# PR is decided by scope.py (--kind review) before candidates: candidates runs against a shadow state so an out-of-scope
# PR's seen file never creates its state/review/<N> folder, out-of-scope PRs are skipped (marking their held line for
# review_tick, and losing any candidate snapshot), and the first eligible in-scope PR is prepared.
rv_pid='' rv_pre='' rv_n=0
declare -A rvheld=()
review_launch() {
	if [ -n "$rv_pid" ]; then
		kill -0 "$rv_pid" 2>/dev/null && return 0
		wait "$rv_pid" 2>/dev/null; rv_pid=''
	fi
	mkdir -p "$state/review" || return 0
	local blogin settle
	blogin=$(review_bot_login); settle=$(review_settle)
	rv_n=$((rv_n + 1)); rv_pre=$state/review/pass.$$.$rv_n
	(
		exec 9>"$state/review/pass.lock" || exit 0
		flock -n 9 || exit 0
		[ -e "$state/review/pending" ] && exit 0
		out= n= sha= job= wt= cstate=$state rvsh='' crc=0 prc=0 pn= pbr= d= att=0 reuse=0
		ba=(); [ -z "$blogin" ] || ba=(--bot-login "$blogin")
		declare -A inscope=() outscope=() preex=()
		if [ "$scope_set" = 1 ]; then
			while read -r pn pbr _; do
				[ -n "${pn:-}" ] || continue
				[[ $pn =~ ^[0-9]+$ ]] || continue
				scope_decide review --pr "$pn" --branch "${pbr:-}"
				if [ "$REPLY" = in ]; then
					inscope[$pn]=1
				else
					outscope[$pn]=1
					[ ! -e "$state/review/$pn" ] || preex[$pn]=1
					printf '%s\n' "$pn" >"$state/review/held.$pn.tmp.$$" &&
						mv -f "$state/review/held.$pn.tmp.$$" "$state/review/held.$pn"
				fi
			done <"$state/open-prs.tsv"
			rvsh=$state/review/.cand.$$
			mkdir -p "$rvsh/review" || exit 0
			trap 'rm -rf "$rvsh"' EXIT
			for d in node issue pr adopt; do [ ! -e "$state/$d" ] || ln -s "$state/$d" "$rvsh/$d"; done
			for d in "$state"/review/*; do
				[ -d "$d" ] || continue
				pn=$(basename "$d")
				[ -n "${inscope[$pn]:-}" ] && ln -s "$d" "$rvsh/review/$pn"
			done
			cstate=$rvsh
		fi
		out=$(env NOODLEBOT_FORGE_PROFILE=reviewer NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT="$HOME/.config/noodlebot/reviewer-token" \
			python3 -I "$here/reviewer.py" candidates --repo "$repo" --state "$cstate" --settle "$settle" "${ba[@]}" \
			2>>"$state/review.log") || crc=$?
		if [ -n "$rvsh" ]; then
			for pn in "${!inscope[@]}"; do
				d=$rvsh/review/$pn
				[ -d "$d" ] && [ ! -L "$d" ] || continue
				if [ ! -e "$state/review/$pn" ]; then mv "$d" "$state/review/$pn"
				else cp -a "$d/." "$state/review/$pn/"; fi
			done
			rm -rf "$rvsh"; rvsh=''; trap - EXIT
		fi
		[ "$crc" = 0 ] || exit 0
		# U08: publish each in-scope PR's already computed candidate state for report.py, by rename (a reader sees the old line
		# or the new one, never a partial one). A state a review can wait for goes to review/<N>/candidate; one the review step
		# will not take (draft PR, outside author, bot login unknown) goes to the flat review/candidate.<N>, so it makes no
		# review/<N> folder. The other of the two is removed (both for an out-of-scope PR), so no earlier state stays behind.
		while IFS=$'\t' read -r cn csha cst; do
			[ -n "${cn:-}" ] || continue
			[ -n "${csha:-}" ] || continue
			[ -n "${cst:-}" ] || continue
			if [ "$scope_set" = 1 ] && [ -z "${inscope[$cn]:-}" ]; then
				rm -f "$state/review/$cn/candidate" "$state/review/candidate.$cn"
				continue
			fi
			case $cst in
			eligible | settling | 'CI running' | 'session live')
				mkdir -p "$state/review/$cn" || continue
				d=$state/review/$cn/candidate pn=$state/review/candidate.$cn ;;
			*) d=$state/review/candidate.$cn pn=$state/review/$cn/candidate ;;
			esac
			printf '%s %s\n' "$csha" "$cst" >"$d.tmp.$$" && mv -f "$d.tmp.$$" "$d" && rm -f "$pn"
		done < <(printf '%s\n' "$out")
		while IFS=$'\t' read -r cn csha cst; do
			[ -n "${cn:-}" ] || continue
			[ "$cst" = eligible ] || continue
			[ -n "${csha:-}" ] || continue
			if [ "$scope_set" = 1 ] && [ -z "${inscope[$cn]:-}" ]; then continue; fi
			# S60: prepare removes and makes these two worktrees, and prunes: never one that a role request owns
			if role_turns && { role_tree_owner "$wtroot/review-$cn" || role_tree_owner "$wtroot/merged-$cn" || role_unlinked; }; then continue; fi
			# a session.pid still there means a live session or one whose end the scan has yet to process
			[ ! -e "$state/review/$cn/session.pid" ] || continue
			d=$state/review/$cn/$csha
			[ ! -f "$d/record.json" ] || continue
			att=$(review_attempts "$d")
			[ "$att" -lt 2 ] || continue   # 2 failed attempts at this head: one no-verdict note, no further session
			n=$cn sha=$csha
			if [ -d "$d" ] && [ -f "$d/prompt.md" ]; then   # an earlier job at this head with no record: retry it in place
				reuse=1 job=$d wt=$wtroot/review-$cn
			fi
			break
		done < <(printf '%s\n' "$out")
		[ -n "${n:-}" ] && [ -n "${sha:-}" ] || exit 0
		if [ "$reuse" = 1 ]; then
			:   # the earlier job folder stays as it is (an earlier review.json, if any, is still valid at this head)
		else
			out=$(env NOODLEBOT_FORGE_PROFILE=reviewer NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT="$HOME/.config/noodlebot/reviewer-token" \
				python3 -I "$here/reviewer.py" prepare "$n" --repo "$repo" --state "$state" --settle "$settle" "${ba[@]}" \
				2>>"$state/review.log") || prc=$?
			# prepare's own candidates pass would write a seen file for every open PR: drop the out-of-scope review/N folders it made.
			for pn in "${!outscope[@]}"; do
				[ -n "${preex[$pn]:-}" ] || rm -rf "$state/review/$pn"
			done
			[ "$prc" = 0 ] || exit 0
			job=$(printf '%s\n' "$out" | sed -n 1p)
			wt=$(printf '%s\n' "$out" | sed -n 2p)
			[ -n "$job" ] && [ -n "$wt" ] || exit 0
			# an earlier job folder at this head may hold attempts: keep the count across the prepare
			if [ "$att" -gt 0 ] && [ -d "$job" ]; then
				printf '%s\n' "$att" >"$job/attempts.tmp" && mv -f "$job/attempts.tmp" "$job/attempts"
			fi
		fi
		printf '%s\t%s\t%s\t%s\n' "$n" "$sha" "$job" "$wt" >"$state/review/pending.tmp.$$" &&
			mv -f "$state/review/pending.tmp.$$" "$state/review/pending"
	) 9>&- &
	rv_pid=$!
}
# start_review <N> <sha> <job> <wt> <saw>: start the review session of PR N at sha in the unit state/review/<N>, read-only
# (launch adds SCHED_READ_ONLY=1 for that folder) and with the model role final_reviewer (S23; run-session.sh gives the
# policy variables only when models.json exists). Writes <unit>/sha for the end, clears the pending unit and logs the
# start line with the queue's turn note.
start_review() {
	local n=$1 sha=$2 job=$3 wt=$4 saw=$5 d=$state/review/$1 prompt
	[ -f "$job/prompt.md" ] || { note "$saw; review/$n: no prompt.md; not started"; return 1; }
	prompt=$(cat "$job/prompt.md") || return 1
	role_unit_free "$d" "$saw" "$wt" || { rm -f "$state/review/pending"; return 1; }   # S60: a later pass takes the PR again
	mkdir -p "$d" || return 1
	printf '%s\n' "$sha" >"$d/sha.tmp" && mv -f "$d/sha.tmp" "$d/sha" || return 1
	launch "$wt" "$d" "$prompt" final_reviewer || return 1
	rm -f "$state/review/pending"
	live+=("$pid review/$n")
	say "$saw; started review/$n (PR #$n at $sha) in $wt, pid $pid, start $(starts_of "$d") of 2${lnote:+, $lnote}${turn_note:+; $turn_note}"
}
# review_ended <dir> <saw> <rc>: a review session (state/review/<N>) is gone. Its session log goes into the job folder
# review/<N>/<sha>/ as evidence; when the job holds review.json it is posted at that head with reviewer.py post in a process
# of its own (reviewer profile and token script in that process's environment, never the session's). A head that moved is
# recorded by post as `head moved`, and a later pass reviews the new head. A session without review.json adds one to
# review/<N>/<sha>/attempts; at 2 attempts one no-verdict note is posted with post --no-verdict and no further session starts
# at that head (review_launch).
review_ended() {
	local d=$1 saw=$2 rc=$3 n sha job out prc att
	n=$(basename "$d")
	sha=$(cat "$d/sha" 2>/dev/null)
	[ -n "$sha" ] || { say "$saw; review/$n ended (rc $rc) with no head recorded"; return; }
	job=$d/$sha
	if [ -d "$job" ]; then
		[ ! -f "$d/session.jsonl" ] || cp -f "$d/session.jsonl" "$job/session.jsonl" 2>/dev/null
		[ ! -f "$d/session.stderr" ] || cp -f "$d/session.stderr" "$job/session.stderr" 2>/dev/null
		[ ! -f "$d/events.jsonl" ] || cp -f "$d/events.jsonl" "$job/events.jsonl" 2>/dev/null
	fi
	if [ -d "$job" ] && [ -f "$job/review.json" ]; then
		out=$(env NOODLEBOT_FORGE_PROFILE=reviewer NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT="$HOME/.config/noodlebot/reviewer-token" \
			python3 -I "$here/reviewer.py" post "$n" "$sha" --repo "$repo" --state "$state" 2>>"$state/review.log"); prc=$?
		if [ "$prc" = 0 ]; then say "$saw; review of PR #$n at $sha: ${out:-posted}"
		else say "$saw; review of PR #$n at $sha: reviewer.py post failed (exit $prc; see review.log)"; fi
	else
		mkdir -p "$job" 2>/dev/null
		att=$(review_attempts "$job"); att=$((att + 1))
		if printf '%s\n' "$att" >"$job/attempts.tmp" && mv -f "$job/attempts.tmp" "$job/attempts"; then
			if [ "$att" -ge 2 ]; then
				out=$(env NOODLEBOT_FORGE_PROFILE=reviewer NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT="$HOME/.config/noodlebot/reviewer-token" \
					python3 -I "$here/reviewer.py" post "$n" "$sha" --repo "$repo" --state "$state" --no-verdict \
					2>>"$state/review.log"); prc=$?
				if [ "$prc" = 0 ]; then say "$saw; review of PR #$n at $sha: no verdict after $att attempts: ${out:-no verdict posted}"
				else say "$saw; review of PR #$n at $sha: no verdict after $att attempts: reviewer.py post --no-verdict failed (exit $prc; see review.log)"; fi
			else
				say "$saw; review of PR #$n at $sha ended (rc $rc) with no review.json; attempt $att of 2"
			fi
		else
			say "$saw; review of PR #$n at $sha ended (rc $rc) with no review.json; nothing posted"
		fi
	fi
}
# rv_held_flush <saw>: the out-of-scope PRs the review pass marked (state/review/held.<N>): one status line per unit per loop
# start says the work scope holds its review.
rv_held_flush() {
	local saw=$1 f n
	for f in "$state"/review/held.*; do
		[ -e "$f" ] || continue
		n=${f##*/held.}
		rm -f "$f"
		case $n in '' | *[!0-9]*) continue ;; esac
		[ -z "${rvheld[$n]:-}" ] || continue
		rvheld[$n]=1
		say "$saw; review/$n: the work scope holds it"
	done
}
# review_tick <saw>: with the review step on (review_on, once a tick: the probe's timeout bounds the tick's delay), launch
# the tick's pass and take the pending review unit (from review_launch) into the start machinery:
# want (the queue, SCHED_RAMP=1) or a direct start when the throttle and holds are open.
review_tick() {
	local saw=$1 n sha job wt br
	review_on || return 0
	rv_held_flush "$saw"
	review_launch
	[ -f "$state/review/pending" ] || return 0
	IFS=$'\t' read -r n sha job wt <"$state/review/pending" || return 0
	[[ ${n:-} =~ ^[0-9]+$ ]] && [ -n "${sha:-}" ] && [ -n "${job:-}" ] && [ -n "${wt:-}" ] || return 0
	# the head may have been posted, given its no-verdict note or started since the pass picked it: drop the stale pending unit
	if [ -e "$state/review/$n/$sha/record.json" ] || [ -e "$state/review/$n/session.pid" ] ||
		[ "$(review_attempts "$state/review/$n/$sha")" -ge 2 ]; then
		rm -f "$state/review/pending"
		return 0
	fi
	br=$(awk -v n="$n" '$1 == n { print $2; exit }' "$state/open-prs.tsv" 2>/dev/null) || br=''
	if [ "$ramp" = 1 ]; then
		want "review/$n" review - "$state/review/$n" "review|$n|$sha|$job|$wt|$br"
	elif [ "$starthold" != 1 ] && [ "$pol_hold" != 1 ] && ! full; then
		start_review "$n" "$sha" "$job" "$wt" "$saw"
	fi
	return 0
}

# spec_scope <saw>: a node waiting (WAITING-PR, no session) on an OPEN spec PR is checked against the spec files, once per
# head commit (SPEC-PR-CHECKED holds "<PR> <head>"; release-markers.sh removes it). A PR that changes other files gets
# SPEC-PR-SCOPE next to WAITING-PR: ready.py then resumes the node and start_node releases it with the paths. A repeat
# (the session was sent back for this PR already) is a FAILED. A repository without a **Spec files:** line gets one
# log line only. No gh call; git runs only for a new head. A missing checker or an error is a note; retried next tick.
spec_scope() {
	local w d id n head chk=$here/../plugin/skills/node/check-spec-diff.py out rc paths plist
	for w in "$state"/node/*/WAITING-PR; do
		[ -e "$w" ] || continue
		[ "$w" -ot "$state/open-prs.tsv" ] || continue   # written after this tick's list: its head may be stale; next tick
		d=$(dirname "$w"); id=$(basename "$d")
		[ -e "$d/session.pid" ] || [ -e "$d/SPEC-PR-SCOPE" ] || [ -e "$d/FAILED" ] && continue
		n=$(cat "$w" 2>/dev/null); [[ $n =~ ^[0-9]+$ ]] || continue
		head=$(awk -v n="$n" '$1 == n { print $3; exit }' "$state/open-prs.tsv") || continue
		[ -n "$head" ] || continue
		[ "$(cat "$d/SPEC-PR-CHECKED" 2>/dev/null)" = "$n $head" ] && continue
		[ -r "$chk" ] || { note "$1; $id: no spec-PR scope checker; not checked"; continue; }
		out=$(python3 -I "$chk" --repo "$clone" origin/main "$head" 2>/dev/null); rc=$?
		case $rc in
		0) echo "$n $head" >"$d/SPEC-PR-CHECKED" ;;
		1)
			paths=$(printf '%s\n' "$out" | sed -n 's/^NOT SPEC //p')
			plist=$(printf '%s\n' "$paths" | paste -sd' ')
			if printf '%s\n' "$out" | sed -n 2p | grep -q '^from: default'; then
				echo "$n $head" >"$d/SPEC-PR-CHECKED"
				say "$id: spec PR #$n changes files outside the default spec files ($plist), but the repository's AGENTS.md names no spec files (no **Spec files:** line); not sent back"
			elif grep -lxF "pr $n" "$d"/answered/*-SPEC-PR-SCOPE >/dev/null 2>&1; then
				rm -f "$d/SPEC-PR-CHECKED"   # deleting FAILED checks the head again
				echo "$(date -u +%FT%TZ) spec PR #$n still changes files outside the spec files after it was sent back: $plist; fix the PR, then delete this file to check it again" >"$d/FAILED"
				say "$id: spec PR #$n still changes files outside the spec files after it was sent back: $plist; FAILED"
			else
				{ echo "pr $n"; echo "branch $(awk -v n="$n" '$1 == n { print $2; exit }' "$state/open-prs.tsv")"; echo "head $head"
					printf '%s\n' "$paths" | sed 's/^/path /'; } >"$d/SPEC-PR-SCOPE" && echo "$n $head" >"$d/SPEC-PR-CHECKED"
			fi ;;
		*) note "$1; $id: checking spec PR #$n failed; not checked" ;;
		esac
	done
}

# roles_check (S28): once a tick, before the RELEASE markers are taken, roles_ok is 0 when no profile of the order can run a node build (the
# node selection, capacity.py select --kind node, finds none, so codex, which lacks roles, is passed over) while the plain selection
# the throttle makes finds one: a profile that can take a start of another kind, so the throttle is open. The node selection has no explicit
# priority: it is the selection launch makes for ordinary work (cap_sel_in adds priority when SCHED_THROTTLE is not 1). roles_why is the node selection's reasons. Only when a profile of the order lacks roles (roles_lack)
# and there is no routed start (route_on: the router picks by role, S32). The claims these selections make are released at once.
roles_check() {
	roles_ok=$roles_on roles_why=''
	[ "$roles_lack" = 1 ] && [ "$route_on" != 1 ] || return 0   # roles_lack implies roles here and an order (set at start)
	if cap_kind=node cap_sel_in "$cap_order" "$state/throttle-roles"; then cap_release "$state/throttle-roles" "$cap_prof"; return 0; fi
	roles_why=$cap_why
	if cap_sel_in "$cap_order" "$state/throttle-roles"; then cap_release "$state/throttle-roles" "$cap_prof"; roles_ok=0; fi
	return 0
}
# roles_held <unit dir> <saw>: S28: a role-dispatching unit (a node build, a follow-up, a PR update or feedback) waits, with no turn, start or FAILED,
# while roles_check found roles_ok 0 and the throttle does not hold (the throttle's line says why then). One status line per streak and unit:
# roles_said[<dir>] is set when the line is said, with that tick's reasons, and is unset when the unit is not held. A change of the reasons
# within a streak is not said again: a soft hold's projection (capacity.py) moves every tick, and the throttle's line is said once per streak
# the same way. Returns 0 when the unit waits, 1 when it may go on.
declare -A roles_said=()
roles_held() {
	if [ "$roles_on" != 1 ] || [ "$roles_ok" = 1 ] || [ "$throttled" = 1 ]; then unset "roles_said[$1]"; return 1; fi
	[ -n "${roles_said[$1]:-}" ] || { roles_said[$1]=1; say "${2:+$2; }$(task_name "$1"): not started, no eligible profile runs it: $roles_why"; }
	return 0
}
# take_releases: move the RELEASE markers into rels. An out-of-scope node's marker is not consumed: it stays in
# place, is not acted on, and is said once per streak. Nor is any node's marker while the harness lacks roles (S25 D7):
# no node starts then, so the marker stays for a loop that has roles, with one line per node per streak (rolesheld).
declare -A rolesheld=()
take_releases() {
	local f id
	local -A rseen=()
	if [ "$pol_hold" = 1 ]; then
		# every RELEASE marker names a node that exists this tick, its scope gate asked or not (the hold skips the gates)
		for f in "$state"/node/*/RELEASE; do [ -e "$f" ] || continue; id=${f%/RELEASE}; sseen[${id##*/}]=1; done
		return 0   # S23: under a policy hold the markers wait for the tick after the fix
	fi
	for f in "$state"/node/*/RELEASE; do
		[ -e "$f" ] || continue
		id=$(basename "$(dirname "$f")")
		scope_check "$id" "$id" "node|$id" || continue
		if [ "$roles_on" != 1 ]; then
			rseen[$id]=1
			[ -n "${rolesheld[$id]:-}" ] || say "$id: RELEASE found, nothing started, the marker stays in place: harness $hname lacks roles"
			rolesheld[$id]=1
			continue
		fi
		[ "$roles_ok" = 1 ] || continue   # S28: no profile of the order runs a node: the marker stays, and the node's own line says why
		rels+=("$id"); rm -f "$f"
	done
	for id in "${!rolesheld[@]}"; do [ -n "${rseen[$id]:-}" ] || unset "rolesheld[$id]"; done   # a marker that is gone: its next hold is a new line
}

# policy_check (S23): the owner's model policy file, checked at the start of every tick, before any start. Without the file
# nothing changes, and neither does a valid one. An invalid file, or one models.py cannot read (exit 2, its message the
# problem), sets pol_hold: the tick starts and resumes nothing, and running sessions go on. The status line is said once per
# change of the first problem; a tick that finds the file valid or absent forgets it, so a later break of the file is said again.
# models.py gets timeout 10 as a backstop: a check that does not return (exit 124) holds the tick the same way, its line says so.
pol_hold=0 pol_said=''
policy_check() {
	local pf=$HOME/.config/noodlebot/models.json out rc first
	if [ ! -e "$pf" ]; then pol_hold=0 pol_said=''; return 0; fi
	out=$(mcheck "$pf" "$sel_profile" 2>&1); rc=$?   # S32: with the catalog when it exists (a version 2 file is checked against it)
	if [ "$rc" = 0 ]; then pol_hold=0 pol_said=''; return 0; fi
	pol_hold=1
	[ "$rc" != 124 ] || out="models.py check timed out"
	first=$(printf '%s\n' "$out" | head -n 1); first=${first#models.py: }
	[ -n "$first" ] || first="models.py check exit $rc"
	[ "$first" = "$pol_said" ] || { say "model policy $pf is invalid: $first; no new session starts until it is fixed"; pol_said=$first; }
}

# catalog_check (S30): the model catalog, checked at the start of every tick right after policy_check, before any start. Without the
# file catalog.py is not run and nothing changes, and neither does a valid file. An invalid file, one catalog.py cannot read (exit 2:
# its message is the problem) and a check that does not return (exit 124, timeout 10) set cat_hold; tick_run then sets pol_hold, so the
# tick holds what a policy hold holds. The status line is said once per change of the first problem; a tick that finds the file valid or
# absent forgets it.
cat_hold=0 cat_said=''
catalog_check() {
	local cf=$HOME/.config/noodlebot/catalog.json out rc first
	if [ ! -e "$cf" ]; then cat_hold=0 cat_said=''; return 0; fi
	out=$(timeout 10 python3 -I "$here/catalog.py" check "$cf" 2>&1); rc=$?
	if [ "$rc" = 0 ]; then cat_hold=0 cat_said=''; return 0; fi
	cat_hold=1
	[ "$rc" != 124 ] || out="catalog.py check timed out"
	first=$(printf '%s\n' "$out" | head -n 1); first=${first#catalog.py: }
	[ -n "$first" ] || first="catalog.py check exit $rc"
	[ "$first" = "$cat_said" ] || { say "catalog $cf is invalid: $first; no new session starts until it is fixed"; cat_said=$first; }
}

tick_run() {
	local f dout dline drc
	fb_ok=0 nt_paused=0   # T09: one pause a tick
	date +%s >"$state/heartbeat.tmp" && mv "$state/heartbeat.tmp" "$state/heartbeat"
	policy_check   # S23: before any start of this tick
	catalog_check   # S30: after the policy check, which resets pol_hold; an invalid catalog holds the same starts
	[ "$cat_hold" = 1 ] && pol_hold=1
	# S32: the routed starts run when the policy is valid, is version 2 and the catalog exists (the checks above passed with the catalog)
	route_on=0
	if [ "$pol_hold" = 0 ] && [ -e "$HOME/.config/noodlebot/catalog.json" ] && policy_v2; then route_on=1; fi
	# RELEASE markers: taken (and removed) now, so they go also when the tick ends early; see the ready loop.
	# With the work scope they are taken after the fetch, on the fetched origin/main (a failed fetch leaves them).
	roles_check   # S28: before the markers are taken (take_releases keeps a marker while no profile runs a node)
	rels=()
	[ "$scope_set" = 1 ] || take_releases
	git -C "$clone" fetch -q origin || { note "git fetch failed; nothing started"; return; }
	# Keep the clone's own checkout on origin/main: sessions in its worktrees also load skills and
	# agents from it, so a stale checkout would offer them stale ones.
	git -C "$clone" merge -q --ff-only origin/main 2>/dev/null || git -C "$clone" checkout -q --detach origin/main 2>/dev/null ||
		note "the clone's checkout could not follow origin/main"
	# The scope: a decision cached while its inputs (origin/main, the recorded issues and PRs, the open PR branches) are
	# unchanged is reused; a moved origin/main invalidates every cached decision.
	if [ "$scope_set" = 1 ]; then
		scope_head=$(git -C "$clone" rev-parse -q --verify origin/main 2>/dev/null) || scope_head=
		scope_new=$(scope_sig)
		[ "$scope_new" = "$scope_sigv" ] || { scope_sigv=$scope_new; sdec=(); }
		take_releases
	fi
	tick_forge=''   # set once the forge answered (or failed other than by its token): the report and feedback run then
	local ferr=$state/forge.err vis=0
	# an unknown visibility is asked again, by the lists' process when the forge has the capability (one process fewer)
	if [ "$(cat "$state/visibility" 2>/dev/null)" = unknown ]; then forge_has visibility && vis=1 || vis_ask; fi
	# When the lists' fetch begins, and which node sessions are running then: a node session found gone later whose end
	# is not older than this is judged at the next tick, from lists fetched after it (see the running-sessions pass).
	# The marker's mtime is on the files' clock, which `date` is not on (a file written just after reads earlier than `date`).
	# A marker that cannot be written leaves no marker: ends are then judged at once, as before this check.
	local mark=$state/fetch.began fid fpid rc
	local -A prealive=()
	rm -f "$mark" 2>/dev/null; : >"$mark" 2>/dev/null || mark=''
	for f in "$state"/node/*/session.pid; do
		[ -e "$f" ] || continue
		fid=$(basename "$(dirname "$f")"); fpid=$(cat "$f" 2>/dev/null)
		alive "$fpid" "$fid" && prealive[$fid]=1
	done
	# pipefail: a failed list must stop the tick, never read as "no PRs". The lists' process also finds out whether the token script works.
	if ! pr_tsvs "$open_limit" "$vis" 2>"$ferr"; then
		if grep -q 'token script' "$ferr" 2>/dev/null; then
			cat "$ferr" >>"$state/report.log"; note "no GitHub App token; nothing started"; return
		fi
		tick_forge=1; cat "$ferr" >&2; note "gh pr list failed; nothing started"; return
	fi
	tick_forge=1
	if ! cut -d' ' -f2 "$state/open-prs.tsv" >"$state/open-prs.txt" || ! open=$(ids <"$state/open-prs.txt"); then
		note "gh pr list failed; nothing started"; return
	fi
	merged=$(cut -d' ' -f2 "$state/merged-prs.tsv" | ids)
	cut -d' ' -f1 "$state/merged-prs.tsv" >"$state/merged-prs.txt"
	awk '$4 == "false" { print $1 }' "$state/closed-prs.tsv" >"$state/closed-unmerged-prs.txt"
	local saw="open=[${open% }] merged-prs=[${merged% }]" id name triaging='' p pd

	# Running sessions: recorded in pid files, so this works after a restart too.
	live=()
	for f in "$state"/node/*/session.pid "$state"/issue/*/session.pid "$state"/pr/*/session.pid "$state"/adopt/*/session.pid "$state"/review/*/session.pid; do
		[ -e "$f" ] || continue
		id=$(basename "$(dirname "$f")") p=$(cat "$f")
		[[ $f == */adopt/* ]] && id=$(dirname "$f")   # an adoption unit is found by its state folder
		[[ $f == */review/* ]] && id=$(dirname "$f")   # a review unit too (S17)
		if alive "$p" "$id"; then
			[[ $f == */node/* ]] && stop_done "$(dirname "$f")" "$p" "$saw" && continue
			# S19-AC-11 (Change 12): with profiles or a route (S32), a unit session stuck before its work (no start event, or a hang) is stopped as infrastructure
			if { [ -n "$cap_order" ] || [ -e "$(dirname "$f")/route.json" ]; } && stuck_check "$(dirname "$f")" "$p" "$saw"; then continue; fi
			live+=("$p $id")
			{ [[ $f == */issue/* ]] || [[ $f == */adopt/* ]] || { [[ $f == */pr/* ]] && [ ! -e "$(dirname "$f")/node" ]; }; } && triaging=$id
		else
			if [[ $f == "$state"/node/* ]] && [ "$(cat "$(dirname "$f")/session.kind" 2>/dev/null)" != feedback ]; then
				# a fresh or follow-up node session (a feedback session's end reads no PR list: judged at once), gone, and its end not older than the fetch's start (equal counts as not older): left for the immediately following tick, which the loop runs at once
				rc=$(dirname "$f")/session.rc
				if [ -z "$mark" ]; then :
				elif [ -e "$rc" ]; then [ "$rc" -ot "$mark" ] || { ends_deferred=1; continue; }
				elif [ -n "${prealive[$id]:-}" ]; then ends_deferred=1; continue; fi
			fi
			ended "$(dirname "$f")" "$saw"
		fi
	done
	# T09: a paused triage, PR update or adoption holds the triage slot as its running session does (a node PR's update holds its node)
	for f in "$state"/issue/*/paused "$state"/pr/*/paused "$state"/adopt/*/paused; do
		[ -e "$f" ] || continue
		pd=$(dirname "$f")
		{ [[ $f == */issue/* ]] || [[ $f == */adopt/* ]] || [ ! -e "$pd/node" ]; } || continue
		triaging=$(basename "$pd"); [[ $f == */adopt/* ]] && triaging=$pd
	done
	followup_done "$saw"
	pr_gone "$saw"
	cleanup_merged
	local cap=${SCHED_MAX:-0} usage
	# The disk hold (M06): with ~/.config/noodlebot/housekeeping the tick reads the free disk (disk.py check, before the
	# throttle's decision); while it says hold, starts are held as the throttle holds them (starthold, below). Engaging and
	# releasing are one status line each; a failed check is one line, not repeated while it fails, and holds nothing.
	if [ -e "$HOME/.config/noodlebot/housekeeping" ]; then
		dout=$(timeout 45 python3 -I "$here/disk.py" check --state-root "$root/state" 2>&1 9>&-); drc=$?
		dline=$(printf '%s\n' "$dout" | sed -n '/./{p;q;}')
		if [ "$drc" = 0 ] && [[ $dline == hold:* ]]; then
			[ "$dhold" = 1 ] || say "$saw; disk hold engaged, no new sessions: ${dline#hold: }"
			dhold=1 dfail=0
		elif [ "$drc" = 0 ] && [[ $dline == open:* ]]; then
			[ "$dhold" = 0 ] || say "$saw; disk hold released: ${dline#open: }"
			dhold=0 dfail=0
		else
			[ "$dfail" = 1 ] || say "$saw; disk check failed, holds nothing: ${dline:-no output, exit $drc}"
			dhold=0 dfail=1
		fi
	else
		[ "$dhold" = 0 ] || say "$saw; disk hold released: the housekeeping file is gone"
		dhold=0 dfail=0
	fi
	# The throttle: usage.py reads the plan's windows from every repository's sessions (one account,
	# one budget). While it says hold, no new session starts; running ones are never stopped. The loop passes
	# USAGE_7D_PACE=1 (the weekly pace hold on) unless its environment sets it; any value other than 1, 0
	# included, keeps that hold off. Only this call gets the default; the loop's own environment and its
	# children's are unchanged. With profiles (T06) capacity.py replaces usage.py's hold: the throttle holds while no profile of the order can
	# take a start (a plain selection, claimed and released at once), and cap_soft says that a priority selection would take one (soft holds
	# only); usage.py runs all the same, for usage.json.
	if [ "${SCHED_THROTTLE:-1}" = 1 ] && has_cap usage; then
		usage=$(USAGE_7D_PACE=${USAGE_7D_PACE:-1} python3 -I "$here/usage.py" --state-root "$(dirname "$state")" 2>>"$state/report.log") || usage="open: usage unknown"
		if [ -n "$cap_order" ]; then
			cap_soft=0
			if cap_sel "$state/throttle"; then
				cap_release "$state/throttle" "$cap_prof"; usage="open: profile $cap_prof can take a start"
			elif [ "$implicit_codex" = 1 ] && [ "$route_on" = 1 ]; then
				# The router checks Codex and any alternate pool at each start.
				usage="open: routed admission"
			else
				usage="hold: $cap_why"
				if cap_sel "$state/throttle" priority; then cap_release "$state/throttle" "$cap_prof"; cap_soft=1 cap_soft_prof=$cap_prof; fi
			fi
		fi
		site_usage=$usage
		if [[ $usage == hold:* ]]; then
			if [ "$throttled" != 1 ]; then
				say "$saw; throttle engaged, no new sessions: ${usage#hold: }"
			fi
			throttled=1
		elif [ "$throttled" = 1 ]; then
			say "$saw; throttle released: ${usage#open: }"; throttled=0
		fi
	fi
	# the start hold: the throttle's or the disk hold's (hwhy names the one that holds, in the lines that start a released node)
	starthold=0 hwhy='the disk hold'
	if [ "$throttled" = 1 ]; then starthold=1 hwhy='the throttle'; elif [ "$dhold" = 1 ]; then starthold=1; fi
	role_tick   # S33: the role sessions that are gone are ended, and the requests of a unit whose session has ended are stopped (under no hold); the requests of the live units are served (not under the start hold)
	prio_sync "$saw"
	# the soft hold's priority start (T05) is the throttle's: the disk hold has none, so no priority unit starts under it (M06-AC-4)
	[ "$dhold" = 1 ] && pstart=0
	probe_step "$saw"
	local wlist=(); local -A wspec=() wdir=() fbnew=()   # the start queue's waiting units (want); PRs with new feedback
	resume_idle "$saw"
	# with the queue on, the start hold does not stop units waiting: it only stops the asking
	full() { { [ "$starthold" = 1 ] && [ "$ramp" != 1 ]; } || { [ "$cap" -gt 0 ] && [ "${#live[@]}" -ge "$cap" ]; }; }
	review_tick "$saw"   # S17: one background review pass when its credentials are there, and a prepared review unit

	# Issues the owner labelled `noodlebot`: one triage at a time, alongside the nodes.
	local n inext_failed=0
	# While the throttle holds, the labelled issues are still listed (issues.json stays current for the report's queued
	# milestone); nothing starts because of it.
	adopt_step "$saw"
	if [ "$adopt_on" = 1 ]; then
		asay triage "$saw; triage waits: the adoption of this repository is not finished (docs/graph.yaml on origin/main is missing or has adoption)"
	elif asay_clear triage; { [ -z "$triaging" ] && ! full; } || [ "$starthold" = 1 ]; then
		local nopri=(); [ "$ramp" = 1 ] || nopri=(--no-priority)   # no start queue: priority changes nothing (a leftover priority.json too)
		local scopeargs=(); [ "$scope_set" = 0 ] || scopeargs=(--scope "$SCHED_SCOPE_ISSUES")   # unset never reaches scope code
		if n=$(python3 -I -S "$here/issues.py" next --repo "$repo" --state "$state" --owner "$owner" "${nopri[@]}" "${scopeargs[@]}" 2>>"$state/report.log"); then
			scope_triage_issues   # a labelled issue the scope skipped still gets its line (from issues.json)
			if [ -z "$n" ] || full || [ -n "$triaging" ] || [ "$pol_hold" = 1 ]; then :   # S23: no triage under a policy hold
			elif [ "$ramp" = 1 ]; then want "#$n" triage - "$state/issue/$n" "triage|$n"   # a candidate for the slot, not holding it
			else start_triage "$n" "$saw" && live+=("$pid $n") && triaging=$n; fi
		else inext_failed=1; fi
	fi
	# A bot's spec PR that needs an update: one session at a time, sharing the triage's slot. A bot's node PR
	# that needs one does not take the slot: it counts toward SCHED_MAX like a node session.
	local un ub um uh ui ulist
	ulist=$(next_update)   # read once here: each listed update PR exists this tick, its gate asked or not
	while read -r un ub um uh ui; do
		[ -n "$un" ] || continue
		sseen[PR#$un]=1   # a full tick, the triage slot, a policy hold or no roles skips its gate below
	done <<<"$ulist"
	if ! full && [ "$pol_hold" != 1 ] && [ "$roles_on" = 1 ]; then   # S23: no update under a policy hold; S25 D7: none (spec, node or adoption PR) without roles
		while read -r un ub um uh ui; do
			[ -n "$un" ] || continue
			[ -n "$ui" ] || [ -z "$triaging" ] || continue
			full && continue   # each start counts toward SCHED_MAX, whatever the kind
			roles_held "$state/pr/$un" "$saw" && continue   # S28: no profile of the order runs an update: it waits, with no turn
			# a failed start does not keep the later PRs from their turn
			if [ "$ramp" = 1 ]; then want "PR#$un" update - "$state/pr/$un" "update|$un|$ub|$um|$uh|$ui"; continue; fi
			start_update "$un" "$ub" "$um" "$uh" "$saw" "$ui" && { live+=("$pid $un"); [ -n "$ui" ] || triaging=$un; }
		done <<<"$ulist"
	fi

	# Feedback: the owner's new comments and reviews on the bot's open PRs (feedback.py reads and records nothing until a
	# session starts). A unit with a FEEDBACK.md has feedback work too (a restart, or the start after an answer).
	# feedback.py runs in the background (fb_launch, once per loop iteration after `report`, only after a tick that got this
	# far, i.e. with a good open-PR list, and on its own copy of that list; one run at a time, never waited for). The tick reads
	# only a run that has finished (its process is gone) with its output renamed into place (exit 0), and reads it once. That
	# whole result replaces fbcarry, the PRs with new feedback not yet handed over: a unit keeps being wanted (fbnew) every tick,
	# also while a later run is in flight, until its feedback is handed over (start_feedback, which first stops any run in
	# flight and puts back the PR's N.md/N.next from the copy made here) or a newer whole result replaces it. An answer recorded
	# by `report` drops the run and the carry. A failed or killed run is logged (once per streak), hands nothing over and
	# advances no record.
	local fo='' fn fbr fbot fk fid fdir fk2
	fb_ok=1
	if [ -n "$fb_pid" ] && ! kill -0 "$fb_pid" 2>/dev/null; then
		wait "$fb_pid" 2>/dev/null; fb_pid=''
		if [ -e "$fb_pre.out" ]; then
			fo=$(cat "$fb_pre.out"); fb_failed=0
			fbcarry=(); rm -rf "$state/feedback-carry"; mkdir -p "$state/feedback-carry"
			while read -r fn fbr; do
				[[ $fn =~ ^[0-9]+$ ]] || continue
				cp -f "$state/feedback/$fn.md" "$state/feedback/$fn.next" "$state/feedback-carry/" 2>/dev/null && fbcarry[$fn]=$fbr
			done <<<"$fo"
		else
			# said once per run of failures (not note: that would break the idle loop's one-line-per-10-minutes rule)
			[ "$fb_failed" = 1 ] || say "$saw; feedback.py failed (see report.log); carrying on"
			fb_failed=1
		fi
		rm -f "$fb_pre".*
	fi
	for fk2 in "${!fbcarry[@]}"; do fbnew[$fk2]=${fbcarry[$fk2]}; done
	# a pending FEEDBACK.md whose PR is no longer open (merged or closed) and with no session running is finished:
	# it moves into answered/ so that it blocks nothing and is not appended to later. Not while the list is as long
	# as its --limit: it may be cut short and the PR still open (as pr_gone)
	for fdir in "$state"/node/*/ "$state"/pr/*/; do
		[ "$(wc -l <"$state/open-prs.tsv")" -lt "$open_limit" ] || break
		fdir=${fdir%/}
		[ -s "$fdir/FEEDBACK.md" ] && [ ! -e "$fdir/session.pid" ] && [ ! -e "$fdir/paused" ] || continue
		fn=$(sed -n 's/^PR: //p' "$fdir/FEEDBACK.md" | tail -n1)
		[[ $fn =~ ^[0-9]+$ ]] || continue
		cut -d' ' -f1 "$state/open-prs.tsv" | grep -qx "$fn" && continue
		mkdir -p "$fdir/answered" && mv "$fdir/FEEDBACK.md" "$fdir/answered/$(date -u +%Y%m%dT%H%M%SZ)-FEEDBACK.md" &&
			say "$saw; ${fdir#$state/}: PR #$fn is no longer open; its pending FEEDBACK.md moved to answered/"
	done
	while read -r fn fbr fo fbot fk; do
		[ "$roles_on" = 1 ] || continue   # S25 D7: no feedback session (node or spec/adoption PR) without roles
		[ "$fbot" = true ] || continue
		if [[ $fbr == spec/* ]]; then fk=spec fid=$fn fdir=$state/pr/$fn
		elif [[ $fbr =~ ^node/([A-Z][0-9][0-9])- ]]; then fk=node fid=${BASH_REMATCH[1]} fdir=$state/node/${BASH_REMATCH[1]}
		else continue; fi
		[ -n "${fbnew[$fn]:-}" ] || [ -e "$fdir/FEEDBACK.md" ] || continue
		# a unit with feedback work exists this tick, its gate asked or not (the full, held or roles-held skips below)
		if [ "$fk" = spec ]; then sseen[PR#$fn]=1; else sseen[$fid]=1; fi   # a node's key is its node ID; its PR is not a unit of its own
		fb_blocked "$fdir" "$fn" && continue
		{ full || [ "$pol_hold" = 1 ]; } && continue   # S23: no feedback session under a policy hold
		roles_held "$fdir" "$saw" && continue   # S28: no profile of the order runs a feedback session: it waits, its FEEDBACK.md kept
		if [ "$fk" = spec ]; then
			[ -z "$triaging" ] && [ -z "${wspec[PR#$fn]:-}" ] || continue
			if [ "$ramp" = 1 ]; then want "PR#$fn" update - "$fdir" "fbspec|$fn|$fbr"; else start_feedback spec "$fn" "$fn" "$fbr" "$saw"; fi
		elif [ "$ramp" = 1 ]; then want "$fid" resumed - "$fdir" "fbnode|$fid|$fn|$fbr"
		else start_feedback node "$fid" "$fn" "$fbr" "$saw"; fi
	done <"$state/open-prs.tsv"

	# Every ready node that has no session yet, in graph order (SCHED_MAX caps the sessions; 0: none).
	git -C "$clone" show origin/main:docs/graph.yaml >"$state/graph.yaml" || {
		note "no graph on origin/main"
		[ "$ramp" = 1 ] && [ "${#wlist[@]}" -gt 0 ] && queue_round "$saw"   # the adoption's scaffold unit waits in the queue
		return
	}
	git -C "$clone" log --format=%s origin/main >"$state/subjects.txt"
	local args=() ready
	spec_scope "$saw"
	for id in $merged; do args+=(--merged "$id"); done
	for id in $open; do args+=(--open "$id"); done
	ready=$(python3 -I "$here/ready.py" --graph "$state/graph.yaml" --markers "$state/node" \
		--subjects "$state/subjects.txt" --merged-prs "$state/merged-prs.txt" --closed-prs "$state/closed-unmerged-prs.txt" \
		--all "${args[@]}") ||
		{ note "$saw; ready.py failed; nothing started"; return; }
	stranded_ready   # S19-AC-5 (Change 6): the stranded nodes are ready here too (ready.py lists no node with an open PR)
	[ -z "$sready" ] || ready+=$'\n'"$sready"
	requests   # a request's event is logged before any node starts (a record that came in during ready.py too)
	[ "${#porder[@]}" -eq 0 ] || prio_ready   # the priority nodes first, in priority.json's order
	local -A isrel=() handled=() isready=() started=()
	local out took_failed=0 trc=0 rl
	for id in "${rels[@]}"; do isrel[$id]=1; done
	for id in "${!relheld[@]}"; do [ -n "${isrel[$id]:-}" ] || unset "relheld[$id]"; done   # a release that ended another way: its next hold is a new line
	while read -r id name kind; do [ -z "$id" ] || { isready[$id]=1; sseen[$id]=1; }; done <<<"$ready"   # all of them, also past a break below; each exists this tick, its gate asked or not
	while read -r id name kind; do
		[ "$pol_hold" = 1 ] && break   # S23: under a policy hold no node is started or queued
		[ -n "$id" ] || continue
		{ [ -e "$state/node/$id/session.pid" ] || [ -e "$state/node/$id/paused" ]; } && continue   # its session is running, or paused (T09)
		# the scope holds it here before any branch below: no turn, no RELEASE, no priority start (S20-AC-3)
		scope_check "$id" "$id" "node|$id" || continue
		# a priority node under a soft hold: the units of earlier-marked issues start before it
		if [ "$pstart" = 1 ] && [ -n "${pprio[$id]:-}" ]; then nhome_of "$id"; prio_idx "$REPLY" && prio_round "$saw" "$REPLY"; fi
		# feedback work (a FEEDBACK.md, or feedback that the loop just wanted) is the feedback step's, never a plain start
		[ -n "${wspec[$id]:-}" ] && continue
		# (a WAITING-PR holds feedback, so the start that releases it once its spec PR is merged is not skipped)
		[ -e "$state/node/$id/FEEDBACK.md" ] && [ ! -e "$state/node/$id/WAITING-PR" ] && [[ " $open " == *" $id "* ]] && continue
		node_updating "$id" && continue   # an update of its PR runs
		[ "$roles_on" = 1 ] || continue   # S25 D7: a node build (fresh, resumed or follow-up) needs roles: not queued, no start
		# The throttle and roles checks count every live session. Only a real
		# replacement can try again with its own candidate against the pool cap.
		if [ -n "${pntn[$id]:-}" ] && [ -z "${isrel[$id]:-}" ] && [ "$dhold" = 0 ] && [ "$took_failed" = 0 ] &&
			{ [[ ${usage:-} == hold:*"session cap "* ]] || [[ $roles_ok = 0 && $roles_why == *"session cap "* ]]; }; then
			if full; then
				nt_start "$id" "$name" "$saw" "$kind" "SCHED_MAX ($cap) sessions are running" && continue
			elif nt_mfull; then
				nt_start "$id" "$name" "$saw" "$kind" "$REPLY" && continue
			fi
		fi
		roles_held "$state/node/$id" "$saw" && continue   # S28: no profile of the order runs a node build: not queued, no turn, no start
		# S19-AC-5 (Change 6): a stranded node under the hard throttle (no profile can take it) says why and its PR, once per streak; it waits
		if [ "$throttled" = 1 ] && [ -e "$state/node/$id/stranded" ]; then
			[ -n "${strd_said[$id]:-}" ] || { strd_said[$id]=1; say "$saw; $id: PR #$(cat "$state/node/$id/stranded") has no Fresh review at its head and waits for an inference profile: ${usage#hold: }"; }
		else
			unset "strd_said[$id]"
		fi
		# a priority unit the throttle holds waits, one line per streak (T07): a plain one, or a no-throttle one under a hard hold or with the
		# reading unknown (a no-throttle one under a soft hold starts below); a released node is the release's, not held here
		if [ "$throttled" = 1 ] && [ -n "${pprio[$id]:-}" ] && [ -z "${isrel[$id]:-}" ] && { [ "$pstart" != 1 ] || [ -z "${pntn[$id]:-}" ]; }; then
			prio_hold "$id" "$id"
		fi
		if full; then
			# the start hold (the throttle's or the disk hold's) is lifted for a released node; SCHED_MAX is not
			if [ "$starthold" = 1 ] && [ -n "${isrel[$id]:-}" ]; then
				handled[$id]=1
				if [ "$cap" -gt 0 ] && [ "${#live[@]}" -ge "$cap" ]; then
					say "$saw; $id: RELEASE found, but SCHED_MAX ($cap) sessions are running; not started"
				elif launch_priority=priority start_node "$id" "$name" "$saw" "$kind"; then
					say "$saw; $id: released past $hwhy"
				else
					say "$saw; $id: RELEASE found, but it did not start (see above)"
				fi
				continue
			fi
			# a no-throttle node waits for SCHED_MAX (under a soft hold, or with the throttle open): said once; the others after it do not start
			if [ -n "${pprio[$id]:-}" ] && { [ "$starthold" != 1 ] || { [ "$pstart" = 1 ] && [ -n "${pntn[$id]:-}" ]; }; } && [ "$cap" -gt 0 ] && [ "${#live[@]}" -ge "$cap" ]; then
				# T09: a no-throttle node takes the slot of the youngest session that is not a no-throttle unit's (nt_pause), then starts (nt_start)
				if [ -n "${pntn[$id]:-}" ] && nt_start "$id" "$name" "$saw" "$kind" "SCHED_MAX ($cap) sessions are running"; then continue; fi
				prio_wait "$id" "$id" "SCHED_MAX ($cap) sessions are running"; continue
			fi
			[ "$starthold" = 1 ] && continue
			break
		fi
		if [ "$ramp" = 1 ] && [ "$starthold" = 1 ] && { [ -n "${isrel[$id]:-}" ] || { [ "$pstart" = 1 ] && [ -n "${pntn[$id]:-}" ]; }; }; then
			# a released node, or a no-throttle node under a soft hold, skips the start queue: its start is recorded (turn.py took), then it starts
			# (the release's lines and marker as before; the no-throttle node's own lines name no-throttle)
			rl=''; [ -z "${isrel[$id]:-}" ] || { rl=1; handled[$id]=1; }
			if [ "$took_failed" = 1 ]; then
				want_node "$id" "$name" "$kind"
				if [ -n "$rl" ]; then say "$saw; $id: RELEASE found, but an earlier turn.py took failed; nothing more started, it keeps waiting"
				else say "$saw; $id: priority start: an earlier turn.py took failed; nothing more started, it keeps waiting"; fi
			elif nt_took "$id"; trc=$?; out=$ntout; [ "$trc" = 3 ]; then
				if [ -z "$rl" ] && nt_mfull && nt_start "$id" "$name" "$saw" "$kind" "$REPLY"; then continue; fi
				# the machine budget is full: no failed took; a release is kept (put back, taken again next tick)
				want_node "$id" "$name" "$kind"
				if [ -n "$rl" ]; then
					touch "$state/node/$id/RELEASE"
					[ -n "${relheld[$id]:-}" ] || say "$saw; $id: RELEASE found, but $(echo "$out" | tr '\n' ' ' | sed 's/ *$//') (machine budget); it waits"
					relheld[$id]=1   # one line per hold, however many ticks it lasts
				else prio_wait "$id" "$id" "$(echo "$out" | tr '\n' ' ' | sed 's/ *$//') (machine budget)"; fi
			elif [ "$trc" != 0 ]; then
				took_failed=1; want_node "$id" "$name" "$kind"
				if [ -n "$rl" ]; then say "$saw; $id: RELEASE found, but turn.py took failed ($(echo "$out" | tr '\n' ' ')); not started, it keeps waiting"
				else say "$saw; $id: priority start: turn.py took failed ($(echo "$out" | tr '\n' ' ')); nothing started, it keeps waiting"; fi
			elif launch_priority=priority start_node "$id" "$name" "$saw" "$kind"; then
				if [ -n "$rl" ]; then say "$saw; $id: released past $hwhy"; else say "$saw; $id: no-throttle start despite $preason"; fi
				rm -f "$state/node/$id/waiting"; mhold=0; unset "relheld[$id]" "pwait[$id]" "pwait[hold|$id]"
			else
				python3 -I "$here/turn.py" giveback "$id" --root "$root" --repo "$rtname" >/dev/null 2>&1 || { took_failed=1; note "$saw; turn.py giveback failed; nothing more started"; }
				want_node "$id" "$name" "$kind"
				if [ -n "$rl" ]; then say "$saw; $id: RELEASE found, but it did not start (see above)"; else say "$saw; $id: priority start: it did not start (see above)"; fi
			fi
		elif [ "$ramp" = 1 ]; then
			# T09: a no-throttle node that the machine budget holds at exactly its budget (nt_mfull, throttle open) pauses the loop's youngest session that is
			# not a no-throttle unit's (nt_pause, one a tick) and starts with turn.py took (nt_start); with no such session it waits in the queue, as before
			if [ "$starthold" != 1 ] && [ -n "${pntn[$id]:-}" ] && [ "$nt_paused" = 0 ] && nt_mfull && nt_start "$id" "$name" "$saw" "$kind" "$REPLY"; then continue; fi
			want_node "$id" "$name" "$kind"
		else start_node "$id" "$name" "$saw" "$kind" && started[$id]=1; fi
	done <<<"$ready"
	resume_paused "$saw"   # T09 (Change 4): a paused session goes back before the queue's asks, after the no-throttle units' starts
	[ "$ramp" = 1 ] && queue_round "$saw"
	prio_tidy
	for id in "${rels[@]}"; do
		[ -z "${handled[$id]:-}" ] || continue
		if [ -n "${started[$id]:-}" ] && [ "$ramp" = 1 ]; then say "$saw; $id: RELEASE found, the throttle is open; it started on its turn"
		elif [ -n "${started[$id]:-}" ]; then say "$saw; $id: RELEASE found, the throttle is open; it started as the loop would anyway"
		elif [ -e "$state/node/$id/session.pid" ] || [ -e "$state/node/$id/paused" ]; then say "$saw; $id: RELEASE found, nothing started: it has a running session"
		elif node_updating "$id"; then say "$saw; $id: RELEASE found, nothing started: an update of its PR is running"
		elif [ -e "$state/node/$id/FAILED" ]; then say "$saw; $id: RELEASE found, nothing started: it is FAILED"
		elif [[ ${wspec[$id]:-} == fbnode\|* ]] || { [ -e "$state/node/$id/FEEDBACK.md" ] && [ ! -e "$state/node/$id/WAITING-PR" ] && [[ " $open " == *" $id "* ]]; }; then
			say "$saw; $id: RELEASE found, nothing started: its PR feedback is for the feedback step, never a plain start"
		elif [ -n "${isready[$id]:-}" ]; then
			if [ "$cap" -gt 0 ] && [ "${#live[@]}" -ge "$cap" ]; then say "$saw; $id: RELEASE found, the throttle is open; not started, SCHED_MAX ($cap) sessions are running"
			elif [ "$ramp" = 1 ]; then say "$saw; $id: RELEASE found, the throttle is open; it takes no turn out of order and waits for its turn"
			else say "$saw; $id: RELEASE found, the throttle is open; it did not start (see above)"; fi
		elif grep -q "id: *$id[,} ]" "$state/graph.yaml" 2>/dev/null; then say "$saw; $id: RELEASE found, nothing started: it is not ready"
		else say "$saw; $id: RELEASE found, nothing started: unknown node"
		fi
	done
	rels=()
	prio_pull "$saw"
	scope_tidy   # a unit the scope held that no gate consulted this tick is gone: its streak starts anew if it returns

	local held=''; [ "$throttled" = 1 ] && held="; throttle holding new sessions"
	[ "$dhold" = 1 ] && held="$held; disk hold holding new sessions"
	[ "$pol_hold" = 1 ] && held="$held; the policy or catalog file holds new sessions"
	if [ "${#live[@]}" = 0 ]; then note "$saw; nothing ready$held"
	else
		local l=() e k
		for e in "${live[@]}"; do
			k=${e#* }
			if [[ $k == "$state"/adopt/* ]]; then k="adopt/${k##*/}"
			elif [[ $k == "$state"/review/* ]]; then k="review/${k##*/}"
			elif [ -d "$state/pr/$k" ] && [ ! -d "$state/node/$k" ]; then k="PR #$k"
			elif [ -d "$state/issue/$k" ] && [ ! -d "$state/node/$k" ]; then k="#$k"; fi
			l+=("$k (pid ${e%% *})")
		done
		note "$saw; running: $(IFS=,; echo "${l[*]}" | sed 's/,/, /g')$held"
	fi
}

# fingerprint: the markers and exit files under node/, issue/ and pr/; a change means "look again now".
fingerprint() {
	find "$state/node" "$state/issue" "$state/pr" "$state/adopt" "$state/requests" -maxdepth 2 -type f \( -name QUESTION.md -o -name ANSWER.md -o -name WAITING-PR \
		-o -name FAILED -o -name session.rc -o -name RELEASE -o -path '*/requests/*.json' \) -printf '%p %T@\n' 2>/dev/null | sort | cksum
}

# pause: until the next GitHub poll is due, or sooner when a marker changes, any session exits or
# ~/STOP appears.
pause() {
	local fp end e
	fp=$(fingerprint) end=$(($(date +%s) + tick_s))
	while [ "$(date +%s)" -lt "$end" ]; do
		sleep "$poll_s"
		{ [ -e ~/STOP ] || [ -e ~/STOP-"$rtname" ]; } && return
		for e in "${live[@]}"; do alive "${e%% *}" "${e#* }" || return; done
		[ "$(fingerprint)" != "$fp" ] && return
	done
}

# fb_launch <flag>: (non-empty: the tick reached the forge) start feedback.py's listing run in the background (when none is in flight), on its own copy of the
# tick's open-PR list. Its files are per run ($state/feedback-run.<loop pid>.<n>.*): stdout goes to a temp file renamed to .out
# only when it exits 0, so a finished run without .out failed or was killed (the timeout). Files of an orphan of an earlier
# loop have other names, are removed at start-up and never read. fb_stop: kill the run (the wrapper and its timeout/python
# only, never a session), reap it and clear its files.
declare -A fbcarry=()   # PRs with new feedback from the last whole run, not yet handed over (PR -> branch)
rm -rf "$state"/feedback-run.* "$state/feedback-carry" "$state"/priority-sync.* "$state"/housekeeping-run.*
# fb_review: the reviewer App's options for feedback.py (G13), read each time a run starts: with ~/.config/noodlebot/reviewer-login
# (its first line is the login, its trailing blanks and CR trimmed) --reviewer LOGIN and --rounds-max M in the array fbrv, M being
# SCHED_REVIEW_ROUNDS (default 3; 0 holds every reviewer-started set from the first round). A value that is not a non-negative integer
# uses 3, and the status log says so once per value (fb_rounds_said: the last value said). Without the file, or with an empty
# first line, fbrv is empty and feedback.py runs as before.
fbrv=() fb_rounds_said=''
fb_review() {
	local rlogin='' rounds=3
	{ IFS= read -r rlogin <"$HOME/.config/noodlebot/reviewer-login"; } 2>/dev/null
	rlogin=${rlogin%"${rlogin##*[![:space:]]}"}   # trailing blanks and the CR of a CRLF file
	if [[ ${SCHED_REVIEW_ROUNDS:-} =~ ^[0-9]+$ ]]; then
		rounds=$SCHED_REVIEW_ROUNDS
	elif [ -n "${SCHED_REVIEW_ROUNDS:-}" ]; then
		[ "$fb_rounds_said" = "$SCHED_REVIEW_ROUNDS" ] ||
			{ say "SCHED_REVIEW_ROUNDS=$SCHED_REVIEW_ROUNDS is not a non-negative integer: using 3"; fb_rounds_said=$SCHED_REVIEW_ROUNDS; }
	fi
	fbrv=()
	if [ -n "$rlogin" ]; then fbrv=(--reviewer "$rlogin" --rounds-max "$rounds"); fi
	return 0
}
fb_launch() {
	[ -z "$fb_pid" ] && [ "$fb_ok" = 1 ] && [ -n "$1" ] || return 0
	fb_n=$((fb_n + 1)); fb_pre=$state/feedback-run.$$.$fb_n
	cp -f "$state/open-prs.tsv" "$fb_pre.prs" || { rm -f "$fb_pre".*; return 0; }
	fb_review
	( timeout 120 python3 -I "$here/feedback.py" --repo "$repo" --state "$state" --owner "$owner" \
		--limit "$open_limit" --prs "$fb_pre.prs" "${fbrv[@]}" >"$fb_pre.tmp" 2>>"$state/report.log" &&
		mv -f "$fb_pre.tmp" "$fb_pre.out" || rm -f "$fb_pre.tmp" ) 9>&- &
	fb_pid=$!
}
fb_stop() {
	[ -n "$fb_pid" ] || return 0
	local kids; kids=$(pgrep -P "$fb_pid" 2>/dev/null)
	kill $fb_pid $kids 2>/dev/null; wait "$fb_pid" 2>/dev/null; fb_pid=''
	rm -f "$fb_pre".*
}
# The background housekeeping run (M06 change 4): hk_pid is the run in flight (its wrapper), hk_pre its files' prefix (per run:
# $state/housekeeping-run.<loop pid>.<n>.*), hk_said the last waiting line said (a complete run's summary clears it).
hk_pid='' hk_pre='' hk_n=0 hk_said=''
# hk_complete: 1 when the latest run that housekeeping.json records is complete, else 0 (also when it cannot be read).
hk_complete() {
	python3 -I -S -c 'import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        print(1 if (json.load(f).get("latest") or {}).get("complete") is True else 0)
except (OSError, ValueError, AttributeError):
    print(0)' "$root/state/housekeeping.json" 2>/dev/null
}
# hk_launch: with ~/.config/noodlebot/housekeeping, one disk.py housekeep run in the background, unless the one this loop
# started last is still in flight (the tick never waits for it). Its stdout goes to a temp file renamed to .out only when it
# exits 0, so a failed or killed run leaves no .out: no status line, its stderr in report.log, and it holds nothing.
# 9>&- as a session's start does: the run does not hold the loop's lock.
hk_launch() {
	[ -e "$HOME/.config/noodlebot/housekeeping" ] && [ -z "$hk_pid" ] || return 0
	hk_n=$((hk_n + 1)); hk_pre=$state/housekeeping-run.$$.$hk_n
	( python3 -I "$here/disk.py" housekeep --state-root "$root/state" </dev/null >"$hk_pre.tmp" 2>>"$state/report.log" &&
		mv -f "$hk_pre.tmp" "$hk_pre.out" || rm -f "$hk_pre.tmp" ) 9>&- &
	hk_pid=$!
}
# hk_reap: a run that has ended is reaped (its process is gone, so the wait does not block) and its output, when it printed one,
# is one status line starting housekeeping: (disk.py's own prefix). A complete run's summary is said each time; an incomplete
# run's waiting line only when it differs from the last one said.
hk_reap() {
	[ -n "$hk_pid" ] && ! kill -0 "$hk_pid" 2>/dev/null || return 0
	wait "$hk_pid" 2>/dev/null; hk_pid=''
	local line; line=$(sed -n '/./{p;q;}' "$hk_pre.out" 2>/dev/null)
	if [ -n "$line" ]; then
		if [ "$(hk_complete)" = 1 ]; then hk_said=''; say "$line"
		elif [ "$line" != "$hk_said" ]; then hk_said=$line; say "$line"; fi
	fi
	rm -f "$hk_pre".*
}
# hk_stop: kill the run in flight (the wrapper and its python, never a session), reap it and clear its files
hk_stop() {
	[ -n "$hk_pid" ] || return 0
	local kids; kids=$(pgrep -P "$hk_pid" 2>/dev/null)
	kill $hk_pid $kids 2>/dev/null; wait "$hk_pid" 2>/dev/null; hk_pid=''
	rm -f "$hk_pre".*
}
trap 'fb_stop; prio_stop; hk_stop' EXIT

while :; do
	requests
	[ -e ~/STOP ] || [ -e ~/STOP-"$rtname" ] && { say "found ~/STOP; loop exits (sessions keep running: ${live[*]:-none})"; exit 0; }
	tick
	[ "${#rels[@]}" = 0 ] || { say "RELEASE for ${rels[*]} dropped: the tick ended before the ready list"; rels=(); }
	fforge=$tick_forge
	report; rc=$?
	[ $rc = 3 ] || { pickup; rc=$?; }   # an answer recorded by either: tick again at once
	tick_forge=''
	if [ $rc = 3 ]; then   # an answer was recorded (by report or pickup): a listing made before it existed is never handed over
		fb_stop; fbcarry=(); rm -rf "$state/feedback-carry"
		publish; continue
	fi
	[ "$fb_ok" = 1 ] && fb_launch "$fforge"; fforge=''
	hk_reap; hk_launch   # the housekeeping run (M06 change 4): a finished one is said, then the next one starts (not waited for)
	publish
	deploy   # after the tick body, so one tick never mixes the old loop with new helpers
	if [ -n "$start_head" ] && [ "$(git -C "$nb" rev-parse -q --verify HEAD 2>/dev/null)" != "$start_head" ] &&
		{ "$here/deploy.sh" --runtime-changed "$nb" "$start_head" 9>&-; [ $? != 1 ]; }; then
		fb_stop; prio_stop; hk_stop; exec bash "$here/loop.sh" "$spec" 9>&-   # 9>&-: the new process takes the lock itself
	fi
	# an end the running pass deferred (it is not older than this tick's fetch marker) is judged by the next tick at once
	if [ "${ends_deferred:-0}" = 1 ]; then ends_deferred=0; else pause; fi
done

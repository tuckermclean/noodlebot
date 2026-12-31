# W17 — explorer-goals

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | W16 | none | M |

**Owns:** in `site/`, the explorer's views and goal (`site/explorer/`, `renderRepo` in `site/views.js`, `site/style.css`) and its tests `site/test/explorer-goals.test.mjs` (new); the views' part of the explorer's paragraph in the README's status-site section.
**Resolves:** #523

## Purpose
After this node the owner can look at all systems, at the work that crosses them, at what has no open prerequisite, or
at one goal and everything still outstanding before it, and the deployed page has been compared with its data.

## Tests
- `site/test/explorer-goals.test.mjs` (new, run by `site/site.test.sh`): a graph with two goals that share no
  unfinished node, a goal with a shared prerequisite reached by two paths and a prerequisite in another system, a finished
  goal, an unknown goal, a graph without `groups`, and reloads and polls through `createApp`.
- Every other `site/test/*.test.mjs`, unchanged.

## Changes
1. **The views.** A control offers `All systems` (the default), `Across systems` and `No open prerequisites`. Across
   systems holds the unfinished nodes with a dep, or a dependant, among the unfinished nodes of another system
   (`Unclassified` counting as one). No open prerequisites holds the unfinished nodes whose deps are all finished. A view
   with nothing says so. *W17-AC-1.*
2. **A goal.** Each node's details have a link that follows it as the goal. The goal view holds the goal and every
   unfinished node it depends on through unfinished nodes, each once, with the number of prerequisites and of systems
   they are in. A finished goal says nothing is outstanding; an unknown one says there is no such node. Two goals never
   share anything but what their deps share. *W17-AC-2.*
3. **One state.** The view or goal is in the URL hash with the history setting, filters, collapsed groups and selection;
   outline, diagram, table and counts show the same set, the diagram laid out for it; a reload or a poll keeps it. The
   history setting does not add finished nodes to a view or a goal. A hash without the new settings parses as
   before. *W17-AC-3.*
4. **The rollout record.** The PR records, from one named public gist revision rendered offline at the node's head: the
   node and edge counts and the diagram's size for the whole history and for unfinished work, and the outstanding nodes
   of two goals, Models & Attempts (W13) and OpenCode Go (S56). After the merge's deploy the deployed page is compared
   with the same revision and the result reported on issue #523; what could not be checked at review is listed in the PR
   as an outstanding check. *W17-AC-4.*

## Gate
- **W17-AC-1** — Across systems and No open prerequisites hold exactly the nodes of change 1, with an empty message when there are none. *Verify:* `site/test/explorer-goals.test.mjs` (by `sh site/site.test.sh`).
- **W17-AC-2** — A goal view holds exactly the goal and its outstanding prerequisites, a shared one once, with the right counts, and finished and unknown goals give their messages. *Verify:* `site/test/explorer-goals.test.mjs`.
- **W17-AC-3** — For each view and a goal, outline, diagram and table hold the same set and counts, after a reload from the hash and after a poll. *Verify:* `site/test/explorer-goals.test.mjs`.
- **W17-AC-4** — The PR holds the record of change 4 with its gist revision, and names each deployment check not yet made, or, if the gist cannot be read, the same record from the fixture and that fact. *Verify:* reviewer inspection of the PR's record.

## Risks
- The gist moves while the page is compared; the record names the revision it used.
- A goal is one node. A subsystem with several ends is followed one node at a time.

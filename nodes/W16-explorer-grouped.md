# W16 — explorer-grouped

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | W14, W15 | W17 | M |

**Owns:** in `site/`, the grouped outline of the repository page, the diagram's system bands and cross-system edges, the node details' blockers, condition and links (`site/explorer/`, `renderRepo` in `site/views.js`, `site/app.js`, `site/style.css`) and its tests `site/test/explorer-groups.test.mjs` (new); the explorer's paragraph in the README's status-site section.
**Resolves:** #523

## Purpose
After this node a repository's page opens on its systems, their subsystems and the unfinished nodes in them, with
counts and status, so a large project can be read from the top down. Each node shows what blocks it, what it unlocks,
what else it waits for, and links to its spec, home issue and PR.

## Tests
- `site/test/explorer-groups.test.mjs` (new, run by `site/site.test.sh`): a graph with two systems, a dependency
  across them, a shared prerequisite, an unlisted node and a spec PR's added node; a node in each unfinished state with
  no unfinished dep; hostile group names; a payload without `groups` and `issue`; reloads and polls through `createApp`.
- Every other `site/test/*.test.mjs`, unchanged.

## Changes
1. **The outline.** Above the diagram, the page lists system → subsystem → node, in the order of `groups`, holding the
   nodes the page shows (W14's set and filters). Each group header gives its name, how many nodes it holds and how many
   are in each state. A group with none is left out. Nodes listed nowhere are under `Unclassified`, last among the
   systems, with its count; nodes a spec PR adds are under `Pending spec changes`. Without `groups` (an older gist, or a
   project with no block) every node is under `Unclassified` and nothing else differs. The page's code names no system,
   subsystem, node or repository. *W16-AC-1.*
2. **Collapsing.** Each system and subsystem header is a control that hides or shows its nodes, in the outline, the
   diagram and the table alike; the header keeps its counts. What is collapsed is in the URL hash, so it survives a
   reload and a poll. The selected node is shown even in a collapsed group. *W16-AC-2.*
3. **Bands and crossings.** With `groups`, the diagram's bands are the systems, in order, in place of the tracks. An
   edge between two systems is marked, and a blocker or unlocked node of another system is named with its system and
   subsystem. *W16-AC-3.*
4. **Drill-down.** A node's details give links to its spec, its home issue and its PR when it has them, and, beside
   W04's `deps` and `unlocks`, its unfinished deps as blockers. *W16-AC-4.*
5. **What it still waits for.** An unfinished node with no unfinished dep says why it is not done, by its state: it
   waits for the owner's answer; for a session to act on an answer; for spec PR `#n`; for its PR's review or merge (with
   `merge_why`); it is held by a failed run; a session is working on it; new work is held by the throttle; its
   prerequisites are finished and the loop's queue, capacity and scope decide when it starts (also saying when the loop
   is stopped or not running); or, `waiting` with nothing named, a condition the published data does not name. No text
   says that such a node will start or can start. *W16-AC-5.*
6. **Keyboard and phone.** Every header control and node link is reached by Tab and worked with Enter, and keeps the
   focus after a redraw. At the site's phone width the outline and details fit the screen, and only the diagram and table
   scroll sideways. *W16-AC-6.*

## Gate
- **W16-AC-1** — The outline holds exactly the shown nodes, each once under its subsystem, `Unclassified` or `Pending spec changes`, with header counts equal to their contents; without `groups` all are `Unclassified`; hostile names are inert text. *Verify:* `site/test/explorer-groups.test.mjs` (by `sh site/site.test.sh`).
- **W16-AC-2** — Collapsing a group removes its nodes from diagram, table and outline, keeps its counts, round-trips through the hash and survives a poll, and a selected node in it is shown. *Verify:* `site/test/explorer-groups.test.mjs`.
- **W16-AC-3** — With `groups` each node is drawn in its system's band, and exactly the edges between systems are marked. *Verify:* `site/test/explorer-groups.test.mjs`.
- **W16-AC-4** — The details link spec, home issue and PR when present, list the unfinished deps as blockers and keep `deps` and `unlocks`, and render without `issue` on an older payload. *Verify:* `site/test/explorer-groups.test.mjs`.
- **W16-AC-5** — Each state of change 5 gives its sentence. *Verify:* `site/test/explorer-groups.test.mjs`.
- **W16-AC-6** — Header controls and node links are links or buttons, and the focused one has the focus after a redraw; the PR shows screenshots at a desktop and a phone width, and records a keyboard walk in a real browser. *Verify:* `site/test/explorer-groups.test.mjs` and reviewer inspection of the PR's record.

## Risks
- The page redraws by replacing its contents; restoring focus covers the controls this node adds and the node links, not
  every element of the page.
- W13 edits the same `site/` files; the one that merges second merges `main` first.
- With the history on, finished nodes no group lists make `Unclassified` long; the initial groups list unfinished work.

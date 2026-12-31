# W14 — explorer-unfinished

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | W04, W06 | W16 | M |

**Owns:** in `site/`, which nodes the repository page draws and lists (`site/explorer/view.js`, `site/explorer/layout.js`, `renderRepo` in `site/views.js`, `site/app.js`, `site/style.css`), its tests `site/test/explorer-unfinished.test.mjs` (new), and the frozen lines of `site/test/` that change 7 names.
**Resolves:** #523

## Purpose
After this node a repository's page shows the work that remains: its diagram and node table leave out merged, imported
and pinned nodes, and the diagram is laid out without them, so it takes no room for finished work. A control and a URL
setting bring the whole history back, and a link to a finished node still opens it.

## Tests
- `site/test/explorer-unfinished.test.mjs` (new, run by `site/site.test.sh`): the repository page rendered from a
  mixed-history graph (a long chain of finished nodes before the unfinished ones, a prerequisite shared by two nodes,
  a finished node in each of the three finished states, an open spec PR that adds a node and changes a finished one),
  an all-finished graph, an empty graph and a payload without the newer keys; through `createApp` for reloads and polls.
- The other `site/test/*.test.mjs`, changed only as change 7 says.

## Changes
1. **Unfinished by default.** A node is finished when its state is `merged`, `imported` or `pinned`. Unless the URL
   says otherwise, the diagram and the node table hold the unfinished nodes and no others, and the diagram's columns,
   bands, size and edges are those of the unfinished nodes alone (a dep on a finished node draws no edge and adds no
   column). The choice is the page's: `renderExplorer` asked without it draws every node. *W14-AC-1.*
2. **The history.** A control on the page, a link like W04's filters, switches between unfinished work and everything;
   beside it are the two counts, unfinished and finished. The choice is in the URL hash (`done=1`), so it survives a
   reload and a poll. With it on, the diagram and table are as W04 draws them. A hash without the new setting parses to
   exactly what `parseViewState` returned before. *W14-AC-2.*
3. **A finished node asked for by name.** With the history off, `?node=<ID>` of a finished node opens its details, and
   that node is in the diagram and the table, marked as finished, placed apart so that no other node moves. The details
   panel lists all of a node's deps and unlocks, finished ones marked, as links. *W14-AC-3.*
4. **One set.** The history setting and the track and state filters apply to the diagram and the table alike, and the
   page says how many of the nodes are shown. The selection highlights the upstream and downstream nodes that are shown;
   a finished node in the middle of such a path does not break it. *W14-AC-4.*
5. **Pending spec changes.** The nodes open spec PRs add are drawn and listed as before. A spec PR's change to or
   removal of a finished node, with the history off, is listed beside the diagram with the PR and a link that opens the
   node. *W14-AC-5.*
6. **Nothing left.** A repository whose nodes are all finished says that no work remains and offers the history; one
   with no nodes says it has none. Neither draws an empty diagram. A poll that leaves the set of shown nodes and their
   graph entries as they were moves no node. *W14-AC-6.*
7. **The frozen lines.** `site/test/` assertions about the repository page that expect every node (W03, W04, W06 tests
   that render it) keep their expected values and are pointed at the history view by adding the setting to their hash or
   view. One expected value changes: `explorer-page.test.mjs`'s "the table is not filtered" becomes the diagram's set.
   No assertion is removed. The PR lists every frozen line changed (file, line at the base, old and new text) for the
   owner's approval. *W14-AC-7.*

## Gate
- **W14-AC-1** — By default the diagram and table hold exactly the unfinished nodes, and the diagram's size and node positions equal those of a graph of the unfinished nodes and their mutual deps alone. *Verify:* `site/test/explorer-unfinished.test.mjs` (by `sh site/site.test.sh`).
- **W14-AC-2** — The control switches between the two sets, shows both counts, and keeps the choice in the hash across a reload and a poll; with `done=1` every node is drawn and listed, and a hash without it parses as at the node's base. *Verify:* `site/test/explorer-unfinished.test.mjs`, `site/test/explorer-url.test.mjs` unchanged.
- **W14-AC-3** — A link to a finished node, with the history off, shows its details and that node in the diagram and table, marked finished, with every other node where it was, and its panel links all deps and unlocks. *Verify:* `site/test/explorer-unfinished.test.mjs`.
- **W14-AC-4** — Under each combination of history setting, track filter, state filter and selection in the test, the diagram's node set equals the table's, and the shown count equals its size. *Verify:* `site/test/explorer-unfinished.test.mjs`.
- **W14-AC-5** — With the history off, a spec PR's added nodes are drawn and listed, and its change to a finished node is listed with the PR's link and a link that opens the node. *Verify:* `site/test/explorer-unfinished.test.mjs`.
- **W14-AC-6** — All-finished, empty and older payloads render their message or view with no error, and a poll that changes only a node's text or running state moves no node. *Verify:* `site/test/explorer-unfinished.test.mjs`.
- **W14-AC-7** — `sh site/site.test.sh` passes, and the diff of the other `site/test/` files holds only the changes of change 7, each listed in the PR. *Verify:* `sh site/site.test.sh` and reviewer inspection of the diff against the PR's list.

## Risks
- W13 edits `site/views.js`, `site/app.js` and `site/style.css` for Models & attempts. Neither node waits for the other;
  the one that merges second merges `main` first.
- A node that finishes leaves the diagram, so the others are laid out again and can move.
- Older links to a repository's page now open on unfinished work; a finished node they name still opens.

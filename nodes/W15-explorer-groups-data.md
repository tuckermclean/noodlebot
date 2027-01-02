# W15 — explorer-groups-data

| Track | Deps | Unlocks | Size |
|---|---|---|---|
| now | W01, W02 | W16 | S |

**Owns:** in `plugin/skills/node/check-regime.py`, the check of `groups`; its test `plugin/skills/node/check-regime-groups.test.sh` (new); in `plugin/skills/triage/SKILL.md`, the sentence that puts a new node into a subsystem; in `scheduler/site.py`'s `build` and `scheduler/site-schema.json`, the `groups` key of a repository file and the `issue` key of a node; `scheduler/site-w15.test.sh` (new); their lines in the `Makefile`'s `TESTS`.
**Resolves:** #523

## Purpose
After this node a project can say which system and subsystem each node belongs to, in one place that spec PRs maintain,
and the status site's data carries it, with each node's home issue, under the same visibility and text rules as the rest.

## Tests
- `plugin/skills/node/check-regime-groups.test.sh` (new): graphs with no `groups`, a valid block and each fault of
  change 1; this repository's own graph; the sentence of change 2.
- `scheduler/site-w15.test.sh` (new): `site.py build` and `publish` with the fake forge over public and private
  repositories whose graphs have a valid, a faulty and no `groups` block and hostile names, and a repository that stops
  being public; nodes with a recorded home issue, a **Resolves:** line only, and neither.

## Changes
1. **The block.** `groups:` in `docs/graph.yaml` is optional: a list of `{system, subsystems: [{name, nodes: [ID, …]}]}`.
   `check-regime.py` reports a problem for a block or entry of another shape, an empty or repeated system name, a
   subsystem name empty or repeated within its system, an ID that is no node of the graph, and an ID listed twice.
   A node listed nowhere is not a problem. A graph without the block is checked as before. *W15-AC-1.*
2. **New nodes.** The triage skill says: "When the graph has `groups`, list each new node in one subsystem." *W15-AC-2.*
3. **Published.** A repository file has `groups`, the block of the graph the loop cached, in its order: names through the
   publisher's text filter and cut to 80 characters, IDs only of published nodes, each in its first subsystem only; a
   faulty entry is left out and the rest published; `[]` without the block. No other key of the graph is published.
   *W15-AC-3.*
4. **The home issue.** Each node has `issue`: the number recorded in `state/<name>/node/<ID>/issue`, else the first
   number on the **Resolves:** line of its spec on `origin/main`, else null. *W15-AC-4.*
5. **Visibility.** Only repositories whose record says public are built, as before, so a repository that stops being
   public has its file, groups and issue numbers included, removed from the gist at the next publish. *W15-AC-5.*

## Gate
- **W15-AC-1** — `check-regime.py` reports each fault of change 1, none for a valid or absent block, and `PROBLEMS 0` on this repository's graph. *Verify:* `sh plugin/skills/node/check-regime-groups.test.sh`.
- **W15-AC-2** — The triage skill holds change 2's sentence. *Verify:* `sh plugin/skills/node/check-regime-groups.test.sh`.
- **W15-AC-3** — The built repository file matches the schema, carries the valid entries of the block filtered and cut, `[]` without one, and no private repository's names. *Verify:* `sh scheduler/site-w15.test.sh` and `sh scheduler/site.test.sh`.
- **W15-AC-4** — `issue` is the recorded home issue, else the first Resolves number, else null, and an unreadable or non-numeric record gives the next source. *Verify:* `sh scheduler/site-w15.test.sh`.
- **W15-AC-5** — A fake publish sequence through loss of visibility removes the repository's file from the gist. *Verify:* `sh scheduler/site-w15.test.sh`.

## Risks
- A group name is free text in a public repository's graph; the filter removes token-shaped strings and local paths, not
  every secret a person could type.
- The block is one region of `docs/graph.yaml`, so two spec PRs that add nodes to the same subsystem conflict and need
  the update run to keep both.

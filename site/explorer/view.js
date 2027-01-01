// The explorer's view (W04): a repository file's nodes as plain SVG strings, a legend, filter links and a details panel.
// Pure: strings out, no DOM, no clock. Every text from the data goes through escapeHtml; links are built from the
// repository name and numbers, never taken from the data as they are.
import { escapeHtml } from '../views.js';
import { layout } from './layout.js';
import { upstream, downstream, readyNext, longestChain, ghosts, DONE } from './graph.js';

const e = escapeHtml;
const BOX_W = 160;
const BOX_H = 44;
const COL_W = 200;
const ROW_H = 64;
const PAD = 16;

// A state's one colour is the custom property --state-<state> of style.css (any other state: --state-other).
const STATES = ['merged', 'imported', 'pinned', 'running', 'failed', 'question', 'answered', 'waiting-pr', 'pr-open', 'ready', 'held', 'waiting'];
export const stateVar = (state) => `var(--state-${STATES.includes(state) ? state : 'other'})`;
const colour = stateVar;

const ghUrl = (repo, kind, n) => `https://github.com/${repo}/${kind}/${n}`;
const num = (n) => Number(n) || 0;

// ---- the URL state: #/repo/<owner>/<name>?node=<ID>&track=<list>&state=<list>&done=1 (done=1: the finished nodes shown).
// node=<ID>@<PR> names the added node of that PR, for an ID that two or more open spec PRs add (see named).
export function buildHash(repo, view = {}) {
  const q = [];
  if (view.node) q.push(`node=${encodeURIComponent(view.node)}`);
  if (view.tracks) q.push(`track=${view.tracks.map(encodeURIComponent).join(',')}`);
  if (view.states) q.push(`state=${view.states.map(encodeURIComponent).join(',')}`);
  if (view.done) q.push('done=1');
  return `#/repo/${repo}${q.length ? `?${q.join('&')}` : ''}`;
}

const decode = (s) => { try { return decodeURIComponent(s); } catch { return s; } };

export function parseViewState(hash) {
  const out = { node: null, tracks: null, states: null };
  const h = String(hash || '').replace(/^#/, '');
  const i = h.indexOf('?');
  if (!/^\/repo\//.test(i < 0 ? h : h.slice(0, i)) || i < 0) return out;
  for (const part of h.slice(i + 1).split('&')) {
    const j = part.indexOf('=');
    if (j < 0) continue;
    const k = part.slice(0, j), v = part.slice(j + 1);
    const list = () => (v === '' ? [] : v.split(',').map(decode));
    if (k === 'node') out.node = v === '' ? null : decode(v);
    else if (k === 'track') out.tracks = list();
    else if (k === 'state') out.states = list();
    else if (k === 'done' && v === '1') out.done = true;
  }
  return out;
}

// The ID a node value names and the PR of its ID@PR qualifier (null when it has none).
const named = (value) => {
  const m = /^(.+)@(\d+)$/.exec(value);
  return m ? { id: m[1], pr: m[2] } : { id: value, pr: null };
};

// The graph node a node value selects, or null: the ID itself, else the ID of its ID@PR (a proposal since merged).
export function selectedNode(nodes, value) {
  if (!value) return null;
  const has = (id) => nodes.some((n) => n.id === id);
  if (has(value)) return value;
  const { id } = named(value);
  return has(id) ? id : null;
}

// ---- the pieces
const issueNo = (n) => { const m = /\/issues\/(\d+)$/.exec(n.url || ''); return m ? m[1] : null; };

function legend(nodes) {
  const present = [...new Set(nodes.map((n) => n.state))].sort();
  const items = present.map((s) => `<span data-legend="${e(s)}" data-color="${colour(s)}">` +
    `<span class="swatch" style="background:${colour(s)}"></span> ${e(s)}</span>`);
  return `<p class="legend">${items.join(' ')} <span class="legend-note">ready next: ringed dot; heavy outline: longest remaining chain; dashed: spec PR</span></p>`;
}

// links that toggle one track or state in the hash (the lists hold what is SHOWN; everything shown = no filter)
function filters(repo, nodes, view) {
  const toggles = (label, all, key, cur) => {
    const links = all.map((v) => {
      const on = cur ? cur.includes(v) : true;
      const next = all.filter((x) => (x === v ? !on : cur ? cur.includes(x) : true));
      const href = buildHash(repo, { ...view, [key]: next.length === all.length ? null : next });
      return `<a data-filter="${e(v)}" data-on="${on}" href="${e(href)}">${on ? '[x]' : '[ ]'} ${e(v)}</a>`;
    });
    return `<span data-filters="${label}">${label}: ${links.join(' ')}</span>`;
  };
  const tracks = [...new Set(nodes.map((n) => n.track))];
  const states = [...new Set(nodes.map((n) => n.state))].sort();
  return `<p class="filters">${toggles('track', tracks, 'tracks', view.tracks)} ${toggles('state', states, 'states', view.states)}</p>`;
}

// fin (the history off only): the ids that are finished; their links are marked, as "(finished)" after the link
function panel(repo, r, n, view, tags = [], fin = null) {
  const sel = (id) => {
    const done = !!fin && fin(id);
    return `<a${done ? ' data-finished="true"' : ''} href="${e(buildHash(repo, { ...view, node: id }))}">${e(id)}</a>${done ? ' (finished)' : ''}`;
  };
  const det = [];
  if (n.text) det.push(e(n.text));
  if ((n.waiting_for || []).length) det.push(`waiting for ${n.waiting_for.map(e).join(', ')}`);
  if (n.mergeable) det.push(e(n.mergeable));
  const crit = (n.criteria || []).map((c) => `<li>${e(c.id)} ${e(c.text)}</li>`).join('');
  const issue = issueNo(n);
  const field = (name, html) => `<p>${name}: <span data-field="${name}">${html}</span></p>`;
  return `<aside data-panel="${e(n.id)}"><h2>${e(n.id)} ${e(n.name)}</h2>` +
    field('summary', e(n.summary)) + (n.size ? field('size', e(n.size)) : '') + field('track', e(n.track)) +
    field('state', `${e(n.state)}${det.length ? ` (${det.join('; ')})` : ''}`) + field('starts', e(n.starts)) +
    `<div>criteria: <ul data-field="criteria">${crit}</ul></div>` +
    field('deps', (n.deps || []).map(sel).join(', ')) + field('unlocks', (n.unlocks || []).map(sel).join(', ')) +
    (n.pr ? field('pr', `<a href="${e(ghUrl(repo, 'pull', num(n.pr)))}">#${num(n.pr)}</a>`) : '') +
    ((n.state === 'question' || n.state === 'answered') && n.text ? field('question', e(n.text)) : '') +
    (issue ? field('issue', `<a href="${e(ghUrl(repo, 'issues', issue))}">#${e(issue)}</a>`) : '') +
    field('spec', `<a href="${e(`https://github.com/${repo}/blob/main/nodes/${n.id}-${n.name}.md`)}">${e(`${n.id}-${n.name}.md`)}</a>`) +
    tags.map((t) => `<p data-ghost-note="${e(t.kind)}">PR <a href="${e(ghUrl(repo, 'pull', num(t.pr)))}">#${num(t.pr)}</a> ${t.kind === 'changed' ? `changes it: ${Object.keys(t.fields || {}).map(e).join(', ')}` : e(t.kind)}</p>`).join('') +
    '</aside>';
}

// a node passes the filters: its track is listed and, when it has a state (a spec PR's ghost has none), its state is
const passes = (view, track, state) => (!view.tracks || view.tracks.includes(track)) &&
  (state === null || !view.states || view.states.includes(state));

// The graph nodes the diagram and the table both draw (one set, so that they agree): the track and state filters and,
// with the history off (view.unfinished), the unfinished nodes and the selected node when it is finished.
export function shownIds(r, view = {}) {
  const sel = selectedNode(r.nodes || [], view.node);
  return new Set((r.nodes || []).filter((n) => passes(view, n.track, n.state) &&
    (view.unfinished !== true || !DONE.includes(n.state) || n.id === sel)).map((n) => n.id));
}

// view.unfinished: undefined draws every node with no history control (the explorer alone); true (the page's default)
// draws the unfinished nodes and, when done, every node with the control.
export function renderExplorer(r, view = {}, changed = new Set()) {
  const repo = r.repo;
  const nodes = r.nodes || [];
  const page = view.unfinished !== undefined; // the history control, its counts and the shown line
  const unfinished = view.unfinished === true; // the history off: the finished nodes are left out
  const root = (inner) => `<section data-explorer="${e(repo)}">${inner}</section>`;
  const head = (inner) => `<div class="explorer-head">${inner}</div>`;
  const by = new Map(nodes.map((n) => [n.id, n]));
  const finished = new Set(nodes.filter((n) => DONE.includes(n.state)).map((n) => n.id));
  const shown = shownIds(r, view);
  const visible = nodes.filter((n) => shown.has(n.id));

  const gs = ghosts(r.spec_prs || []);
  const tagsOf = new Map(); // id -> the changed and removed ghosts of a node
  for (const g of gs) if (g.kind !== 'added' && by.has(g.id)) tagsOf.set(g.id, [...(tagsOf.get(g.id) || []), g]);
  const added = gs.filter((g) => g.kind === 'added' && !by.has(g.id) && passes(view, g.track, null));
  const addedAs = (id) => gs.filter((g) => g.kind === 'added' && g.id === id); // the proposals of an ID, one per open spec PR
  const nodeValue = (g) => (addedAs(g.id).length > 1 ? `${g.id}@${num(g.pr)}` : g.id); // an ID two PRs add is named by its PR

  const sel = selectedNode(nodes, view.node);
  const want = view.node && !sel ? named(view.node) : null;
  const ghostCandidates = want ? addedAs(want.id) : [];
  // the proposal its PR names while that PR still adds the ID, else the ID's first proposal (a plain ID, or a PR since gone)
  const ghostSel = ghostCandidates.find((g) => String(g.pr) === want.pr) || ghostCandidates[0] || null;
  const note = view.node && !sel && !ghostSel ? `<p data-note="no-node">No node ${e(want.id)} in ${e(repo)}'s published graph yet</p>` : '';

  const historyLine = !page ? '' :
    `<p class="history">history: <a data-history="${unfinished ? 'off' : 'on'}" href="${e(buildHash(repo, { ...view, done: unfinished }))}">` +
    `${unfinished ? '[ ]' : '[x]'} finished work</a> <span data-count="unfinished">${nodes.length - finished.size} unfinished</span> ` +
    `<span data-count="finished">${finished.size} finished</span></p>` +
    `<p data-shown="${shown.size}">${shown.size} of ${nodes.length} nodes shown</p>`;
  // the changes to finished nodes, listed beside the diagram while the history is off
  const changes = unfinished ? gs.filter((g) => g.kind !== 'added' && finished.has(g.id)) : [];
  const changesList = !changes.length ? '' : `<ul data-finished-changes>${changes.map((g) =>
    `<li data-ref="${e(g.id)}" data-pr="${num(g.pr)}">PR <a href="${e(ghUrl(repo, 'pull', num(g.pr)))}">#${num(g.pr)}</a> ` +
    `${g.kind === 'changed' ? `changes ${Object.keys(g.fields || {}).map(e).join(', ')}` : 'removes it'} ` +
    `<a data-select="${e(g.id)}" href="${e(buildHash(repo, { ...view, node: g.id }))}">${e(g.id)}</a></li>`).join('')}</ul>`;
  const addedList = !added.length ? '' : `<ul data-added-nodes>${added.map((g) =>
    `<li data-ref="${e(g.id)}" data-pr="${num(g.pr)}">PR <a href="${e(ghUrl(repo, 'pull', num(g.pr)))}">#${num(g.pr)}</a> adds ` +
    `<a data-select="${e(g.id)}" data-pr="${num(g.pr)}" href="${e(buildHash(repo, { ...view, node: nodeValue(g) }))}">${e(g.id)}</a></li>`).join('')}</ul>`;

  // the details panel of the selected node (a finished one with the history off: its links marked), or of a spec PR's
  // added node named by ?node=. Drawn with or without the diagram, so a selection keeps its panel whatever the filters do.
  const ghostPanel = (g) => `<aside data-panel="${e(g.id)}" data-pr="${num(g.pr)}"><h2>${e(g.id)} ${e(g.name)}</h2>` +
    `<p data-field="summary">${e(g.summary)}</p><p data-field="track">${e(g.track)}</p>` +
    `<p data-ghost-note="added">PR <a href="${e(ghUrl(repo, 'pull', num(g.pr)))}">#${num(g.pr)}</a> ${e('adds it')}</p></aside>`;
  const fin = unfinished ? (id) => finished.has(id) : null;
  const det = sel ? panel(repo, r, by.get(sel), view, tagsOf.get(sel) || [], fin) : (ghostSel ? ghostPanel(ghostSel) : '');

  // Validate the repository graph before track, state or history filters can hide a bad node or dependency.
  const fullLayout = layout(nodes);
  if (fullLayout.error) return root(head(`${historyLine}<p data-error="true">${e(fullLayout.error)}</p>`));

  // nothing to draw (no ghost box either): no node at all, or every node finished and excluded by the filters
  const allFinished = nodes.length > 0 && nodes.every((n) => finished.has(n.id));
  // a repository with no nodes says so, with or without its added nodes' list and drawing (the repository page only)
  const noNodes = page && !nodes.length ? `<p class="note" data-note="no-nodes">${e(repo)} has no nodes yet.</p>` : '';
  if (page && !visible.length && !added.length && (!nodes.length || allFinished)) {
    const msg = nodes.length ? `<p class="note" data-note="all-finished">No work remains in ${e(repo)}: every node is finished.</p>` : noNodes;
    const filterLinks = nodes.length ? filters(repo, nodes, view) : ''; // a repository with no nodes has nothing to filter
    return note + root(`${head(`${historyLine}${filterLinks}${msg}${changesList}${addedList}`)}${det}`);
  }

  // The page lays out its shown graph only, so hidden tracks and states cannot shift visible nodes or add columns.
  // The standalone explorer keeps its original full-graph layout, even when its drawing has filters.
  const layoutNodes = page ? visible.filter((n) => !(unfinished && finished.has(n.id))) : nodes;
  const layoutIds = new Set(layoutNodes.map((n) => n.id));
  const laid = page ? layoutNodes.map((n) => ({ ...n, deps: n.deps.filter((d) => !by.has(d) || layoutIds.has(d)) })) : layoutNodes;
  const L = page ? layout(laid) : fullLayout;
  if (L.error) return root(head(`${historyLine}<p data-error="true">${e(L.error)}</p>`));

  const pos = L.positions;
  const apart = unfinished && sel && shown.has(sel) && !pos[sel] ? by.get(sel) : null; // a finished node asked for by name
  let lit = null;
  if (sel) lit = new Set([sel, ...upstream(nodes, sel), ...downstream(nodes, sel)]); // on the whole graph
  const inLit = (id) => (lit ? lit.has(id) : false);
  const hl = (on) => (sel ? ` data-highlight="${on}"` : '');

  const chain = longestChain(nodes);
  const chainSet = new Set(chain);
  const chainEdge = new Set(chain.slice(1).map((id, i) => `${chain[i]}>${id}`));
  const ready = new Set(readyNext(nodes));

  const bottom = L.bands.length ? L.bands[L.bands.length - 1].y + L.bands[L.bands.length - 1].height : 0;
  const ghostPos = new Map();
  added.forEach((g, i) => {
    const c = Math.max(0, ...(g.deps || []).filter((d) => shown.has(d) && pos[d]).map((d) => pos[d].col + 1));
    ghostPos.set(g, { x: c * COL_W, y: bottom + PAD + i * ROW_H });
  });
  const ncol = Math.max(0, ...Object.values(pos).map((p) => p.col + 1), ...[...ghostPos.values()].map((p) => p.x / COL_W + 1));
  const W = Math.max(1, ncol) * COL_W;
  const H = bottom + (added.length ? PAD + added.length * ROW_H : 0);
  const apartY = H + PAD; // the apart node goes below the bands and the ghost boxes, so no other node moves
  const at = (id) => (apart && id === apart.id ? { x: 0, y: apartY } : pos[id]);
  const drawnH = apart ? apartY + ROW_H : H;

  const prTag = (repoName, g, i) => {
    const what = g.kind === 'changed' ? `: ${Object.keys(g.fields || {}).map(e).join(', ')}` : '';
    return `<a href="${e(ghUrl(repoName, 'pull', num(g.pr)))}"><text class="pr-tag" x="6" y="${30 + i * 10}">#${num(g.pr)}${what}</text></a>`;
  };

  const edges = [];
  for (const n of visible) {
    if (!pos[n.id]) continue; // the apart node has no edges
    for (const d of n.deps) {
      if (!shown.has(d) || !pos[d]) continue;
      const a = pos[d], b = pos[n.id];
      const x1 = a.x + BOX_W, y1 = a.y + BOX_H / 2, x2 = b.x, y2 = b.y + BOX_H / 2, mx = (x1 + x2) / 2;
      const id = `${d}>${n.id}`;
      const heavy = chainEdge.has(id);
      edges.push(`<path class="edge" data-edge="${e(id)}"${heavy ? ' data-chain="true"' : ''}${hl(inLit(d) && inLit(n.id))} fill="none" stroke-width="${heavy ? 4 : 1.5}" d="M${x1},${y1} C${mx},${y1} ${mx},${y2} ${x2},${y2}"/>`);
    }
  }
  for (const g of added) {
    const b = ghostPos.get(g);
    for (const d of g.deps || []) {
      if (!shown.has(d) || !pos[d]) continue;
      const a = pos[d];
      const x1 = a.x + BOX_W, y1 = a.y + BOX_H / 2, x2 = b.x, y2 = b.y + BOX_H / 2, mx = (x1 + x2) / 2;
      edges.push(`<path class="edge" data-edge="${e(`${d}>${g.id}`)}" data-ghost="added" data-pr="${num(g.pr)}"${hl(false)} fill="none" stroke-width="1.5" stroke-dasharray="6 4" d="M${x1},${y1} C${mx},${y1} ${mx},${y2} ${x2},${y2}"/>`);
    }
  }

  const boxes = visible.map((n) => {
    const p = at(n.id);
    const tags = tagsOf.get(n.id) || [];
    const first = tags[0];
    const attrs = first ? ` data-ghost="${first.kind}" data-pr="${num(first.pr)}"` +
      (first.kind === 'changed' ? ` data-changed="${e(Object.keys(first.fields).join(','))}"` : '') : '';
    const struck = tags.some((t) => t.kind === 'removed');
    const heavy = chainSet.has(n.id);
    const href = buildHash(repo, { ...view, node: n.id });
    const dash = tags.some((t) => t.kind === 'changed') ? ' stroke-dasharray="3 3"' : '';
    const rect = `<rect class="box" width="${BOX_W}" height="${BOX_H}" rx="6" fill="${colour(n.state)}" style="fill:${colour(n.state)}" stroke-width="${heavy ? 4 : 1}"${dash}/>` +
      (n.id === sel ? `<rect class="outline" data-outline="selected" width="${BOX_W}" height="${BOX_H}" rx="6" fill="none" stroke-width="3" pointer-events="none"/>` : '');
    const mark = ready.has(n.id) ? `<circle class="ready-dot" data-mark="ready-next" cx="${BOX_W - 10}" cy="10" r="5" stroke-width="2"/>` : '';
    const label = `<a data-select="${e(n.id)}" href="${e(href)}">${rect}<text x="6" y="18"${struck ? ' text-decoration="line-through"' : ''}>${e(n.id)} ${e(n.name)}</text>${mark}</a>`;
    const tagText = tags.map((t, i) => prTag(repo, t, i)).join('');
    const isApart = apart !== null && n.id === apart.id;
    return `<g data-node="${e(n.id)}" data-state="${e(n.state)}"${isApart ? ' data-finished="true"' : ''} data-x="${p.x}" data-y="${p.y}" data-selected="${n.id === sel}"` +
      `${changed.has(n.id) ? ' data-new="true"' : ''}${heavy ? ' data-chain="true"' : ''}${attrs}${hl(inLit(n.id))} transform="translate(${p.x},${p.y})">` +
      `${label}${tagText}${isApart ? `<text class="finished-note" x="6" y="${BOX_H + 13}">finished</text>` : ''}</g>`;
  });
  for (const g of added) {
    const p = ghostPos.get(g);
    const selected = !!ghostSel && g.id === ghostSel.id && String(g.pr) === String(ghostSel.pr);
    boxes.push(`<g data-node="${e(g.id)}" data-ghost="added" data-pr="${num(g.pr)}" data-x="${p.x}" data-y="${p.y}"${hl(false)} data-selected="${selected}" transform="translate(${p.x},${p.y})">` +
      `<rect class="box ghost" width="${BOX_W}" height="${BOX_H}" rx="6" stroke-width="1" stroke-dasharray="6 4"/>` +
      (selected ? `<rect class="outline" data-outline="selected" width="${BOX_W}" height="${BOX_H}" rx="6" fill="none" stroke-width="3" pointer-events="none"/>` : '') +
      `<text x="6" y="18">${e(g.id)} ${e(g.name)}</text>${prTag(repo, g, 0)}</g>`);
  }

  const bands = L.bands.map((b) => `<text class="band-label" x="2" y="${b.y + 10}">${e(b.track)}</text>`).join('');
  const svg = `<div class="explorer-scroll"><svg viewBox="0 0 ${W} ${Math.max(drawnH, 1)}" width="${W}" height="${Math.max(drawnH, 1)}" role="img" aria-label="node graph">${bands}${edges.join('')}${boxes.join('')}</svg></div>`;
  return note + root(`${head(`${historyLine}${filters(repo, nodes, view)}${noNodes}${legend(nodes)}${changesList}${addedList}`)}${svg}${det}`);
}

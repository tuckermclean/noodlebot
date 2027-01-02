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
const UNCLASSIFIED = 'Unclassified';
const PENDING = 'Pending spec changes';
const systemKey = (name, occurrence) => `system:${JSON.stringify([name, occurrence])}`;
const subsystemKey = (system, name, occurrence) => `subsystem:${JSON.stringify([system, name, occurrence])}`;
const pendingKey = 'pending-spec-changes';
const OTHER_GROUP = { system: UNCLASSIFIED, subsystem: null, systemKey: 'unclassified', subsystemKey: null };
export const focusKey = (...parts) => encodeURIComponent(JSON.stringify(parts));
const focusAttr = (...parts) => `data-focus-key="${e(focusKey(...parts))}"`;

// ---- the URL state: #/repo/<owner>/<name>?node=<ID>&track=<list>&state=<list>&done=1 (done=1: the finished nodes shown),
// collapsed=<list>, show=across|open (a view; All systems when absent) and goal=<ID> (a followed goal, which wins over show).
// node=<ID>@<PR> names the added node of that PR, for an ID that two or more open spec PRs add (see named).
export function buildHash(repo, view = {}) {
  const q = [];
  if (view.node) q.push(`node=${encodeURIComponent(view.node)}`);
  if (view.tracks) q.push(`track=${view.tracks.map(encodeURIComponent).join(',')}`);
  if (view.states) q.push(`state=${view.states.map(encodeURIComponent).join(',')}`);
  if (view.done) q.push('done=1');
  if (view.collapsed?.length) q.push(`collapsed=${view.collapsed.map(encodeURIComponent).join(',')}`);
  if (view.show) q.push(`show=${encodeURIComponent(view.show)}`);
  if (view.goal) q.push(`goal=${encodeURIComponent(view.goal)}`);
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
    else if (k === 'collapsed') out.collapsed = list();
    else if (k === 'show' && (v === 'across' || v === 'open')) out.show = v;
    else if (k === 'goal' && v !== '') out.goal = decode(v);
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
const issueNo = (n) => {
  if (Number.isInteger(n.issue) && n.issue > 0) return String(n.issue);
  if (typeof n.issue === 'string' && /^\d+$/.test(n.issue)) return n.issue;
  const m = /\/issues\/(\d+)$/.exec(n.url || '');
  return m ? m[1] : null;
};
const urlIssueNo = (n) => /\/issues\/(\d+)$/.exec(n.url || '')?.[1] || null;

function groupIndex(r) {
  const nodes = r.nodes || [];
  const nodeIds = new Set(nodes.map((n) => n.id));
  const byId = new Map();
  const systems = [];
  const grouped = Array.isArray(r.groups) && r.groups.length > 0;
  if (!grouped) return { byId, systems, grouped };
  if (grouped) {
    const systemOccurrences = new Map();
    for (const source of r.groups) {
      if (!source || typeof source.system !== 'string') continue;
      const systemOccurrence = systemOccurrences.get(source.system) || 0;
      systemOccurrences.set(source.system, systemOccurrence + 1);
      const system = { name: source.system, key: systemKey(source.system, systemOccurrence), subsystems: [] };
      systems.push(system);
      const subsystemOccurrences = new Map();
      for (const sourceSub of Array.isArray(source.subsystems) ? source.subsystems : []) {
        if (!sourceSub || typeof sourceSub.name !== 'string') continue;
        const subsystemOccurrence = subsystemOccurrences.get(sourceSub.name) || 0;
        subsystemOccurrences.set(sourceSub.name, subsystemOccurrence + 1);
        const sub = { name: sourceSub.name, key: subsystemKey(system.key, sourceSub.name, subsystemOccurrence), nodes: [] };
        system.subsystems.push(sub);
        for (const id of Array.isArray(sourceSub.nodes) ? sourceSub.nodes : []) {
          if (!nodeIds.has(id) || byId.has(id)) continue;
          byId.set(id, { system: source.system, subsystem: sourceSub.name, systemKey: system.key, subsystemKey: sub.key });
          sub.nodes.push(id);
        }
      }
    }
  }
  return { byId, systems, grouped };
}

const groupFor = (index, id) => index.byId.get(id) || OTHER_GROUP;

function systemOrder(index, ids) {
  const out = [];
  for (const system of index.systems) {
    if (system.subsystems.some((sub) => sub.nodes.some((id) => ids.has(id)))) out.push(system);
  }
  if ([...ids].some((id) => groupFor(index, id).systemKey === OTHER_GROUP.systemKey)) out.push({ key: OTHER_GROUP.systemKey, name: UNCLASSIFIED });
  return out;
}

function remainingCondition(r, n, blockers) {
  if (DONE.includes(n.state) || blockers.length) return null;
  if (n.state === 'question') return 'It waits for the owner to answer.';
  if (n.state === 'answered') return 'It waits for a session to act on the answer.';
  if (n.state === 'waiting-pr') return n.pr ? `It waits for spec PR #${num(n.pr)}.` : 'It waits for a spec PR.';
  if (n.state === 'pr-open') {
    const reason = n.merge_why ? `: ${n.merge_why}` : '';
    if (n.merge_ready === true) return `Its PR awaits merge${reason}.`;
    return `Its PR awaits review or merge${reason}.`;
  }
  if (n.state === 'failed') return 'It is held by a failed run.';
  if (n.state === 'running') return 'A session is working on it.';
  if (n.state === 'held') return 'New work is held by the throttle.';
  if (n.state === 'ready') {
    let sentence = 'Its prerequisites are finished; the loop queue, capacity, and scope determine whether or when it starts.';
    if (r.stop) sentence += ' The loop is stopped because STOP is set.';
    else if (r.running === false) sentence += ' The loop is not running.';
    return sentence;
  }
  if (n.state === 'waiting') return 'The published data does not name the condition it is waiting for.';
  return 'The published data does not name why this node is unfinished.';
}

function legend(nodes) {
  const present = [...new Set(nodes.map((n) => n.state))].sort();
  const items = present.map((s) => `<span data-legend="${e(s)}" data-color="${colour(s)}">` +
    `<span class="swatch" style="background:${colour(s)}"></span> ${e(s)}</span>`);
  return `<p class="legend">${items.join(' ')} <span class="legend-note">ready next: ringed dot; heavy outline: longest remaining chain; dotted: system crossing; dashed: spec PR</span></p>`;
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
  const index = groupIndex(r);
  const by = new Map((r.nodes || []).map((x) => [x.id, x]));
  const blockers = (n.deps || []).filter((id) => by.has(id) && !DONE.includes(by.get(id).state));
  const sel = (id, fieldName) => {
    const done = !!fin && fin(id);
    const target = by.get(id);
    const here = groupFor(index, n.id), there = groupFor(index, id);
    const where = target && here.systemKey !== there.systemKey ? ` <span class="group-context">(${e(there.system)}${there.subsystem ? ` / ${e(there.subsystem)}` : ''})</span>` : '';
    return `<a ${focusAttr('details', fieldName, id)}${done ? ' data-finished="true"' : ''} href="${e(buildHash(repo, { ...view, node: id }))}">${e(id)}</a>${where}${done ? ' (finished)' : ''}`;
  };
  const det = [];
  if (n.text) det.push(e(n.text));
  if ((n.waiting_for || []).length) det.push(`waiting for ${n.waiting_for.map(e).join(', ')}`);
  if (n.mergeable) det.push(e(n.mergeable));
  const crit = (n.criteria || []).map((c) => `<li>${e(c.id)} ${e(c.text)}</li>`).join('');
  const issue = issueNo(n);
  const questionIssue = ['question', 'answered'].includes(n.state) ? urlIssueNo(n) : null;
  const field = (name, html) => `<p>${name}: <span data-field="${name}">${html}</span></p>`;
  const condition = remainingCondition(r, n, blockers);
  // following the node as the goal (W17, the repository page only): the node and the other settings stay, the view is the goal's
  const follow = view.unfinished === undefined ? '' :
    `<p><a ${focusAttr('details', 'follow', n.id)} data-follow="${e(n.id)}" href="${e(buildHash(repo, { ...view, node: n.id, goal: n.id, show: null }))}">Follow as goal</a></p>`;
  return `<aside data-panel="${e(n.id)}"><h2 data-panel-heading="${e(n.id)}" ${focusAttr('panel-heading', n.id)} tabindex="-1">${e(n.id)} ${e(n.name)}</h2>` +
    field('summary', e(n.summary)) + (n.size ? field('size', e(n.size)) : '') + field('track', e(n.track)) +
    field('state', `${e(n.state)}${det.length ? ` (${det.join('; ')})` : ''}`) + field('starts', e(n.starts)) +
    `<div>criteria: <ul data-field="criteria">${crit}</ul></div>` +
    field('deps', (n.deps || []).map((id) => sel(id, 'deps')).join(', ')) +
    field('blockers', blockers.map((id) => sel(id, 'blockers')).join(', ')) +
    field('unlocks', (n.unlocks || []).map((id) => sel(id, 'unlocks')).join(', ')) +
    (condition ? field('condition', e(condition)) : '') +
    (n.pr ? field('pr', `<a ${focusAttr('details', 'pr', n.pr)} href="${e(ghUrl(repo, 'pull', num(n.pr)))}">#${num(n.pr)}</a>`) : '') +
    ((n.state === 'question' || n.state === 'answered') && n.text ? field('question', e(n.text)) : '') +
    (issue ? field('issue', `<a ${focusAttr('details', 'issue', issue)} href="${e(ghUrl(repo, 'issues', issue))}">#${e(issue)}</a>`) : '') +
    (questionIssue && questionIssue !== issue ? field('question issue', `<a ${focusAttr('details', 'question-issue', questionIssue)} href="${e(ghUrl(repo, 'issues', questionIssue))}">#${e(questionIssue)}</a>`) : '') +
    (n.has_spec === false ? '' : field('spec', `<a ${focusAttr('details', 'spec', n.id)} href="${e(`https://github.com/${repo}/blob/main/nodes/${n.id}-${n.name}.md`)}">${e(`${n.id}-${n.name}.md`)}</a>`)) +
    follow + tags.map((t) => `<p data-ghost-note="${e(t.kind)}">PR <a ${focusAttr('details', 'tag-pr', t.pr)} href="${e(ghUrl(repo, 'pull', num(t.pr)))}">#${num(t.pr)}</a> ${t.kind === 'changed' ? `changes it: ${Object.keys(t.fields || {}).map(e).join(', ')}` : e(t.kind)}</p>`).join('') +
    '</aside>';
}

// a node passes the filters: its track is listed and, when it has a state (a spec PR's ghost has none), its state is
const passes = (view, track, state) => (!view.tracks || view.tracks.includes(track)) &&
  (state === null || !view.states || view.states.includes(state));

// ---- a view or a goal (W17). Its set: the graph's unfinished nodes it holds, or null for All systems. A goal wins over a
// view: it holds the goal and the unfinished nodes it depends on through unfinished nodes (a finished or unknown goal
// holds none). Across systems: the unfinished nodes with a dep or a dependant among the unfinished nodes of another
// system (systems as W16 keys them). No open prerequisites: the unfinished nodes with no unfinished dep.
const VIEWS = [['all', 'All systems'], ['across', 'Across systems'], ['open', 'No open prerequisites']];
const EMPTY_VIEW = {
  across: 'No unfinished node has a prerequisite or a dependant in another system.',
  open: 'No unfinished node has only finished prerequisites.',
};
export function viewSet(r, view = {}) {
  const nodes = r.nodes || [];
  const by = new Map(nodes.map((n) => [n.id, n]));
  const open = new Set(nodes.filter((n) => !DONE.includes(n.state)).map((n) => n.id));
  const out = new Set();
  if (view.goal) {
    if (open.has(view.goal)) out.add(view.goal);
    const stack = [...out];
    while (stack.length) {
      for (const d of by.get(stack.pop()).deps || []) {
        if (open.has(d) && !out.has(d)) { out.add(d); stack.push(d); }
      }
    }
    return out;
  }
  if (view.show !== 'across' && view.show !== 'open') return null;
  if (view.show === 'open') {
    for (const id of open) if (!(by.get(id).deps || []).some((d) => open.has(d))) out.add(id);
    return out;
  }
  const index = groupIndex(r);
  for (const id of open) {
    for (const d of by.get(id).deps || []) {
      if (open.has(d) && groupFor(index, d).systemKey !== groupFor(index, id).systemKey) { out.add(id); out.add(d); }
    }
  }
  return out;
}

// a followed goal's summary: its outstanding prerequisites (its set but the goal) and the systems they are in, counted
// over the goal's set, so the filters and the collapsed groups do not change them
function goalSummary(index, goal, set) {
  const pre = [...set].filter((id) => id !== goal.id);
  const systems = new Set(pre.map((id) => groupFor(index, id).systemKey)).size;
  const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;
  return `<p class="goal" data-goal="${e(goal.id)}">Goal ${e(goal.id)} ${e(goal.name)}: ` +
    `<span data-count="prerequisites">${plural(pre.length, 'prerequisite')}</span> outstanding, in ` +
    `<span data-count="systems">${plural(systems, 'system')}</span>.</p>`;
}

// The graph nodes the diagram and the table both draw (one set, so that they agree): the view's or goal's set, the track
// and state filters and, with the history off (view.unfinished), the unfinished nodes and the selected node when it is finished.
export function shownIds(r, view = {}) {
  const sel = selectedNode(r.nodes || [], view.node);
  const collapsed = new Set(view.collapsed || []);
  const index = collapsed.size ? groupIndex(r) : null;
  const set = viewSet(r, view);
  return new Set((r.nodes || []).filter((n) => (!set || set.has(n.id)) && passes(view, n.track, n.state) &&
    (view.unfinished !== true || !DONE.includes(n.state) || n.id === sel) &&
    (!collapsed.size || n.id === sel || (!collapsed.has(groupFor(index, n.id).systemKey) &&
      !collapsed.has(groupFor(index, n.id).subsystemKey)))).map((n) => n.id));
}

function outline(repo, r, view, baseShown, shown, baseAdded, ghostSel, index, nodeValue) {
  const collapsed = new Set(view.collapsed || []);
  const states = [...new Set((r.nodes || []).map((n) => n.state))];
  const by = new Map((r.nodes || []).map((n) => [n.id, n]));
  const counts = (ids) => {
    return Object.fromEntries(states.map((state) => [state, ids.filter((id) => by.get(id)?.state === state).length]));
  };
  const toggle = (key, label, ids, stateCounts) => {
    const isCollapsed = collapsed.has(key);
    const next = new Set(collapsed);
    if (isCollapsed) next.delete(key); else next.add(key);
    const href = buildHash(repo, { ...view, collapsed: [...next] });
    return `<a class="group-toggle" ${focusAttr('group', key)} aria-expanded="${!isCollapsed}" href="${e(href)}">${e(label)} ` +
      `<span data-count="total">${ids.length} total</span>` +
      Object.entries(stateCounts).map(([state, count]) => ` <span data-count="${e(state)}">${count} ${e(state)}</span>`).join('') +
      '</a>';
  };
  const nodeLinks = (ids) => ids.filter((id) => shown.has(id)).map((id) =>
    `<li><a ${focusAttr('outline', id)} data-select="${e(id)}" href="${e(buildHash(repo, { ...view, node: id }))}">${e(id)}</a></li>`).join('');
  const list = (links) => links ? `<ul>${links}</ul>` : '';
  const sections = [];
  const groupedIds = new Set();
  for (const system of index.systems) {
    const subs = system.subsystems.map((sub) => ({ ...sub, ids: sub.nodes.filter((id) => baseShown.has(id)) })).filter((sub) => sub.ids.length);
    const ids = subs.flatMap((sub) => sub.ids);
    if (!ids.length) continue;
    ids.forEach((id) => groupedIds.add(id));
    const sysCollapsed = collapsed.has(system.key);
    const subHtml = subs.map((sub) => {
      const active = sub.ids.filter((id) => shown.has(id));
      if (sysCollapsed && !active.length) return '';
      return `<section data-subsystem="${e(sub.name)}"><h4>${toggle(sub.key, sub.name, sub.ids, counts(sub.ids))}</h4>${list(nodeLinks(active))}</section>`;
    }).join('');
    sections.push(`<section data-system="${e(system.name)}"><h3>${toggle(system.key, system.name, ids, counts(ids))}</h3>${subHtml}</section>`);
  }
  const other = [...baseShown].filter((id) => !groupedIds.has(id) && groupFor(index, id).systemKey === OTHER_GROUP.systemKey);
  const fallbackAdded = index.grouped ? [] : baseAdded;
  if (other.length || fallbackAdded.length) {
    const key = OTHER_GROUP.systemKey, isCollapsed = collapsed.has(key);
    const ids = [...other, ...fallbackAdded.map((g) => g.id)];
    const nodes = nodeLinks(other);
    const proposals = fallbackAdded.filter((g) => !isCollapsed || ghostSel === g).map((g) =>
      `<li><a ${focusAttr('outline', g.id, g.pr)} data-select="${e(g.id)}" data-pr="${num(g.pr)}" href="${e(buildHash(repo, { ...view, node: nodeValue(g) }))}">${e(g.id)}</a></li>`).join('');
    sections.push(`<section data-system="${UNCLASSIFIED}"><h3>${toggle(key, UNCLASSIFIED, ids, counts(ids))}</h3>${list(nodes + proposals)}</section>`);
  }
  if (baseAdded.length && index.grouped) {
    const isCollapsed = collapsed.has(pendingKey);
    const active = baseAdded.filter((g) => !isCollapsed || ghostSel === g);
    const links = active.map((g) => `<li><a ${focusAttr('outline', g.id, g.pr)} data-select="${e(g.id)}" data-pr="${num(g.pr)}" href="${e(buildHash(repo, { ...view, node: nodeValue(g) }))}">${e(g.id)}</a></li>`).join('');
    sections.push(`<section data-system="${PENDING}" data-pending="true"><h3>${toggle(pendingKey, PENDING, baseAdded.map((g) => g.id), {})}</h3>${list(links)}</section>`);
  }
  return sections.length ? `<nav class="group-outline" data-groups aria-label="Repository outline">${sections.join('')}</nav>` : '';
}

// view.unfinished: undefined draws every node with no history control (the explorer alone); true (the page's default)
// draws the unfinished nodes and, when done, every node with the control.
// The views and the goal (W17) are the repository page's: the standalone explorer (no history control) ignores them.
export function renderExplorer(r, asked = {}, changed = new Set()) {
  const view = asked.unfinished !== undefined ? asked : { ...asked, show: null, goal: null };
  const repo = r.repo;
  const nodes = r.nodes || [];
  const page = view.unfinished !== undefined; // the history control, its counts and the shown line
  const unfinished = view.unfinished === true; // the history off: the finished nodes are left out
  const root = (inner) => `<section data-explorer="${e(repo)}">${inner}</section>`;
  const head = (inner) => `<div class="explorer-head">${inner}</div>`;
  const by = new Map(nodes.map((n) => [n.id, n]));
  const finished = new Set(nodes.filter((n) => DONE.includes(n.state)).map((n) => n.id));
  const index = groupIndex(r);
  const baseShown = shownIds(r, { ...view, collapsed: [] });
  const shown = shownIds(r, view);
  const visible = nodes.filter((n) => shown.has(n.id));
  const set = viewSet(r, view); // a view's or a goal's set; null for All systems

  const gs = ghosts(r.spec_prs || []);
  const tagsOf = new Map(); // id -> the changed and removed ghosts of a node
  for (const g of gs) if (g.kind !== 'added' && by.has(g.id)) tagsOf.set(g.id, [...(tagsOf.get(g.id) || []), g]);
  const baseAdded = set ? [] : gs.filter((g) => g.kind === 'added' && !by.has(g.id) && passes(view, g.track, null)); // none in a view or a goal
  const addedAs = (id) => gs.filter((g) => g.kind === 'added' && g.id === id); // the proposals of an ID, one per open spec PR
  const nodeValue = (g) => (addedAs(g.id).length > 1 ? `${g.id}@${num(g.pr)}` : g.id); // an ID two PRs add is named by its PR

  const sel = selectedNode(nodes, view.node);
  const want = view.node && !sel ? named(view.node) : null;
  const ghostCandidates = want ? addedAs(want.id) : [];
  // the proposal its PR names while that PR still adds the ID, else the ID's first proposal (a plain ID, or a PR since gone)
  const ghostSel = ghostCandidates.find((g) => String(g.pr) === want.pr) || ghostCandidates[0] || null;
  const collapsed = new Set(view.collapsed || []);
  const addedKey = index.grouped ? pendingKey : OTHER_GROUP.systemKey;
  const added = baseAdded.filter((g) => !collapsed.has(addedKey) || ghostSel === g);
  const note = view.node && !sel && !ghostSel ? `<p data-note="no-node">No node ${e(want.id)} in ${e(repo)}'s published graph yet</p>` : '';
  const outlineMarkup = page ? outline(repo, r, view, baseShown, shown, baseAdded, ghostSel, index, nodeValue) : '';
  // the views' control (the repository page): the current view is aria-current, none while a goal is followed (W17)
  const current = view.goal ? null : set ? view.show : 'all';
  const viewsNav = !page ? '' : `<nav class="views" data-views aria-label="Views">${VIEWS.map(([key, label]) =>
    `<a ${focusAttr('view', key)} data-view="${key}"${current === key ? ' aria-current="true"' : ''} ` +
    `href="${e(buildHash(repo, { ...view, show: key === 'all' ? null : key, goal: null }))}">${e(label)}</a>`).join('')}</nav>`;
  const goal = view.goal ? by.get(view.goal) : null;
  const goalLine = set && goal && !DONE.includes(goal.state) ? goalSummary(index, goal, set) : '';
  // a view or goal that holds no node says why: an empty view, a finished goal, or a goal that is no node
  const setNote = !set || set.size ? '' : !view.goal ? `<p class="note" data-note="empty-view">${e(EMPTY_VIEW[view.show])}</p>` :
    goal ? `<p class="note" data-note="goal-finished">${e(goal.id)} is finished: nothing is outstanding for it.</p>` :
      `<p class="note" data-note="no-goal">There is no such node: ${e(view.goal)}.</p>`;

  const historyLine = !page ? '' :
    `<p class="history">history: <a data-history="${unfinished ? 'off' : 'on'}" href="${e(buildHash(repo, { ...view, done: unfinished }))}">` +
    `${unfinished ? '[ ]' : '[x]'} finished work</a> <span data-count="unfinished">${nodes.length - finished.size} unfinished</span> ` +
    `<span data-count="finished">${finished.size} finished</span></p>` +
    `<p data-shown="${shown.size}">${shown.size} of ${nodes.length} nodes shown</p>`;
  // the changes to finished nodes, listed beside the diagram while the history is off
  const changes = unfinished && !set ? gs.filter((g) => g.kind !== 'added' && finished.has(g.id)) : []; // none in a view or a goal
  const changesList = !changes.length ? '' : `<ul data-finished-changes>${changes.map((g) =>
    `<li data-ref="${e(g.id)}" data-pr="${num(g.pr)}">PR <a ${focusAttr('changes-pr', g.pr, g.id)} href="${e(ghUrl(repo, 'pull', num(g.pr)))}">#${num(g.pr)}</a> ` +
    `${g.kind === 'changed' ? `changes ${Object.keys(g.fields || {}).map(e).join(', ')}` : 'removes it'} ` +
    `<a ${focusAttr('changes', g.id, g.pr)} data-select="${e(g.id)}" href="${e(buildHash(repo, { ...view, node: g.id }))}">${e(g.id)}</a></li>`).join('')}</ul>`;
  const addedList = !added.length ? '' : `<ul data-added-nodes>${added.map((g) =>
    `<li data-ref="${e(g.id)}" data-pr="${num(g.pr)}">PR <a ${focusAttr('added-pr', g.pr, g.id)} href="${e(ghUrl(repo, 'pull', num(g.pr)))}">#${num(g.pr)}</a> adds ` +
    `<a ${focusAttr('added', g.id, g.pr)} data-select="${e(g.id)}" data-pr="${num(g.pr)}" href="${e(buildHash(repo, { ...view, node: nodeValue(g) }))}">${e(g.id)}</a></li>`).join('')}</ul>`;

  // the details panel of the selected node (a finished one with the history off: its links marked), or of a spec PR's
  // added node named by ?node=. Drawn with or without the diagram, so a selection keeps its panel whatever the filters do.
  const ghostPanel = (g) => `<aside data-panel="${e(g.id)}" data-pr="${num(g.pr)}"><h2 data-panel-heading="${e(g.id)}" tabindex="-1">${e(g.id)} ${e(g.name)}</h2>` +
    `<p data-field="summary">${e(g.summary)}</p><p data-field="track">${e(g.track)}</p>` +
    `<p data-ghost-note="added">PR <a ${focusAttr('ghost-pr', g.pr)} href="${e(ghUrl(repo, 'pull', num(g.pr)))}">#${num(g.pr)}</a> ${e('adds it')}</p></aside>`;
  const fin = unfinished ? (id) => finished.has(id) : null;
  const det = sel ? panel(repo, r, by.get(sel), view, tagsOf.get(sel) || [], fin) : (ghostSel ? ghostPanel(ghostSel) : '');

  // Validate the repository graph before track, state or history filters can hide a bad node or dependency.
  const fullLayout = layout(nodes);
  if (fullLayout.error) return root(head(`${viewsNav}${outlineMarkup}${historyLine}<p data-error="true">${e(fullLayout.error)}</p>`));

  // nothing to draw (no ghost box either): no node at all, every node finished and excluded by the filters, or a view
  // or a goal that holds no node (its note says why)
  const allFinished = nodes.length > 0 && nodes.every((n) => finished.has(n.id));
  // a repository with no nodes says so, with or without its added nodes' list and drawing (the repository page only)
  const noNodes = page && !nodes.length ? `<p class="note" data-note="no-nodes">${e(repo)} has no nodes yet.</p>` : '';
  if (page && !visible.length && !added.length && (!nodes.length || allFinished || (set && !set.size))) {
    const msg = (allFinished ? `<p class="note" data-note="all-finished">No work remains in ${e(repo)}: every node is finished.</p>` : noNodes) + setNote;
    const filterLinks = nodes.length ? filters(repo, nodes, view) : ''; // a repository with no nodes has nothing to filter
    return note + root(`${head(`${viewsNav}${goalLine}${outlineMarkup}${historyLine}${filterLinks}${msg}${changesList}${addedList}`)}${det}`);
  }

  // The page lays out its shown graph only, so hidden tracks and states cannot shift visible nodes or add columns.
  // The standalone explorer keeps its original full-graph layout, even when its drawing has filters.
  const layoutNodes = page ? visible.filter((n) => !(unfinished && finished.has(n.id))) : nodes;
  const layoutIds = new Set(layoutNodes.map((n) => n.id));
  const laid = page ? layoutNodes.map((n) => ({ ...n, deps: n.deps.filter((d) => !by.has(d) || layoutIds.has(d)) })) : layoutNodes;
  const systemBands = page && index.grouped ? systemOrder(index, new Set(layoutNodes.map((n) => n.id))) : null;
  const L = page ? (systemBands ? layout(laid, { bands: systemBands.map((system) => system.key), bandOf: (n) => groupFor(index, n.id).systemKey }) : layout(laid)) : fullLayout;
  if (L.error) return root(head(`${viewsNav}${outlineMarkup}${historyLine}<p data-error="true">${e(L.error)}</p>`));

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
    return `<a ${focusAttr('diagram-pr', g.pr, g.id)} href="${e(ghUrl(repoName, 'pull', num(g.pr)))}"><text class="pr-tag" x="6" y="${30 + i * 10}">#${num(g.pr)}${what}</text></a>`;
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
      const cross = groupFor(index, d).systemKey !== groupFor(index, n.id).systemKey;
      edges.push(`<path class="edge" data-edge="${e(id)}"${cross ? ' data-cross="true"' : ''}${heavy ? ' data-chain="true"' : ''}${hl(inLit(d) && inLit(n.id))} fill="none" stroke-width="${heavy ? 4 : 1.5}" d="M${x1},${y1} C${mx},${y1} ${mx},${y2} ${x2},${y2}"/>`);
    }
  }
  for (const g of added) {
    const b = ghostPos.get(g);
    for (const d of g.deps || []) {
      if (!shown.has(d) || !pos[d]) continue;
      const a = pos[d];
      const x1 = a.x + BOX_W, y1 = a.y + BOX_H / 2, x2 = b.x, y2 = b.y + BOX_H / 2, mx = (x1 + x2) / 2;
      const cross = groupFor(index, d).systemKey !== addedKey;
      edges.push(`<path class="edge" data-edge="${e(`${d}>${g.id}`)}" data-ghost="added" data-pr="${num(g.pr)}"${cross ? ' data-cross="true"' : ''}${hl(false)} fill="none" stroke-width="1.5" stroke-dasharray="6 4" d="M${x1},${y1} C${mx},${y1} ${mx},${y2} ${x2},${y2}"/>`);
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
    const label = `<a ${focusAttr('diagram', n.id)} data-select="${e(n.id)}" href="${e(href)}">${rect}<text x="6" y="18"${struck ? ' text-decoration="line-through"' : ''}>${e(n.id)} ${e(n.name)}</text>${mark}</a>`;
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

  const bands = L.bands.map((b, i) => `<text class="band-label" x="2" y="${b.y + 10}">${e(systemBands ? systemBands[i].name : b.track)}</text>`).join('');
  const svg = `<div class="explorer-scroll"><svg viewBox="0 0 ${W} ${Math.max(drawnH, 1)}" width="${W}" height="${Math.max(drawnH, 1)}" role="img" aria-label="node graph">${bands}${edges.join('')}${boxes.join('')}</svg></div>`;
  return note + root(`${head(`${viewsNav}${goalLine}${outlineMarkup}${historyLine}${filters(repo, nodes, view)}${noNodes}${legend(nodes)}${changesList}${addedList}`)}${svg}${det}`);
}

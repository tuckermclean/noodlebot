// W17: the explorer's views (Across systems, No open prerequisites) and a followed goal, through renderRepo and mount
// (createApp with a fake gist). As in W16 the tests read the rendered HTML.
//   nav data-views > links data-view="all|across|open", the current one aria-current="true"
//   details: a link data-follow="<ID>"; data-goal="<ID>" holds data-count="prerequisites" and data-count="systems"
//   messages: data-note="empty-view" | "goal-finished" | "no-goal"
import test from 'node:test';
import assert from 'node:assert/strict';
import { clock, fakeFetch, loadFixture } from './helper.mjs';
import { parse, by, all, one } from './dom.mjs';

const FILE = 'repo.acme.alpha.json', REPO = 'acme/alpha', HASH = '#/repo/' + REPO, MIN = 60000;
const node = (id, state, deps = []) => ({
  id, name: id.toLowerCase(), track: 'now', deps, unlocks: [], summary: '', size: null, has_spec: true,
  criteria: [], starts: 0, state, pr: null, issue: null, started: null, text: null, url: null,
  mergeable: null, merge_ready: null, merge_why: null, waiting_for: [],
});

// Two goals, G1 and G2, that share only the finished F1. S0 is reached from G1 by two paths; M2 is in Beta; U1 is
// Unclassified. X1 is reached from G1 only through the finished F3. D1 depends on G1. N1 is a spec PR's addition.
function graph() {
  const nodes = [
    node('F1', 'merged'), node('X1', 'ready'), node('F3', 'merged', ['X1']), node('S0', 'ready', ['F1']),
    node('U1', 'ready'), node('M1', 'waiting', ['S0', 'U1', 'F3']), node('M2', 'waiting', ['S0']),
    node('G1', 'waiting', ['M1', 'M2']), node('D1', 'waiting', ['G1']), node('T1', 'ready', ['F1']),
    node('G2', 'waiting', ['T1', 'F1']), node('B1', 'ready', ['F1']), node('U2', 'waiting', ['X1']),
  ];
  for (const n of nodes) n.unlocks = nodes.filter((x) => x.deps.includes(n.id)).map((x) => x.id);
  const added = [{ id: 'N1', name: 'proposed', track: 'now', deps: [], summary: '' }];
  return { repo: REPO, name: 'alpha', running: true, stop: false, nodes, open_prs: [],
    spec_prs: [{ number: 91, branch: 'spec/new', added, changed: [], removed: [] }],
    groups: [
      { system: 'Alpha', subsystems: [{ name: 'Core', nodes: ['F1', 'F3', 'S0', 'M1', 'G1', 'D1', 'G2'] }] },
      { system: 'Beta', subsystems: [{ name: 'Wire', nodes: ['M2', 'T1', 'B1'] }] },
    ],
  };
}
const ALPHA = ['D1', 'G1', 'G2', 'M1', 'S0'], BETA = ['B1', 'M2', 'T1'], OTHER = ['U1', 'U2', 'X1'];
const EVERY = [...ALPHA, ...BETA, ...OTHER].sort();
const ACROSS = ['G1', 'G2', 'M1', 'M2', 'S0', 'T1', 'U1'];
const OPEN = ['B1', 'S0', 'T1', 'U1', 'X1'];
const GOAL1 = ['G1', 'M1', 'M2', 'S0', 'U1'];
const GOAL2 = ['G2', 'T1'];

function finishedGraph() {
  const r = graph();
  for (const n of r.nodes) n.state = 'merged';
  r.spec_prs = [];
  return r;
}

async function page(r, view = {}) {
  const { renderRepo } = await import('../views.js');
  const { manifest, files } = loadFixture();
  const now = manifest.seen * 1000 + MIN;
  files[FILE] = r;
  return parse(renderRepo({ manifest, files }, { now, lastSuccess: now, repo: REPO, view }));
}
function get(root, attr, value) {
  const found = by(root, attr, value);
  assert.ok(found.length === 1, `expected one ${attr}${value ? '=' + value : ''}, found ${found.length}`);
  return found[0];
}
const values = (root, attr) => by(root, attr).map((e) => e.attrs[attr]);
const svg = (p) => one(p, (e) => e.tag === 'svg');
const diagram = (p) => (svg(p) ? values(svg(p), 'data-node').sort() : []);
const group = (p, name) => one(get(p, 'data-groups'), (e) => e.attrs['data-system'] === name);
const control = (g) => one(g, (e) => e.tag === 'a' || e.tag === 'button');
const number = (root, key) => get(root, 'data-count', key).text.match(/\d+/g);

// outline, diagram and table each hold exactly `ids`, once each
function holds(p, ids, label = '') {
  const outline = by(p, 'data-groups').flatMap((o) => values(o, 'data-select')).sort();
  const rows = by(p, 'data-table', 'nodes').flatMap((t) => values(t, 'data-node')).sort();
  assert.deepEqual(outline, ids, `${label} outline`);
  assert.deepEqual(diagram(p), ids, `${label} diagram`);
  assert.deepEqual(rows, ids, `${label} table`);
}
// the same, and the shown count and every system header's total count that set
function same(p, ids, label = '') {
  holds(p, ids, label);
  assert.equal(get(p, 'data-shown').attrs['data-shown'], String(ids.length), `${label} shown count`);
  for (const [name, members] of [['Alpha', ALPHA], ['Beta', BETA], ['Unclassified', OTHER]]) {
    const want = members.filter((id) => ids.includes(id));
    const g = group(p, name);
    if (!want.length) { assert.ok(!g, `${label} ${name} has no node`); continue; }
    assert.ok(g, `${label} group ${name}`);
    assert.deepEqual(values(g, 'data-select').sort(), want, `${label} ${name}`);
    assert.deepEqual(number(control(g), 'total'), [String(want.length)], `${label} ${name} total`);
  }
}
function goalCounts(p, id, prerequisites, systems) {
  const g = get(p, 'data-goal', id);
  assert.deepEqual(number(g, 'prerequisites'), [String(prerequisites)], `${id} prerequisites`);
  assert.deepEqual(number(g, 'systems'), [String(systems)], `${id} systems`);
}
const note = (p, name) => get(p, 'data-note', name);

for (const [show, ids, title] of [['across', ACROSS, 'Across systems'], ['open', OPEN, 'No open prerequisites']]) {
  test(`W17-AC-1 ${title} holds exactly its unfinished nodes, with or without history`, async () => {
    for (const done of [false, true]) {
      const p = await page(graph(), { show, done });
      holds(p, ids, `done=${done}`);
      assert.equal(by(p, 'data-note', 'empty-view').length, 0, 'a view with nodes is not called empty');
      assert.equal(by(p, 'data-added-nodes').length, 0, 'no spec PR additions');
    }
  });
}

test('W17-AC-1 Across systems with nothing crossing says so, and so do both views when every node is finished', async () => {
  const one_ = graph();
  one_.groups = [{ system: 'Alpha', subsystems: [{ name: 'Core', nodes: one_.nodes.map((n) => n.id) }] }];
  const flat = graph();
  delete flat.groups;
  for (const [r, show, label] of [[one_, 'across', 'one system'], [flat, 'across', 'no groups'],
    [finishedGraph(), 'across', 'finished across'], [finishedGraph(), 'open', 'finished open']]) {
    for (const done of [false, true]) {
      const p = await page(r, { show, done });
      assert.ok(note(p, 'empty-view').text, `${label} says so`);
      holds(p, [], label);
    }
  }
  holds(await page(flat, { show: 'open' }), OPEN, 'open without groups');
  const filtered = await page(graph(), { show: 'open', states: [] });
  assert.equal(by(filtered, 'data-note', 'empty-view').length, 0, 'filtered out is not an empty view');
  holds(filtered, [], 'filtered open view');
});

test('W17-AC-1 systems with the same published name are different systems', async () => {
  const r = graph();
  r.groups[1].system = 'Alpha';
  holds(await page(r, { show: 'across' }), ACROSS);
});

test('W17-AC-2 a goal holds itself and its outstanding prerequisites once, with their counts', async () => {
  for (const [goal, ids, prerequisites, systems] of [['G1', GOAL1, 4, 3], ['G2', GOAL2, 1, 1]]) {
    for (const done of [false, true]) {
      const p = await page(graph(), { goal, done });
      holds(p, ids, `${goal} done=${done}`);
      goalCounts(p, goal, prerequisites, systems);
      assert.equal(by(p, 'data-added-nodes').length, 0, 'no spec PR additions');
    }
  }
});

test('W17-AC-2 without groups every prerequisite is in one system; same-named systems count apart', async () => {
  const flat = graph();
  delete flat.groups;
  const p = await page(flat, { goal: 'G1' });
  holds(p, GOAL1);
  goalCounts(p, 'G1', 4, 1);
  const twins = graph();
  twins.groups[1].system = 'Alpha';
  goalCounts(await page(twins, { goal: 'G1' }), 'G1', 4, 3);
});

test('W17-AC-2 a finished goal says nothing is outstanding and holds no node', async () => {
  for (const r of [graph(), finishedGraph()]) {
    for (const done of [false, true]) {
      const p = await page(r, { goal: 'F1', done });
      const text = note(p, 'goal-finished').text;
      assert.match(text, /\b(nothing|no)\b.*outstanding/i);
      holds(p, [], 'finished goal');
    }
  }
});

test('W17-AC-2 an unknown goal says there is no such node, with its ID as inert text', async () => {
  const goal = '"><img src=x onerror=boom>';
  for (const r of [graph(), finishedGraph()]) {
    const p = await page(r, { goal });
    assert.match(note(p, 'no-goal').text, /no such node/i);
    assert.equal(all(p, (e) => e.tag === 'img').length, 0);
    holds(p, [], 'unknown goal');
  }
});

test('W17-AC-2 node details link to follow the node as the goal, keeping the other settings', async () => {
  const { parseViewState } = await import('../explorer/view.js');
  const view = { node: 'M1', show: 'across', tracks: ['now'], done: true, collapsed: ['unclassified'] };
  const link = get(get(await page(graph(), view), 'data-panel', 'M1'), 'data-follow', 'M1');
  assert.equal(link.tag, 'a');
  assert.ok(link.attrs['data-focus-key'], 'focus key');
  assert.ok(link.attrs.href.startsWith(HASH + '?'), link.attrs.href);
  const next = parseViewState(link.attrs.href);
  assert.deepEqual(next, { node: 'M1', tracks: ['now'], states: null, done: true, collapsed: ['unclassified'], goal: 'M1' });
});

test('W17-AC-3 the hash carries the view and the goal, and a hash without them parses as before', async () => {
  const { buildHash, parseViewState } = await import('../explorer/view.js');
  for (const view of [{ show: 'across' }, { show: 'open' }, { goal: 'a&b=c' }]) {
    const state = parseViewState(buildHash(REPO, view));
    assert.deepEqual(state, { node: null, tracks: null, states: null, ...view });
  }
  assert.equal(buildHash(REPO, { show: 'open' }), HASH + '?show=open');
  assert.equal(buildHash(REPO, { goal: 'G1' }), HASH + '?goal=G1');
  assert.deepEqual(parseViewState(HASH + '?node=S0&done=1&show=nonsense'), { node: 'S0', tracks: null, states: null, done: true });
});

test('W17-AC-3 the view control offers three views, marks the current one and keeps the other settings', async () => {
  const { parseViewState } = await import('../explorer/view.js');
  const kept = { node: 'S0', tracks: ['now'], done: true, collapsed: ['unclassified'] };
  for (const [view, current] of [[{}, ['all']], [{ show: 'across' }, ['across']], [{ show: 'open' }, ['open']], [{ goal: 'G1' }, []]]) {
    const links = by(get(await page(graph(), { ...kept, ...view }), 'data-views'), 'data-view');
    assert.deepEqual(links.map((a) => a.attrs['data-view']), ['all', 'across', 'open']);
    assert.deepEqual(links.filter((a) => a.attrs['aria-current'] === 'true').map((a) => a.attrs['data-view']), current);
    for (const a of links) {
      assert.ok(a.attrs['data-focus-key'], 'focus key');
      const show = a.attrs['data-view'] === 'all' ? {} : { show: a.attrs['data-view'] };
      assert.deepEqual(parseViewState(a.attrs.href), { states: null, ...kept, ...show });
    }
  }
});

test('W17-AC-3 every view and a goal lay out and count exactly their own set', async () => {
  for (const [label, view, ids, edges] of [
    ['all', {}, EVERY, null],
    ['across', { show: 'across' }, ACROSS, ['M1>G1', 'M2>G1', 'S0>M1', 'S0>M2', 'T1>G2', 'U1>M1']],
    ['open', { show: 'open' }, OPEN, []],
    ['goal', { goal: 'G1' }, GOAL1, ['M1>G1', 'M2>G1', 'S0>M1', 'S0>M2', 'U1>M1']],
    ['goal over show', { goal: 'G2', show: 'open' }, GOAL2, ['T1>G2']],
  ]) {
    const p = await page(graph(), view);
    if (!edges) {
      // All systems keeps the spec PR's addition in the outline and diagram
      assert.deepEqual(diagram(p), [...ids, 'N1'].sort(), 'all diagram');
      assert.equal(get(p, 'data-view', 'all').attrs['aria-current'], 'true');
      continue;
    }
    same(p, ids, label);
    assert.deepEqual(values(svg(p), 'data-edge').sort(), edges, `${label} edges`);
    if (ids.includes('S0')) assert.equal(get(svg(p), 'data-node', 'S0').attrs['data-x'], '0', `${label} layout`);
  }
});

test('W17-AC-3 filters, collapsed groups and selection apply within a view or goal', async () => {
  const { parseViewState } = await import('../explorer/view.js');
  const waiting = await page(graph(), { goal: 'G1', states: ['waiting'] });
  same(waiting, ['G1', 'M1', 'M2'], 'filtered goal');
  goalCounts(waiting, 'G1', 4, 3);
  for (const [view, ids] of [[{ goal: 'G1' }, GOAL1], [{ show: 'across' }, ACROSS]]) {
    const open = await page(graph(), view);
    const collapsed = parseViewState(control(group(open, 'Alpha')).attrs.href);
    const rest = ids.filter((id) => !ALPHA.includes(id));
    for (const [selected, extra] of [[null, []], ['S0', ['S0']], ['B1', []], ['F1', []]]) {
      const p = await page(graph(), { ...collapsed, node: selected, done: true });
      holds(p, [...rest, ...extra].sort(), `collapsed, node=${selected}`);
      assert.deepEqual(number(control(group(p, 'Alpha')), 'total'), [String(ids.length - rest.length)], 'set total');
      if (selected) get(p, 'data-panel', selected);
    }
  }
});

// mount calls createApp. Replace the elements and lose focus on each write, as a browser does (as in the W16 test).
async function browser(hash = HASH) {
  const { mount } = await import('../app.js');
  const fx = loadFixture(), clk = clock(Date.now()), r = graph();
  const fetch = fakeFetch((_, n) => {
    if (n > 1) r.nodes.find((x) => x.id === 'U1').state = 'running';
    fx.gist.files[FILE].content = JSON.stringify(r);
    return { body: fx.gist, headers: { ETag: `"v${n}"` } };
  }, clk);
  const location = { search: '?gist=g1', hash };
  let tree = parse(''), timer, redraw;
  const clicks = [];
  const doc = { getElementById: () => root, hidden: false, addEventListener() {} };
  const matches = (el, s) => {
    if (s.startsWith('#')) return el.id === s.slice(1);
    const m = s.match(/^\[([\w-]+)(?:="([^"]*)")?\]$/);
    return m && m[1] in el.attrs && (m[2] === undefined || el.attrs[m[1]] === m[2]);
  };
  const root = {
    addEventListener(type, fn) { if (type === 'click') clicks.push(fn); },
    querySelector(s) { return one(tree, (e) => matches(e, s)) ?? null; },
    querySelectorAll(s) { return all(tree, (e) => matches(e, s)); },
    set innerHTML(html) {
      doc.activeElement = null;
      tree = parse(html);
      for (const e of all(tree, () => true)) {
        e.id = e.attrs.id || '';
        e.getAttribute = (key) => e.attrs[key] ?? null;
        e.closest = (s) => matches(e, s) ? e : null;
        e.focus = () => { doc.activeElement = e; };
      }
    },
  };
  const win = { location, fetch, setInterval(fn) { timer = fn; },
    addEventListener(type, fn) { if (type === 'hashchange') redraw = fn; } };
  mount(doc, win);
  await new Promise(setImmediate); // drain the in-memory fetch and first draw
  return { location, view: () => tree,
    activate(e) {
      assert.ok(e);
      const old = location.hash;
      e.focus();
      if (e.tag === 'a') location.hash = e.attrs.href;
      else for (const fn of clicks) fn({ target: e, preventDefault() {} });
      assert.ok(location.hash?.startsWith(HASH) && location.hash !== old, 'activation changes the hash');
      redraw();
    },
    async poll(t) {
      clk.advance(2 * MIN);
      t.mock.method(Date, 'now', clk.now);
      await timer();
      assert.equal(get(svg(tree), 'data-node', 'U1').attrs['data-state'], 'running', 'new data arrived');
    },
  };
}

for (const [label, choose, ids] of [
  ['Across systems', (p) => get(p, 'data-view', 'across'), ACROSS],
  ['No open prerequisites', (p) => get(p, 'data-view', 'open'), OPEN],
  ['a followed goal', (p) => get(p, 'data-follow', 'G1'), GOAL1],
]) {
  test(`W17-AC-3 ${label} keeps its set and counts after a reload from the hash and after a poll`, async (t) => {
    const first = await browser(HASH + '?node=G1');
    first.activate(choose(first.view()));
    same(first.view(), ids, 'chosen');
    const hash = first.location.hash;
    const b = await browser(hash);
    same(b.view(), ids, 'reloaded');
    await b.poll(t);
    assert.equal(b.location.hash, hash);
    same(b.view(), ids, 'polled');
    b.activate(get(b.view(), 'data-view', 'all'));
    assert.equal(b.location.hash, HASH + '?node=G1');
    assert.deepEqual(diagram(b.view()), [...EVERY, 'N1'].sort(), 'All systems again');
  });
}

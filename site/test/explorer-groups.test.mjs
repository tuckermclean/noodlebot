// W16, through renderRepo and mount (createApp with a fake gist). As in W04/W14 the tests read the rendered HTML.
// data-groups contains data-system="<name>" groups, with data-subsystem="<name>" groups inside the named systems.
// The first control in each group gives its name and data-count="total" and data-count="<state>" texts.
// The outline uses data-select like the table. Cross-system paths have data-cross="true".
import test from 'node:test';
import assert from 'node:assert/strict';
import { clock, fakeFetch, loadFixture } from './helper.mjs';
import { parse, by, all, one } from './dom.mjs';
import { classes, cssRules, readSite, MIN } from './design-helper.mjs';

const FILE = 'repo.acme.alpha.json', REPO = 'acme/alpha', HASH = '#/repo/' + REPO;
const OTHER = 'Unclassified', PENDING = 'Pending spec changes';
const node = (id, state, deps = [], extra = {}) => ({
  id, name: id.toLowerCase(), track: 'now', deps, unlocks: [], summary: '', size: null, has_spec: true,
  criteria: [], starts: 0, state, pr: null, issue: null, started: null, text: null, url: null,
  mergeable: null, merge_ready: null, merge_why: null, waiting_for: [], ...extra,
});

// Graph order, track order and alphabetical order all differ from the outline. S1 and P1 are shared.
function graph() {
  const nodes = [
    node('F1', 'merged'), node('F2', 'pinned'), node('F3', 'imported'), node('S1', 'ready'),
    node('P1', 'ready', ['F1'], { track: 'later' }), node('A1', 'waiting', ['P1', 'S1'], { waiting_for: ['P1', 'S1'] }),
    node('A2', 'waiting', ['T1'], { track: 'later', waiting_for: ['T1'] }),
    node('T1', 'pr-open', ['P1', 'F1', 'S1', 'F2', 'F3'], { issue: 37, pr: 82 }),
    node('U1', 'failed', [], { has_spec: false }),
  ];
  for (const n of nodes) n.unlocks = nodes.filter((x) => x.deps.includes(n.id)).map((x) => x.id);
  const added = [{ id: 'N1', name: 'proposed', track: 'later', deps: [], summary: '' }];
  return { repo: REPO, name: 'alpha', running: true, stop: false, nodes, open_prs: [],
    spec_prs: [{ number: 91, branch: 'spec/new', added, changed: [], removed: [] }],
    groups: [
      { system: 'Zephyr', subsystems: [
        { name: 'Wire', nodes: ['T1', 'A2', 'A1'] }, { name: 'Core', nodes: ['P1'] },
        { name: 'Retired', nodes: ['F1', 'F2', 'F3'] },
      ] },
      { system: 'Atlas', subsystems: [{ name: 'Store', nodes: ['S1'] }] },
    ],
  };
}

async function page(r, view = {}) {
  const { renderRepo } = await import('../views.js');
  const { manifest, files } = loadFixture();
  const now = manifest.seen * 1000 + MIN;
  files[FILE] = r;
  return renderRepo({ manifest, files }, { now, lastSuccess: now, repo: REPO, view });
}
function get(root, attr, value) {
  const found = by(root, attr, value);
  assert.ok(found.length === 1, `expected one ${attr}${value ? '=' + value : ''}, found ${found.length}`);
  return found[0];
}
const values = (root, attr) => by(root, attr).map((e) => e.attrs[attr]);
const outline = (p) => get(p, 'data-groups');
const svg = (p) => one(p, (e) => e.tag === 'svg');
const table = (p) => get(p, 'data-table', 'nodes');
const panel = (p, id) => get(p, 'data-panel', id);
const field = (p, name) => get(p, 'data-field', name);
const group = (p, name) => {
  const g = one(outline(p), (e) => e.attrs['data-system'] === name || e.attrs['data-subsystem'] === name);
  assert.ok(g, `group ${name}`);
  return g;
};
const control = (g) => one(g, (e) => e.tag === 'a' || e.tag === 'button');
function counts(g, name, total, states) {
  const h = control(g);
  assert.ok(h?.text.includes(name), `header for ${name}`);
  for (const [key, n] of Object.entries({ total, ...states })) {
    const text = get(h, 'data-count', key).text;
    assert.deepEqual(text.match(/\d+/g), [String(n)], `${name} ${key}: ${text}`);
    if (key !== 'total') assert.ok(text.includes(key), `state named in ${text}`);
  }
  for (const e of by(h, 'data-count')) {
    const key = e.attrs['data-count'];
    if (key !== 'total' && !(key in states) && name !== PENDING) assert.match(e.text, /\b0\b/, `${name} has no ${key}`);
  }
}
const wire = { waiting: 2, 'pr-open': 1 };
const zephyr = { ...wire, ready: 1 };
const open = ['A1', 'A2', 'N1', 'P1', 'S1', 'T1', 'U1'];

test('W16-AC-1 the ordered outline above the diagram lists each shown node once with group and state counts', async () => {
  const html = await page(graph());
  const p = parse(html), o = outline(p);
  assert.ok(html.indexOf('data-groups') < html.indexOf('<svg'));
  assert.deepEqual(values(o, 'data-system').filter((n) => n !== PENDING), ['Zephyr', 'Atlas', OTHER]);
  assert.deepEqual(values(o, 'data-subsystem'), ['Wire', 'Core', 'Store']);
  assert.deepEqual(values(o, 'data-select').sort(), open);
  for (const id of open) assert.ok(get(o, 'data-select', id).text.includes(id), `${id} is visible`);
  for (const [name, ids, states] of [
    ['Zephyr', ['T1', 'A2', 'A1', 'P1'], zephyr], ['Wire', ['T1', 'A2', 'A1'], wire],
    ['Core', ['P1'], { ready: 1 }], ['Atlas', ['S1'], { ready: 1 }], ['Store', ['S1'], { ready: 1 }],
    [OTHER, ['U1'], { failed: 1 }], [PENDING, ['N1'], {}],
  ]) {
    const g = group(p, name);
    assert.deepEqual(values(g, 'data-select'), ids, name);
    counts(g, name, ids.length, states);
  }
});

test('W16-AC-1 track, state, history and named finished nodes change membership and omit empty groups', async () => {
  const p = parse(await page(graph(), { tracks: ['now'], states: ['waiting'] }));
  assert.deepEqual(values(outline(p), 'data-system'), ['Zephyr']);
  assert.deepEqual(values(outline(p), 'data-subsystem'), ['Wire']);
  assert.deepEqual(values(outline(p), 'data-select'), ['A1']);
  for (const name of ['Zephyr', 'Wire']) counts(group(p, name), name, 1, { waiting: 1 });
  for (const [view, ids] of [[{ done: true }, ['F1', 'F2', 'F3']], [{ node: 'F2' }, ['F2']]]) {
    const history = parse(await page(graph(), view));
    assert.deepEqual(values(group(history, 'Retired'), 'data-select'), ids);
    assert.deepEqual(values(outline(history), 'data-select').sort(), [...open, ...ids].sort());
  }
});

function legacy() {
  const r = graph();
  delete r.groups;
  for (const n of r.nodes) delete n.issue;
  r.spec_prs = [];
  return r;
}
test('W16-AC-1 absent or empty groups put all shown nodes under Unclassified and keep track bands', async () => {
  for (const r of [legacy(), { ...legacy(), groups: [] }]) {
    const p = parse(await page(r));
    assert.deepEqual(values(outline(p), 'data-system'), [OTHER]);
    assert.deepEqual(values(group(p, OTHER), 'data-select').sort(), open.filter((id) => id !== 'N1'));
    counts(group(p, OTHER), OTHER, 6, { ready: 2, ...wire, failed: 1 });
    assert.deepEqual(bands(p).map((b) => b.text), ['now', 'later']);
  }
});

test('W16-AC-1 hostile system and subsystem names appear as inert text', async () => {
  const r = graph(), system = '"><script>alert(7)</script>', sub = '"><img src=x onerror=boom> & Co';
  r.groups[1].system = system;
  r.groups[1].subsystems[0].name = sub;
  const html = await page(r, { node: 'T1' });
  assert.doesNotMatch(html, /<(script|img)\b/i);
  const p = parse(html);
  for (const name of [system, sub]) assert.ok(control(group(p, name)).text.includes(name));
});

const bands = (p) => all(svg(p), (e) => classes(e).includes('band-label'));
test('W16-AC-3 the actual SVG boxes fall inside their system bands in groups order', async () => {
  const r = graph();
  r.spec_prs = [];
  const p = parse(await page(r)), labels = bands(p);
  assert.deepEqual(labels.map((b) => b.text), ['Zephyr', 'Atlas', OTHER], 'systems replace tracks');
  const y = labels.map((b) => Number(b.attrs.y)).concat(Number(svg(p).attrs.height));
  for (const [band, ids] of [['T1', 'A2', 'A1', 'P1'], ['S1'], ['U1']].entries()) {
    for (const id of ids) {
      const box = get(svg(p), 'data-node', id);
      const top = Number(box.attrs.transform.match(/translate\([^, ]+[, ]+([\d.]+)/)?.[1]);
      const height = Number(one(box, (e) => e.tag === 'rect').attrs.height);
      assert.ok(top >= y[band] && top + height <= y[band + 1], `${id} inside ${labels[band].text}`);
    }
  }
});

test('W16-AC-3 only dependencies crossing systems are visibly marked, irrespective of tracks or subsystems', async () => {
  const edges = by(svg(parse(await page(graph()))), 'data-edge');
  const ids = (es) => es.map((e) => e.attrs['data-edge']).sort();
  assert.deepEqual(ids(edges), ['P1>A1', 'P1>T1', 'S1>A1', 'S1>T1', 'T1>A2']);
  const cross = edges.filter((e) => e.attrs['data-cross'] === 'true');
  assert.deepEqual(ids(cross), ['S1>A1', 'S1>T1'], 'marked paths');
  const styled = cssRules(readSite('style.css')).some((r) => r.selectors.some((s) => /\[data-cross(?:="true")?\]/.test(s)) &&
    Object.keys(r.decls).some((k) => /^(stroke|marker)/.test(k)));
  assert.ok(styled || cross.every((e) => e.attrs['stroke-dasharray'] || e.attrs['marker-end']), 'visible crossing mark');
});

test('W16-AC-3 other systems and subsystems are named at both ends of a dependency', async () => {
  for (const [id, key, names] of [['T1', 'blockers', ['S1', 'Atlas', 'Store']], ['S1', 'unlocks', ['T1', 'Zephyr', 'Wire']]]) {
    const f = field(panel(parse(await page(graph(), { node: id })), id), key);
    for (const name of names) assert.ok(f.text.includes(name), `${id} ${key} names ${name}`);
  }
});

test('W16-AC-4 details link the spec, home issue and PR and omit unavailable links', async () => {
  const p = panel(parse(await page(graph(), { node: 'T1' })), 'T1');
  for (const path of ['blob/main/nodes/T1-t1.md', 'issues/37', 'pull/82']) {
    assert.equal(get(p, 'href', `https://github.com/${REPO}/${path}`).tag, 'a');
  }
  const bare = panel(parse(await page(graph(), { node: 'U1' })), 'U1');
  assert.ok(!values(bare, 'href').some((h) => /\/(blob\/main\/nodes|issues|pull)\//.test(h)), 'no absent links');
});

test('W16-AC-4 blockers are precisely unfinished deps, even without issue or groups, beside all deps and unlocks', async () => {
  for (const r of [graph(), legacy()]) {
    const p = panel(parse(await page(r, { node: 'T1', tracks: ['now'] })), 'T1');
    const links = (key) => values(field(p, key), 'href').map((h) => new URLSearchParams(h.split('?')[1]).get('node')).sort();
    assert.deepEqual(links('deps'), ['F1', 'F2', 'F3', 'P1', 'S1']);
    assert.deepEqual(links('unlocks'), ['A2']);
    assert.deepEqual(field(p, 'blockers').text.match(/\b[A-Z]\d\b/g)?.sort(), ['P1', 'S1']);
    if (!r.groups) assert.ok(!values(p, 'href').some((h) => h.includes('/issues/')));
  }
});

// Check the explanation separately from the existing state label, question, PR number and loop badges.
const ready = [/prerequisite|dependenc|deps/i, /finish|complete|done/i, /queue/i, /capacity/i, /scope/i];
for (const [state, terms, extra = {}, loop = {}, label = ''] of [
  ['question', [/owner/i, /answer/i]],
  ['answered', [/session/i, /answer/i, /act|apply|pick up|resume|process/i]],
  ['waiting-pr', [/spec (PR|pull request)/i, /#64\b/], { pr: 64 }],
  ['pr-open', [/PR\b|pull request/i, /review|merg/i, /CI pending on its head/],
    { pr: 56, merge_ready: false, merge_why: 'CI pending on its head' }],
  ['pr-open', [/merg/i], { pr: 56, merge_ready: true }, {}, ' ready to merge'],
  ['failed', [/fail/i, /run/i]],
  ['running', [/session/i, /work|running|active/i]],
  ['held', [/throttl/i, /new work/i, /hold|held|paus/i]],
  ['ready', ready],
  ['ready', [...ready, /loop/i, /stop/i], {}, { stop: true }, ' with STOP'],
  ['ready', [...ready, /loop/i, /not running|idle|offline/i], {}, { running: false }, ' with no loop'],
  ['waiting', [/condition/i, /data|publish/i, /not|unknown|unnamed|unspecified|doesn.t/i]],
]) {
  test(`W16-AC-5 ${state}${label} explains the remaining condition without promising a start`, async () => {
    const r = { ...graph(), ...loop, groups: [], spec_prs: [], nodes: [
      node('F1', 'merged', [], { unlocks: ['Z1'] }), node('Z1', state, ['F1'], extra),
    ] };
    const p = parse(await page(r, { node: 'Z1' }));
    const sentence = field(panel(p, 'Z1'), 'condition').text;
    for (const term of terms) assert.match(sentence, term);
    assert.doesNotMatch(p.text, /\b(?:can|will)\s+(?:now\s+)?start\b|\bready to start\b/i);
  });
}

// mount calls createApp. Replace the elements and lose focus on each write, as a browser does.
// Only the selectors needed for restoring a control by id or data attribute are modelled here.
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
  return { location, doc, view: () => tree,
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

function visible(p, ids) {
  assert.deepEqual(values(outline(p), 'data-select').sort(), ids, 'outline');
  assert.deepEqual(values(svg(p), 'data-node').sort(), ids, 'diagram');
  assert.deepEqual(values(table(p), 'data-node').sort(), ids.filter((id) => id !== 'N1'), 'table');
}
for (const [name, remaining, states] of [['Zephyr', ['N1', 'S1', 'U1'], zephyr], ['Wire', ['N1', 'P1', 'S1', 'U1'], wire]]) {
  test(`W16-AC-2 collapsing ${name} keeps counts, survives reload and poll, and exempts the selection`, async (t) => {
    const { buildHash, parseViewState } = await import('../explorer/view.js');
    const s = await browser();
    const toggle = (b) => b.activate(control(group(b.view(), name)));
    const check = (b) => {
      visible(b.view(), remaining);
      counts(group(b.view(), name), name, open.length - remaining.length, states);
    };
    visible(s.view(), open);
    toggle(s);
    check(s);
    const hash = s.location.hash;
    const reloaded = await browser(hash);
    check(reloaded);
    await reloaded.poll(t);
    assert.equal(reloaded.location.hash, hash);
    check(reloaded);
    toggle(reloaded);
    visible(reloaded.view(), open);
    const selected = await browser(buildHash(REPO, { ...parseViewState(hash), node: 'A1' }));
    visible(selected.view(), ['A1', ...remaining]);
    panel(selected.view(), 'A1');
  });
}

function keyboard(e) {
  assert.ok(e, 'missing control');
  assert.ok(e.tag === 'button' || (e.tag === 'a' && e.attrs.href), `native control: ${e.text}`);
  assert.ok(!('disabled' in e.attrs) && Number(e.attrs.tabindex ?? 0) >= 0, `tabbable: ${e.text}`);
}
test('W16-AC-6 every header and node selection is a tabbable link or button', async () => {
  const p = parse(await page(graph(), { node: 'T1' }));
  for (const name of ['Zephyr', 'Wire', 'Core', 'Atlas', 'Store', OTHER, PENDING]) keyboard(control(group(p, name)));
  assert.deepEqual(values(outline(p), 'data-select').sort(), open);
  for (const e of by(p, 'data-select')) {
    keyboard(e);
    if (e.tag === 'a') assert.equal(e.attrs.href, HASH + '?node=' + e.attrs['data-select']);
  }
  for (const e of by(panel(p, 'T1'), 'href')) keyboard(e);
});

for (const [label, find] of [
  ['system', (p) => control(group(p, 'Zephyr'))], ['subsystem', (p) => control(group(p, 'Wire'))],
  ...Object.entries({ outline, diagram: svg, table }).map(([key, area]) => [key, (p) => get(area(p), 'data-select', 'A1')]),
]) {
  test(`W16-AC-6 ${label} keeps keyboard focus after activation and a poll redraw`, async (t) => {
    const b = await browser();
    const before = find(b.view());
    b.activate(before);
    if (before.attrs['data-select']) panel(b.view(), 'A1');
    const check = () => assert.ok(b.doc.activeElement === find(b.view()), `lost focus on ${label} control`);
    check();
    await b.poll(t);
    check();
  });
}

test('W16-AC-6 a dependency link in the details retains its own focus across a poll', async (t) => {
  const b = await browser(HASH + '?node=T1');
  const link = () => get(field(panel(b.view(), 'T1'), 'deps'), 'href', HASH + '?node=S1');
  link().focus();
  await b.poll(t);
  assert.ok(b.doc.activeElement === link(), 'lost focus on S1 in deps');
});

function truncatedGroups() {
  const r = graph();
  const prefix = 'x'.repeat(80);
  r.groups[0].system = r.groups[1].system = prefix;
  r.groups[0].subsystems[0].name = r.groups[0].subsystems[1].name = prefix;
  return r;
}

for (const [attr, hidden] of [['data-system', ['S1']], ['data-subsystem', ['P1']]]) {
  test(`W16-AC-2 W16-AC-6 second identical ${attr} collapses independently and has distinct focus keys`, async () => {
    const p = parse(await page(truncatedGroups()));
    const controls = by(outline(p), attr, 'x'.repeat(80)).map(control);
    const { parseViewState } = await import('../explorer/view.js');
    const view = parseViewState(controls[1].attrs.href);
    visible(parse(await page(truncatedGroups(), view)), open.filter((id) => !hidden.includes(id)));
    assert.notEqual(controls[0].attrs['data-focus-key'], controls[1].attrs['data-focus-key']);
  });
}

test('W16-AC-3 identical published system names retain separate bands and crossings', async () => {
  const p = parse(await page(truncatedGroups()));
  const box = get(svg(p), 'data-node', 'S1');
  const top = Number(box.attrs.transform.match(/translate\([^, ]+[, ]+([\d.]+)/)?.[1]);
  assert.ok(top >= Number(bands(p)[1].attrs.y) && top < Number(bands(p)[2].attrs.y), 'S1 in second band');
  assert.equal(get(svg(p), 'data-edge', 'S1>T1').attrs['data-cross'], 'true');
});

test('W16-AC-6 activating a disappearing blocker link moves focus to the selected node', async () => {
  const b = await browser(HASH + '?node=T1');
  b.activate(get(field(panel(b.view(), 'T1'), 'blockers'), 'href', HASH + '?node=S1'));
  panel(b.view(), 'S1');
  assert.equal(b.doc.activeElement?.attrs['data-select'], 'S1');
});

test('W16-AC-5 the displayed merge reason preserves ampersands', async () => {
  const r = graph();
  Object.assign(r.nodes.find((n) => n.id === 'T1'), { deps: [], merge_ready: false, merge_why: 'review & CI' });
  assert.match(field(panel(parse(await page(r, { node: 'T1' })), 'T1'), 'condition').text, /review & CI/);
});

test('W16-AC-6 opening a blocker excluded by the track filter focuses its details heading', async () => {
  const b = await browser(HASH + '?node=T1&track=now');
  const blockers = field(panel(b.view(), 'T1'), 'blockers');
  b.activate(one(blockers, (e) => e.attrs.href?.includes('node=P1')));
  const heading = one(panel(b.view(), 'P1'), (e) => e.tag === 'h2');
  assert.ok(heading && b.doc.activeElement === heading, 'lost focus opening filtered P1');
  assert.equal(heading.attrs.tabindex, '-1');
});

test('W16-AC-3 real crossings are distinguishable from proposed crossings and explained in the legend', async () => {
  const r = graph();
  r.spec_prs[0].added[0].deps = ['S1'];
  const p = parse(await page(r));
  const real = get(svg(p), 'data-edge', 'S1>A1');
  const proposed = get(svg(p), 'data-edge', 'S1>N1');
  assert.equal(real.attrs['data-cross'], 'true');
  assert.equal(proposed.attrs['data-ghost'], 'added');
  const crossRules = cssRules(readSite('style.css')).filter((rule) =>
    rule.selectors.some((s) => s.includes('[data-cross')));
  const dash = (edge) => crossRules.filter((rule) => rule.selectors.some((s) =>
    s.includes('[data-cross') && (!s.includes(':not([data-ghost])') || !edge.attrs['data-ghost']) &&
    (!s.replace(':not([data-ghost])', '').includes('[data-ghost') || edge.attrs['data-ghost'])))
    .map((rule) => rule.decls['stroke-dasharray']).filter(Boolean).at(-1) ?? edge.attrs['stroke-dasharray'];
  assert.notEqual(dash(real), dash(proposed), 'real and proposed crossings share the same dash pattern');
  assert.equal(dash(real), '2 3');
  assert.equal(dash(proposed), '6 4');
  assert.match(one(p, (e) => classes(e).includes('legend')).text, /dotted: system crossing; dashed: spec PR/i);
});

for (const kind of ['absent', 'empty']) {
  const r = graph();
  if (kind === 'absent') delete r.groups;
  else r.groups = [];
  const states = { ready: 2, ...wire, failed: 1 };

  test(`W16-AC-1 with ${kind} groups Unclassified includes and counts the spec PR addition`, async () => {
    const p = parse(await page(r));
    const g = group(p, OTHER);
    counts(g, OTHER, open.length, states);
    assert.deepEqual(values(outline(p), 'data-system'), [OTHER]);
    assert.deepEqual(values(g, 'data-select').sort(), open);
  });

  test(`W16-AC-2 with ${kind} groups collapsing Unclassified hides the proposal unless selected`, async () => {
    const { parseViewState } = await import('../explorer/view.js');
    const p = parse(await page(r));
    const view = parseViewState(control(group(p, OTHER)).attrs.href);
    const collapsed = parse(await page(r, view));
    visible(collapsed, []);
    counts(group(collapsed, OTHER), OTHER, open.length, states);
    visible(parse(await page(r, { ...view, node: 'N1' })), ['N1']);
  });
}

test('W16-AC-4 details link both the home issue and the separate issue for answering the question', async () => {
  const r = graph();
  Object.assign(r.nodes.find((n) => n.id === 'T1'), {
    state: 'question', pr: null, text: 'Which option?', url: `https://github.com/${REPO}/issues/71`,
  });
  const p = panel(parse(await page(r, { node: 'T1' })), 'T1');
  for (const issue of [37, 71]) assert.equal(get(p, 'href', `https://github.com/${REPO}/issues/${issue}`).tag, 'a');
});

test('W16-AC-6 a filtered blocker details heading retains focus after polling', async (t) => {
  const b = await browser(HASH + '?node=T1&track=now');
  const blockers = field(panel(b.view(), 'T1'), 'blockers');
  b.activate(one(blockers, (e) => e.attrs.href?.includes('node=P1')));
  await b.poll(t);
  const heading = one(panel(b.view(), 'P1'), (e) => e.tag === 'h2');
  assert.ok(heading && b.doc.activeElement === heading, 'lost filtered P1 heading focus after poll');
});

for (const kind of ['absent', 'empty']) {
  test(`W16-AC-1 W16-AC-3 with ${kind} groups a proposal within Unclassified has no crossing`, async () => {
    const r = graph();
    if (kind === 'absent') delete r.groups;
    else r.groups = [];
    r.spec_prs[0].added[0].deps = ['S1'];
    const edge = get(svg(parse(await page(r))), 'data-edge', 'S1>N1');
    assert.notEqual(edge.attrs['data-cross'], 'true');
  });
}

test('W16-AC-5 waiting-pr with a null PR explains the wait without inventing a number', async () => {
  const r = graph();
  r.nodes = [node('Z1', 'waiting-pr', [], { pr: null })];
  const details = panel(parse(await page(r, { node: 'Z1' })), 'Z1');
  const sentence = field(details, 'condition').text;
  assert.match(sentence, /spec (PR|pull request)/i);
  assert.doesNotMatch(sentence, /#\d+/);
});

// Records the options of each focus() on an element that mount looked up; focus() also scrolls unless told not to.
function focusCalls(b) {
  const root = b.doc.getElementById('app'), calls = [], seen = new WeakSet();
  const watch = (e) => {
    if (!e || seen.has(e)) return e;
    seen.add(e);
    const focus = e.focus;
    e.focus = (options) => { calls.push({ e, options }); focus(options); };
    return e;
  };
  const query = root.querySelector, queryAll = root.querySelectorAll;
  root.querySelector = (s) => watch(query(s));
  root.querySelectorAll = (s) => queryAll(s).map(watch);
  return calls;
}
function restoredWithoutScroll(b, calls, target) {
  assert.ok(target && b.doc.activeElement === target, 'focus restored to the expected element');
  assert.deepEqual(calls.filter((c) => c.e === target).map((c) => c.options?.preventScroll), [true],
    'focus restored with preventScroll');
}

test('W16-AC-6 restoring a focused control after a poll does not scroll the page', async (t) => {
  const b = await browser();
  const find = () => control(group(b.view(), 'Zephyr'));
  find().focus();
  const calls = focusCalls(b);
  await b.poll(t);
  restoredWithoutScroll(b, calls, find());
});

test('W16-AC-6 moving focus to the selected node does not scroll the page', async () => {
  const b = await browser(HASH + '?node=T1');
  const calls = focusCalls(b);
  b.activate(get(field(panel(b.view(), 'T1'), 'blockers'), 'href', HASH + '?node=S1'));
  assert.equal(b.doc.activeElement?.attrs['data-select'], 'S1');
  restoredWithoutScroll(b, calls, b.doc.activeElement);
});

test('W16-AC-6 moving focus to a filtered node details heading does not scroll the page', async () => {
  const b = await browser(HASH + '?node=T1&track=now');
  const calls = focusCalls(b);
  b.activate(one(field(panel(b.view(), 'T1'), 'blockers'), (e) => e.attrs.href?.includes('node=P1')));
  restoredWithoutScroll(b, calls, one(panel(b.view(), 'P1'), (e) => e.tag === 'h2'));
});

// W09-AC-1..AC-5: the throttle view's pools part, renderThrottle of site/views.js, a pure function of the data and the
// page's clock. The data's pools file is data.files['pools.json'] (scheduler/site-pools-schema.json).
//
// Expected from the implementation:
//   one element with data-pool="<name>" per pool (the card), in the file's order, holding an element with
//   data-state="<state>"; the card's text has the name, harness, reason and, with reopens, "resets in ...";
//   windows as W06's meters, history as W06's <svg> chart, spend as a meter of its sum against limit_usd;
//   the overall line first under the <h1>Throttle</h1>; no markup of the month line or the recent strip is prescribed.
// fixtures/pools/no-pools.html is renderThrottle of the base commit (9cd5ce5) on fixtures/pools/data.json.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { all, by, parse } from './dom.mjs';

const fixture = (name) => readFileSync(new URL(`./fixtures/pools/${name}`, import.meta.url), 'utf8');
const BASE = JSON.parse(fixture('data.json'));
const POOLS = JSON.parse(fixture('pools.json'));
const NOW = BASE.now;
const HOSTILE = '<script>alert(1)</script> say "hi"';

async function render(mutate, now = NOW) {
  const { renderThrottle } = await import('../views.js');
  const pools = structuredClone(POOLS);
  if (mutate) mutate(pools);
  const data = { manifest: BASE.manifest, files: { ...BASE.files, 'pools.json': pools } };
  const html = renderThrottle(data, { now, lastSuccess: NOW });
  const root = parse(html);
  const body = all(root, (e) => e.attrs.class === 'view-body')[0];
  return { html, root, body };
}
const cards = (root) => by(root, 'data-pool');
const card = (root, name) => {
  const found = by(root, 'data-pool', name);
  assert.equal(found.length, 1, `one card for the pool ${name}`);
  return found[0];
};
const meters = (el) => all(el, (e) => e.tag === 'meter' || e.attrs.role === 'meter');
const ratio = (m) => (m.tag === 'meter'
  ? Number(m.attrs.value) / Number(m.attrs.max ?? 1)
  : Number(m.attrs['aria-valuenow']) / Number(m.attrs['aria-valuemax'] ?? 100));
const near = (m, want, label) => assert.ok(Math.abs(ratio(m) - want) < 0.005, `${label}: meter at ${want} (got ${ratio(m)})`);
const charts = (el) => all(el, (e) => e.tag === 'svg');
const utcText = (s) => { const i = new Date(s * 1000).toISOString(); return `${i.slice(0, 10)} ${i.slice(11, 16)} UTC`; };
const size = (el) => 1 + all(el, () => true).length;
// the shortest element that starts with the phrase and says more than it, else the one that is the phrase
const line = (root, phrase) => {
  const els = all(root, (e) => e.text.startsWith(phrase)).sort((a, b) => a.text.length - b.text.length);
  return els.find((e) => e.text.length > phrase.length) || els[0];
};
// the largest block holding every one of the words and neither a pool card nor the overall line
const block = (root, words) => all(root, (e) => words.every((w) => e.text.includes(w)) && !('data-pool' in e.attrs) &&
  by(e, 'data-pool').length === 0 && !e.text.includes('new work can start on')).sort((a, b) => b.text.length - a.text.length || size(b) - size(a))[0];
const squash = (s) => s.replace(/\s+/g, '');

// ---- W09-AC-1
test('W09-AC-1 one data-pool card per pool, in the file\'s order, with its name, harness and reason', async () => {
  const { root } = await render();
  assert.deepEqual(cards(root).map((c) => c.attrs['data-pool']), POOLS.pools.map((p) => p.name));
  for (const p of POOLS.pools) {
    const c = card(root, p.name);
    for (const text of [p.name, p.harness, p.reason].filter(Boolean)) assert.ok(c.text.includes(text), `${p.name}: shows ${text}`);
    assert.ok(!/\b(null|undefined)\b/.test(c.text), `${p.name}: a null is not written out (${c.text})`);
  }
  const reversed = await render((d) => d.pools.reverse());
  assert.deepEqual(cards(reversed.root).map((c) => c.attrs['data-pool']), POOLS.pools.map((p) => p.name).reverse(), 'the file\'s order');
});

test('W09-AC-1 each card has a badge whose data-state is the pool\'s state (all four)', async () => {
  const { root } = await render();
  for (const p of POOLS.pools) {
    const states = by(card(root, p.name), 'data-state').map((e) => e.attrs['data-state']);
    assert.deepEqual(states, [p.state], `${p.name}: one badge with data-state="${p.state}"`);
  }
});

test('W09-AC-1 a card with reopens has a countdown from the page\'s clock, one without has none', async () => {
  const at = async (now) => (await render(null, now)).root;
  const a = await at(NOW), b = await at(NOW + 60000);
  assert.ok(card(a, 'alpha-codex').text.includes('resets in 2 h 10 min'), 'alpha-codex: reopens in 2 h 10 min');
  assert.ok(card(b, 'alpha-codex').text.includes('resets in 2 h 9 min'), 'alpha-codex: a minute later');
  assert.ok(card(a, 'mid-metered').text.includes('resets in 45 min'), 'mid-metered: reopens in 45 min');
  assert.ok(card(b, 'mid-metered').text.includes('resets in 44 min'), 'mid-metered: a minute later');
  assert.ok(!card(a, 'beta-off').text.includes('resets in'), 'beta-off: no reopens, no windows, no countdown');
});

test('W09-AC-1 with pools.json the plan\'s held panel of throttle.json is not shown', async () => {
  const { html, root } = await render();
  assert.equal(cards(root).length, POOLS.pools.length, 'the cards');
  assert.equal(by(root, 'data-held').length, 0, 'no held/open panel');
  assert.ok(!html.includes('throttle-only-reason'), 'no reason of throttle.json');
});

// ---- W09-AC-2
test('W09-AC-2 a card shows its windows as meters, with name, percentage and reset time', async () => {
  const { root } = await render();
  const z = card(root, 'zeta-sub');
  assert.equal(meters(z).length, 2, 'zeta-sub: a meter per window');
  near(meters(z)[0], 0.62, 'five_hour');
  near(meters(z)[1], 0.31, 'seven_day');
  for (const w of POOLS.pools[0].windows) {
    for (const t of [w.name, `${Math.round(w.utilization * 100)}%`, utcText(w.resets_at)]) assert.ok(z.text.includes(t), `zeta-sub: ${t}`);
  }
  const c = card(root, 'alpha-codex');
  assert.equal(meters(c).length, 1, 'alpha-codex: no meter for the window without utilization');
  near(meters(c)[0], 0.9, 'alpha-codex five_hour');
  assert.ok(c.text.includes('weekly') && c.text.includes('n/a'), 'alpha-codex: weekly reads n/a');
});

test('W09-AC-2 a card shows its history chart when the pool has one, and neither meter nor chart when it has neither', async () => {
  const { root } = await render();
  const z = card(root, 'zeta-sub');
  assert.equal(charts(z).length, 1, 'zeta-sub: a chart');
  const line_ = all(z, (e) => e.tag === 'polyline')[0];
  assert.ok(line_, 'zeta-sub: the chart\'s line');
  assert.equal(line_.attrs.points.trim().split(/\s+/).length, 3, 'one point per history entry');
  const c = card(root, 'alpha-codex');
  assert.equal(charts(c).length, 0, 'alpha-codex: no history, no chart');
  assert.ok(!c.text.includes('No history'), 'alpha-codex: no chart placeholder');
  const bare = await render((d) => { d.pools[0].windows = []; d.pools[0].history = []; });
  const b = card(bare.root, 'zeta-sub');
  assert.equal(meters(b).length, 0, 'no windows, no meter');
  assert.equal(charts(b).length, 0, 'no history, no chart');
  assert.ok(!b.text.includes('No history'), 'no chart placeholder');
});

test('W09-AC-2 a pool with an expired five_hour window shows no chart, as W06', async () => {
  const { root } = await render((d) => { d.pools[0].windows[0].resets_at = NOW / 1000 - 60; });
  const z = card(root, 'zeta-sub');
  assert.equal(charts(z).length, 0, 'no chart');
  assert.equal(meters(z).length, 1, 'only the seven_day meter');
});

test('W09-AC-2 a metered pool\'s card shows its spend against its limit', async () => {
  const { root } = await render();
  const m = card(root, 'mid-metered');
  assert.equal(meters(m).length, 1, 'one spend meter');
  near(meters(m)[0], (11.25 + 4.5 + 1.25) / 40, 'settled + unknown + reserved against the limit');
  assert.match(m.text, /\b40(\.00)?\b/, 'the limit');
  assert.ok(/\b17(\.00)?\b/.test(m.text) || ['11.25', '4.5', '1.25'].every((f) => m.text.includes(f)), `the spend (${m.text})`);
  const n = card(root, 'beta-off');
  assert.equal(meters(n).length, 0, 'no limit, no meter');
  assert.match(n.text, /\b6\.75\b/, 'the spend without a limit is still shown');
});

test('W09-AC-2 a subscription or Codex pool\'s card shows no money figure', async () => {
  const { root } = await render();
  for (const name of ['zeta-sub', 'alpha-codex']) {
    const c = card(root, name);
    assert.ok(!/\$|\bUSD\b|\bspen[dt]\b/i.test(c.text), `${name}: no money (${c.text})`);
  }
});

test('W09-AC-2 a text holding <script> or " is shown escaped', async () => {
  const { html, root } = await render((d) => {
    const p = d.pools[0];
    p.name = `n ${HOSTILE}`;
    p.harness = `h ${HOSTILE}`;
    p.reason = `r ${HOSTILE}`;
    p.state = `s ${HOSTILE}`;
    p.windows[0].name = `w ${HOSTILE}`;
    p.windows[0].status = `t ${HOSTILE}`;
    d.month.month = `m ${HOSTILE}`;
    d.recent[0].pool = `p ${HOSTILE}`;
    d.recent[0].harness = `q ${HOSTILE}`;
    d.summary.open = [`o ${HOSTILE}`];
  });
  assert.ok(!html.includes('<script'), 'no raw <script');
  assert.ok(!html.includes('say "hi"'), 'no raw quote of a data text');
  const c = card(root, `n ${HOSTILE}`);
  for (const k of ['n', 'h', 'r', 'w', 't']) assert.ok(c.text.includes(`${k} ${HOSTILE}`), `the card shows the ${k} text`);
  assert.equal(by(c, 'data-state', `s ${HOSTILE}`).length, 1, 'data-state holds the state, escaped');
  const body = all(root, (e) => e.attrs.class === 'view-body')[0];
  for (const k of ['m', 'p', 'q', 'o']) assert.ok(body.text.includes(`${k} ${HOSTILE}`), `the view shows the ${k} text`);
});

// ---- W09-AC-3
test('W09-AC-3 the first line says new work can start on: with the open pools\' names', async () => {
  const { body } = await render();
  assert.ok(body.text.startsWith('Throttle new work can start on: '), `the first line (${body.text.slice(0, 80)})`);
  assert.match(line(body, 'new work can start on:').text, /^new work can start on: zeta-sub[\s,;·]+(and )?open-second\.?$/);
  assert.ok(!body.text.includes('every pool is held'), 'not held');
});

test('W09-AC-3 with no open pool: every pool is held until the earliest reopening time', async () => {
  const at = NOW / 1000 + 2700;
  const { body } = await render((d) => { d.summary = { open: [], reopens: at }; });
  assert.ok(body.text.startsWith(`Throttle every pool is held until ${utcText(at)}`), `the first line (${body.text.slice(0, 80)})`);
  assert.ok(!body.text.includes('new work can start on'), 'nothing is open');
});

test('W09-AC-3 with no open pool and no reopening time: every pool is held', async () => {
  const { body } = await render((d) => { d.summary = { open: [], reopens: null }; });
  assert.ok(body.text.startsWith('Throttle every pool is held'), `the first line (${body.text.slice(0, 80)})`);
  assert.match(line(body, 'every pool is held').text, /^every pool is held\.?$/);
  assert.ok(!body.text.includes('new work can start on'), 'nothing is open');
});

test('W09-AC-3 with month the month\'s spend, budget and remainder show, and without it no such line', async () => {
  const full = await render();
  const month = block(full.body, ['2031-07']);
  assert.ok(month, 'the month line');
  for (const [re, what] of [[/\b12\.50?\b/, 'spend'], [/\b100(\.00)?\b/, 'budget'], [/\b87\.50?\b/, 'remainder']]) {
    assert.match(month.text, re, what);
  }
  const none = await render((d) => { d.month = null; });
  assert.ok(!none.body.text.includes('2031-07'), 'no month');
  assert.equal(size(none.body), size(full.body) - size(month), 'the whole line is gone');
  assert.equal(squash(none.body.text), squash(full.body.text.replace(month.text, '')), 'and nothing takes its place');
});

// ---- W09-AC-4
const GHOSTS = POOLS.recent.map((r) => r.pool);
test('W09-AC-4 the strip lists the pools of recent, newest first, each with its harness and age', async () => {
  const { body } = await render();
  const strip = block(body, GHOSTS);
  assert.ok(strip, 'one strip holding the recent pools');
  const at = GHOSTS.map((g) => strip.text.indexOf(g));
  assert.deepEqual([...at].sort((a, b) => a - b), at, `newest first (${strip.text})`);
  [['harn-one', 7], ['harn-two', 23], [null, 55]].forEach(([harness, mins], i) => {
    const others = GHOSTS.filter((_, j) => j !== i);
    const entry = all(strip, (e) => e.text.includes(GHOSTS[i]) && others.every((o) => !e.text.includes(o)))
      .sort((a, b) => b.text.length - a.text.length)[0];
    assert.ok(entry, `an entry for ${GHOSTS[i]}`);
    if (harness) assert.ok(entry.text.includes(harness), `${GHOSTS[i]}: harness (${entry.text})`);
    assert.match(entry.text, new RegExp(`\\b${mins} ?m`), `${GHOSTS[i]}: age (${entry.text})`);
    assert.ok(!/\bnull\b/.test(entry.text), `${GHOSTS[i]}: no null`);
  });
});

test('W09-AC-4 the strip is absent when recent is empty', async () => {
  const full = await render();
  const strip = block(full.body, GHOSTS);
  assert.ok(strip, 'the strip with recent sessions');
  const none = await render((d) => { d.recent = []; });
  assert.equal(size(none.body), size(full.body) - size(strip), 'the whole strip is gone');
  assert.equal(squash(none.body.text), squash(full.body.text.replace(strip.text, '')), 'and nothing takes its place');
});

// ---- W09-AC-5
test('W09-AC-5 with no pools.json the throttle view renders as at the node\'s base', async () => {
  const { renderThrottle } = await import('../views.js');
  const data = { manifest: BASE.manifest, files: BASE.files };
  assert.equal(renderThrottle(data, { now: NOW, lastSuccess: NOW }), fixture('no-pools.html'));
});

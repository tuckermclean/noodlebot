// W10-AC-3: the router's trail in the throttle view, renderThrottle of site/views.js on pools.json's `routes`.
//
// Expected from the implementation:
//   one element with data-section="routes", after the recent-sessions strip (data-section="recent"), shown also when
//   there is no strip; one <li> per route in the file's order with its model and pool; a route with moved_from has the
//   text "from <pool>", one without has no "from ". No `routes`, or an empty one: no trail, the html as at the base.
// fixtures/routes/base.html is renderThrottle of the base commit (cd1a41c) on fixtures/pools/{data,pools}.json.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { all, by, parse } from './dom.mjs';

const fixture = (name) => readFileSync(new URL(`./fixtures/${name}`, import.meta.url), 'utf8');
const BASE = JSON.parse(fixture('pools/data.json'));
const POOLS = JSON.parse(fixture('pools/pools.json'));
const ROUTES = JSON.parse(fixture('routes/routes.json'));
const HOSTILE = '<script>alert(1)</script> say "hi"';

async function render(routes, mutate) {
  const { renderThrottle } = await import('../views.js');
  const pools = structuredClone(POOLS);
  if (routes) pools.routes = structuredClone(routes);
  if (mutate) mutate(pools);
  const data = { manifest: BASE.manifest, files: { ...BASE.files, 'pools.json': pools } };
  const html = renderThrottle(data, { now: BASE.now, lastSuccess: BASE.now });
  return { html, root: parse(html) };
}
const trail = (root) => {
  const found = by(root, 'data-section', 'routes');
  assert.equal(found.length, 1, 'one trail (data-section="routes")');
  return found[0];
};
const items = (root) => all(trail(root), (e) => e.tag === 'li');
const lists = (rows, routes) => {
  assert.equal(rows.length, routes.length, 'a line per pick');
  routes.forEach((r, i) => {
    const t = rows[i].text;
    assert.ok(t.includes(r.model), `line ${i}: model ${r.model} (${t})`);
    assert.ok(t.replace(`from ${r.moved_from}`, '').includes(r.pool), `line ${i}: pool ${r.pool} (${t})`);
  });
};

test('W10-AC-3 the throttle view lists the picks with their model and pool, in the file\'s order', async () => {
  lists(items((await render(ROUTES)).root), ROUTES);
  const reversed = [...ROUTES].reverse();
  lists(items((await render(reversed)).root), reversed);
});

test('W10-AC-3 a moved pick is marked with its earlier pool, another is not', async () => {
  const rows = items((await render(ROUTES)).root);
  assert.equal(rows.length, ROUTES.length, 'a line per pick');
  assert.ok(rows[0].text.includes('from alpha-codex'), `the moved pick (${rows[0].text})`);
  for (const row of rows.slice(1)) assert.ok(!/\bfrom\b/.test(row.text), `not moved (${row.text})`);
});

test('W10-AC-3 the trail is under the recent-sessions strip, and is shown without a strip too', async () => {
  const { root } = await render(ROUTES);
  const sections = by(root, 'data-section').map((e) => e.attrs['data-section']);
  assert.deepEqual(sections.filter((s) => s === 'recent' || s === 'routes'), ['recent', 'routes']);
  const bare = await render(ROUTES, (d) => { d.recent = []; });
  lists(items(bare.root), ROUTES);
});

test('W10-AC-3 the trail\'s texts are escaped', async () => {
  const hostile = [{ ...ROUTES[0], role: HOSTILE, model: HOSTILE, pool: HOSTILE, moved_from: HOSTILE }];
  const { html, root } = await render(hostile);
  assert.ok(!html.includes('<script'), 'no markup from the data');
  assert.ok(items(root)[0].text.includes(`from ${HOSTILE}`), 'the text is shown as written');
});

test('W10-AC-3 without routes, or with an empty one, no trail is shown and the view is as before', async () => {
  trail((await render(ROUTES)).root); // the control: with routes there is a trail
  const before = fixture('routes/base.html');
  assert.equal((await render(null)).html, before, 'no routes');
  assert.equal((await render(null, (d) => { d.routes = []; })).html, before, 'an empty routes');
});

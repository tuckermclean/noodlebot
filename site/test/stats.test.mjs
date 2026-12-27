// W07-AC-3, AC-4, AC-5: the Models & attempts view (#/models), through createApp() with a fake fetch and clock.
// The data is W03's fixture (no stats.json: no ledger) plus, as stats.json, the counters of
// scheduler/testdata/site-w07/expected-stats.json, which scheduler/site-w07.test.sh pins site.py to.
//
// Expected from the implementation:
//   route   parseRoute('#/models...').name 'models'; the page has data-view="models"; the navigation links '#/models'
//   query   #/models?repo=<owner>/<name>&from=YYYY-MM-DD&to=YYYY-MM-DD (read with URLSearchParams; no repo: all;
//           no from/to: the last 7 days, today included)
//   filter  links with href '#/models?...repo=...' for each repository with data
//   dates   <input type="date" name="from"|"to" value min max>, min and max the first and last published day; a
//           `change` event on one (heard on #app or the document) writes it into the location's hash
//   table   <table data-role="<role>">, a <tr data-model="<model>"> per model, cells data-figure=
//           first, pass1, pass2, pass3, pass4, fail_gate, fail_review, reached_4, stopped, cost.
//           A rate cell shows its counts as "n/d" and the percentage; the cost cell "$<mean>" and the number of
//           passed slices with a known cost; a count of 0 shows a dash, no percentage, no amount.
//   none    with no stats.json, or no row in it, the text "no data yet" (any case)
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parse, all, by } from './dom.mjs';
import { loadFixture, clock, fakeFetch, gistBody } from './helper.mjs';

const NOW = Date.UTC(2026, 10, 19, 12, 0, 0);
const STATS = JSON.parse(readFileSync(new URL('../../scheduler/testdata/site-w07/expected-stats.json', import.meta.url), 'utf8'));

// stats: undefined = no stats.json in the gist
function server(stats) {
  const fx = loadFixture();
  const clk = clock(NOW);
  const body = gistBody(fx, {
    mutate: (g) => {
      delete g.files['stats.json'];
      if (stats) g.files['stats.json'] = { filename: 'stats.json', truncated: false, content: JSON.stringify(stats) };
    },
  });
  return { clk, fetch: fakeFetch(() => ({ status: 200, body }), clk) };
}

async function page(hash, stats) {
  const { createApp } = await import('../app.js');
  const { clk, fetch } = server(stats);
  const location = { search: '?gist=g1', hash };
  const app = createApp({ location, fetch, now: clk.now, hidden: clk.hidden });
  await app.start();
  return { app, location };
}

const render = async (hash, ...args) => (await page(hash, args.length ? args[0] : STATS)).app.render();

const tableOf = (html, role) => all(parse(html), (e) => e.tag === 'table' && e.attrs['data-role'] === role)[0];
function cell(html, model, figure) {
  const t = tableOf(html, 'implementer');
  assert.ok(t, 'a table data-role="implementer"');
  const row = by(t, 'data-model', model)[0];
  assert.ok(row, `a row data-model="${model}"`);
  const c = by(row, 'data-figure', figure)[0];
  assert.ok(c, `${model}: a cell data-figure="${figure}"`);
  return c.text;
}

const DASH = /[-–—]/;
// want: [n, d] for a rate, [mean, known] for the cost; d or known 0 wants a dash
function figure(html, model, name, [a, b]) {
  const t = cell(html, model, name);
  const what = `${model} ${name}: "${t}"`;
  if (b === 0) {
    assert.match(t, DASH, `${what}: a dash`);
    assert.doesNotMatch(t, /[%$]/, `${what}: no percentage or amount`);
    return;
  }
  if (name === 'cost') {
    const m = /\$\s?(\d+(?:\.\d+)?)/.exec(t);
    assert.ok(m && Math.abs(Number(m[1]) - a) < 0.001, `${what}: want $${a}`);
    assert.match(t.replace(m[0], ' '), new RegExp(`(^|\\D)${b}(\\D|$)`), `${what}: with the count ${b}`);
    return;
  }
  assert.match(t, new RegExp(`(^|\\D)${a}\\s?/\\s?${b}(\\D|$)`), `${what}: want the counts ${a}/${b}`);
  const p = /(\d+(?:\.\d+)?)\s?%/.exec(t);
  assert.ok(p && Math.abs(Number(p[1]) - (100 * a) / b) <= 0.5, `${what}: want ${((100 * a) / b).toFixed(1)}%`);
}

const NAMES = ['first', 'pass1', 'pass2', 'pass3', 'pass4', 'fail_gate', 'fail_review', 'reached_4', 'stopped', 'cost'];
function figures(html, expected) {
  for (const [model, values] of Object.entries(expected)) {
    NAMES.forEach((name, i) => figure(html, model, name, i === 0 ? values[0] : values[i - 1]));
  }
}
// per model: pass1, pass2, pass3, pass4, gate, review, reached_4, stopped, cost [mean, known]
const ALPHA_ALL_DAYS = {
  haiku: [[0, 2], [1, 2], [0, 0], [0, 0], [1, 4], [1, 4], [1, 2], [0, 2], [0.5, 1]],
  sonnet: [[1, 2], [0, 0], [0, 1], [0, 0], [2, 3], [0, 3], [0, 2], [1, 2], [1.5, 1]],
  opus: [[0, 0], [0, 0], [0, 0], [1, 1], [0, 1], [0, 1], [0, 0], [0, 0], [0, 0]],
};
const LAST_7_ALL_REPOS = {
  haiku: [[1, 2], [1, 1], [0, 0], [0, 0], [1, 3], [0, 3], [0, 2], [0, 2], [0.3, 2]],
  sonnet: [[1, 2], [0, 0], [0, 0], [0, 0], [1, 2], [0, 2], [0, 2], [1, 2], [1.5, 1]],
};
const ALPHA_10_TO_12 = {
  haiku: [[0, 2], [1, 2], [0, 0], [0, 0], [1, 4], [1, 4], [1, 2], [0, 2], [0.5, 1]],
  sonnet: [[0, 0], [0, 0], [0, 1], [0, 0], [1, 1], [0, 1], [0, 0], [0, 0], [0, 0]],
  opus: [[0, 0], [0, 0], [0, 0], [1, 1], [0, 1], [0, 1], [0, 0], [0, 0], [0, 0]],
};

const dateInput = (html, name) => all(parse(html), (e) => e.tag === 'input' && e.attrs.name === name)[0];
const query = (hash) => new URLSearchParams(hash.split('?')[1] || '');

test('W07-AC-3 #/models is a route of its own, linked from the page shell', async () => {
  const { parseRoute } = await import('../app.js');
  assert.equal(parseRoute('#/models').name, 'models');
  assert.equal(parseRoute('#/models?repo=acme/alpha').name, 'models');
  assert.ok((await render('#/')).includes('href="#/models"'), 'the repositories page links #/models');
  assert.ok((await render('#/models')).includes('data-view="models"'));
});

test('W07-AC-3 per model the pass, fail, attempt-4, stopped and cost figures, each with its counts', async () => {
  figures(await render('#/models?repo=acme/alpha&from=2026-11-10&to=2026-11-19'), ALPHA_ALL_DAYS);
});

test('W07-AC-3 by default every repository over the last 7 days, within the published days', async () => {
  const html = await render('#/models');
  figures(html, LAST_7_ALL_REPOS);
  assert.ok(!by(tableOf(html, 'implementer'), 'data-model', 'opus').some((r) => /\d%/.test(r.text)), 'opus ran before the range');
  for (const [name, value] of [['from', '2026-11-13'], ['to', '2026-11-19']]) {
    const i = dateInput(html, name);
    assert.ok(i, `a date input name="${name}"`);
    assert.deepEqual([i.attrs.type, i.attrs.value, i.attrs.min, i.attrs.max], ['date', value, '2026-11-10', '2026-11-19'], name);
  }
});

test('W07-AC-4 a repository and a date range in the query give their figures, the same after a reload', async () => {
  const hash = '#/models?repo=acme/alpha&from=2026-11-10&to=2026-11-12';
  const html = await render(hash);
  figures(html, ALPHA_10_TO_12);
  assert.equal(dateInput(html, 'from')?.attrs.value, '2026-11-10');
  assert.equal(dateInput(html, 'to')?.attrs.value, '2026-11-12');
  figures(await render(hash), ALPHA_10_TO_12); // a new app on the same address: the reload
});

test('W07-AC-4 the repository filter links keep the date range and choose the repository', async () => {
  const html = await render('#/models?from=2026-11-10&to=2026-11-12');
  const links = all(parse(html), (e) => e.tag === 'a' && (e.attrs.href || '').startsWith('#/models?')).map((e) => query(e.attrs.href));
  for (const repo of ['acme/alpha', 'acme/bravo']) {
    const q = links.find((l) => l.get('repo') === repo);
    assert.ok(q, `a link choosing ${repo}`);
    assert.deepEqual([q.get('from'), q.get('to')], ['2026-11-10', '2026-11-12'], `${repo}: keeps the range`);
  }
});

test('W07-AC-4 changing a date in the view writes it into the route query', async () => {
  const { mount } = await import('../app.js');
  const { clk, fetch } = server(STATS);
  const listeners = [];
  const listen = (type, fn) => { if (type === 'change' || type === 'input') listeners.push([type, fn]); };
  const root = { innerHTML: '', addEventListener: listen, querySelector: () => null };
  const doc = { hidden: false, getElementById: () => root, addEventListener: listen };
  const location = { search: '?gist=g1', hash: '#/models?repo=acme/alpha' };
  const win = { location, fetch, addEventListener: () => {}, setInterval: () => 0 };
  const realNow = Date.now;
  Date.now = clk.now;
  try {
    mount(doc, win);
    await new Promise((r) => setTimeout(r, 20));
    const attrs = { type: 'date', name: 'from', value: '2026-11-11' };
    const target = { ...attrs, tagName: 'INPUT', getAttribute: (n) => attrs[n] ?? null };
    target.closest = (sel) => (/input|name|date/.test(sel) ? target : null);
    for (const [type, fn] of listeners) if (type === 'change') await fn({ type, target });
  } finally {
    Date.now = realNow;
  }
  const q = query(location.hash);
  assert.ok(location.hash.startsWith('#/models?'), location.hash);
  assert.deepEqual([q.get('from'), q.get('repo')], ['2026-11-11', 'acme/alpha']);
});

test('W07-AC-5 with no stats.json, or one with no day, the view says "no data yet"', async () => {
  for (const stats of [undefined, { rows: [] }]) {
    for (const hash of ['#/models', '#/models?repo=acme/alpha&from=2026-11-10&to=2026-11-12']) {
      const html = await render(hash, stats);
      assert.ok(html.includes('data-view="models"'), `${hash}: the models view`);
      assert.match(html.replace(/<[^>]*>/g, ' '), /no data yet/i, `${hash}, stats ${JSON.stringify(stats)}`);
    }
  }
});

test('W07-AC-5 the repositories, throttle and activity views render the same with and without stats', async () => {
  for (const hash of ['#/', '#/throttle', '#/activity', '#/repo/acme/alpha']) {
    const without = await render(hash, undefined);
    for (const stats of [{ rows: [] }, STATS]) assert.equal(await render(hash, stats), without, hash);
  }
});

// A date typed on the keyboard changes the input's value after each segment's keystroke. Events sent, to the listeners
// on #app and the document alike: per keystroke `keydown`, `input`, `change`; then the interval callback with the clock
// moved on; then `focusout`, or a `keydown` with key 'Enter'.
for (const commit of ['focusout', 'Enter']) {
  test(`W07-AC-4 typing a date in the view keeps the input until ${commit}`, async () => {
    const { mount } = await import('../app.js');
    const { clk, fetch } = server(STATS);
    const listeners = [];
    const listen = (type, fn) => listeners.push([type, fn]);
    let html = '', writes = 0, timer;
    const root = {
      get innerHTML() { return html; }, set innerHTML(v) { html = v; writes += 1; },
      addEventListener: listen, querySelector: () => null,
    };
    const doc = { hidden: false, activeElement: null, getElementById: () => root, addEventListener: listen };
    const start = '#/models?repo=acme/alpha';
    const location = { search: '?gist=g1', hash: start };
    const win = { location, fetch, addEventListener: listen, setInterval: (fn) => { timer = fn; return 0; } };
    const realNow = Date.now;
    Date.now = clk.now;
    try {
      const app = mount(doc, win);
      await new Promise((r) => setTimeout(r, 20));
      const attrs = { type: 'date', name: 'from', value: '2026-11-13' };
      const target = { ...attrs, tagName: 'INPUT', getAttribute: (n) => attrs[n] ?? null };
      target.closest = (sel) => (/input|name|date/.test(sel) ? target : null);
      target.matches = (sel) => target.closest(sel) === target;
      const send = async (type, more = {}) => {
        for (const [t, fn] of listeners) if (t === type) await fn({ type, target, preventDefault: () => {}, ...more });
      };
      doc.activeElement = target;
      const before = writes;
      for (const [key, value] of [['1', '2026-11-01'], ['1', '2026-11-11']]) { // day 11, one digit at a time
        await send('keydown', { key });
        target.value = value;
        await send('input');
        await send('change');
        assert.equal(location.hash, start, `typed ${value}: the route stays while typing`);
        assert.equal(writes, before, `typed ${value}: the view is not rewritten`);
      }
      clk.advance(5 * 60 * 1000);
      await timer();
      assert.notEqual(app.render(), html, 'the clock moved on enough to change the page');
      assert.equal(writes, before, 'the periodic redraw leaves #app alone while typing');
      if (commit === 'Enter') {
        await send('keydown', { key: 'Enter' });
      } else {
        doc.activeElement = null;
        await send('focusout', { relatedTarget: null });
      }
      const q = query(location.hash);
      assert.deepEqual([q.get('from'), q.get('repo')], ['2026-11-11', 'acme/alpha'], `${commit} writes the typed date`);
      await send('hashchange');
      assert.equal(dateInput(html, 'from')?.attrs.value, '2026-11-11', `${commit}: the view shows the typed date`);
    } finally {
      Date.now = realNow;
    }
  });
}

const range = (html) => [dateInput(html, 'from')?.attrs.value, dateInput(html, 'to')?.attrs.value];

// The page's clock is a UTC day behind the newest published day (the publisher's local day is ahead of UTC).
test('W07-AC-4 with no to in the query the range ends on the newest published day, not the browser UTC date', async () => {
  const { createApp } = await import('../app.js');
  const { fetch, clk } = server(STATS);
  clk.advance(Date.UTC(2026, 10, 18, 23, 30, 0) - NOW);
  const app = createApp({ location: { search: '?gist=g1', hash: '#/models' }, fetch, now: clk.now, hidden: clk.hidden });
  await app.start();
  const html = app.render();
  assert.deepEqual(range(html), ['2026-11-13', '2026-11-19']);
  figures(html, LAST_7_ALL_REPOS);
});

// Published days from 2026-09-30 to 2026-12-01, so a nonexistent date in October or November lies between them.
const WIDE = { ...STATS, rows: [...STATS.rows, { ...STATS.rows[0], day: '2026-09-30' }, { ...STATS.rows[0], day: '2026-12-01' }] };
for (const [query_, want] of [
  ['to=2026-10-99', ['2026-11-25', '2026-12-01']],
  ['to=2026-11-99', ['2026-11-25', '2026-12-01']],
  ['to=2026-11-31', ['2026-11-25', '2026-12-01']],
  ['from=2026-10-99&to=2026-11-19', ['2026-11-13', '2026-11-19']],
]) {
  test(`W07-AC-4 a date that does not exist is ignored: ${query_}`, async () => {
    let html;
    await assert.doesNotReject(async () => { html = await render(`#/models?${query_}`, WIDE); });
    assert.deepEqual(range(html), want);
  });
}

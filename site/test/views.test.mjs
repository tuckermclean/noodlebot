// W03-AC-1 (escaping), W03-AC-4 and W03-AC-5: the views of site/views.js, pure functions from data to an HTML
// string, rendered from the fixture data (built by site.py from scheduler/testdata/site, see helper.mjs).
// Each test imports the module itself, so a missing module fails each case on its own line.
//
// Expected from the implementation:
//   site/views.js   an ES module of pure functions, no DOM, no clock of its own
//     export escapeHtml(s) -> string      escapes & < > " ' ; non-strings are turned into strings first
//     export ageText(seconds, nowMs) -> string
//         "<n> minutes ago", n = whole minutes between the epoch-seconds value and nowMs (floor, never negative)
//     export isStale({seen, lastSuccess, now}) -> boolean
//         seen = the manifest's `seen` (epoch seconds), lastSuccess and now in ms. True exactly when
//         now - seen*1000 > 20 minutes, or lastSuccess is null, or now - lastSuccess > 5 minutes.
//     data = {manifest, files} as poller.state.data (files keyed by gist file name: 'throttle.json',
//     'activity.json', 'repo.<owner>.<name>.json'); ctx = {now (ms), lastSuccess (ms or null), ...} per view:
//     export renderRepos(data, ctx)     the default route: a link href="#/repo/<owner>/<name>" per repository
//     export renderThrottle(data, ctx)
//     export renderActivity(data, ctx)  ctx.repo: '<owner>/<name>' filters the events (only)
//     export renderRepo(data, ctx)      ctx.repo: '<owner>/<name>'; ctx.sort: 'id'|'name'|'track'|'state'|'deps'|
//                                       'starts' (default order: the data's), ctx.dir: 'asc' (default) | 'desc'
//     Every one returns a root element carrying data-view="repos|throttle|activity|repo" and
//     data-stale="true|false" (isStale of the data's manifest.seen, ctx.lastSuccess and ctx.now), and shows
//     "updated <ageText>" and "seen <ageText>" (the manifest's updated and seen) as text.
//     Throttle: a window per entry of throttle.windows (its name, utilization as "<n>%", reset time as
//       "YYYY-MM-DD HH:MM UTC"), data-held="true|false" on the root and the word "held" with the reason, or the
//       word "open" (and not "held"), and an inline <svg> with one <polyline points="x,y x,y ..."> of the history
//       and <text> axis labels of its first and last time as "HH:MM" UTC.
//     Activity: <section data-section="events|prs|triage|deploys">: events newest first (the data's order is
//       newest first: it is displayed as given, only the repository filter applies), every repository's open PRs
//       with their mergeable state, the triage issues with state and link, the deploys (version, previous,
//       rejected, events).
//     Repo: <section data-section="prs"> of the open PRs; <table data-table="nodes"> with <th data-sort="<column>">
//       headers and one <tr data-node="<ID>"> per node, cells in the order id, name, track, state (+ details: the
//       text, the PR, the issue, the mergeable state, waiting_for), deps, starts.
//     Links: https://github.com/<owner>/<name>/pull/<n>, .../issues/<n>, .../blob/main/nodes/<ID>-<name>.md
import test from 'node:test';
import assert from 'node:assert/strict';
import { loadFixture } from './helper.mjs';
import { all, by, parse } from './dom.mjs';

const MIN = 60000;
const text = (html) => html.replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ');
const hrefs = (html) => [...html.matchAll(/href="([^"]*)"/g)].map((m) => m[1].replace(/&amp;/g, '&'));
const section = (html, name) => {
  const m = html.match(new RegExp(`<section[^>]*data-section="${name}"[^>]*>([\\s\\S]*?)</section>`));
  assert.ok(m, `a <section data-section="${name}">`);
  return m[1];
};
const clone = (x) => JSON.parse(JSON.stringify(x));

async function setup() {
  const views = await import('../views.js');
  const fx = loadFixture();
  const data = { manifest: fx.manifest, files: fx.files };
  const ctx = { now: fx.manifest.seen * 1000 + MIN, lastSuccess: fx.manifest.seen * 1000 + MIN };
  return { views, fx, data, ctx };
}
const rows = (html) => [...html.matchAll(/<tr[^>]*data-node="([^"]*)"/g)].map((m) => m[1]);

// ---- W03-AC-1: escaping in every view
test('W03-AC-1 escapeHtml escapes & < > " and \'', async () => {
  const { escapeHtml } = await import('../views.js');
  assert.equal(escapeHtml('<script>alert(1)</script>'), '&lt;script&gt;alert(1)&lt;/script&gt;');
  assert.equal(escapeHtml('a"b'), 'a&quot;b');
  assert.equal(escapeHtml('a&b'), 'a&amp;b');
  assert.ok(!escapeHtml("it's").includes("'"));
});

test('W03-AC-1 a text from the data holding <script> or " is shown escaped in the activity, repository and throttle views', async () => {
  const { views, fx, data, ctx } = await setup();
  const X = fx.hostile.script;
  const html = {
    activity: views.renderActivity(data, ctx),
    alpha: views.renderRepo(data, { ...ctx, repo: 'acme/alpha' }),
  };
  for (const [name, h] of Object.entries(html)) {
    assert.ok(!h.includes(X), `${name}: no raw ${X}`);
    assert.doesNotMatch(h, /<script/i, `${name}: no <script tag`);
    assert.ok(h.includes('&lt;script&gt;alert(1)&lt;/script&gt;'), `${name}: the planted text, escaped`);
    assert.ok(h.includes('&quot;'), `${name}: the quote, escaped`);
  }
  assert.ok(html.activity.includes('event with &lt;script&gt;alert(1)&lt;/script&gt; and a &quot; quote'), 'the event line');
  assert.ok(html.activity.includes('Triage asks &lt;script&gt;alert(1)&lt;/script&gt; &quot;'), 'the triage question');
  assert.ok(html.alpha.includes('gave up: &lt;script&gt;alert(1)&lt;/script&gt; and &quot;'), 'the failure of a node');
  assert.ok(html.alpha.includes('node/P01-&lt;script&gt;alert(1)&lt;/script&gt;&quot;'), 'the branch of a PR');
  // the same texts in the places the throttle and repositories views show: reason, window status, repository name
  const d2 = clone(data);
  d2.files['throttle.json'].reason = `${X} and "`;
  d2.files['throttle.json'].windows[0].status = `${X}"`;
  d2.files['repo.acme.alpha.json'].repo = `acme/${X}"`;
  const th = views.renderThrottle(d2, ctx);
  assert.doesNotMatch(th, /<script/i);
  assert.ok(th.includes('&lt;script&gt;alert(1)&lt;/script&gt; and &quot;'), 'the throttle reason, escaped');
  const rp = views.renderRepos(d2, ctx);
  assert.doesNotMatch(rp, /<script/i);
  for (const tag of rp.match(/<[^<>]*>/g)) assert.equal((tag.match(/"/g) || []).length % 2, 0, `no attribute is broken out of by a quote: ${tag.slice(0, 80)}`);
  assert.ok(rp.includes('&lt;script&gt;'), 'the repository name, escaped');
  for (const h of [th, rp, views.renderActivity(d2, ctx), views.renderRepo(d2, { ...ctx, repo: `acme/${X}"` })]) {
    assert.doesNotMatch(h, /<script/i);
  }
});

// ---- W03-AC-4
test('W03-AC-4 ageText gives whole minutes: "<n> minutes ago"', async () => {
  const { ageText } = await import('../views.js');
  const s = 1700001000;
  assert.equal(ageText(s, s * 1000 + 5 * MIN), '5 minutes ago');
  assert.equal(ageText(s, s * 1000 + 5 * MIN + 59000), '5 minutes ago');
  assert.equal(ageText(s, s * 1000 + 90 * MIN), '90 minutes ago');
  assert.equal(ageText(s, s * 1000 + 3 * MIN), '3 minutes ago');
});

test('W03-AC-4 isStale is true exactly when seen is over 20 minutes old or the last success over 5 minutes old', async () => {
  const { isStale } = await import('../views.js');
  const seen = 1700001000, S = seen * 1000;
  const c = (age, last) => isStale({ seen, now: S + age, lastSuccess: S + age - last });
  assert.equal(c(10 * MIN, MIN), false, 'fresh');
  assert.equal(c(20 * MIN, MIN), false, 'seen exactly 20 minutes old');
  assert.equal(c(20 * MIN + 1000, MIN), true, 'seen over 20 minutes old');
  assert.equal(c(21 * MIN, 0), true, 'seen over 20 minutes old, success now');
  assert.equal(c(10 * MIN, 5 * MIN), false, 'success exactly 5 minutes old');
  assert.equal(c(10 * MIN, 5 * MIN + 1000), true, 'success over 5 minutes old');
  assert.equal(c(10 * MIN, 30 * MIN), true, 'success long ago');
  assert.equal(isStale({ seen, now: S + MIN, lastSuccess: null }), true, 'no successful request');
});

test('W03-AC-4 every view shows the manifest updated and seen as ages', async () => {
  const { views, data, ctx } = await setup();
  const d = clone(data);
  d.manifest.updated = d.manifest.seen - 120;
  const c = { ...ctx, now: d.manifest.seen * 1000 + 8 * MIN, lastSuccess: d.manifest.seen * 1000 + 8 * MIN };
  const all = {
    repos: views.renderRepos(d, c), throttle: views.renderThrottle(d, c), activity: views.renderActivity(d, c),
    repo: views.renderRepo(d, { ...c, repo: 'acme/alpha' }),
  };
  for (const [name, h] of Object.entries(all)) {
    const t = text(h);
    assert.ok(t.includes('updated 10 minutes ago'), `${name}: updated 10 minutes ago`);
    assert.ok(t.includes('seen 8 minutes ago'), `${name}: seen 8 minutes ago`);
    assert.ok(h.includes(`data-view="${name}"`), `${name}: data-view`);
  }
});

test('W03-AC-4 every view is marked stale exactly when seen is over 20 minutes old or the last success over 5 minutes old', async () => {
  const { views, data } = await setup();
  const S = data.manifest.seen * 1000;
  const render = {
    repos: (c) => views.renderRepos(data, c), throttle: (c) => views.renderThrottle(data, c),
    activity: (c) => views.renderActivity(data, c), repo: (c) => views.renderRepo(data, { ...c, repo: 'acme/alpha' }),
  };
  const cases = [
    [10 * MIN, 1 * MIN, 'false'], [20 * MIN, 1 * MIN, 'false'], [20 * MIN + 1000, 1 * MIN, 'true'],
    [10 * MIN, 5 * MIN, 'false'], [10 * MIN, 5 * MIN + 1000, 'true'], [30 * MIN, 30 * MIN, 'true'],
  ];
  for (const [name, r] of Object.entries(render)) {
    for (const [age, sinceOk, stale] of cases) {
      const html = r({ now: S + age, lastSuccess: S + age - sinceOk });
      assert.ok(html.includes(`data-stale="${stale}"`), `${name}: seen ${age / 1000}s, last success ${sinceOk / 1000}s ago -> data-stale="${stale}"`);
      assert.ok(!html.includes(`data-stale="${stale === 'true' ? 'false' : 'true'}"`), `${name}: one stale mark only`);
    }
  }
});

// ---- W03-AC-5: the throttle view
test('W03-AC-5 the throttle view shows both windows with utilization and reset time, held with its reason, and the history line', async () => {
  const { views, data, ctx } = await setup();
  const html = views.renderThrottle(data, ctx);
  const t = text(html);
  const thr = data.files['throttle.json'];
  const utc = (s) => { const i = new Date(s * 1000).toISOString(); return `${i.slice(0, 10)} ${i.slice(11, 16)} UTC`; };
  assert.equal(thr.windows.length, 2);
  for (const w of thr.windows) {
    assert.ok(t.includes(w.name), `the window ${w.name}`);
    assert.ok(t.includes(`${Math.round(w.utilization * 100)}%`), `${w.name}: utilization ${Math.round(w.utilization * 100)}%`);
    assert.ok(t.includes(utc(w.resets_at)), `${w.name}: reset time ${utc(w.resets_at)}`);
  }
  assert.ok(html.includes('data-held="true"'));
  assert.match(t, /\bheld\b/);
  assert.ok(t.includes(thr.reason), 'the reason');
  assert.equal((html.match(/<svg\b/g) || []).length, 1, 'one inline svg');
  const pl = html.match(/<polyline[^>]*\spoints="([^"]*)"/);
  assert.ok(pl, 'a <polyline points="...">');
  const pts = pl[1].trim().split(/\s+/);
  assert.equal(pts.length, thr.history.length, 'one point per history sample');
  assert.ok(pts.every((p) => /^-?\d+(\.\d+)?,-?\d+(\.\d+)?$/.test(p)), 'x,y pairs');
  const xs = pts.map((p) => Number(p.split(',')[0]));
  assert.ok(xs.every((x, i) => i === 0 || x > xs[i - 1]), 'time runs along x');
  const labels = [...html.matchAll(/<text[^>]*>([^<]*)<\/text>/g)].map((m) => m[1]);
  const hm = (s) => new Date(s * 1000).toISOString().slice(11, 16);
  assert.ok(labels.some((l) => l.includes(hm(thr.history[0].t))), 'the axis labels the first time');
  assert.ok(labels.some((l) => l.includes(hm(thr.history.at(-1).t))), 'the axis labels the last time');
});

// ---- W11-AC-4: re-render the same throttle snapshot across the five-hour reset.
const w11Reset = 1700005000;

async function w11Throttle() {
  const { views, data, ctx } = await setup();
  data.files['throttle.json'] = {
    held: false,
    windows: [
      { name: 'five_hour', utilization: 0.62, status: 'rejected', resets_at: w11Reset, observed_at: 1700000400 },
      { name: 'seven_day', utilization: 0.31, status: 'allowed_warning', resets_at: 1700400000, observed_at: 1700004600 },
    ],
    history: [{ t: 1700000400, u: 0.58 }, { t: 1700004600, u: 0.62 }],
  };
  return { data, render: (now) => parse(views.renderThrottle(data, { ...ctx, now })) };
}

function w11Window(root, name) {
  const windows = by(root, 'data-window', name);
  assert.equal(windows.length, 1, `one window for ${name}`);
  return windows[0];
}
const w11Meters = (el) => all(el, (e) => e.tag === 'meter' || e.attrs.role === 'meter');

test('W11-AC-4 a current five-hour window shows its reading and observation', async () => {
  const { render } = await w11Throttle();
  const win = w11Window(render(w11Reset * 1000 - MIN), 'five_hour');
  assert.match(win.text, /62%/);
  assert.equal(w11Meters(win).length, 1);
  assert.match(win.text, /2023-11-14 23:36 UTC/);
  assert.match(win.text, /resets in 1 min/);
  assert.match(win.text, /\brejected\b/);
  assert.match(win.text, /2023-11-14 22:20 UTC/, 'time of the five-hour observation');
});

for (const snapshot of ['cached', 'already expired']) {
  test(`W11-AC-4 the ${snapshot} five-hour window shows Unknown and its observation at reset`, async () => {
    const { data, render } = await w11Throttle();
    if (snapshot === 'already expired') {
      Object.assign(data.files['throttle.json'].windows[0], { utilization: null, status: null });
      data.files['throttle.json'].history = [];
    } else {
      assert.match(w11Window(render(w11Reset * 1000 - 1), 'five_hour').text, /62%/);
    }
    const win = w11Window(render(w11Reset * 1000), 'five_hour');
    assert.match(win.text, /\bUnknown\b/);
    assert.match(win.text, /2023-11-14 22:20 UTC/);
    assert.equal(w11Meters(win).length, 0);
    assert.doesNotMatch(win.text, /%|\brejected\b|resets in/);
  });
}

test('W11-AC-4 the five-hour window renders across reset without an unformattable observation', async () => {
  const { data, render } = await w11Throttle();
  data.files['throttle.json'].windows[0].observed_at = 8640000000001;

  let current;
  assert.doesNotThrow(() => { current = render(w11Reset * 1000 - MIN); }, 'the throttle page renders before reset');
  const currentWindow = w11Window(current, 'five_hour');
  assert.match(currentWindow.text, /62%/);
  assert.equal(w11Meters(currentWindow).length, 1);
  assert.match(currentWindow.text, /2023-11-14 23:36 UTC/);
  assert.match(currentWindow.text, /resets in 1 min/);
  assert.match(currentWindow.text, /\brejected\b/);
  assert.doesNotMatch(currentWindow.text, /\bobserved\b/i, 'the current window omits the unavailable timestamp');

  let expired;
  assert.doesNotThrow(() => { expired = render(w11Reset * 1000); }, 'the throttle page renders at reset');
  const expiredWindow = w11Window(expired, 'five_hour');
  assert.match(expiredWindow.text, /\bUnknown\b/);
  assert.equal(w11Meters(expiredWindow).length, 0);
  assert.doesNotMatch(expiredWindow.text, /%|\brejected\b|resets in/);
  assert.doesNotMatch(expiredWindow.text, /\bobserved\b/i, 'the expired window omits the unavailable timestamp');
});

test('W11-AC-4 the full extended-year observation is shown before and at reset', async () => {
  const { data, render } = await w11Throttle();
  data.files['throttle.json'].windows[0].observed_at = 253402300800;

  const current = w11Window(render(w11Reset * 1000 - 1), 'five_hour');
  const expired = w11Window(render(w11Reset * 1000), 'five_hour');
  const observation = /observed \+010000-01-01 00:00 UTC/;
  assert.match(current.text, observation, 'observation before reset');
  assert.match(expired.text, observation, 'observation at reset');
});

test('W11-AC-4 the cached current history chart clears exactly at reset', async () => {
  const { render } = await w11Throttle();
  assert.equal(all(render(w11Reset * 1000 - 1), (e) => e.tag === 'polyline').length, 1);
  assert.equal(all(render(w11Reset * 1000), (e) => e.tag === 'polyline' || e.tag === 'polygon').length, 0);
});

test('W11-AC-4 the weekly window stays current when the five-hour window resets', async () => {
  const { render } = await w11Throttle();
  const win = w11Window(render(w11Reset * 1000), 'seven_day');
  assert.match(win.text, /31%/);
  assert.equal(w11Meters(win).length, 1);
  assert.match(win.text, /2023-11-19 13:20 UTC/);
  assert.match(win.text, /resets in/);
  assert.match(win.text, /\ballowed_warning\b/);
  assert.match(win.text, /2023-11-14 23:30 UTC/, 'time of the weekly observation');
});

test('W11-AC-4 the weekly window also expires at its own reset', async () => {
  const { render } = await w11Throttle();
  const win = w11Window(render(1700400000 * 1000), 'seven_day');
  assert.match(win.text, /\bUnknown\b/);
  assert.match(win.text, /2023-11-14 23:30 UTC/);
  assert.equal(w11Meters(win).length, 0);
  assert.doesNotMatch(win.text, /%|\ballowed_warning\b|resets in/);
});

test('W03-AC-5 the throttle view says open, without a hold reason, when the throttle does not hold', async () => {
  const { views, data, ctx } = await setup();
  const d = clone(data);
  d.files['throttle.json'].held = false;
  d.files['throttle.json'].reason = null;
  const html = views.renderThrottle(d, ctx);
  const t = text(html);
  assert.ok(html.includes('data-held="false"'));
  assert.match(t, /\bopen\b/);
  assert.doesNotMatch(t, /\bheld\b/);
  assert.ok(!t.includes('projected 95%'));
  assert.ok(views.renderThrottle(data, ctx).includes('data-held="true"'));
});

// ---- W03-AC-5: the activity view
test('W03-AC-5 the activity view shows the events newest first, and only one repository\'s when filtered', async () => {
  const { views, data, ctx } = await setup();
  const ev = data.files['activity.json'].events;
  const ev1 = section(views.renderActivity(data, ctx), 'events');
  const t = text(ev1);
  const order = ['bravo newest event', 'bravo older event', 'not deployed: make test failed on d2', 'deployed c1..d1 (version v0.1)', 'event with', 'node started'];
  const at = order.map((s) => t.indexOf(s));
  assert.ok(at.every((i) => i >= 0), 'every event is shown');
  assert.deepEqual([...at].sort((a, b) => a - b), at, 'newest first');
  assert.equal(ev.length, order.length);
  const bravo = section(views.renderActivity(data, { ...ctx, repo: 'acme/bravo' }), 'events');
  assert.ok(text(bravo).includes('bravo newest event') && text(bravo).includes('bravo older event'));
  assert.ok(!text(bravo).includes('node started') && !text(bravo).includes('deployed c1'), 'no event of acme/alpha');
  const alpha = text(section(views.renderActivity(data, { ...ctx, repo: 'acme/alpha' }), 'events'));
  assert.ok(alpha.includes('node started') && !alpha.includes('bravo'), 'only acme/alpha events');
  const nb = text(section(views.renderActivity(data, { ...ctx, repo: 'acme/alpha' }), 'events'));
  assert.ok(nb.indexOf('not deployed') < nb.indexOf('node started'), 'newest first within the filter');
});

test('W03-AC-5 the activity view shows the open PRs of every repository with their mergeable state and links', async () => {
  const { views, data, ctx } = await setup();
  const html = views.renderActivity(data, ctx);
  const prs = section(html, 'prs');
  const t = text(prs);
  assert.ok(t.includes('#51') && t.includes('MERGEABLE'), 'PR 51 and its state');
  assert.ok(t.includes('#52') && t.includes('CONFLICTING'), 'PR 52 and its state');
  assert.ok(t.includes('acme/alpha'), 'the repository of the PRs');
  const h = hrefs(prs);
  assert.ok(h.includes('https://github.com/acme/alpha/pull/51'));
  assert.ok(h.includes('https://github.com/acme/alpha/pull/52'));
});

test('W03-AC-5 the activity view shows the triage issues with state and link, and the deploys', async () => {
  const { views, data, ctx } = await setup();
  const html = views.renderActivity(data, ctx);
  const tr = section(html, 'triage');
  const tt = text(tr);
  assert.ok(tt.includes('#23') && tt.includes('question'), 'issue 23 and its state');
  assert.ok(tt.includes('#24') && tt.includes('answered'), 'issue 24 and its state');
  assert.ok(hrefs(tr).includes('https://github.com/acme/alpha/issues/23'));
  assert.ok(hrefs(tr).includes('https://github.com/acme/alpha/issues/24'));
  const dp = text(section(html, 'deploys'));
  const d = data.files['activity.json'].deploy;
  assert.ok(dp.includes(d.version), 'the deployed version');
  assert.ok(dp.includes(d.previous), 'the previous commit');
  for (const r of d.rejected) assert.ok(dp.includes(r), 'a rejected commit');
  for (const e of d.events) assert.ok(dp.includes(e.text), `the deploy event ${e.text}`);
});

// ---- W03-AC-5: the repository view
test('W03-AC-5 the repository view shows every node with its state and details', async () => {
  const { views, data, ctx } = await setup();
  const repo = data.files['repo.acme.alpha.json'];
  const html = views.renderRepo(data, { ...ctx, repo: 'acme/alpha', view: { done: true } });
  assert.deepEqual([...rows(html)].sort(), repo.nodes.map((n) => n.id).sort(), 'one row per node');
  const row = (id) => {
    const m = html.match(new RegExp(`<tr[^>]*data-node="${id}"[^>]*>([\\s\\S]*?)</tr>`));
    assert.ok(m, `row ${id}`);
    return m[1];
  };
  for (const n of repo.nodes) {
    const r = row(n.id), t = text(r);
    assert.ok(t.includes(n.id) && t.includes(n.name) && t.includes(n.track), `${n.id}: id, name, track`);
    assert.ok(t.includes(n.state), `${n.id}: state ${n.state}`);
    for (const d of n.deps) assert.ok(t.includes(d), `${n.id}: dep ${d}`);
    assert.ok(t.includes(String(n.starts)), `${n.id}: starts`);
  }
  assert.ok(text(row('F01')).includes('gave up:'), 'F01 shows its failure text');
  assert.ok(hrefs(row('Q01')).includes('https://github.com/acme/alpha/issues/12'), 'Q01 links its issue');
  assert.ok(hrefs(row('S01')).includes('https://github.com/acme/alpha/pull/51'), 'S01 links its PR');
  assert.ok(hrefs(row('P01')).includes('https://github.com/acme/alpha/pull/52') && text(row('P01')).includes('CONFLICTING'), 'P01: PR and mergeable state');
  assert.ok(text(row('Y01')).includes('M02'), 'Y01 shows what it waits for');
  assert.ok(text(row('M01')).includes('merged'));
});

test('W03-AC-5 the repository view sorts by every column, ascending and descending', async () => {
  const { views, data, ctx } = await setup();
  const repo = data.files['repo.acme.alpha.json'];
  const byId = Object.fromEntries(repo.nodes.map((n) => [n.id, n]));
  const key = {
    id: (n) => n.id, name: (n) => n.name, track: (n) => n.track, state: (n) => n.state,
    deps: (n) => n.deps.join(','), starts: (n) => n.starts,
  };
  const h0 = views.renderRepo(data, { ...ctx, repo: 'acme/alpha' });
  for (const col of Object.keys(key)) assert.ok(new RegExp(`<th[^>]*data-sort="${col}"`).test(h0), `header of ${col} is sortable`);
  for (const col of Object.keys(key)) {
    for (const dir of ['asc', 'desc']) {
      const html = views.renderRepo(data, { ...ctx, repo: 'acme/alpha', sort: col, dir, view: { done: true } });
      const ids = rows(html);
      assert.equal(ids.length, repo.nodes.length, `${col} ${dir}: every node`);
      const ks = ids.map((id) => key[col](byId[id]));
      for (let i = 1; i < ks.length; i++) {
        const c = typeof ks[i] === 'number' ? ks[i - 1] - ks[i] : ks[i - 1] < ks[i] ? -1 : ks[i - 1] > ks[i] ? 1 : 0;
        assert.ok(dir === 'asc' ? c <= 0 : c >= 0, `${col} ${dir}: ${ids[i - 1]} before ${ids[i]}`);
      }
    }
  }
  const asc = rows(views.renderRepo(data, { ...ctx, repo: 'acme/alpha', sort: 'id', dir: 'asc' }));
  const desc = rows(views.renderRepo(data, { ...ctx, repo: 'acme/alpha', sort: 'id', dir: 'desc' }));
  assert.notDeepEqual(asc, desc);
  assert.equal(asc[0], 'A01');
  assert.equal(desc[0], 'Z01');
});

test('W03-AC-5 the repository view shows the open PRs', async () => {
  const { views, data, ctx } = await setup();
  const html = views.renderRepo(data, { ...ctx, repo: 'acme/alpha' });
  const prs = section(html, 'prs');
  const t = text(prs);
  assert.ok(t.includes('#51') && t.includes('MERGEABLE') && t.includes('#52') && t.includes('CONFLICTING'));
  assert.ok(hrefs(prs).includes('https://github.com/acme/alpha/pull/51'));
  assert.ok(hrefs(prs).includes('https://github.com/acme/alpha/pull/52'));
  assert.ok(!text(section(views.renderRepo(data, { ...ctx, repo: 'acme/bravo' }), 'prs')).includes('#51'), 'another repository has none of them');
});

test('W03-AC-5 every PR, issue and node link points at the GitHub URL of change 4', async () => {
  const { views, data, ctx } = await setup();
  const repo = data.files['repo.acme.alpha.json'];
  const html = views.renderRepo(data, { ...ctx, repo: 'acme/alpha', view: { done: true } });
  const h = hrefs(html);
  for (const n of repo.nodes) {
    assert.ok(h.includes(`https://github.com/acme/alpha/blob/main/nodes/${n.id}-${n.name}.md`), `node ${n.id} links its spec`);
  }
  const gh = h.filter((x) => x.startsWith('https://github.com/'));
  const allowed = [/^https:\/\/github\.com\/acme\/alpha\/pull\/\d+$/, /^https:\/\/github\.com\/acme\/alpha\/issues\/\d+$/,
    /^https:\/\/github\.com\/acme\/alpha\/blob\/main\/nodes\/[A-Z]\d+-[a-z0-9-]+\.md$/];
  for (const x of gh) assert.ok(allowed.some((re) => re.test(x)), `${x} is a PR, issue or node URL`);
  const act = hrefs(views.renderActivity(data, ctx)).filter((x) => x.startsWith('https://github.com/'));
  assert.ok(act.length >= 4);
  for (const x of act) assert.match(x, /^https:\/\/github\.com\/acme\/(alpha|bravo)\/(pull|issues)\/\d+$/, `${x} in the activity view`);
  const bravo = hrefs(views.renderRepo(data, { ...ctx, repo: 'acme/bravo' }));
  assert.ok(bravo.includes('https://github.com/acme/bravo/blob/main/nodes/B01-' + data.files['repo.acme.bravo.json'].nodes[0].name + '.md'));
});

test('W03-AC-1 the repositories view lists each repository with a link to its route', async () => {
  const { views, data, ctx } = await setup();
  const h = hrefs(views.renderRepos(data, ctx));
  assert.ok(h.includes('#/repo/acme/alpha') && h.includes('#/repo/acme/bravo'));
  assert.ok(h.includes('#/throttle') && h.includes('#/activity'), 'the navigation');
});

// ---- A02-AC-4: the states imported and pinned in the repositories card, the node table and the explorer
{
  const { readFileSync } = await import('node:fs');
  const mkn = (id, deps, state) => ({
    id, name: `${id.toLowerCase()}-name`, track: 'now', deps, unlocks: [], summary: `summary of ${id}`, size: null, has_spec: false,
    criteria: [], starts: 0, state, pr: null, started: null, text: null, url: null, mergeable: null, waiting_for: [],
  });
  // two merged, one imported, one pinned, one ready, one waiting: four are done
  const NODES = () => [mkn('M1', [], 'merged'), mkn('M2', ['M1'], 'merged'), mkn('I1', [], 'imported'), mkn('P1', ['I1'], 'pinned'),
    mkn('R1', ['P1'], 'ready'), mkn('W1', ['R1'], 'waiting')];
  const withNodes = async (nodes) => {
    const s = await setup();
    const d = clone(s.data);
    d.files['repo.acme.alpha.json'].nodes = nodes;
    return { ...s, d };
  };
  const card = (html, repo) => {
    const m = html.match(new RegExp(`<li[^>]*data-card="${repo}"[^>]*>([\\s\\S]*?)</li>`));
    assert.ok(m, `a card for ${repo}`);
    return m[1];
  };

  test('A02-AC-4 the repositories card counts imported and pinned nodes as done', async () => {
    const { views, d, ctx } = await withNodes(NODES());
    const c = card(views.renderRepos(d, ctx), 'acme/alpha');
    const m = c.match(/<p class="count">\s*(\d+) of (\d+)/);
    assert.ok(m, `a count line, got ${c.slice(0, 300)}`);
    assert.equal(`${m[1]} of ${m[2]}`, '4 of 6');
  });

  test('A02-AC-4 the card counts only merged nodes as done when there is no imported or pinned node', async () => {
    const { views, d, ctx } = await withNodes([mkn('M1', [], 'merged'), mkn('R1', ['M1'], 'ready'), mkn('W1', ['R1'], 'waiting')]);
    const m = card(views.renderRepos(d, ctx), 'acme/alpha').match(/<p class="count">\s*(\d+) of (\d+)/);
    assert.ok(m);
    assert.equal(`${m[1]} of ${m[2]}`, '1 of 3');
  });

  test('A02-AC-4 the card shows a bar segment of its own for imported and pinned, in their own colours', async () => {
    const { views, d, ctx } = await withNodes(NODES());
    const c = card(views.renderRepos(d, ctx), 'acme/alpha');
    for (const s of ['imported', 'pinned']) {
      const m = c.match(new RegExp(`<span class="seg" data-state="${s}"[^>]*style="([^"]*)"`));
      assert.ok(m, `a ${s} segment`);
      assert.ok(m[1].includes(`var(--state-${s})`), `${s} segment colour: ${m[1]}`);
    }
  });

  test('A02-AC-4 the repository view shows the badges imported and pinned in the node table', async () => {
    const { views, d, ctx } = await withNodes(NODES());
    const html = views.renderRepo(d, { ...ctx, repo: 'acme/alpha', view: { done: true } });
    for (const [id, s] of [['I1', 'imported'], ['P1', 'pinned']]) {
      const m = html.match(new RegExp(`<tr[^>]*data-node="${id}"[^>]*>([\\s\\S]*?)</tr>`));
      assert.ok(m, `a row for ${id}`);
      assert.ok(m[1].includes(`data-badge="${s}"`) && m[1].includes(`var(--state-${s})`), `${id}: a ${s} badge in its own colour`);
    }
  });

  test('A02-AC-4 the explorer shows imported and pinned: node state, fill, legend entry, own colour', async () => {
    const { renderExplorer, stateVar } = await import('../explorer/view.js');
    assert.equal(stateVar('imported'), 'var(--state-imported)');
    assert.equal(stateVar('pinned'), 'var(--state-pinned)');
    const html = renderExplorer({ repo: 'acme/alpha', name: 'alpha', running: false, stop: false, nodes: NODES(), open_prs: [], spec_prs: [] }, {});
    for (const [id, s] of [['I1', 'imported'], ['P1', 'pinned']]) {
      const g = html.match(new RegExp(`<g[^>]*data-node="${id}"[^>]*>([\\s\\S]*?)</g>`));
      assert.ok(g && /data-state="/.test(g[0]) && g[0].includes(`data-state="${s}"`), `${id} has data-state ${s}`);
      assert.ok(g[1].includes(`fill="var(--state-${s})"`), `${id}: filled with its own colour`);
      const leg = html.match(new RegExp(`data-legend="${s}"[^>]*data-color="([^"]*)"`)) || html.match(new RegExp(`data-color="([^"]*)"[^>]*data-legend="${s}"`));
      assert.ok(leg, `a legend entry for ${s}`);
      assert.equal(leg[1], `var(--state-${s})`);
    }
  });

  test('A02-AC-4 the explorer marks the longest remaining chain without the imported and pinned nodes', async () => {
    const { renderExplorer } = await import('../explorer/view.js');
    const html = renderExplorer({ repo: 'acme/alpha', name: 'alpha', running: false, stop: false, nodes: NODES(), open_prs: [], spec_prs: [] }, {});
    const chained = (id) => new RegExp(`<g[^>]*data-node="${id}"[^>]*data-chain="true"|<g[^>]*data-chain="true"[^>]*data-node="${id}"`).test(html);
    assert.ok(chained('R1') && chained('W1'), 'R1 and W1 are the chain');
    assert.ok(!chained('I1') && !chained('P1') && !chained('M1'), 'no done node is on the chain');
    assert.ok(!/data-edge="P1>R1"[^>]*data-chain="true"/.test(html) && !/data-edge="I1>P1"[^>]*data-chain="true"/.test(html), 'no heavy edge out of a done node');
  });

  test('A02-AC-4 style.css gives imported and pinned each a --state-<state> colour', async () => {
    const css = readFileSync(new URL('../style.css', import.meta.url), 'utf8');
    for (const s of ['imported', 'pinned']) assert.match(css, new RegExp(`--state-${s}:\\s*#[0-9a-fA-F]{3,8}`), `--state-${s} is defined`);
  });

  test('A02-AC-4 the card says done, not merged, when the nodes include an imported or pinned node', async () => {
    const { views, d, ctx } = await withNodes(NODES());
    const m = card(views.renderRepos(d, ctx), 'acme/alpha').match(/<p class="count">([^<]*)<\/p>/);
    assert.ok(m, 'a count line');
    assert.equal(m[1].trim(), '4 of 6 done');
    assert.ok(!/merged/.test(m[1]), `no "merged" in the count: ${m[1]}`);
    for (const only of ['imported', 'pinned']) {
      const x = await withNodes([mkn('M1', [], 'merged'), mkn('X1', ['M1'], only), mkn('W1', ['X1'], 'waiting')]);
      const mm = card(x.views.renderRepos(x.d, x.ctx), 'acme/alpha').match(/<p class="count">([^<]*)<\/p>/);
      assert.equal(mm[1].trim(), '2 of 3 done', `a graph with only a ${only} node`);
    }
  });

  test('A02-AC-4 the card still says "N of M merged", unchanged, when no node is imported or pinned', async () => {
    const { views, d, ctx } = await withNodes([mkn('M1', [], 'merged'), mkn('R1', ['M1'], 'ready'), mkn('W1', ['R1'], 'waiting')]);
    const m = card(views.renderRepos(d, ctx), 'acme/alpha').match(/<p class="count">([^<]*)<\/p>/);
    assert.ok(m, 'a count line');
    assert.equal(m[1], '1 of 3 merged');
  });
}

// W14: the repository page shows unfinished work by default (site/explorer/view.js, renderRepo of site/views.js and,
// for reloads and polls, site/app.js createApp).
//   - finished = merged, imported or pinned. view.unfinished === true leaves them out; renderRepo passes
//     unfinished: !view.done, renderExplorer without view.unfinished draws every node as before.
//   - the URL: done=1 (last); <a data-history="on|off">, data-count="unfinished|finished", <p data-shown="n">.
//   - a selected finished node: data-finished="true" on its <g> and row; panel links of finished nodes marked.
//   - <ul data-finished-changes><li data-ref data-pr>; <p data-note="all-finished|no-nodes">; shownIds(r, view).
import test from 'node:test';
import assert from 'node:assert/strict';
import { loadFixture, clock, fakeFetch, gistBody } from './helper.mjs';
import { parse, all, by } from './dom.mjs';

const MIN = 60000;
const REPO = 'acme/alpha';
const HASH = '#/repo/acme/alpha';
const FILE = 'repo.acme.alpha.json';
const DONE = ['merged', 'imported', 'pinned'];
const mod = () => import('../explorer/view.js');

const mk = (id, track, deps, state) => ({
  id, name: `${id.toLowerCase()}-name`, track, deps, unlocks: [], summary: `summary of ${id}`, size: null, has_spec: false,
  criteria: [], starts: 0, state, pr: null, started: null, text: null, url: null, mergeable: null, waiting_for: [],
  merge_ready: null, merge_why: null,
});
// a chain of finished nodes F1..F4 (all three finished states) before the unfinished ones; U1 is a prerequisite of U2
// and U3; the finished Fm stands between U1 and U4
function history() {
  const nodes = [mk('F1', 'now', [], 'merged'), mk('F2', 'now', ['F1'], 'imported'), mk('F3', 'now', ['F2'], 'pinned'),
    mk('F4', 'later', ['F3'], 'merged'), mk('U1', 'now', ['F4'], 'ready'), mk('U2', 'now', ['U1', 'F3'], 'waiting'),
    mk('U3', 'later', ['U1'], 'waiting'), mk('Fm', 'now', ['U1'], 'merged'), mk('U4', 'later', ['Fm'], 'waiting')];
  for (const n of nodes) n.unlocks = nodes.filter((x) => x.deps.includes(n.id)).map((x) => x.id);
  return nodes;
}
const UNFINISHED = ['U1', 'U2', 'U3', 'U4'];
const EVERY = history().map((n) => n.id).sort();
const SPEC_PRS = () => [{
  number: 9,
  added: [{ id: 'N1', name: 'new-name', track: 'now', deps: ['U2', 'F4'], summary: 'added' }],
  changed: [{ id: 'F2', name: null, track: null, deps: null, summary: 'new summary' }],
  removed: ['F3'],
}];
const repoOf = (nodes, spec_prs = []) => ({ repo: REPO, name: 'alpha', running: false, stop: false, nodes, open_prs: [], spec_prs });
const onlyUnfinished = () => history().filter((n) => !DONE.includes(n.state))
  .map((n) => ({ ...n, deps: n.deps.filter((d) => UNFINISHED.includes(d)) }));
const V = (x = {}) => ({ node: null, tracks: null, states: null, unfinished: true, ...x });

const draw = async (r, view) => parse((await mod()).renderExplorer(r, view));
// the repository page, as app.js draws it: view as parsed from the hash (none: the default)
async function repoPage(r, view) {
  const views = await import('../views.js');
  const fx = loadFixture();
  const data = { manifest: fx.manifest, files: { ...fx.files, [FILE]: r } };
  const now = fx.manifest.seen * 1000 + MIN;
  return parse(views.renderRepo(data, { now, lastSuccess: now, repo: REPO, ...(view ? { view } : {}) }));
}
const explorer = (root) => by(root, 'data-explorer')[0];
const boxes = (root) => by(explorer(root), 'data-node').filter((g) => 'data-state' in g.attrs);
const drawn = (root) => boxes(root).map((g) => g.attrs['data-node']).sort();
const box = (root, id) => by(explorer(root), 'data-node', id)[0];
const rows = (root) => all(by(root, 'data-table', 'nodes')[0], (e) => e.tag === 'tr' && 'data-node' in e.attrs);
const listed = (root) => rows(root).map((r) => r.attrs['data-node']).sort();
const positions = (root) => Object.fromEntries(by(explorer(root), 'data-node').map((g) => [g.attrs['data-node'], `${g.attrs['data-x']},${g.attrs['data-y']}`]));
const svgOf = (root) => all(root, (e) => e.tag === 'svg')[0];
const size = (root) => { const s = svgOf(root); return [s.attrs.width, s.attrs.height, s.attrs.viewBox]; };
const edges = (root) => by(root, 'data-edge').map((e) => e.attrs['data-edge']).sort();
const control = (root) => by(explorer(root), 'data-history')[0];
const note = (root, kind) => by(root, 'data-note', kind);

test('W14-AC-1 by default the diagram and table hold exactly the unfinished nodes, laid out as a graph of those alone', async () => {
  const page = await repoPage(repoOf(history()));
  assert.deepEqual(drawn(page), UNFINISHED, 'the diagram');
  assert.deepEqual(listed(page), UNFINISHED, 'the table');
  assert.deepEqual(edges(page), ['U1>U2', 'U1>U3'], 'a dep on a finished node draws no edge');
  const got = await draw(repoOf(history()), V());
  const alone = await draw(repoOf(onlyUnfinished()), { node: null, tracks: null, states: null });
  assert.deepEqual(positions(got), positions(alone), 'no column or band for finished work');
  assert.deepEqual(size(got), size(alone), 'the size is that of the unfinished graph');
  const whole = await draw(repoOf(history()), { node: null, tracks: null, states: null });
  assert.deepEqual(drawn(whole), EVERY, 'renderExplorer asked without it draws every node');
  assert.equal(control(whole), undefined, 'and adds no history control');
});

test('W14-AC-2 done=1 is read from and written to the hash; a hash without it parses as before', async () => {
  const { parseViewState, buildHash } = await mod();
  assert.deepStrictEqual(parseViewState(HASH), { node: null, tracks: null, states: null });
  assert.deepStrictEqual(parseViewState(`${HASH}?node=U1&done=0`), { node: 'U1', tracks: null, states: null });
  assert.deepStrictEqual(parseViewState(`${HASH}?node=U1&done=1`), { node: 'U1', tracks: null, states: null, done: true });
  assert.equal(buildHash(REPO, { node: 'U1', tracks: ['now'], states: ['ready'], done: true, unfinished: false }), `${HASH}?node=U1&track=now&state=ready&done=1`);
  assert.equal(buildHash(REPO, { done: true }), `${HASH}?done=1`);
  assert.equal(buildHash(REPO, { unfinished: true }), HASH, 'unfinished never goes into a hash');
});

test('W14-AC-2 the control switches between the two sets, keeping selection and filters, beside both counts', async () => {
  const { buildHash } = await mod();
  const view = { node: 'U1', tracks: ['now', 'later'], states: null };
  for (const done of [false, true]) {
    const page = await repoPage(repoOf(history()), done ? { ...view, done } : view);
    const a = control(page);
    assert.ok(a && a.tag === 'a', 'a link is the control');
    assert.equal(a.attrs['data-history'], done ? 'on' : 'off');
    assert.equal(a.attrs.href, buildHash(REPO, { ...view, done: !done }));
    assert.match(by(explorer(page), 'data-count', 'unfinished')[0].text, /\b4\b/);
    assert.match(by(explorer(page), 'data-count', 'finished')[0].text, /\b5\b/);
    assert.deepEqual(drawn(page), done ? EVERY : UNFINISHED);
    assert.deepEqual(listed(page), done ? EVERY : UNFINISHED);
  }
});

async function app(hash, second) {
  const { createApp } = await import('../app.js');
  const fx = loadFixture();
  const clk = clock(fx.manifest.seen * 1000 + MIN);
  const f = fakeFetch((c, n) => {
    if (!c.url.startsWith('https://api.github.com/gists/')) return { status: 404, body: '' };
    return n === 1 || !second ? { status: 200, headers: { ETag: '"e1"' }, body: fx.gist }
      : { status: 200, headers: { ETag: '"e2"' }, body: gistBody(fx, { mutate: second }) };
  }, clk);
  const location = { search: '?gist=g1', hash };
  const a = createApp({ location, fetch: f, now: clk.now, hidden: clk.hidden });
  await a.start();
  const poll = async () => { clk.advance(MIN + 1000); assert.equal(await a.tick(), true, 'a second poll'); };
  return { a, location, poll, fx, view: () => parse(a.render()) };
}
const setNode = (id, change) => (g) => {
  const r = JSON.parse(g.files[FILE].content);
  Object.assign(r.nodes.find((n) => n.id === id), change);
  g.files[FILE].content = JSON.stringify(r);
};
const alphaIds = (fx) => fx.files[FILE].nodes.map((n) => n.id).sort();
const alphaOpen = (fx) => fx.files[FILE].nodes.filter((n) => !DONE.includes(n.state)).map((n) => n.id).sort();

test('W14-AC-2 the choice made with the control stays in the hash across a reload and a poll', async () => {
  const s = await app(HASH, setNode('Y01', { text: 'changed' }));
  assert.ok(alphaOpen(s.fx).length < alphaIds(s.fx).length, 'the fixture has finished nodes');
  assert.deepEqual(drawn(s.view()), alphaOpen(s.fx), 'unfinished to begin with');
  s.location.hash = control(s.view()).attrs.href;
  assert.equal(s.location.hash, `${HASH}?done=1`);
  assert.deepEqual(drawn(s.view()), alphaIds(s.fx));
  await s.poll();
  assert.equal(s.location.hash, `${HASH}?done=1`);
  assert.deepEqual(drawn(s.view()), alphaIds(s.fx), 'after a poll');
  assert.deepEqual(listed(s.view()), alphaIds(s.fx));
  const reloaded = await app(s.location.hash);
  assert.deepEqual(drawn(reloaded.view()), alphaIds(s.fx), 'after a reload');
  assert.deepEqual(listed(reloaded.view()), alphaIds(s.fx));
});

test('W14-AC-3 a finished node named by ?node= is drawn and listed, marked finished, apart, and no other node moves', async () => {
  const r = () => repoOf(history(), SPEC_PRS());
  const base = await repoPage(r(), V());
  const page = await repoPage(r(), { node: 'F2', tracks: null, states: null });
  assert.deepEqual(drawn(page), ['F2', ...UNFINISHED]);
  assert.deepEqual(listed(page), ['F2', ...UNFINISHED]);
  assert.equal(by(explorer(page), 'data-panel', 'F2').length, 1, 'its details are open');
  const g = box(page, 'F2');
  assert.equal(g.attrs['data-finished'], 'true');
  assert.equal(g.attrs['data-selected'], 'true');
  assert.equal(g.attrs['data-state'], 'imported');
  assert.match(g.text, /\bfinished\b/);
  assert.equal(rows(page).find((x) => x.attrs['data-node'] === 'F2').attrs['data-finished'], 'true');
  const others = positions(page);
  delete others.F2;
  assert.deepEqual(others, positions(base), 'no other node, ghost boxes included, moved');
  const lowest = Math.max(...Object.values(others).map((p) => Number(p.split(',')[1])));
  const y = Number(g.attrs['data-y']);
  assert.ok(y >= lowest + 44, `below everything else (${y} against ${lowest})`);
  assert.ok(Number(svgOf(page).attrs.height) >= y + 44, 'inside the drawing');
  assert.ok(edges(page).every((id) => !id.split('>').includes('F2')), 'no edges');
  const filtered = await repoPage(r(), { node: 'F2', tracks: ['later'], states: null });
  assert.ok(!drawn(filtered).includes('F2') && !listed(filtered).includes('F2'), 'the filters apply to it too');
});

test('W14-AC-3 the details panel links every dep and unlock, the finished ones marked', async () => {
  const { buildHash } = await mod();
  const fieldOf = (page, name) => by(by(explorer(page), 'data-panel')[0], 'data-field', name)[0];
  const linksOf = (page, name) => all(fieldOf(page, name), (e) => e.tag === 'a')
    .map((a) => [a.text, a.attrs.href, a.attrs['data-finished'] === 'true']);
  const view = { node: 'U1', tracks: null, states: null };
  const page = await repoPage(repoOf(history()), view);
  const to = (id) => buildHash(REPO, { ...view, node: id });
  assert.deepEqual(linksOf(page, 'deps'), [['F4', to('F4'), true]]);
  assert.deepEqual(linksOf(page, 'unlocks'), [['U2', to('U2'), false], ['U3', to('U3'), false], ['Fm', to('Fm'), true]]);
  assert.match(fieldOf(page, 'deps').text, /F4 \(finished\)/);
  assert.match(fieldOf(page, 'unlocks').text, /Fm \(finished\)/);
  assert.equal(fieldOf(page, 'unlocks').text.match(/\(finished\)/g).length, 1, 'only the finished one');
  const on = await repoPage(repoOf(history()), { ...view, done: true });
  assert.doesNotMatch(fieldOf(on, 'deps').text, /finished/, 'with the history on, as before');
});

test('W14-AC-4 under every history setting, filter and selection the diagram, the table and the shown count agree', async () => {
  const { shownIds } = await mod();
  assert.equal(typeof shownIds, 'function', 'view.js exports shownIds');
  const r = repoOf(history(), SPEC_PRS());
  for (const done of [false, true]) {
    for (const tracks of [null, ['now'], ['later']]) {
      for (const states of [null, ['waiting'], ['ready', 'merged']]) {
        for (const node of [null, 'U1', 'U4', 'F2']) {
          const view = { node, tracks, states, ...(done ? { done } : {}) };
          const want = r.nodes.filter((n) => (!tracks || tracks.includes(n.track)) && (!states || states.includes(n.state))
            && (done || !DONE.includes(n.state) || n.id === node)).map((n) => n.id).sort();
          const label = JSON.stringify(view);
          const page = await repoPage(r, view);
          assert.deepEqual(drawn(page), want, `diagram ${label}`);
          assert.deepEqual(listed(page), want, `table ${label}`);
          assert.deepEqual([...shownIds(r, { ...view, unfinished: !done })].sort(), want, `shownIds ${label}`);
          const p = by(explorer(page), 'data-shown')[0];
          assert.equal(p.attrs['data-shown'], String(want.length), `count ${label}`);
          assert.ok(p.text.includes(`${want.length} of 9 nodes shown`), `count text ${label}: ${p.text}`);
        }
      }
    }
  }
});

test('W14-AC-4 the selection highlights the shown upstream and downstream nodes, through finished ones', async () => {
  const lit = (page) => boxes(page).filter((g) => g.attrs['data-highlight'] === 'true').map((g) => g.attrs['data-node']).sort();
  const up = await repoPage(repoOf(history()), { node: 'U4', tracks: null, states: null });
  assert.deepEqual(drawn(up), UNFINISHED);
  assert.deepEqual(lit(up), ['U1', 'U4'], 'U1 is upstream of U4 through the finished Fm');
  const down = await repoPage(repoOf(history()), { node: 'U1', tracks: null, states: null });
  assert.deepEqual(drawn(down), UNFINISHED);
  assert.deepEqual(lit(down), UNFINISHED);
});

test('W14-AC-5 added nodes are drawn as before and changes to finished nodes are listed with the PR and the node', async () => {
  const { buildHash } = await mod();
  const page = await repoPage(repoOf(history(), SPEC_PRS()));
  const added = box(page, 'N1');
  assert.equal(added.attrs['data-ghost'], 'added');
  assert.equal(added.attrs['data-x'], '400', 'its column counts only the drawn deps');
  assert.ok(edges(page).includes('U2>N1') && !edges(page).includes('F4>N1'));
  assert.ok(!listed(page).includes('N1'), 'as before, no table row');
  const list = by(explorer(page), 'data-finished-changes')[0];
  assert.ok(list, 'the changes to finished nodes are listed');
  assert.deepEqual(by(list, 'data-ref').map((li) => [li.attrs['data-ref'], li.attrs['data-pr']]).sort(), [['F2', '9'], ['F3', '9']]);
  for (const id of ['F2', 'F3']) {
    const li = by(list, 'data-ref', id)[0];
    assert.ok(all(li, (e) => e.tag === 'a').some((a) => a.attrs.href === 'https://github.com/acme/alpha/pull/9'), `${id}: the PR link`);
    assert.equal(by(li, 'data-select', id)[0].attrs.href, buildHash(REPO, { node: id }), `${id}: the link that opens it`);
  }
  const on = await repoPage(repoOf(history(), SPEC_PRS()), { node: null, tracks: null, states: null, done: true });
  assert.equal(by(on, 'data-finished-changes').length, 0, 'with the history on they are on the diagram');
  assert.equal(box(on, 'F2').attrs['data-ghost'], 'changed');
});

test('W14-AC-6 a repository whose nodes are all finished says no work remains, offers the history and draws nothing', async () => {
  const done = () => repoOf(history().filter((n) => ['F1', 'F2', 'F3', 'F4'].includes(n.id)));
  const page = await repoPage(done());
  assert.equal(note(page, 'all-finished').length, 1);
  assert.match(note(page, 'all-finished')[0].text, /no work remains/i);
  assert.equal(control(page).attrs['data-history'], 'off');
  assert.equal(control(page).attrs.href, `${HASH}?done=1`);
  assert.equal(svgOf(page), undefined, 'no empty diagram');
  assert.deepEqual(listed(page), []);
  const on = await repoPage(done(), { node: null, tracks: null, states: null, done: true });
  assert.deepEqual(drawn(on), ['F1', 'F2', 'F3', 'F4']);
  assert.equal(note(on, 'all-finished').length, 0);
  const named = await repoPage(done(), { node: 'F3', tracks: null, states: null });
  assert.deepEqual(drawn(named), ['F3'], 'a node asked for by name still opens');
  assert.equal(note(named, 'all-finished').length, 0);
});

test('W14-AC-6 a repository with no nodes says so and draws no diagram', async () => {
  for (const view of [undefined, { node: null, tracks: null, states: null, done: true }]) {
    const page = await repoPage(repoOf([]), view);
    assert.equal(note(page, 'no-nodes').length, 1);
    assert.equal(note(page, 'all-finished').length, 0);
    assert.equal(svgOf(page), undefined);
  }
});

test('W14-AC-6 a payload without the newer keys renders the unfinished view', async () => {
  const nodes = history().map(({ id, name, track, deps, summary, state, starts }) => ({ id, name, track, deps, summary, state, starts }));
  const page = await repoPage({ repo: REPO, nodes }, { node: 'U1', tracks: null, states: null });
  assert.deepEqual(drawn(page), UNFINISHED);
  assert.deepEqual(listed(page), UNFINISHED);
});

test('W14-AC-6 a poll that changes only a node\'s text or running state moves no node', async () => {
  const s = await app(HASH, setNode('Y01', { state: 'running', text: 'a session runs on it' }));
  const before = s.view();
  assert.deepEqual(drawn(before), alphaOpen(s.fx));
  await s.poll();
  const after = s.view();
  assert.equal(box(after, 'Y01').attrs['data-state'], 'running', 'the new data is in');
  assert.deepEqual(positions(after), positions(before));
  assert.deepEqual(size(after), size(before));
});

test('W14-AC-3: in an all-finished repository a named node that the filters exclude keeps its details and the filter links', async () => {
  const done = () => repoOf(history().filter((n) => ['F1', 'F2', 'F3', 'F4'].includes(n.id)));
  for (const view of [{ node: 'F3', tracks: ['later'], states: null }, { node: 'F3', tracks: null, states: ['merged'] }]) {
    const page = await repoPage(done(), view);
    const label = JSON.stringify(view);
    assert.equal(by(explorer(page), 'data-panel', 'F3').length, 1, `its details are open ${label}`);
    assert.ok(by(explorer(page), 'data-filter').length > 0, `the filter links ${label}`);
    assert.equal(control(page).attrs['data-history'], 'off', `the history control ${label}`);
    assert.equal(note(page, 'all-finished').length, 1, `no work remains ${label}`);
    assert.equal(svgOf(page), undefined, `no empty diagram ${label}`);
  }
});

for (const done of [false, true]) {
  test(`W14-AC-6 growing an earlier hidden track across a poll moves no visible node (done=${done})`, async () => {
    const s = await app(HASH + '?track=later' + (done ? '&done=1' : ''), (g) => {
      const r = JSON.parse(g.files[FILE].content);
      r.nodes.push(mk('H01', 'now', ['M01'], 'waiting'));
      g.files[FILE].content = JSON.stringify(r);
    });
    const before = s.view();
    const ids = s.fx.files[FILE].nodes.filter((n) => n.track === 'later' && (done || !DONE.includes(n.state)))
      .map((n) => n.id).sort();
    assert.ok(ids.length);
    assert.deepEqual(drawn(before), ids);
    await s.poll();
    const after = s.view();
    assert.deepEqual(drawn(after), ids);
    assert.deepEqual(listed(after), ids);
    assert.deepEqual(positions(after), positions(before));
  });

  for (const [filter, view, dep] of [['track', { tracks: ['now'] }, 'U3'], ['state', { states: ['ready'] }, 'U2']]) {
    test(`W14-AC-5 a prerequisite hidden by ${filter} contributes no edge or column (done=${done})`, async () => {
      const prs = SPEC_PRS();
      prs[0].added[0].deps = [dep];
      const page = await repoPage(repoOf(history(), prs), { ...view, done });
      assert.ok(!drawn(page).includes(dep));
      assert.ok(!edges(page).includes(dep + '>N1'));
      assert.equal(box(page, 'N1').attrs['data-x'], '0');
    });
  }

  test(`W14-AC-5 the separate additions list matches exactly the drawn additions by PR (done=${done})`, async () => {
    const [pr] = SPEC_PRS();
    const other = { ...pr.added[0], id: 'N2', name: 'second' };
    const prs = [pr, { number: 12, added: [other, { ...other, id: 'N3', track: 'later' }], changed: [], removed: [] }];
    const page = await repoPage(repoOf(history(), prs), { tracks: ['now'], done });
    const expected = [['N1', '9'], ['N2', '12']];
    const pair = (e) => [e.attrs['data-node'] || e.attrs['data-ref'], e.attrs['data-pr']];
    assert.deepEqual(by(explorer(page), 'data-node').filter((e) => e.attrs['data-ghost'] === 'added').map(pair).sort(), expected);
    assert.deepEqual(listed(page), done ? ['F1', 'F2', 'F3', 'Fm', 'U1', 'U2'] : ['U1', 'U2']);
    const lists = by(explorer(page), 'data-added-nodes');
    assert.equal(lists.length, 1, 'one separate additions list');
    const items = all(lists[0], (e) => e.tag === 'li');
    assert.deepEqual(items.map(pair).sort(), expected);
    for (const item of items) {
      assert.ok(all(item, (e) => e.tag === 'a').some((a) =>
        a.attrs.href === 'https://github.com/acme/alpha/pull/' + item.attrs['data-pr']));
    }
  });
}

test('W14-AC-2 full history reports a missing prerequisite on the repository page', async () => {
  const { parseViewState } = await mod();
  const page = await repoPage(repoOf([mk('U1', 'now', ['GHOST9'], 'waiting')]), parseViewState(HASH + '?done=1'));
  const errors = by(explorer(page), 'data-error');
  assert.equal(errors.length, 1);
  assert.match(errors[0].text, /U1 depends on GHOST9, which is not a node/);
});

test('W14-AC-6 all finished with history on and every track excluded keeps controls without an empty diagram', async () => {
  const { parseViewState } = await mod();
  const page = await repoPage(repoOf([mk('F1', 'now', [], 'merged')]), parseViewState(HASH + '?track=&done=1'));
  assert.equal(control(page).attrs['data-history'], 'on');
  assert.ok(by(explorer(page), 'data-filter').length > 0);
  assert.deepEqual(listed(page), []);
  assert.equal(svgOf(page), undefined, 'no empty diagram');
});

for (const [problem, dependency, expected] of [
  ['a cross-track cycle', 'A1', /cycle.*(?:A1.*B1|B1.*A1)/],
  ['a hidden node’s missing prerequisite', 'GHOST9', /B1 depends on GHOST9, which is not a node/],
]) {
  test(`W14-AC-2 filtered full history reports ${problem}`, async () => {
    const { parseViewState } = await mod();
    const repo = repoOf([
      mk('A1', 'now', ['B1'], 'waiting'),
      mk('B1', 'later', [dependency], 'waiting'),
    ]);
    const page = await repoPage(repo, parseViewState(HASH + '?track=now&done=1'));
    const errors = by(explorer(page), 'data-error');
    assert.equal(errors.length, 1);
    assert.match(errors[0].text, expected);
    assert.equal(svgOf(page), undefined);
  });
}

for (const track of [null, 'now']) {
  for (const number of track ? [12] : [9, 12]) {
    test(`W14-AC-5 selecting N1 from PR ${number} identifies one proposal across refresh (track=${track || 'all'})`, async () => {
      const { parseViewState } = await mod();
      const proposal = (pr, band) => ({
        number: pr, changed: [], removed: [],
        added: [{ id: 'N1', name: 'proposal-' + pr, track: band, deps: [], summary: 'pending' }],
      });
      const prs = [proposal(9, 'later'), proposal(12, 'now')];
      const expected = track ? ['12'] : ['12', '9'];
      const additions = (page) => {
        const root = explorer(page);
        const items = all(by(root, 'data-added-nodes')[0], (e) => e.tag === 'li');
        const boxes = by(root, 'data-node').filter((e) => e.attrs['data-ghost'] === 'added');
        for (const group of [items, boxes]) {
          assert.deepEqual(group.map((e) => e.attrs['data-pr']).sort(), expected);
          for (const e of group) {
            assert.equal(e.attrs[e.tag === 'li' ? 'data-ref' : 'data-node'], 'N1');
            assert.equal(by(e, 'href', 'https://github.com/acme/alpha/pull/' + e.attrs['data-pr']).length, 1);
          }
        }
        return { items, boxes };
      };
      const page = await repoPage(repoOf(history(), prs), parseViewState(HASH + (track ? '?track=now' : '')));
      const { items } = additions(page);
      const links = items.map((item) => by(item, 'data-select', 'N1')[0].attrs.href);
      const href = links[items.findIndex((item) => item.attrs['data-pr'] === String(number))];
      for (const snapshot of [prs, [...prs].reverse()]) {
        const opened = await repoPage(repoOf(history(), snapshot), parseViewState(href));
        const { boxes } = additions(opened);
        const selected = boxes.filter((e) => e.attrs['data-selected'] === 'true');
        assert.deepEqual(selected.map((e) => e.attrs['data-pr']), [String(number)]);
        const [panel] = by(explorer(opened), 'data-panel', 'N1');
        assert.ok(panel.text.includes('proposal-' + number));
        assert.equal(by(panel, 'href', 'https://github.com/acme/alpha/pull/' + number).length, 1);
      }
      assert.equal(new Set(links).size, expected.length, 'distinct selection URLs for each proposal');
    });
  }
}

// two open spec PRs that each add a node N1, in the given order
const twiceAdded = (...numbers) => numbers.map((number) => ({
  number, changed: [], removed: [],
  added: [{ id: 'N1', name: 'proposal-' + number, track: 'now', deps: [], summary: 'pending' }],
}));
const addedLinks = (page) => all(by(explorer(page), 'data-added-nodes')[0], (e) => e.tag === 'a' && 'data-select' in e.attrs)
  .map((a) => a.attrs.href);

test('W14-AC-2 a proposal parameter is ignored: the hash parses exactly as without it', async () => {
  const { parseViewState } = await mod();
  assert.deepStrictEqual(parseViewState(`${HASH}?proposal=12`), { node: null, tracks: null, states: null });
  assert.deepStrictEqual(parseViewState(`${HASH}?node=N1&proposal=12`), { node: 'N1', tracks: null, states: null });
});

test('W14-AC-5 clearing the selection of one of two proposals leaves the plain repository hash', async () => {
  const { parseViewState, buildHash } = await mod();
  const links = addedLinks(await repoPage(repoOf(history(), twiceAdded(9, 12))));
  assert.equal(links.length, 2);
  for (const href of links) {
    const view = parseViewState(href);
    assert.ok(view.node, 'the link selects something');
    assert.equal(buildHash(REPO, { ...view, node: null }), HASH, `cleared from ${href}`);
  }
});

test('W14-AC-2 an addition that only one PR makes keeps its plain node link', async () => {
  const page = await repoPage(repoOf(history(), SPEC_PRS()));
  assert.deepEqual(addedLinks(page), [`${HASH}?node=N1`]);
});

test('W14-AC-5 a plain node link to an ID that two PRs add selects the first of them', async () => {
  const { parseViewState } = await mod();
  for (const [first, second] of [[9, 12], [12, 9]]) {
    const page = await repoPage(repoOf(history(), twiceAdded(first, second)), parseViewState(`${HASH}?node=N1`));
    const selected = by(explorer(page), 'data-node', 'N1').filter((g) => g.attrs['data-selected'] === 'true');
    assert.deepEqual(selected.map((g) => g.attrs['data-pr']), [String(first)]);
    const panels = by(explorer(page), 'data-panel', 'N1');
    assert.equal(panels.length, 1);
    assert.ok(panels[0].text.includes('proposal-' + first));
    assert.equal(note(page, 'no-node').length, 0);
  }
});

test('W14-AC-6 a graph with no nodes and a proposed first node says so and keeps its list and drawing', async () => {
  const page = await repoPage(repoOf([], twiceAdded(9)));
  assert.equal(note(page, 'no-nodes').length, 1);
  const lists = by(explorer(page), 'data-added-nodes');
  assert.equal(lists.length, 1, 'the added list');
  assert.deepEqual(all(lists[0], (e) => e.tag === 'li').map((e) => e.attrs['data-ref']), ['N1']);
  assert.ok(svgOf(page), 'the drawing');
  assert.equal(by(svgOf(page), 'data-ghost', 'added').length, 1, 'with the ghost box');
});

for (const state of ['ready', 'merged']) {
  for (const listedStill of [true, false]) {
    test(`W14-AC-3 a proposal's link still selects N1 once it is a ${state} node, PRs ${listedStill ? 'still' : 'no longer'} listed`, async () => {
      const { parseViewState } = await mod();
      const prs = twiceAdded(9, 12);
      const before = await repoPage(repoOf(history(), prs));
      const link = all(by(explorer(before), 'data-added-nodes')[0], (e) => e.tag === 'a' && e.attrs['data-pr'] === '9')[0];
      const graph = repoOf([...history(), mk('N1', 'now', ['U2'], state)], listedStill ? prs : []);
      const page = await repoPage(graph, parseViewState(link.attrs.href));
      assert.equal(note(page, 'no-node').length, 0, 'no "no node" note');
      assert.equal(box(page, 'N1')?.attrs['data-selected'], 'true', 'its box is selected');
      assert.equal(box(page, 'N1').attrs['data-state'], state, 'and is the graph node');
      const panels = by(explorer(page), 'data-panel', 'N1');
      assert.equal(panels.length, 1, 'its panel');
      assert.ok(panels[0].text.includes('n1-name'), 'the panel of the graph node');
      const row = rows(page).find((r) => r.attrs['data-node'] === 'N1');
      assert.equal(row?.attrs['data-selected'], 'true', 'its table row is selected');
    });
  }
}

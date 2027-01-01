// The status site's views (W03): pure functions from the gist's data to an HTML string. No DOM, no clock of its own.
// Every text from the data goes through escapeHtml; links are built from the repository name and numbers, never
// taken from the data as they are.
import { renderExplorer, buildHash, stateVar, shownIds, selectedNode, focusKey } from './explorer/view.js';
import { DONE } from './explorer/graph.js';
const MIN = 60 * 1000;
const STALE_SEEN = 20 * MIN; // the manifest's `seen` older than this: stale
const STALE_SUCCESS = 5 * MIN; // the last successful request older than this: stale

export function escapeHtml(s) {
  return String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
}
const e = escapeHtml;

export function ageText(seconds, nowMs) {
  const n = Math.max(0, Math.floor((nowMs - seconds * 1000) / MIN));
  return `${n} minutes ago`;
}

export function isStale({ seen, lastSuccess, now }) {
  if (lastSuccess === null || lastSuccess === undefined) return true;
  return now - seen * 1000 > STALE_SEEN || now - lastSuccess > STALE_SUCCESS;
}

const utc = (s) => {
  const [date, time] = new Date(s * 1000).toISOString().split('T');
  return `${date} ${time.slice(0, 5)} UTC`;
};
const hm = (s) => new Date(s * 1000).toISOString().slice(11, 16);

const NAV_LINKS = [['#/', 'Repositories', 'repos'], ['#/throttle', 'Throttle', 'throttle'], ['#/activity', 'Activity', 'activity']];
// the navigation link of the current route (a repository's page counts as the repositories link; an unknown route has none)
const currentLink = (view) => (view === 'repo' ? 'repos' : view);
const nav = (view) => `<nav aria-label="Pages">${NAV_LINKS.map(([href, text, id]) =>
  `<a href="${href}"${id === currentLink(view) ? ' aria-current="page"' : ''}>${text}</a>`).join('')}</nav>`;

// The Models & attempts page (W07) is linked from the header beside the navigation, not in it: the navigation is the
// three pages of W03 and W06.
const modelsLink = (view) => `<a class="page-link" href="#/models"${view === 'models' ? ' aria-current="page"' : ''}>Models &amp; attempts</a>`;

// The one shell every view sits in: a header (name, navigation, the data's age), a banner for a notice, the body.
// `pill` is the age pill's HTML or ''. `notice` is a text (escaped here) or ''.
export function shell(view, { stale = false, pill = '', notice = '' } = {}, body = '') {
  const banner = notice ? `<p class="notice" role="status">${e(notice)}</p>` : '';
  return `<div data-view="${e(view)}" data-stale="${stale}" class="shell">\n` +
    `<header class="site-header"><span class="brand">noodlebot status</span>${nav(view)}${modelsLink(view)}${pill}</header>` +
    `${banner}<div class="view-body">${body}</div></div>`;
}

export function agePill(m, ctx, stale) {
  const ages = `updated ${e(ageText(m.updated, ctx.now))}, seen ${e(ageText(m.seen, ctx.now))}`;
  return stale
    ? `<p class="ages pill" data-live="stale"><span class="dot" aria-hidden="true"></span><strong>stale</strong> ${ages}</p>`
    : `<p class="ages pill" data-live="fresh"><span class="dot" aria-hidden="true"></span>${ages}</p>`;
}

export function page(view, data, ctx, body) {
  const m = data.manifest;
  const stale = isStale({ seen: m.seen, lastSuccess: ctx.lastSuccess, now: ctx.now });
  return shell(view, { stale, pill: agePill(m, ctx, stale), notice: ctx.notice || '' }, body);
}

// a badge: its colour is a state's one --state-<state> (any other state: --state-other), or a rule of style.css for it
const badge = (value, text = value) => `<span class="badge" data-badge="${e(value)}">${e(text)}</span>`;
const stateBadge = (state) => `<span class="badge" data-badge="${e(state)}" style="background:${stateVar(state)}">${e(state)}</span>`;
const table = (inner, attrs = '') => `<div class="table-scroll"><table${attrs}>${inner}</table></div>`;

// The change mark (W06): what differs from the data before, for 2 minutes after the new data arrived (by the page's
// clock). ctx.prev is the previous data (null for the first), ctx.changedAt the time the current data replaced it.
const MARK_MS = 2 * MIN;
const prevData = (ctx) => (ctx.prev && ctx.changedAt != null && ctx.now - ctx.changedAt < MARK_MS ? ctx.prev : null);
const NEW = ' data-new="true"';
const prevRepo = (ctx, repo) => { const p = prevData(ctx); return p ? repoFiles(p).find((f) => f.repo === repo) || null : null; };
const countsOf = (r) => { const c = {}; for (const n of r.nodes || []) c[n.state] = (c[n.state] || 0) + 1; return JSON.stringify(c); };
const evKey = (v) => JSON.stringify([v.time, v.repo, v.text]);
// the ids of the nodes of `r` whose state differs from the previous data's (or that are not in it)
export function changedNodes(r, ctx) {
  const before = prevRepo(ctx, r.repo);
  if (!before) return new Set();
  const old = new Map((before.nodes || []).map((n) => [n.id, n.state]));
  return new Set((r.nodes || []).filter((n) => old.get(n.id) !== n.state).map((n) => n.id));
}

const repoFiles = (data) => Object.entries(data.files || {}).filter(([k]) => k.startsWith('repo.')).map(([, v]) => v);
const ghUrl = (repo, kind, n) => `https://github.com/${repo}/${kind}/${n}`;
const link = (href, text) => `<a href="${e(href)}">${e(text)}</a>`;
const prLink = (repo, n) => link(ghUrl(repo, 'pull', n), `#${n}`);
const issueLink = (repo, n) => link(ghUrl(repo, 'issues', n), `#${n}`);

const loopBadges = (r) => badge(r.running ? 'running' : 'idle') + (r.stop ? ` ${badge('STOP', 'STOP requested')}` : '');

export function renderRepos(data, ctx) {
  const items = repoFiles(data).map((r) => {
    const before = prevRepo(ctx, r.repo);
    const isNew = before && (!!before.running !== !!r.running || !!before.stop !== !!r.stop || countsOf(before) !== countsOf(r));
    const nodes = r.nodes || [];
    const counts = {};
    for (const n of nodes) counts[n.state] = (counts[n.state] || 0) + 1;
    // merged, imported and pinned all count as done (the same rule as scheduler/ready.py and the triage skill)
    const merged = (counts.merged || 0) + (counts.imported || 0) + (counts.pinned || 0);
    const word = counts.imported || counts.pinned ? 'done' : 'merged';
    const segs = Object.entries(counts).map(([k, v]) =>
      `<span class="seg" data-state="${e(k)}" title="${v} ${e(k)}" style="width:${((100 * v) / nodes.length).toFixed(1)}%;background:${stateVar(k)}"></span>`).join('');
    const summary = nodes.length ? `<p class="count">${merged} of ${nodes.length} ${word}</p><div class="bar" role="img" aria-label="node states">${segs}</div>`
      : '<p class="count">no nodes</p>';
    return `<li class="card" data-card="${e(r.repo)}"${isNew ? NEW : ''}><div class="card-head"><h2><a href="#/repo/${e(r.repo)}">${e(r.repo)}</a></h2>` +
      `<span class="loop">${loopBadges(r)}</span></div>${summary}</li>`;
  });
  return page('repos', data, ctx, `<h1>Repositories</h1><ul class="cards">${items.join('')}</ul>`);
}

function history(h) {
  if (!h || !h.length) return '<p>No history.</p>';
  const W = 600, H = 170, PL = 44, PR = 16, PT = 12, PB = 30;
  const t0 = h[0].t, span = h[h.length - 1].t - t0 || 1;
  const x = (t) => PL + ((t - t0) / span) * (W - PL - PR);
  const y = (u) => H - PB - Math.min(Math.max(u, 0), 1) * (H - PT - PB);
  const pts = h.map((p) => `${x(p.t).toFixed(1)},${y(p.u).toFixed(1)}`);
  const base = y(0).toFixed(1);
  const area = `${x(h[0].t).toFixed(1)},${base} ${pts.join(' ')} ${x(h[h.length - 1].t).toFixed(1)},${base}`;
  const grid = [[1, '100%'], [0.5, '50%'], [0, '0%']].map(([u, l]) =>
    `<line class="grid" x1="${PL}" y1="${y(u).toFixed(1)}" x2="${W - PR}" y2="${y(u).toFixed(1)}"/>` +
    `<text class="axis" x="${PL - 6}" y="${(y(u) + 4).toFixed(1)}" text-anchor="end">${l}</text>`).join('');
  return `<svg class="chart" viewBox="0 0 ${W} ${H}" role="img" aria-label="utilization history">` +
    `${grid}<polygon class="area" points="${area}"/><polyline class="line" fill="none" points="${pts.join(' ')}"/>` +
    `<text class="axis" x="${PL}" y="${H - 8}">${hm(t0)}</text><text class="axis" x="${W - PR}" y="${H - 8}" text-anchor="end">${hm(h[h.length - 1].t)}</text></svg>`;
}

// `resets in <h> h <m> min`, or `<m> min` under an hour: from the page's clock, so it moves without a request
function countdown(resetsAt, nowMs) {
  const mins = Math.max(0, Math.floor((resetsAt * 1000 - nowMs) / MIN));
  const h = Math.floor(mins / 60);
  return `resets in ${h ? `${h} h ${mins % 60} min` : `${mins} min`}`;
}

// a window (W06, W11): its name and percentage, its meter, its reset time with the countdown, its observation and its
// status. A window whose reset is past shows no meter and says Unknown.
const isExpired = (w, now) => w?.resets_at != null && w.resets_at * 1000 <= now;
function windowItems(windows, now) {
  return windows.map((w) => {
    const expired = isExpired(w, now);
    const has = !expired && w.utilization != null;
    const pct = expired ? 'Unknown' : has ? `${Math.round(w.utilization * 100)}%` : 'n/a';
    const gauge = has ? `<meter value="${e(w.utilization)}" min="0" max="1" high="0.8" optimum="0">${pct}</meter>` : '';
    const reset = w.resets_at == null ? '<p class="reset">resets n/a</p>'
      : `<p class="reset">${utc(w.resets_at)}${expired ? '' : ` <span class="countdown">${countdown(w.resets_at, now)}</span>`}</p>`;
    const hasObservation = Number.isFinite(w.observed_at) && Number.isFinite(new Date(w.observed_at * 1000).getTime());
    const observed = hasObservation ? `<p class="observed">observed ${utc(w.observed_at)}</p>` : '';
    return `<li class="window" data-window="${e(w.name)}"><div class="window-head"><h2>${e(w.name)}</h2><span class="pct">${pct}</span></div>` +
      `${gauge}${reset}${observed}<p class="status">${e(expired ? '' : w.status ?? '')}</p></li>`;
  }).join('');
}

export function renderThrottle(data, ctx) {
  if (data.files['pools.json']) return page('throttle', data, ctx, poolsBody(data.files['pools.json'], ctx));
  const t = data.files['throttle.json'] || { windows: [], held: false, reason: null, history: [] };
  const windows = t.windows || [];
  const state = t.held ? `<p class="held">${badge('held')} <span class="reason">${e(t.reason ?? '')}</span></p>` : `<p class="open">${badge('open')}</p>`;
  const historyExpired = isExpired(windows.find((w) => w.name === 'five_hour'), ctx.now);
  const body = `<h1>Throttle</h1><div class="panel" data-held="${t.held ? 'true' : 'false'}">${state}</div>` +
    `<ul class="windows">${windowItems(windows, ctx.now)}</ul><div class="panel chart-panel">${history(historyExpired ? [] : t.history)}</div>`;
  return page('throttle', data, ctx, body);
}

// ---- the pools (W09): with pools.json in the data the throttle view is the pools view: the overall line (the first thing
// under the heading), the month's metered spend, a card per pool, and the strip of the recent sessions, newest first.
const usd = (v) => `$${v.toFixed(2)}`;
const stateText = (s) => String(s ?? '').replace(/_/g, ' ');

// a metered pool's spend: its settled, unknown and reserved spend against its limit (a meter only when there is a limit)
function spendBlock(s) {
  const settled = num(s.settled_usd), unknown = num(s.unknown_usd), reserved = num(s.reserved_usd);
  const spent = settled + unknown + reserved;
  const parts = `(settled ${usd(settled)}, unknown ${usd(unknown)}, reserved ${usd(reserved)})`;
  if (s.limit_usd == null) return `<p class="spend">spend ${usd(spent)} ${parts}</p>`;
  const limit = num(s.limit_usd);
  const meter = limit > 0 ? `<meter value="${spent}" min="0" max="${limit}" high="${limit * 0.8}" optimum="0">${usd(spent)} of ${usd(limit)}</meter>` : '';
  return `<p class="spend">spend ${usd(spent)} of ${usd(limit)} limit ${parts}</p>${meter}`;
}

// a pool's card: its name and harness; its state, a badge whose data-state is the state, with the reason; the time it
// reopens with the countdown; its windows as W06's; its five-hour history where it has one; its spend where it is metered
function poolCard(p, now) {
  const windows = p.windows || [];
  const hist = isExpired(windows.find((w) => w.name === 'five_hour'), now) ? [] : p.history || [];
  const reopens = p.reopens == null ? '' : `<p class="reset">${utc(p.reopens)} <span class="countdown">${countdown(p.reopens, now)}</span></p>`;
  return `<li class="card pool-card" data-pool="${e(p.name)}"><div class="card-head"><h2>${e(p.name)}</h2>${p.harness ? `<span class="harness">${e(p.harness)}</span>` : ''}</div>` +
    `<p class="pool-state"><span class="badge" data-state="${e(p.state)}">${e(stateText(p.state))}</span>${p.reason ? ` <span class="reason">${e(p.reason)}</span>` : ''}</p>${reopens}` +
    `${windows.length ? `<ul class="pool-windows">${windowItems(windows, now)}</ul>` : ''}` +
    `${p.spend ? spendBlock(p.spend) : ''}${hist.length ? `<div class="chart-panel">${history(hist)}</div>` : ''}</li>`;
}

// the router's trail (W10), under the strip: pools.json's routes in the file's order (newest first), one line per pick
// with its model and its pool, then its role, rung and time; a pick that moved from another pool says "from <pool>".
// No routes, or an empty list: no trail.
const routeItem = (r) => `<li><span class="route-model">${e(r.model)}</span> <span class="route-pool">${e(r.pool)}</span>` +
  `${r.moved_from ? ` <span class="route-moved">from ${e(r.moved_from)}</span>` : ''} ` +
  `<span class="route-role">${e(r.role)}, rung ${e(r.rung)}</span> <time>${e(r.time)}</time></li>`;
const routeTrail = (routes) => Array.isArray(routes) && routes.length
  ? `<section class="panel trail" data-section="routes"><h2>Recent routes</h2><ul>${routes.map(routeItem).join('')}</ul></section>`
  : '';

function poolsBody(P, ctx) {
  const S = P.summary || {};
  const open = S.open || [];
  const overall = open.length ? `new work can start on: ${open.map((n) => e(n)).join(', ')}`
    : S.reopens == null ? 'every pool is held' : `every pool is held until ${utc(S.reopens)}`;
  let month = '';
  if (P.month) {
    const spend = num(P.month.spend_usd), budget = num(P.month.budget_usd);
    const left = budget >= spend ? `${usd(budget - spend)} remaining` : `${usd(spend - budget)} over budget`;
    month = `<p class="month">${e(P.month.month)}: metered spend ${usd(spend)} of ${usd(budget)} budget, ${left}</p>`;
  }
  const recent = [...(P.recent || [])].sort((a, b) => b.started - a.started);
  const strip = recent.length ? `<section class="panel strip" data-section="recent"><h2>Recent sessions</h2><ul>` +
    recent.map((r) => `<li><span class="pool-name">${e(r.pool)}</span>${r.harness ? ` <span class="harness">${e(r.harness)}</span>` : ''} ` +
      `<span class="age">${e(ageText(r.started, ctx.now))}</span></li>`).join('') + '</ul></section>' : '';
  const cards = (P.pools || []).map((p) => poolCard(p, ctx.now)).join('');
  return `<h1>Throttle</h1><p class="overall">${overall}</p>${month}${cards ? `<ul class="cards">${cards}</ul>` : ''}${strip}` +
    routeTrail(P.routes);
}

const eventItem = (v, isNew = false) => `<li${isNew ? NEW : ''}><time>${e(v.time)}</time> <span class="ev-repo">${e(v.repo)}</span> <span class="ev-text">${e(v.text)}</span></li>`;

// the events grouped by the date of their `time`, newest day first, W03's order within a day
function timeline(events, seen) {
  const days = new Map();
  for (const v of events) {
    const d = String(v.time ?? '').slice(0, 10);
    days.set(d, [...(days.get(d) || []), v]);
  }
  return [...days.entries()].sort((a, b) => (a[0] < b[0] ? 1 : a[0] > b[0] ? -1 : 0))
    .map(([d, evs]) => `<div class="day"><h3>${e(d)}</h3><ul class="timeline">${evs.map((v) => eventItem(v, !!seen && !seen.has(evKey(v)))).join('')}</ul></div>`).join('');
}

const mergeBadge = (m) => badge(m);

export function renderActivity(data, ctx) {
  const act = data.files['activity.json'] || { events: [], triage: [], deploy: { events: [], rejected: [] } };
  const pd = prevData(ctx);
  const seen = pd ? new Set((((pd.files || {})['activity.json'] || {}).events || []).map(evKey)) : null;
  const events = timeline((act.events || []).filter((v) => !ctx.repo || v.repo === ctx.repo), seen);
  const prs = repoFiles(data).flatMap((r) => (r.open_prs || []).map((p) =>
    `<li>${e(r.repo)} ${prLink(r.repo, p.number)} ${e(p.branch)} ${mergeBadge(p.mergeable)}</li>`)).join('');
  const triage = (act.triage || []).map((i) =>
    `<li>${e(i.repo)} ${issueLink(i.repo, i.number)} ${stateBadge(i.state)} ${e(i.text ?? '')}` +
    `${i.spec_pr ? ` ${prLink(i.repo, i.spec_pr)}` : ''}</li>`).join('');
  const d = act.deploy || { events: [], rejected: [] };
  const deploys = `<p>version ${e(d.version ?? 'none')}, previous ${e(d.previous ?? 'none')}</p>` +
    `<p>rejected: ${(d.rejected || []).map(e).join(', ') || 'none'}</p>` +
    `<ul>${(d.events || []).map((v) => eventItem(v)).join('')}</ul>`;
  const cur = (on) => (on ? ' aria-current="true"' : '');
  const filters = `<p class="filter">filter: <a href="#/activity"${cur(!ctx.repo)}>all</a>` +
    `${repoFiles(data).map((r) => ` <a href="#/activity?repo=${e(r.repo)}"${cur(ctx.repo === r.repo)}>${e(r.repo)}</a>`).join('')}</p>`;
  const body = `<h1>Activity${ctx.repo ? ` of ${e(ctx.repo)}` : ''}</h1>${filters}` +
    `<section class="panel" data-section="events"><h2>Events</h2>${events}</section>` +
    `<section class="panel" data-section="prs"><h2>Open PRs</h2><ul>${prs}</ul></section>` +
    `<section class="panel" data-section="triage"><h2>Triage</h2><ul>${triage}</ul></section>` +
    `<section class="panel" data-section="deploys"><h2>Deploys</h2>${deploys}</section>`;
  return page('activity', data, ctx, body);
}

const COLUMNS = {
  id: (n) => n.id, name: (n) => n.name, track: (n) => n.track, state: (n) => n.state,
  deps: (n) => (n.deps || []).join(','), starts: (n) => n.starts,
};

export function renderRepo(data, ctx) {
  const r = repoFiles(data).find((f) => f.repo === ctx.repo);
  const title = `<h1>${e(ctx.repo)}</h1>`;
  if (!r) return page('repo', data, ctx, `${title}<p>This repository is not in the data.</p>`);
  let nodes = [...(r.nodes || [])];
  const key = COLUMNS[ctx.sort];
  if (key) {
    const sign = ctx.dir === 'desc' ? -1 : 1;
    nodes.sort((a, b) => {
      const x = key(a), y = key(b);
      return sign * (x < y ? -1 : x > y ? 1 : 0);
    });
  }
  const issueNo = (n) => { const m = /\/issues\/(\d+)$/.exec(n.url || ''); return m ? m[1] : null; };
  const view = ctx.view || {};
  const explorerView = { ...view, unfinished: !view.done }; // the page's default: the unfinished nodes (done=1: all)
  const shown = shownIds(r, explorerView); // the table lists the nodes the diagram draws
  const selected = selectedNode(r.nodes || [], view.node);
  const changed = changedNodes(r, ctx);
  const rows = nodes.filter((n) => shown.has(n.id)).map((n) => {
    const det = [];
    if (n.text) det.push(e(n.text));
    if (n.pr) det.push(`PR ${prLink(r.repo, n.pr)}`);
    if (issueNo(n)) det.push(`issue ${issueLink(r.repo, issueNo(n))}`);
    if (n.mergeable) det.push(e(n.mergeable));
    if (n.state === 'pr-open' && n.merge_ready === true) det.push(`ready to merge${n.merge_why ? `: ${e(n.merge_why)}` : ''}`);
    else if (n.state === 'pr-open' && n.merge_ready === false) det.push(`still being worked on${n.merge_why ? `: ${e(n.merge_why)}` : ''}`);
    if ((n.waiting_for || []).length) det.push(`waiting for ${n.waiting_for.map(e).join(', ')}`);
    return `<tr data-node="${e(n.id)}" data-selected="${n.id === selected}"${explorerView.unfinished && DONE.includes(n.state) ? ' data-finished="true"' : ''}${changed.has(n.id) ? NEW : ''}><td><a data-focus-key="${focusKey('table-spec', n.id)}" href="${e(`https://github.com/${r.repo}/blob/main/nodes/${n.id}-${n.name}.md`)}">${e(n.id)}</a></td>` +
      `<td><a data-focus-key="${focusKey('table', n.id)}" data-select="${e(n.id)}" href="${e(buildHash(r.repo, { ...view, node: n.id }))}">${e(n.name)}</a></td><td>${e(n.track)}</td><td>${stateBadge(n.state)}${det.length ? ` (${det.join('; ')})` : ''}</td>` +
      `<td>${(n.deps || []).map(e).join(', ')}</td><td>${e(n.starts)}</td></tr>`;
  }).join('');
  const head = Object.keys(COLUMNS).map((c) => `<th data-sort="${c}">${c}</th>`).join('');
  const prs = (r.open_prs || []).map((p) => `<li>${prLink(r.repo, p.number)} ${e(p.branch)} ${mergeBadge(p.mergeable)}</li>`).join('');
  const loop = `<p class="loop" data-loop="${r.running ? 'running' : 'idle'}">loop: ${badge(r.running ? 'running' : 'idle')}</p>` +
    `<p class="stop" data-stop="${r.stop ? 'true' : 'false'}">STOP: ${r.stop ? badge('STOP requested', 'requested') : badge('STOP not set', 'not set')}</p>`;
  const body = `${title}<div class="loop-state">${loop}</div><section class="panel" data-section="prs"><h2>Open PRs</h2><ul>${prs}</ul></section>` +
    `${renderExplorer(r, explorerView, changed)}` +
    table(`<tr>${head}</tr>${rows}`, ' data-table="nodes"');
  return page('repo', data, ctx, body);
}

// ---- Models & attempts (W07): the role runs' counters in stats.json (scheduler/site.py, C04's formulas) per role and
// model, summed over the chosen repository and days. The sums are the figures of attempt_stats.py over the same rows.
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const DAY_MS = 24 * 60 * 60 * 1000;
const ATTEMPTS = ['1', '2', '3', '4'];
const NONE = '<span class="none">—</span>'; // a count of 0 shows a dash, never 0%
const dayOf = (ms) => new Date(ms).toISOString().slice(0, 10);
// a YYYY-MM-DD date that exists: Date.parse gives NaN for some of the others (11-99) and may roll others over (11-31)
export const isDay = (v) => {
  if (typeof v !== 'string' || !DAY.test(v)) return false;
  const ms = Date.parse(`${v}T00:00:00Z`);
  return Number.isFinite(ms) && dayOf(ms) === v;
};
const shiftDay = (day, n) => dayOf(Date.parse(`${day}T00:00:00Z`) + n * DAY_MS);
const num = (v) => (Number.isFinite(v) ? v : 0);

// stats.json's rows; none when the gist has no such file or a file with no row (no day)
export function statsRows(stats) {
  return stats && Array.isArray(stats.rows) ? stats.rows.filter((r) => r && isDay(r.day)) : [];
}

// The range the view shows: from and to (YYYY-MM-DD, both ends included) from the query, within the published days (the
// first and last day of the rows) and turned round when from comes after to. The defaults: to the newest published day
// (never the browser's date: the days are the publisher's local days) and from six days before to, as far as the
// published days go.
export function modelsRange(rows, query) {
  const days = rows.map((r) => r.day).sort();
  const min = days[0], max = days[days.length - 1];
  const clamp = (d) => (d < min ? min : d > max ? max : d);
  let to = isDay(query.to) ? clamp(query.to) : max;
  let from = clamp(isDay(query.from) ? query.from : shiftDay(to, -6));
  if (from > to) [from, to] = [to, from];
  return { min, max, from, to };
}

// the address of the view: the repository (none: all of them) and the range
export function modelsHash(repo, from, to) {
  const r = repo ? `repo=${repo.split('/').map(encodeURIComponent).join('/')}&` : '';
  return `#/models?${r}from=${from}&to=${to}`;
}

// the counters of some rows, summed (attempt_stats.py's group figures are the same sums)
const zeroCounters = () => ({
  attempts: Object.fromEntries(ATTEMPTS.map((n) => [n, { total: 0, green: 0 }])),
  fail: { total: 0, gate_failed: 0, review_rejected: 0, abandoned: 0 },
  slices: { count: 0, passed: 0, reached_4: 0, stopped: 0 },
  cost: { known: 0, unknown: 0, usd: 0 },
  reviews: { count: 0, request_changes: 0 },
});
export function sumRows(rows) {
  const t = zeroCounters();
  for (const r of rows) {
    for (const n of ATTEMPTS) {
      t.attempts[n].total += num(r.attempts?.[n]?.total);
      t.attempts[n].green += num(r.attempts?.[n]?.green);
    }
    for (const part of ['fail', 'slices', 'cost', 'reviews']) {
      for (const k of Object.keys(t[part])) t[part][k] += num(r[part]?.[k]);
    }
  }
  return t;
}

// a rate with its counts, "n/d (p%)"; a zero denominator is a dash
const rateCell = (n, d) => (d ? `${n}/${d} <span class="pct">(${((100 * n) / d).toFixed(1)}%)</span>` : NONE);
// the mean cost of the passed slices with a known cost, with how many of the passed slices that is
const costCell = (c, s) => (c.known
  ? `$${(c.usd / c.known).toFixed(3)} <span class="count">(cost known for ${c.known} of ${s.passed} passed)</span>`
  : `${NONE} <span class="count">(cost known for 0 of ${s.passed} passed)</span>`);

const IMPLEMENTER_COLUMNS = [
  ['first', 'First-attempt pass'], ['pass1', 'Pass at 1'], ['pass2', 'Pass at 2'], ['pass3', 'Pass at 3'],
  ['pass4', 'Pass at 4'], ['fail_gate', 'Fail: gate'], ['fail_review', 'Fail: review'],
  ['reached_4', 'Reached attempt 4'], ['stopped', 'Stopped to ask'], ['cost', 'Cost per completed slice'],
];
const REVIEWER_COLUMNS = [['reviews', 'Slice reviews'], ['request_changes', 'Request changes']];

function implementerCells(rows) {
  const t = sumRows(rows);
  const a = t.attempts, f = t.fail, s = t.slices;
  return [
    ['first', rateCell(a['1'].green, a['1'].total)], ['pass1', rateCell(a['1'].green, a['1'].total)],
    ['pass2', rateCell(a['2'].green, a['2'].total)], ['pass3', rateCell(a['3'].green, a['3'].total)],
    ['pass4', rateCell(a['4'].green, a['4'].total)],
    ['fail_gate', rateCell(f.gate_failed, f.total)], ['fail_review', rateCell(f.review_rejected, f.total)],
    ['reached_4', rateCell(s.reached_4, s.count)], ['stopped', rateCell(s.stopped, s.count)],
    ['cost', costCell(t.cost, s)],
  ];
}

function reviewerCells(rows) {
  const v = sumRows(rows).reviews;
  return [['reviews', v.count ? String(v.count) : NONE], ['request_changes', rateCell(v.request_changes, v.count)]];
}

// one role's table: a row per model of the chosen rows, its figures over the range
function roleTable(role, label, columns, cells, rows, range) {
  const models = [...new Set(rows.filter((r) => r.role === role).map((r) => r.model))].sort();
  if (!models.length) return '<p class="note">No role runs of this role in the chosen repository.</p>';
  const body = models.map((m) => {
    const inRange = rows.filter((r) => r.role === role && r.model === m && r.day >= range.from && r.day <= range.to);
    const tds = cells(inRange).map(([name, html]) => `<td data-figure="${name}">${html}</td>`).join('');
    return `<tr data-model="${e(m)}"><th scope="row">${e(m)}</th>${tds}</tr>`;
  }).join('');
  const head = `<tr><th scope="col">${label}</th>${columns.map(([, text]) => `<th scope="col">${text}</th>`).join('')}</tr>`;
  return table(head + body, ` data-role="${role}"`);
}

export function renderModels(data, ctx) {
  const rows = statsRows(data.files['stats.json']);
  if (!rows.length) {
    return page('models', data, ctx, '<h1>Models &amp; attempts</h1><p>No data yet: the gist has no role-run counters (stats.json).</p>');
  }
  const range = modelsRange(rows, ctx.query || {});
  const repos = [...new Set(rows.map((r) => r.repo))].sort();
  const repo = ctx.repo || null;
  const chosen = repo ? rows.filter((r) => r.repo === repo) : rows;
  const cur = (on) => (on ? ' aria-current="true"' : '');
  const filter = `<p class="filter">repository: <a href="${e(modelsHash(null, range.from, range.to))}"${cur(!repo)}>all</a>` +
    repos.map((r) => ` <a href="${e(modelsHash(r, range.from, range.to))}"${cur(repo === r)}>${e(r)}</a>`).join('') + '</p>';
  const dates = `<p class="range">${[['from', 'From'], ['to', 'To']].map(([n, label]) =>
    `<label>${label} <input type="date" name="${n}" value="${e(range[n])}" min="${e(range.min)}" max="${e(range.max)}"></label>`).join(' ')}</p>`;
  const body = `<h1>Models &amp; attempts</h1>${filter}${dates}` +
    `<p class="note">Local days ${e(range.from)} to ${e(range.to)}, ${repo ? e(repo) : 'all repositories'}. A slice counts on ` +
    `its last run's day, under its first implementer attempt's model.</p>` +
    `<section class="panel" data-section="implementer"><h2>Implementer</h2>` +
    `${roleTable('implementer', 'Model', IMPLEMENTER_COLUMNS, implementerCells, chosen, range)}</section>` +
    `<section class="panel" data-section="reviewer"><h2>Reviewer</h2>` +
    `${roleTable('reviewer', 'Model (reviewed)', REVIEWER_COLUMNS, reviewerCells, chosen, range)}</section>`;
  return page('models', data, ctx, body);
}

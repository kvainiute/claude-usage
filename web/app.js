const $ = (s) => document.querySelector(s);
const HOUR = 3600e3;
const DAY = 24 * HOUR;
const FAMILIES = [
  { id: 'opus', label: 'Opus', color: 'var(--series-1)' },
  { id: 'sonnet', label: 'Sonnet', color: 'var(--series-2)' },
  { id: 'haiku', label: 'Haiku', color: 'var(--series-3)' },
  { id: 'fable', label: 'Fable', color: 'var(--series-4)' },
  { id: 'other', label: 'Other', color: 'var(--series-other)' },
];
const familyOf = (model) => FAMILIES.find((f) => model.toLowerCase().includes(f.id))?.id ?? (/mythos/i.test(model) ? 'fable' : 'other');

const store = {
  get(k, d) { try { return localStorage.getItem(k) ?? d; } catch { return d; } },
  set(k, v) { try { localStorage.setItem(k, v); } catch {} },
};

const state = {
  limits: null,
  selected: store.get('account', null),
  days: Number(store.get('days', 30)),
  burnGroup: store.get('burn', 'session'),
  history: null,
  theme: store.get('theme', 'auto'),
};

const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
function usd(n) {
  if (n >= 1e4) return '$' + (n / 1e3).toFixed(1).replace(/\.0$/, '') + 'K';
  if (n >= 100) return '$' + Math.round(n).toLocaleString();
  if (n >= 10) return '$' + n.toFixed(1);
  return '$' + n.toFixed(2);
}
function compact(n) {
  if (n >= 1e9) return (n / 1e9).toFixed(1).replace(/\.0$/, '') + 'B';
  if (n >= 1e6) return (n / 1e6).toFixed(1).replace(/\.0$/, '') + 'M';
  if (n >= 1e4) return (n / 1e3).toFixed(0) + 'K';
  return Math.round(n).toLocaleString();
}
function duration(ms) {
  if (ms <= 0) return 'now';
  const m = Math.round(ms / 60e3);
  if (m < 60) return `${m}m`;
  const h = Math.floor(m / 60);
  if (h < 24) return `${h}h ${m % 60}m`;
  return `${Math.floor(h / 24)}d ${h % 24}h`;
}
function clock(ts) {
  const d = new Date(ts);
  const t = d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  if (new Date().toDateString() === d.toDateString()) return t;
  return d.toLocaleDateString([], { weekday: 'short' }) + ' ' + t;
}
const pct = (n) => `${Math.round(n)}%`;
const severity = (p) => (p >= 95 ? 'critical' : p >= 80 ? 'warning' : '');

const ICONS = {
  ok: '<svg width="14" height="14" viewBox="0 0 16 16" aria-hidden="true"><circle cx="8" cy="8" r="7" fill="var(--good)"/><path d="M5 8.2l2 2 4-4.2" stroke="#fff" stroke-width="1.8" fill="none" stroke-linecap="round" stroke-linejoin="round"/></svg>',
  warn: '<svg width="14" height="14" viewBox="0 0 16 16" aria-hidden="true"><path d="M8 1.5l7 12.5H1z" fill="var(--serious)"/><path d="M8 6v3.6" stroke="#fff" stroke-width="1.8" stroke-linecap="round"/><circle cx="8" cy="11.8" r="1" fill="#fff"/></svg>',
  stop: '<svg width="14" height="14" viewBox="0 0 16 16" aria-hidden="true"><path d="M5 1h6l4 4v6l-4 4H5l-4-4V5z" fill="var(--critical)"/><path d="M5.5 8h5" stroke="#fff" stroke-width="1.8" stroke-linecap="round"/></svg>',
  idle: '<svg width="14" height="14" viewBox="0 0 16 16" aria-hidden="true"><circle cx="8" cy="8" r="6.2" fill="none" stroke="var(--muted)" stroke-width="1.6"/></svg>',
};

const tip = $('#tooltip');
function showTip(e, html) {
  tip.innerHTML = html;
  tip.hidden = false;
  const r = tip.getBoundingClientRect();
  let x = e.clientX + 14;
  let y = e.clientY + 14;
  if (x + r.width > innerWidth - 8) x = e.clientX - r.width - 14;
  if (y + r.height > innerHeight - 8) y = e.clientY - r.height - 14;
  tip.style.left = `${Math.max(8, x)}px`;
  tip.style.top = `${Math.max(8, y)}px`;
}
const hideTip = () => (tip.hidden = true);
const ttRow = (label, value, color) =>
  `<div class="tt-row"><span>${color ? `<i class="swatch" style="background:${color};margin:0"></i>` : ''}${esc(label)}</span><span>${esc(value)}</span></div>`;

function bestAccountId(accounts) {
  const ok = accounts.filter((a) => a.ok && a.limits.length);
  if (ok.length < 2) return null;
  const used = (a) => Math.max(...a.limits.filter((l) => l.kind === 'session' || l.kind === 'weekly_all').map((l) => l.percent), 0);
  const sorted = [...ok].sort((a, b) => used(a) - used(b));
  return used(sorted[1]) - used(sorted[0]) >= 10 ? sorted[0].id : null;
}

function forecastLine(l, now) {
  const f = l.forecast;
  if (f.method === 'limited') return `${ICONS.stop}<span>Limit reached. Resets in ${duration(l.resetsAt - now)}.</span>`;
  if (f.hitAt) return `${ICONS.warn}<span>At this pace you'll hit the limit around <strong>${clock(f.hitAt)}</strong> (in ${duration(f.hitAt - now)})</span>`;
  if (f.method === 'none') return `${ICONS.idle}<span>${l.percent > 0 ? 'Too early in this window to forecast' : 'No usage in this window yet'}</span>`;
  const rate = f.ratePerHour != null && f.method === 'recent' ? ` · ${f.ratePerHour < 0.5 ? 'idle' : `+${f.ratePerHour.toFixed(1)}%/h`} lately` : '';
  return `${ICONS.ok}<span>On pace for ~${pct(f.projectedAtReset)} by reset${rate}</span>`;
}

function limitBlock(l, now) {
  const sev = severity(l.percent);
  return `<div class="limit">
    <div class="limit-row"><span class="limit-label">${esc(l.label)}</span><span class="limit-pct">${pct(l.percent)}</span></div>
    <div class="meter ${sev}" role="meter" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${l.percent}" aria-label="${esc(l.label)} used">
      <div class="meter-fill ${sev}" style="width:${Math.min(100, l.percent)}%"></div>
      <div class="pace" style="left:${l.forecast.pacePercent}%" title="Even pace: ${pct(l.forecast.pacePercent)} of the window has passed"></div>
    </div>
    <div class="limit-foot"><span>${pct(100 - l.percent)} left</span><span>Resets in ${duration(l.resetsAt - now)} · ${clock(l.resetsAt)}</span></div>
    <div class="forecast">${forecastLine(l, now)}</div>
  </div>`;
}

function planLabel(plan) {
  if (!plan?.subscriptionType) return '';
  const tier = plan.rateLimitTier?.match(/(\d+x)/)?.[1];
  const name = plan.subscriptionType[0].toUpperCase() + plan.subscriptionType.slice(1);
  return tier ? `${name} · ${tier}` : name;
}

function renderCards() {
  const { accounts, now } = state.limits;
  const best = bestAccountId(accounts);
  $('#accounts').innerHTML = accounts
    .map((a) => {
      const head = `<div class="card-head"><h2>${esc(a.label)}</h2>${best === a.id ? '<span class="chip best">Most room now</span>' : ''}${a.plan ? `<span class="chip">${esc(planLabel(a.plan))}</span>` : ''}</div>
        <div class="card-meta">${esc([a.email, a.org && !a.org.includes(a.email) ? a.org : null].filter(Boolean).join(' · ')) || '&nbsp;'}</div>`;
      let body;
      if (!a.ok) {
        body = `<div class="error">${ICONS.warn}<span>${esc(a.error.message).replace(/`([^`]+)`/g, '<code>$1</code>')}</span></div>`;
      } else {
        const limits = [...a.limits].sort((x, y) => (x.group === 'session' ? -1 : 0) - (y.group === 'session' ? -1 : 0));
        body = limits.map((l) => limitBlock(l, now)).join('');
        if (a.spend) body += `<div class="spend">Extra usage: ${a.spend.used.toFixed(2)} of ${a.spend.limit.toFixed(2)} ${esc(a.spend.currency)} this month</div>`;
        if (a.stale) body += `<div class="spend">${ICONS.warn} Showing last known values. ${esc(a.error.message).replace(/`([^`]+)`/g, '<code>$1</code>')}</div>`;
      }
      return `<div class="card" role="button" tabindex="0" data-id="${esc(a.id)}" aria-current="${a.id === state.selected}">${head}${body}</div>`;
    })
    .join('');
  for (const el of document.querySelectorAll('.card')) {
    const pick = () => selectAccount(el.dataset.id);
    el.addEventListener('click', pick);
    el.addEventListener('keydown', (e) => (e.key === 'Enter' || e.key === ' ') && (e.preventDefault(), pick()));
  }
  const newest = Math.max(...accounts.map((a) => a.fetchedAt || 0));
  $('#updated').textContent = newest ? `Updated ${new Date(newest).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}` : '';
}

function renderTabs() {
  $('#tabs').innerHTML = state.limits.accounts
    .map((a) => `<button type="button" role="tab" data-id="${esc(a.id)}" aria-selected="${a.id === state.selected}">${esc(a.label)}</button>`)
    .join('');
  for (const b of $('#tabs').querySelectorAll('button')) b.onclick = () => selectAccount(b.dataset.id);
  for (const b of $('#range').querySelectorAll('button')) b.setAttribute('aria-pressed', String(Number(b.dataset.days) === state.days));
}

function niceMax(v, steps = 4) {
  if (v <= 0) return 1;
  const raw = v / steps;
  const mag = 10 ** Math.floor(Math.log10(raw));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * mag).find((s) => s >= raw);
  return step * steps;
}
const roundTop = (x, y, w, h, r) => {
  r = Math.min(r, h, w / 2);
  return `M${x},${y + h}V${y + r}Q${x},${y} ${x + r},${y}H${x + w - r}Q${x + w},${y} ${x + w},${y + r}V${y + h}Z`;
};

function currentAccount() {
  return state.limits?.accounts.find((a) => a.id === state.selected);
}

function renderBurn() {
  const acc = currentAccount();
  const el = $('#burn');
  const groups = acc?.ok ? [...new Set(acc.limits.map((l) => l.group))] : [];
  if (!groups.includes(state.burnGroup) && groups.length) state.burnGroup = groups[0];
  $('#burn-switch').innerHTML = groups
    .map((g) => `<button type="button" data-g="${g}" aria-pressed="${g === state.burnGroup}">${g === 'session' ? '5 hours' : 'Week'}</button>`)
    .join('');
  for (const b of $('#burn-switch').querySelectorAll('button')) b.onclick = () => { state.burnGroup = b.dataset.g; store.set('burn', b.dataset.g); renderBurn(); };

  const l = acc?.ok && (acc.limits.find((x) => x.group === state.burnGroup && (x.kind === 'session' || x.kind === 'weekly_all')) || acc.limits.find((x) => x.group === state.burnGroup));
  if (!l) {
    $('#burn-title').textContent = 'Current window';
    $('#burn-sub').textContent = '';
    el.innerHTML = `<div class="empty">${acc?.ok === false ? 'No limit data for this account' : 'Loading…'}</div>`;
    return;
  }
  const now = state.limits.now;
  $('#burn-title').textContent = l.label;
  $('#burn-sub').textContent = `${clock(l.windowStart)} → ${clock(l.resetsAt)} · ${pct(l.percent)} used, ${pct(l.forecast.pacePercent)} of time passed`;

  const W = el.clientWidth || 800;
  const H = 220;
  const m = { t: 12, r: 56, b: 24, l: 36 };
  const iw = W - m.l - m.r;
  const ih = H - m.t - m.b;
  const x = (t) => m.l + ((t - l.windowStart) / l.durationMs) * iw;
  const y = (p) => m.t + ih - (Math.min(100, p) / 100) * ih;

  const pts = l.samples.filter((s) => s.t <= now).sort((a, b) => a.t - b.t);
  if (!pts.length || pts.at(-1).t < now - 60e3) pts.push({ t: now, percent: l.percent });

  let g = '';
  for (const p of [0, 25, 50, 75, 100]) {
    g += `<line x1="${m.l}" x2="${m.l + iw}" y1="${y(p)}" y2="${y(p)}" stroke="${p === 0 ? 'var(--axis)' : 'var(--grid)'}" />`;
    g += `<text x="${m.l - 8}" y="${y(p) + 4}" text-anchor="end">${p}%</text>`;
  }
  const tickStep = l.durationMs <= 5 * HOUR ? HOUR : DAY;
  for (let t = l.windowStart + tickStep; t < l.resetsAt; t += tickStep) {
    g += `<text x="${x(t)}" y="${H - 6}" text-anchor="middle">${l.durationMs <= 5 * HOUR ? new Date(t).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) : new Date(t).toLocaleDateString([], { weekday: 'short' })}</text>`;
  }
  g += `<line x1="${x(l.windowStart)}" y1="${y(0)}" x2="${x(l.resetsAt)}" y2="${y(100)}" stroke="var(--muted)" stroke-width="1" opacity=".5"/>`;
  g += `<text x="${m.l + iw + 6}" y="${y(100) + 4}" class="label-strong">Limit</text>`;
  g += `<line x1="${x(now)}" x2="${x(now)}" y1="${m.t}" y2="${m.t + ih}" stroke="var(--axis)" />`;

  const first = pts[0];
  g += `<line x1="${x(l.windowStart)}" y1="${y(0)}" x2="${x(first.t)}" y2="${y(first.percent)}" stroke="var(--series-1)" stroke-width="2" opacity=".35" stroke-linecap="round"/>`;
  if (pts.length > 1) {
    const d = pts.map((p, i) => `${i ? 'L' : 'M'}${x(p.t).toFixed(1)},${y(p.percent).toFixed(1)}`).join('');
    g += `<path d="${d}L${x(pts.at(-1).t)},${y(0)}L${x(first.t)},${y(0)}Z" fill="var(--series-1)" opacity=".1"/>`;
    g += `<path d="${d}" fill="none" stroke="var(--series-1)" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>`;
  }
  const f = l.forecast;
  if (f.method !== 'none' && f.method !== 'limited' && f.ratePerHour > 0) {
    const endT = f.hitAt ?? l.resetsAt;
    const endP = f.hitAt ? 100 : f.projectedAtReset;
    g += `<line x1="${x(now)}" y1="${y(l.percent)}" x2="${x(endT)}" y2="${y(endP)}" stroke="var(--text-2)" stroke-width="2" stroke-dasharray="4 4" stroke-linecap="round"/>`;
    g += `<text x="${Math.min(x(endT) + 6, m.l + iw + 6)}" y="${y(endP) + (f.hitAt ? 16 : 4)}" class="label-strong">${f.hitAt ? clock(f.hitAt) : pct(endP)}</text>`;
  }
  g += `<circle cx="${x(now)}" cy="${y(l.percent)}" r="5" fill="var(--series-1)" stroke="var(--surface)" stroke-width="2"/>`;
  g += `<text x="${x(now) - 8}" y="${y(l.percent) - 10}" text-anchor="end" class="label-strong">${pct(l.percent)}</text>`;
  g += `<line id="burn-x" y1="${m.t}" y2="${m.t + ih}" stroke="var(--text-2)" visibility="hidden"/>`;
  g += `<rect id="burn-hit" x="${m.l}" y="${m.t}" width="${iw}" height="${ih}" fill="transparent"/>`;

  el.innerHTML = `<svg width="${W}" height="${H}" role="img" aria-label="${esc(l.label)} usage over the current window">${g}</svg>`;
  const cross = el.querySelector('#burn-x');
  const hit = el.querySelector('#burn-hit');
  hit.addEventListener('mousemove', (e) => {
    const rect = hit.getBoundingClientRect();
    const t = l.windowStart + ((e.clientX - rect.left) / rect.width) * l.durationMs;
    let html = `<div class="tt-title">${clock(t)}</div>`;
    if (t <= now) {
      const near = pts.reduce((a, b) => (Math.abs(b.t - t) < Math.abs(a.t - t) ? b : a));
      html += ttRow('Used', pct(near.percent), 'var(--series-1)') + ttRow('Sampled', clock(near.t));
    } else if (f.ratePerHour > 0) {
      html += ttRow('Projected', pct(Math.min(100, l.percent + f.ratePerHour * ((t - now) / HOUR))));
    }
    html += ttRow('Even pace', pct(((t - l.windowStart) / l.durationMs) * 100));
    cross.setAttribute('x1', x(t));
    cross.setAttribute('x2', x(t));
    cross.setAttribute('visibility', 'visible');
    showTip(e, html);
  });
  hit.addEventListener('mouseleave', () => { cross.setAttribute('visibility', 'hidden'); hideTip(); });
}

function renderTiles() {
  const h = state.history;
  if (!h) return ($('#tiles').innerHTML = '');
  const tiles = [
    ['This 5-hour window', usd(h.totals.sessionWindow), 'API-equivalent, Claude Code only'],
    ['Today', usd(h.totals.today), new Date().toLocaleDateString([], { weekday: 'long' })],
    ['Last 7 days', usd(h.totals.last7), `${usd(h.totals.last7 / 7)} a day on average`],
    ['Month to date', usd(h.totals.monthToDate), `Since ${new Date(new Date().getFullYear(), new Date().getMonth(), 1).toLocaleDateString([], { month: 'short', day: 'numeric' })}`],
  ];
  $('#tiles').innerHTML = tiles
    .map(([label, value, sub]) => `<div class="tile"><div class="tile-label">${label}</div><div class="tile-value">${value}</div><div class="tile-sub">${esc(sub)}</div></div>`)
    .join('');
}

function renderDaily() {
  const el = $('#daily');
  const h = state.history;
  if (!h) return (el.innerHTML = '<div class="empty">Loading…</div>');
  const present = FAMILIES.filter((f) => h.daily.some((d) => d.families[f.id] > 0));
  $('#daily-legend').innerHTML = present.length > 1 ? present.map((f) => `<span><i style="background:${f.color}"></i>${f.label}</span>`).join('') : '';
  if (!h.daily.some((d) => d.cost > 0)) return (el.innerHTML = '<div class="empty">No Claude Code usage in this range</div>');

  const W = el.clientWidth || 800;
  const H = 240;
  const m = { t: 16, r: 8, b: 24, l: 48 };
  const iw = W - m.l - m.r;
  const ih = H - m.t - m.b;
  const max = niceMax(Math.max(...h.daily.map((d) => d.cost)));
  const band = iw / h.daily.length;
  const bw = Math.max(2, Math.min(24, band - 2));
  const y = (v) => m.t + ih - (v / max) * ih;

  let g = '';
  for (let i = 0; i <= 4; i++) {
    const v = (max / 4) * i;
    g += `<line x1="${m.l}" x2="${m.l + iw}" y1="${y(v)}" y2="${y(v)}" stroke="${i ? 'var(--grid)' : 'var(--axis)'}"/>`;
    g += `<text x="${m.l - 8}" y="${y(v) + 4}" text-anchor="end">${usd(v)}</text>`;
  }
  const labelEvery = Math.ceil(h.daily.length / Math.max(2, Math.floor(iw / 56)));
  h.daily.forEach((d, i) => {
    const cx = m.l + band * i + band / 2;
    const x0 = cx - bw / 2;
    const segs = FAMILIES.map((f) => [f, d.families[f.id] || 0]).filter(([, v]) => v > 0);
    let base = 0;
    segs.forEach(([f, v], j) => {
      const top = y(base + v);
      const bottom = y(base);
      const hgt = Math.max(0, bottom - top - (j > 0 ? 2 : 0));
      if (hgt > 0) {
        g += j === segs.length - 1
          ? `<path d="${roundTop(x0, top, bw, hgt, 4)}" fill="${f.color}"/>`
          : `<rect x="${x0}" y="${top}" width="${bw}" height="${hgt}" fill="${f.color}"/>`;
      }
      base += v;
    });
    if ((h.daily.length - 1 - i) % labelEvery === 0) {
      const dt = new Date(d.date + 'T12:00:00');
      g += `<text x="${cx}" y="${H - 6}" text-anchor="middle">${dt.toLocaleDateString([], h.daily.length <= 7 ? { weekday: 'short' } : { month: 'short', day: 'numeric' })}</text>`;
    }
    g += `<rect class="hit" data-i="${i}" x="${m.l + band * i}" y="${m.t}" width="${band}" height="${ih}" fill="transparent"/>`;
  });
  el.innerHTML = `<svg width="${W}" height="${H}" role="img" aria-label="Daily API-equivalent cost">${g}</svg>`;
  for (const r of el.querySelectorAll('.hit')) {
    r.addEventListener('mousemove', (e) => {
      const d = h.daily[r.dataset.i];
      const dt = new Date(d.date + 'T12:00:00');
      let html = `<div class="tt-title">${dt.toLocaleDateString([], { weekday: 'short', month: 'short', day: 'numeric' })}</div>`;
      html += ttRow('Total', usd(d.cost));
      for (const f of FAMILIES) if (d.families[f.id]) html += ttRow(f.label, usd(d.families[f.id]), f.color);
      html += ttRow('Tokens', compact(d.tokens));
      showTip(e, html);
    });
    r.addEventListener('mouseleave', hideTip);
  }
}

function renderHeatmap() {
  const el = $('#heatmap');
  const h = state.history;
  if (!h) return (el.innerHTML = '');
  const max = Math.max(...h.heatmap.flat());
  if (max <= 0) return (el.innerHTML = '<div class="empty">No activity in this range</div>');
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const short = (el.clientWidth || 600) < 480;
  const W = el.clientWidth || 600;
  const lw = short ? 16 : 32;
  const gap = 2;
  const cell = Math.max(10, Math.floor((W - lw) / 24) - gap);
  const H = 7 * (cell + gap) + 18;
  const level = (v) => (v <= 0 ? 0 : Math.min(6, 1 + Math.floor((v / max) * 6 * 0.999)));
  let g = '';
  h.heatmap.forEach((row, di) => {
    g += `<text x="0" y="${di * (cell + gap) + cell / 2 + 4}">${short ? days[di][0] : days[di]}</text>`;
    row.forEach((v, hr) => {
      g += `<rect class="hit" data-d="${di}" data-h="${hr}" x="${lw + hr * (cell + gap)}" y="${di * (cell + gap)}" width="${cell}" height="${cell}" rx="2" fill="var(--seq-${level(v)})"/>`;
    });
  });
  for (const hr of [0, 6, 12, 18]) g += `<text x="${lw + hr * (cell + gap)}" y="${H - 2}">${String(hr).padStart(2, '0')}:00</text>`;
  el.innerHTML = `<svg width="${W}" height="${H}" role="img" aria-label="Usage by weekday and hour">${g}</svg>
    <div class="heat-legend">Less ${[0, 1, 2, 3, 4, 5, 6].map((i) => `<i style="background:var(--seq-${i})"></i>`).join('')} More</div>`;
  for (const r of el.querySelectorAll('.hit')) {
    r.addEventListener('mousemove', (e) => {
      const v = h.heatmap[r.dataset.d][r.dataset.h];
      const hr = Number(r.dataset.h);
      showTip(e, `<div class="tt-title">${days[r.dataset.d]} ${String(hr).padStart(2, '0')}:00–${String((hr + 1) % 24).padStart(2, '0')}:00</div>${ttRow('Cost', usd(v))}${ttRow('Avg per week', usd(v / Math.max(1, h.days / 7)))}`);
    });
    r.addEventListener('mouseleave', hideTip);
  }
}

function renderModels() {
  const h = state.history;
  const acc = currentAccount();
  if (!h) return;
  const total = h.models.reduce((s, m) => s + m.cost, 0) || 1;
  $('#models').innerHTML = h.models.length
    ? `<table><thead><tr><th>Model</th><th class="r">Cost</th><th class="r">Share</th><th class="r hide-sm">Output</th></tr></thead><tbody>${h.models
        .slice(0, 8)
        .map((m) => {
          const fam = FAMILIES.find((f) => f.id === familyOf(m.name));
          return `<tr><td class="name"><i class="swatch" style="background:${fam.color}"></i>${esc(m.name.replace(/^claude-/, ''))}</td><td class="r">${usd(m.cost)}</td><td class="r">${pct((m.cost / total) * 100)}</td><td class="r hide-sm">${compact(m.output)}</td></tr>`;
        })
        .join('')}</tbody></table>`
    : '<div class="empty">No models used in this range</div>';

  const rows = acc?.breakdown;
  const colors = ['var(--series-1)', 'var(--series-2)', 'var(--series-3)', 'var(--series-4)'];
  $('#breakdown').innerHTML = rows?.length
    ? `<h3 style="font-size:14px;margin-top:20px">Weekly limit by surface</h3><p class="muted" style="font-size:13px">From Anthropic, includes claude.ai</p>
       <div class="segbar">${rows.map((r, i) => `<div style="flex:${r.percent};background:${colors[i % 4]}" title="${esc(r.display_name)}: ${r.percent}%"></div>`).join('')}</div>
       <div class="legend">${rows.map((r, i) => `<span><i style="background:${colors[i % 4]}"></i>${esc(r.display_name)} ${r.percent}%</span>`).join('')}</div>`
    : '';
}

function renderProjects() {
  const h = state.history;
  if (!h) return;
  const el = $('#projects');
  if (!h.projects.length) return (el.innerHTML = '<div class="empty">No projects in this range</div>');
  const top = h.projects.slice(0, 12);
  const rest = h.projects.slice(12);
  if (rest.length) {
    top.push(rest.reduce((a, p) => ({ ...a, cost: a.cost + p.cost, tokens: a.tokens + p.tokens, messages: a.messages + p.messages, sessions: a.sessions + p.sessions }), { name: `${rest.length} other projects`, cost: 0, tokens: 0, messages: 0, sessions: 0 }));
  }
  const max = Math.max(...top.map((p) => p.cost)) || 1;
  el.innerHTML = `<div class="table-wrap"><table><thead><tr><th>Project</th><th>Share of cost</th><th class="r">Cost</th><th class="r hide-sm">Sessions</th><th class="r hide-sm">Requests</th><th class="r">Tokens</th></tr></thead><tbody>${top
    .map((p) => `<tr><td class="name" title="${esc(p.name)}">${esc(p.name)}</td><td><div class="share"><div style="width:${(p.cost / max) * 100}%"></div></div></td><td class="r">${usd(p.cost)}</td><td class="r hide-sm">${p.sessions}</td><td class="r hide-sm">${p.messages.toLocaleString()}</td><td class="r">${compact(p.tokens)}</td></tr>`)
      .join('')}</tbody></table></div>`;
}

const COMPACT = new URLSearchParams(location.search).has('embed');

function shortLabel(l) {
  if (l.kind === 'session') return '5h';
  if (l.kind === 'weekly_all') return 'Week';
  return l.label.replace(/^Weekly · /, '');
}

function compactNote(a, now) {
  if (!a.ok) return `${ICONS.warn}<span>${esc(a.error.message).replace(/`([^`]+)`/g, '<code>$1</code>')}</span>`;
  const limited = a.limits.find((l) => l.forecast.method === 'limited');
  if (limited) return `${ICONS.stop}<span>${esc(shortLabel(limited))} limit reached, resets ${clock(limited.resetsAt)}</span>`;
  const hit = a.limits.filter((l) => l.forecast.hitAt).sort((x, y) => x.forecast.hitAt - y.forecast.hitAt)[0];
  if (hit) return `${ICONS.warn}<span>At this pace, ${esc(shortLabel(hit))} limit at <strong>${clock(hit.forecast.hitAt)}</strong> (in ${duration(hit.forecast.hitAt - now)})</span>`;
  if (a.stale) return `${ICONS.idle}<span>${esc(a.error?.message || "Showing last saved values.")}</span>`;
  return '';
}

function renderCompact() {
  const { accounts, now } = state.limits;
  const best = bestAccountId(accounts);
  const html = accounts
    .map((a) => {
      const rows = (a.limits || [])
        .filter((l) => l.kind === 'session' || l.kind === 'weekly_all' || l.percent > 0)
        .sort((x, y) => (x.group === 'session' ? -1 : 0) - (y.group === 'session' ? -1 : 0))
        .map((l) => {
          const sev = severity(l.percent);
          const f = l.forecast;
          const title = `${l.label}: ${pct(l.percent)} used, resets ${clock(l.resetsAt)} (in ${duration(l.resetsAt - now)})` + (f.method !== 'none' && f.method !== 'limited' && !f.hitAt ? `. On pace for ~${pct(f.projectedAtReset)}.` : '');
          return `<div class="c-row" title="${esc(title)}">
            <span class="c-label">${esc(shortLabel(l))}</span>
            <div class="meter ${sev}"><div class="meter-fill ${sev}" style="width:${Math.min(100, l.percent)}%"></div><div class="pace" style="left:${f.pacePercent}%"></div></div>
            <span class="c-pct">${pct(l.percent)}</span>
            <span class="c-reset">${clock(l.resetsAt)}</span>
          </div>`;
        })
        .join('');
      const note = compactNote(a, now);
      return `<div class="c-acc">
        <div class="c-head"><strong>${esc(a.label)}</strong>${a.plan ? `<span class="chip">${esc(planLabel(a.plan))}</span>` : ''}${best === a.id ? '<span class="chip best">Most room</span>' : ''}</div>
        ${rows}${note ? `<div class="forecast">${note}</div>` : ''}
      </div>`;
    })
    .join('');
  const newest = Math.max(...accounts.map((a) => a.fetchedAt || 0));
  $('#accounts').innerHTML = `${html}<div class="c-foot">
    <span class="muted">${newest ? `Updated ${new Date(newest).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}` : ''}</span>
    <span><button type="button" class="link" id="c-refresh">Refresh</button> · <a class="link" href="index.html">Full dashboard</a></span>
  </div>`;
  $('#c-refresh').onclick = () => loadLimits(true);
  requestAnimationFrame(() => window.webkit?.messageHandlers?.resize?.postMessage(Math.ceil(document.querySelector('main').getBoundingClientRect().height)));
}

async function loadLimits(force = false) {
  const res = await fetch(`/api/limits${force ? '?force=1' : ''}`);
  state.limits = await res.json();
  if (COMPACT) return renderCompact();
  if (!state.limits.accounts.some((a) => a.id === state.selected)) state.selected = state.limits.accounts[0]?.id;
  renderCards();
  renderTabs();
  renderBurn();
  renderTiles();
}

async function loadHistory() {
  const id = state.selected;
  const days = state.days;
  const res = await fetch(`/api/history?account=${encodeURIComponent(id)}&days=${days}`);
  const h = await res.json();
  if (id !== state.selected || days !== state.days) return;
  state.history = h;
  renderHistory();
}

function renderHistory() {
  renderTiles();
  renderDaily();
  renderHeatmap();
  renderModels();
  renderProjects();
}

function selectAccount(id) {
  if (id === state.selected) return;
  state.selected = id;
  store.set('account', id);
  state.history = null;
  renderCards();
  renderTabs();
  renderBurn();
  renderHistory();
  loadHistory();
}

for (const b of $('#range').querySelectorAll('button')) {
  b.onclick = () => {
    state.days = Number(b.dataset.days);
    store.set('days', state.days);
    renderTabs();
    loadHistory();
  };
}

$('#refresh').onclick = async () => {
  $('#refresh').disabled = true;
  try { await Promise.all([loadLimits(true), loadHistory()]); } finally { $('#refresh').disabled = false; }
};

function applyTheme() {
  if (state.theme === 'auto') document.documentElement.removeAttribute('data-theme');
  else document.documentElement.dataset.theme = state.theme;
  $('#theme').textContent = { auto: 'Auto', light: 'Light', dark: 'Dark' }[state.theme];
}
$('#theme').onclick = () => {
  state.theme = { auto: 'light', light: 'dark', dark: 'auto' }[state.theme];
  store.set('theme', state.theme);
  applyTheme();
};
if (COMPACT) {
  document.body.classList.add('embed');
  state.theme = 'auto';
}
applyTheme();

if (COMPACT) {
  window.__refresh = () => loadLimits().catch(() => {});
  await loadLimits();
  setInterval(() => loadLimits().catch(() => {}), 60e3);
} else {
  let resizeTimer;
  new ResizeObserver(() => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(() => { if (state.limits) renderBurn(); renderDaily(); renderHeatmap(); }, 120);
  }).observe(document.querySelector('main'));

  await loadLimits();
  await loadHistory();
  setInterval(() => loadLimits().catch(() => {}), 60e3);
  setInterval(() => loadHistory().catch(() => {}), 5 * 60e3);
}

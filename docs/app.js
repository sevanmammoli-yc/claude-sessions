{
'use strict';
const $ = (s, r = document) => r.querySelector(s);
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
const ACC = { working: '#6b94ff', waiting: '#ffbd47', error: '#ff4761', done: '#66edb3' };
const ORDER = { waiting: 0, error: 1, working: 2, done: 3 };
const WORD = { waiting: n => n === 1 ? 'ti aspetta' : 'ti aspettano', error: n => n === 1 ? 'errore' : 'errori', working: () => 'al lavoro', done: n => n === 1 ? 'finita' : 'finite' };
const rowH = s => s.detail ? 56 : 46;
const esc = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

/* ---------- Il pallino: disco scuro, sfera vera, anello per stato, badge ---------- */
const DOTS = [];
const vio = { observe() {} };
setInterval(() => { for (const d of DOTS) { const r = d.el.getBoundingClientRect(); d.vis = r.bottom > -60 && r.top < innerHeight + 60; } }, 250);
class Dot {
  constructor() {
    const el = this.el = document.createElement('div');
    el.className = 'dot';
    el.innerHTML = '<div class="aura"></div><div class="disc"></div><canvas></canvas><cs-sphere state="idle"></cs-sphere><div class="wave"></div><div class="wave"></div><div class="badge"><span></span></div>';
    this.cv = el.querySelector('canvas');
    this.ctx = this.cv.getContext('2d');
    this.sp = el.querySelector('cs-sphere');
    this.badge = el.querySelector('.badge');
    this.dpr = Math.min(2, devicePixelRatio || 1);
    this.cv.width = this.cv.height = Math.round(45 * this.dpr);
    this.state = undefined; this.seed = 'x'; this.vis = true;
    el._dot = this; vio.observe(el); DOTS.push(this);
  }
  set(state, seed, done) {
    const st = state || 'idle';
    if (seed && seed !== this.seed) { this.seed = seed; this.sp.setAttribute('seed', seed); }
    if (st !== this.state) {
      const first = this.state === undefined;
      this.state = st;
      this.sp.setAttribute('state', st);
      this.el.style.setProperty('--acc', ACC[st] || '#a9a9b8');
      this.el.closest('.ov')?.style.setProperty('--acc', ACC[st] || '#a9a9b8');
      if (!first && !reduce) { this.el.classList.remove('change'); void this.el.offsetWidth; this.el.classList.add('change'); }
    }
    this.badge.classList.toggle('on', done > 0);
    if (done > 0) this.badge.firstChild.textContent = done > 99 ? '99+' : done;
  }
  poke() { this.sp.poke(); this.pokeAt = performance.now(); }
}
function rings(now) {
  const t = reduce ? 100 : 100 + now / 1000;
  for (const d of DOTS) {
    if (!d.vis) continue;
    const c = d.ctx, k = d.dpr, S = 45 * k, m = S / 2;
    c.clearRect(0, 0, S, S);
    c.lineCap = 'round';
    let glow = 0;
    if (d.state === 'working') {
      c.lineWidth = 1.2 * k; c.strokeStyle = 'rgba(255,255,255,.16)';
      c.beginPath(); c.arc(m, m, m - .6 * k, 0, 7); c.stroke();
      const rot = (t * 320 % 360) * Math.PI / 180;
      const g = c.createConicGradient(rot, m, m);
      g.addColorStop(0, 'rgba(92,224,255,0)'); g.addColorStop(.12, '#9e66ff'); g.addColorStop(.24, '#ff7adb'); g.addColorStop(.335, '#fff'); g.addColorStop(.34, 'rgba(255,255,255,0)'); g.addColorStop(1, 'rgba(255,255,255,0)');
      c.lineWidth = 2.2 * k; c.strokeStyle = g;
      c.beginPath(); c.arc(m, m, m - 2.1 * k, rot, rot + .34 * Math.PI * 2); c.stroke();
      glow = .45;
    } else if (d.state === 'waiting' || d.state === 'error') {
      const b = CSphere.beat(d.state, t, d.seed);
      c.lineWidth = 1.6 * k; c.strokeStyle = ACC[d.state]; c.globalAlpha = .4 + .55 * b;
      c.beginPath(); c.arc(m, m, m - .8 * k, 0, 7); c.stroke(); c.globalAlpha = 1;
      glow = .25 + .5 * b;
    } else {
      c.lineWidth = 1.2 * k; c.strokeStyle = d.state === 'done' ? 'rgba(255,255,255,.28)' : 'rgba(255,255,255,.14)';
      c.beginPath(); c.arc(m, m, m - .6 * k, 0, 7); c.stroke();
      glow = d.state === 'done' ? .28 : 0;
    }
    d.el.style.setProperty('--glow', glow);
    if (d.pokeAt) { // gelatina del clic
      const p = (now - d.pokeAt) / 1000;
      const j = p < 1.2 ? .17 * Math.exp(-5 * p) * Math.sin(24 * p) : 0;
      d.el.style.transform = j ? `scale(${1 + j},${1 - j})` : '';
      if (!j) d.pokeAt = 0;
    }
  }
  requestAnimationFrame(rings);
}
requestAnimationFrame(rings);

/* ---------- Il pannello: misure e ordine dell'app ---------- */
class Overlay {
  constructor(host, { open = true } = {}) {
    const el = this.el = document.createElement('div');
    el.className = 'ov' + (open ? '' : ' shut');
    el.innerHTML = '<div class="bg"></div><div class="sum"></div><div class="rows"></div>';
    this.dot = new Dot();
    el.appendChild(this.dot.el);
    this.sum = $('.sum', el); this.rowsEl = $('.rows', el);
    this.rows = new Map();
    host.appendChild(el);
  }
  open(v) { this.el.classList.toggle('shut', !v); }
  empty(quip) {
    this.rowsEl.remove();
    this.el.insertAdjacentHTML('beforeend', `<div class="empty"><p>${esc(quip)}</p><div><span>Nuova sessione</span><span>Riprendi l’ultima</span></div></div>`);
    this.sum.innerHTML = '<span class="none">Nessuna sessione</span>';
    this.el.style.setProperty('--h', '174px'); this.el.style.height = '174px';
    this.dot.set(null, 'vuota', 0);
  }
  set(list) {
    this.list = list;
    const sorted = [...list].sort((a, b) => ORDER[a.state] - ORDER[b.state]);
    let y = 0;
    const seen = new Set();
    for (const s of sorted) {
      seen.add(s.id);
      let r = this.rows.get(s.id);
      if (!r) {
        r = document.createElement('div');
        r.className = 'row';
        r.innerHTML = `<cs-sphere seed="${esc(s.id)}"></cs-sphere><div class="tx"><b></b><small></small></div><span class="age"></span>`;
        r.style.top = y + 'px';
        this.rowsEl.appendChild(r);
        this.rows.set(s.id, r);
      }
      if (r._st !== s.state) {
        if (r._st && !reduce) { r.classList.remove('flash'); void r.offsetWidth; r.classList.add('flash'); }
        r.firstElementChild.setAttribute('state', s.state);
        r._st = s.state;
      }
      r.style.setProperty('--c', ACC[s.state]);
      r.classList.toggle('done', s.state === 'done');
      $('b', r).textContent = s.title;
      const sm = $('small', r); sm.textContent = s.detail || ''; sm.hidden = !s.detail;
      $('.age', r).textContent = s.age || 'ora';
      r.style.height = rowH(s) + 'px';
      r.style.top = y + 'px'; r._y = y; r._h = rowH(s);
      y += rowH(s);
    }
    for (const [id, r] of this.rows) if (!seen.has(id)) { r.remove(); this.rows.delete(id); }
    const groups = ['waiting', 'error', 'working', 'done'].map(st => [st, list.filter(s => s.state === st).length]).filter(g => g[1]);
    const compact = groups.length >= 2;
    this.sum.innerHTML = groups.length
      ? groups.map(([st, n]) => `<span style="--c:${ACC[st]}"><i></i>${n}${compact ? '' : `<em>${WORD[st](n)}</em>`}</span>`).join('')
      : '<span class="none">Nessuna sessione</span>';
    const h = 59 + y + 7;
    this.el.style.setProperty('--h', h + 'px');
    this.el.style.height = h + 'px';
    this.dot.set(sorted[0]?.state, sorted[0]?.id, list.filter(s => s.state === 'done').length);
  }
  patch(id, p) { this.set(this.list.map(s => s.id === id ? { ...s, ...p } : s)); }
}

/* ---------- Hero: il pannello vero, con due pannelli sfocati dietro ---------- */
const hero = new Overlay($('#heroPanel'));
const S0 = [
  { id: 's-checkout', title: 'Refactor checkout', state: 'waiting', detail: 'Chiede un permesso', age: '2 min' },
  { id: 's-db', title: 'Migrazione database', state: 'error', detail: 'Errore: rate limit raggiunto', age: '6 min' },
  { id: 's-cart', title: 'Test del carrello', state: 'working', age: '14 min' },
  { id: 's-charts', title: 'Confronto librerie grafici', state: 'working', age: '21 min' },
  { id: 's-pricing', title: 'Copy pagina prezzi', state: 'done', age: '1 h' },
  { id: 's-safari', title: 'Fix login su Safari', state: 'done', age: '1 h' },
];
hero.set(S0);
const heroSteps = [
  ['s-checkout', { state: 'working', detail: null, age: 'ora' }],
  ['s-db', { state: 'working', detail: null, age: 'ora' }],
  ['s-cart', { state: 'done', age: 'ora' }],
  ['s-charts', { state: 'waiting', detail: 'Chiede un permesso', age: 'ora' }],
  ['s-charts', { state: 'working', detail: null, age: 'ora' }],
  ['reset'],
];
let hs = 0;
if (!reduce) setInterval(() => {
  if (!hero.dot.vis) return;
  const [id, p] = heroSteps[hs++ % heroSteps.length];
  if (id === 'reset') hero.set(S0); else hero.patch(id, p);
}, 3200);

const gl = new Overlay($('#ghostL'));
gl.empty('Tutto tranquillo. Fin troppo.');
const gr = new Overlay($('#ghostR'));
gr.set([
  { id: 'g-1', title: 'Onboarding nuovo utente', state: 'working', age: '3 min' },
  { id: 'g-2', title: 'Script import CSV', state: 'done', age: '12 min' },
  { id: 'g-3', title: 'Pulizia componenti', state: 'done', age: '40 min' },
]);
document.querySelectorAll('.ghost cs-sphere').forEach(s => s.setAttribute('paused', ''));

const stage = $('#stage');
const showStage = () => stage.classList.add('in');
requestAnimationFrame(showStage); setTimeout(showStage, 400);

/* ---------- Entrate allo scroll ---------- */
const rise = [...document.querySelectorAll('.sec > *, .end > *')];
rise.forEach(e => e.classList.add('rise'));
const rio = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) { e.target.classList.add('in'); rio.unobserve(e.target); } }), { rootMargin: '0px 0px -10% 0px' });
rise.forEach(e => rio.observe(e));
const riseCheck = () => rise.forEach(e => { if (!e.classList.contains('in') && e.getBoundingClientRect().top < innerHeight * .92) e.classList.add('in'); });

let ticking = false;
addEventListener('scroll', () => {
  if (ticking) return; ticking = true;
  requestAnimationFrame(() => {
    ticking = false; riseCheck();
    $('.nav').classList.toggle('solid', scrollY > 40);
    if (reduce) return;
    const y = Math.min(scrollY, 900);
    stage.style.setProperty('--fan', `${(innerWidth < 760 ? 150 : 300) + y * .12}px`);
    $('#heroPanel').style.setProperty('--lift', `${-y * .05}px`);
  });
}, { passive: true });
riseCheck();

/* ---------- Demo: tre momenti di lavoro, si riproducono da soli ---------- */
const SCEN = [
  { name: 'Refactor',
    s: [{ id: 'r1', title: 'Refactor checkout' }, { id: 'r2', title: 'Test del carrello' }, { id: 'r3', title: 'Pagina prezzi' }],
    ev: { id: 'r1', state: 'waiting', detail: 'Chiede un permesso' },
    log: ['Letti 14 file in src/checkout', 'Unisco i tre form in un solo componente'],
    ask: 'Posso modificare 12 file in src/checkout?', ok: 'Modifico i file e lancio i test.',
    after: 'r3' },
  { name: 'Release',
    s: [{ id: 'l1', title: 'Deploy staging' }, { id: 'l2', title: 'Changelog 2.4' }, { id: 'l3', title: 'Build iOS' }],
    ev: { id: 'l1', state: 'error', detail: 'Errore: 2 test falliti' },
    log: ['npm run test', '2 test falliti in cart.spec.ts'],
    ask: 'Li sistemo e rilancio il deploy?', ok: 'Sistemo i test e riparto.', err: true,
    after: 'l2' },
  { name: 'Ricerca',
    s: [{ id: 'q1', title: 'Confronto librerie grafici' }, { id: 'q2', title: 'Note intervista utenti' }, { id: 'q3', title: 'Riassunto paper' }],
    ev: { id: 'q1', state: 'done', detail: null },
    log: ['Confrontate 4 librerie su peso, API e prestazioni', 'Per i vostri volumi consiglio ECharts'],
    ask: 'Preparo un prototipo con i vostri dati?', ok: 'Preparo il prototipo.', fin: true,
    after: 'q3' },
];
const demo = $('#demo'), inner = $('#demoInner');
inner.innerHTML = `
  <div class="wall"></div>
  <div class="menubar"><span>File</span><span class="dim">Modifica</span><span class="dim">Vista</span><span class="dim">Finestra</span><span class="sp"></span><span class="dim">mar 10:42</span></div>
  <div class="win canvas-app"><div class="bar"><i></i><i></i><i></i><b>Checkout · Bozza</b></div>
    <div class="body"><div class="side">${'<em></em>'.repeat(7)}</div>
      <span style="left:190px;top:40px;width:200px;height:250px"></span>
      <span style="left:410px;top:40px;width:200px;height:120px"></span>
      <span style="left:410px;top:176px;width:200px;height:114px"></span>
      <span style="left:190px;top:310px;width:420px;height:160px"></span>
    </div></div>
  <div class="win term"><div class="bar"><i></i><i></i><i></i><b class="tt"></b></div>
    <div class="tb"><div class="log"></div><div class="ask"><div class="q"></div><div class="yn"><span>Sì</span><span>No</span></div></div><div class="done"></div></div></div>
  <div class="ovhost" style="position:absolute;right:14px;top:36px;width:284px"></div>
  <svg class="cursor" viewBox="0 0 18 26"><path d="M1.5 1.5v19.2l4.6-4.4 3 7 3.2-1.4-3-6.8h6.3z" fill="#111" stroke="#fff" stroke-width="1.4" stroke-linejoin="round"/></svg>`;
const dov = new Overlay($('.ovhost', inner), { open: false });
dov.el.style.marginLeft = 'auto';
const term = $('.term', inner), cur = $('.cursor', inner);
const tabs = $('#tabs');
tabs.innerHTML = SCEN.map((s, i) => `<button role="tab" aria-selected="false" data-i="${i}">${esc(s.name)}</button>`).join('');

const fit = () => {
  const w = demo.clientWidth, crop = innerWidth < 760;
  const k = crop ? w / 600 : w / 1000;
  inner.style.transform = crop ? `scale(${k}) translateX(-400px)` : `scale(${k})`;
  inner.classList.toggle('crop', crop);
};
new ResizeObserver(fit).observe(demo);

const rel = el => { // posizione di un elemento nel sistema dello schermo finto
  const a = el.getBoundingClientRect(), b = inner.getBoundingClientRect(), k = b.width / 1000;
  return { x: (a.left - b.left) / k + a.width / k / 2, y: (a.top - b.top) / k + a.height / k / 2 };
};
let sc = 0, clock = 0, si = 0, steps = [], pos = { x: 560, y: 690 }, path = null, paused = reduce, vis = false;
const ease = p => p < .5 ? 4 * p ** 3 : 1 - (-2 * p + 2) ** 3 / 2;
const moveTo = (to, dur) => { path = { a: { ...pos }, b: to, t0: clock, dur }; };
const click = () => { cur.classList.add('down'); setTimeout(() => cur.classList.remove('down'), 160); };

function load(i) {
  sc = i; clock = 0; si = 0; path = null; pos = { x: 560, y: 690 };
  const S = SCEN[i];
  [...tabs.children].forEach((b, j) => b.setAttribute('aria-selected', j === i));
  dov.set(S.s.map((s, j) => ({ ...s, state: 'working', age: ['4 min', '9 min', '17 min'][j] })));
  dov.open(false);
  term.classList.remove('on');
  $('.tt', term).textContent = S.s.find(s => s.id === S.ev.id).title;
  $('.log', term).innerHTML = S.log.map(l => `<div>${esc(l)}</div>`).join('');
  const ask = $('.ask', term);
  ask.className = 'ask' + (S.err ? ' err' : S.fin ? ' ok' : '');
  $('.q', ask).textContent = S.ask;
  $('.done', term).textContent = '';
  steps = [
    [2.0, () => dov.patch(S.ev.id, { state: S.ev.state, detail: S.ev.detail, age: 'ora' })],
    [3.2, () => moveTo(rel(dov.dot.el), 1.1)],
    [4.3, () => dov.open(true)],
    [4.9, () => moveTo(rel(dov.rows.get(S.ev.id)), .7)],
    [5.8, () => { click(); const r = dov.rows.get(S.ev.id); r.classList.remove('flash'); void r.offsetWidth; r.classList.add('flash'); }],
    [6.1, () => { dov.open(false); term.classList.add('on'); }],
    [6.9, () => moveTo(rel($('.yn span', term)), .8)],
    [7.9, () => { click(); $('.yn span', term).classList.add('hit'); $('.done', term).textContent = S.ok; }],
    [9.2, () => { term.classList.remove('on'); $('.yn span', term).classList.remove('hit'); dov.patch(S.ev.id, { state: 'working', detail: null, age: 'ora' }); }],
    [9.6, () => moveTo({ x: 520, y: 700 }, 1.3)],
    [11.2, () => dov.patch(S.after, { state: 'done', age: 'ora' })],
    [14.2, () => load((sc + 1) % SCEN.length)],
  ];
  draw();
}
function draw() {
  if (path) {
    const p = Math.min(1, (clock - path.t0) / path.dur), e = ease(p);
    pos = { x: path.a.x + (path.b.x - path.a.x) * e, y: path.a.y + (path.b.y - path.a.y) * e };
    if (p >= 1) path = null;
  }
  cur.style.left = pos.x - 2 + 'px'; cur.style.top = pos.y - 2 + 'px';
}
let last = 0;
function tick(now) {
  const dt = Math.min(.5, (now - (last || now)) / 1000); last = now;
  if (vis && !paused) {
    clock += dt;
    while (si < steps.length && clock >= steps[si][0]) steps[si++][1]();
    draw();
  }
  requestAnimationFrame(tick);
}
const seen = el => { const r = el.getBoundingClientRect(); return r.bottom > innerHeight * .2 && r.top < innerHeight * .8; };
setInterval(() => { vis = seen(demo); }, 200);
tabs.addEventListener('click', e => { const b = e.target.closest('button'); if (b) load(+b.dataset.i); });
tabs.addEventListener('keydown', e => {
  const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0;
  if (d) { const i = (sc + d + SCEN.length) % SCEN.length; load(i); tabs.children[i].focus(); }
});
const pb = $('#pause');
const setPaused = v => { paused = v; pb.classList.toggle('paused', v); pb.setAttribute('aria-label', v ? 'Riproduci' : 'Pausa'); };
pb.addEventListener('click', () => setPaused(!paused));
$('#replay').addEventListener('click', () => { load(sc); setPaused(false); });
setPaused(paused);
load(0);
requestAnimationFrame(tick);

/* ---------- Trascina: aggancio come nell'app (lancio veloce o dentro il cerchio) ---------- */
const dg = $('#drag');
dg.innerHTML = '<div class="wall"></div><div class="menubar"><span>File</span><span class="dim">Modifica</span><span class="dim">Vista</span><span class="sp"></span><span class="dim">mar 10:42</span></div>' + '<div class="hole"></div>'.repeat(6) + '<div class="grab" role="button" aria-label="La sfera: trascinala o cliccala"></div>';
const grab = $('.grab', dg), holes = [...dg.querySelectorAll('.hole')];
const ddot = new Dot();
grab.appendChild(ddot.el);
ddot.el.style.right = ddot.el.style.top = '0';
ddot.set('working', 'drag', 0);
const R = 22.5;
const anchors = () => {
  const W = dg.clientWidth, H = dg.clientHeight;
  const xs = [14 + R, W / 2, W - 14 - R], ys = [26 + 10 + R, H - 12 - R];
  return ys.flatMap(y => xs.map(x => ({ x, y })));
};
let at = null, glide = null, drag = null, trail = [], hot = -1;
const place = () => {
  const A = anchors();
  holes.forEach((h, i) => { h.style.left = A[i].x + 'px'; h.style.top = A[i].y + 'px'; });
  if (!at) at = { ...A[2] };
  at.x = Math.max(R, Math.min(dg.clientWidth - R, at.x)); at.y = Math.max(26 + R, Math.min(dg.clientHeight - R, at.y));
  grab.style.left = at.x + 'px'; grab.style.top = at.y + 'px';
};
new ResizeObserver(place).observe(dg);
const velocity = now => {
  trail = trail.filter(s => now - s.t < 100);
  if (trail.length < 2 || now - trail[trail.length - 1].t > 60) return { x: 0, y: 0 };
  const a = trail[0], b = trail[trail.length - 1], dt = (b.t - a.t) / 1000 || 1;
  return { x: (b.x - a.x) / dt, y: (b.y - a.y) / dt };
};
const target = (c, v) => {
  const A = anchors();
  let best = -1, bd = 1e9;
  A.forEach((p, i) => { const d = Math.hypot(p.x - c.x, p.y - c.y); if (d < bd) { bd = d; best = i; } });
  if (bd < R) return best;                       // dentro il cerchio: si aggancia
  if (Math.hypot(v.x, v.y) > 380) {              // lancio: guarda dove sta andando
    const q = { x: Math.max(R, Math.min(dg.clientWidth - R, c.x + v.x * .18)), y: Math.max(26 + R, Math.min(dg.clientHeight - R, c.y + v.y * .18)) };
    let b2 = -1, d2 = 1e9;
    A.forEach((p, i) => { const d = Math.hypot(p.x - q.x, p.y - q.y); if (d < d2) { d2 = d; b2 = i; } });
    if (d2 < 90) return b2;
  }
  return -1;
};
const setHot = i => { if (i === hot) return; hot = i; holes.forEach((h, j) => h.classList.toggle('hot', j === i)); };
grab.addEventListener('pointerdown', e => {
  grab.setPointerCapture(e.pointerId);
  cancelAnimationFrame(glide);
  const b = dg.getBoundingClientRect();
  drag = { ox: e.clientX - b.left - at.x, oy: e.clientY - b.top - at.y, sx: e.clientX, sy: e.clientY, moved: false };
  trail = [{ x: at.x, y: at.y, t: performance.now() }];
});
grab.addEventListener('pointermove', e => {
  if (!drag) return;
  if (!drag.moved && Math.hypot(e.clientX - drag.sx, e.clientY - drag.sy) < 4) return;
  if (!drag.moved) { drag.moved = true; dg.classList.add('dragging'); }
  const b = dg.getBoundingClientRect();
  at = { x: e.clientX - b.left - drag.ox, y: e.clientY - b.top - drag.oy };
  place();
  const now = performance.now();
  trail.push({ x: at.x, y: at.y, t: now });
  setHot(target(at, velocity(now)));
});
const end = () => {
  if (!drag) return;
  const moved = drag.moved; drag = null;
  dg.classList.remove('dragging'); setHot(-1);
  if (!moved) { ddot.poke(); return; }
  const i = target(at, velocity(performance.now()));
  if (i < 0) return;
  const to = anchors()[i], from = { ...at }, t0 = performance.now(), dur = reduce ? 1 : 420;
  const step = now => {
    const p = Math.min(1, (now - t0) / dur), e = 1 - (1 - p) ** 4;
    at = { x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e }; place();
    if (p < 1) glide = requestAnimationFrame(step);
  };
  glide = requestAnimationFrame(step);
};
grab.addEventListener('pointerup', end);
grab.addEventListener('pointercancel', end);
grab.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); ddot.poke(); } });
grab.tabIndex = 0;

/* clic sulle sfere del pannello in alto: gelatina */
hero.dot.el.addEventListener('click', () => hero.dot.poke());
$('.logo cs-sphere').addEventListener('click', e => { e.preventDefault(); e.currentTarget.poke(); });
}

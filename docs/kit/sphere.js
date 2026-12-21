/*
  La sfera di Claude Sessions, portata dal codice Swift dell'app (src/app/main.swift: Soul, Anima, Sphere.paint).
  Stessi colori, stessi movimenti per stato. Canvas 2D, nessuna dipendenza.

  Uso rapido (elemento):
    <script src="../kit/sphere.js"></script>
    <cs-sphere state="working" seed="demo-b" style="width:240px;height:240px"></cs-sphere>
    document.querySelector('cs-sphere').poke()      // reazione al clic (gelatina + mulinello)

  Stati: working | waiting | done | error | idle   (idle = nessuna sessione, la sfera dorme)
  Attributi: state, seed (carattere della sfera), wake (colore di risveglio se idle), paused.

  Uso a basso livello:
    CSphere.paint(ctx2d, sizePx, tSeconds, state, seed, { poke: secondsSincePoke, wake: 'done' })
*/
(function () {
  'use strict';

  // ---- Carattere della sessione (Soul): ricavato dall'id, sempre lo stesso ----
  const soulCache = new Map();
  function soul(id) {
    id = id || '';
    if (soulCache.has(id)) return soulCache.get(id);
    const M = (1n << 64n) - 1n;
    let h = 1469598103934665603n;
    for (const b of new TextEncoder().encode(id)) h = ((h ^ BigInt(b)) * 1099511628211n) & M;
    h ^= h >> 33n; h = (h * 0xff51afd7ed558ccdn) & M; h ^= h >> 33n;
    const f = (k) => Number((h >> BigInt(k)) & 0xFFFFn) / 65535;
    const s = {
      phase: f(16) * 6.283,
      spin: (f(32) > 0.5 ? 1 : -1) * (0.8 + 0.5 * f(40)),
    };
    soulCache.set(id, s);
    return s;
  }

  // ---- Colori (opale): corpo lattiginoso, base profonda, riflessi ----
  const C = (r, g, b) => [r, g, b];
  const OPAL = {
    working: { milk: C(.84, .87, 1), base: C(.30, .33, .82),
      fire: [C(.42, .90, 1), C(.72, .55, 1), C(1, .56, .86), C(.36, .56, 1), C(.52, 1, .86)] },
    waiting: { milk: C(1, .92, .78), base: C(.82, .42, .12),
      fire: [C(1, .80, .30), C(1, .55, .22), C(1, .52, .58), C(1, .95, .52), C(.95, .38, .26)] },
    done: { milk: C(.84, 1, .94), base: C(.08, .52, .48),
      fire: [C(.40, 1, .75), C(.42, .88, 1), C(.80, 1, .52), C(.20, .80, .70), C(.72, .72, 1)] },
    error: { milk: C(1, .84, .87), base: C(.68, .08, .22),
      fire: [C(1, .30, .36), C(1, .36, .76), C(1, .52, .30), C(1, .62, .72), C(.72, .36, 1)] },
    idle: { milk: C(.80, .80, .86), base: C(.24, .24, .31),
      fire: [C(.58, .60, .74), C(.68, .60, .76), C(.60, .70, .76), C(.52, .55, .68), C(.70, .70, .80)] },
  };
  // Colori d'accento degli stati (anello, testi, conteggi) come nell'app.
  const ACCENT = {
    working: '#7b8cff', waiting: '#ffbd47', done: '#66eeb3', error: '#ff4761', idle: '#a9a9b8',
  };
  const SPECTRUM = ['#5c8cff', '#9e66ff', '#ff7adb', '#5ce0ff', '#5c8cff']; // anello "al lavoro"

  const rgba = (c, a) => `rgba(${Math.round(c[0] * 255)},${Math.round(c[1] * 255)},${Math.round(c[2] * 255)},${Math.max(0, Math.min(1, a))})`;
  const mix = (a, b, k) => [a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k];
  const WHITE = C(1, 1, 1), BLACK = C(0, 0, 0);
  function hash01(a) { const s = Math.sin(a * 12.9898 + 78.233) * 43758.5453; return s - Math.floor(s); }

  // ---- Anima: come si muove la luce dentro, per stato ----
  function anima(state, t, spin, poke) {
    const a = { rot: 0, drift: .3, scale: 1, beat: 0, spread: 1, tempo: 1, sweep: -9 };
    switch (state) {
      case 'idle': a.rot = t * .07 * spin; a.drift = .12; a.tempo = .3; break;
      case 'working': a.rot = t * .95 * spin; a.drift = .55; a.tempo = 1; break;
      case 'waiting': { // respira
        const b = Math.sin(t * 1.7) ** 2;
        a.rot = t * .18 * spin; a.drift = .25; a.tempo = .75;
        a.beat = b; a.scale = .9 + .1 * b; a.spread = .78 + .4 * b; break;
      }
      case 'done': { // deriva calma, riflesso ogni 5,5 s
        a.rot = t * .14 * spin; a.drift = .22; a.tempo = .5;
        const u = (t / 5.5) % 1; a.sweep = u < .3 ? -1.5 + 3 * u / .3 : -9; break;
      }
      case 'error': { // batte come un cuore: doppio colpo ogni 1,15 s
        const p = (t / 1.15) % 1;
        const g = (c, w) => Math.exp(-(((p - c) / w) ** 2));
        const b = Math.min(1, g(.04, .05) + .65 * g(.24, .05));
        a.rot = t * .4 * spin + .35 * Math.sin(t * 2.3) * b;
        a.drift = .5; a.tempo = 1.25; a.beat = b; a.scale = .93 + .07 * b; a.spread = .9 + .35 * b; break;
      }
    }
    if (poke >= 0 && poke < 3) { // clic: mulinello che torna a posto
      a.rot += 16 * poke * Math.exp(-4 * poke) * spin;
      const k = Math.exp(-3 * poke);
      a.beat = Math.max(a.beat, k); a.spread = Math.max(a.spread, 1 + .3 * k); a.tempo += 2 * k;
    }
    return a;
  }

  const SPARKS = { working: 6, error: 5, waiting: 4, done: 3, idle: 1 };

  function core(ctx, S, t, o, an, n, bonus, sl, poke) {
    const r = S / 2 * an.scale, cx = S / 2, cy = S / 2;
    ctx.save();
    ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI * 2); ctx.clip();
    const lit = .72 + .28 * an.beat + bonus;
    const orbit = (ang, d) => [cx + Math.cos(ang) * r * d, cy + Math.sin(ang) * r * d];
    const blob = (p, rad, col, al) => {
      const g = ctx.createRadialGradient(p[0], p[1], 0, p[0], p[1], rad);
      g.addColorStop(0, rgba(col, al)); g.addColorStop(1, rgba(col, 0));
      ctx.fillStyle = g; ctx.fillRect(cx - r, cy - r, 2 * r, 2 * r);
    };
    const streak = (p, len, thin, ang, col, al) => {
      ctx.save();
      ctx.translate(p[0], p[1]); ctx.rotate(ang); ctx.scale(1, thin);
      const g = ctx.createRadialGradient(0, 0, 0, 0, 0, len);
      g.addColorStop(0, rgba(col, al)); g.addColorStop(.45, rgba(col, al * .55)); g.addColorStop(1, rgba(col, 0));
      ctx.fillStyle = g; ctx.beginPath(); ctx.arc(0, 0, len, 0, Math.PI * 2); ctx.fill();
      ctx.restore();
    };

    // Corpo: latte in alto, profondo in basso.
    const lg = ctx.createLinearGradient(cx - r * .4, cy - r, cx + r * .3, cy + r);
    lg.addColorStop(0, rgba(o.milk, 1)); lg.addColorStop(.2 / 1.15 * 1.0, rgba(o.milk, 1));
    lg.addColorStop(1, rgba(mix(o.milk, o.base, .842), 1));
    ctx.fillStyle = lg; ctx.fillRect(cx - r, cy - r, 2 * r, 2 * r);

    // Macchie di colore che girano col campo (le interne più veloci).
    const L = Math.min(1, lit);
    o.fire.forEach((col, i) => {
      const a = an.rot * (1.25 - .12 * i) + i * 1.257 + sl.phase + .6 * Math.sin(t * an.drift * (.6 + .2 * i) + i);
      const wob = .5 + .5 * Math.sin(t * an.drift * (.7 + .2 * i) + i * 2);
      const d = (.26 + .34 * wob) * an.spread;
      blob(orbit(a, d), r * (.58 - .04 * i), col, .7 * L);
    });
    // Schegge di fuoco, ognuna con la sua forza.
    for (let j = 0; j < 9; j++) {
      const col = o.fire[(j * 3 + Math.floor(sl.phase * 10)) % 5];
      const frac = (j * .618 + sl.phase) % 1;
      const power = .35 + .65 * hash01(j + sl.phase * 7);
      const breathe = .55 + .45 * Math.sin(t * (.5 + 1.1 * hash01(j * 3.1 + sl.phase)) + j * 2.2);
      const a = sl.phase * 2 + j * 2.39 + an.rot * (.6 + .12 * j);
      const d = (.15 + .68 * frac) * an.spread;
      streak(orbit(a, d), r * (.2 + .24 * power), .26 + .16 * frac, j * 1.3 + sl.phase + an.rot * .5, col, .9 * power * breathe * L);
    }
    // Velo di latte.
    blob([cx - r * .25, cy - r * .35], r * .95, o.milk, .28);

    // Lampi di luce: molti deboli, pochi forti (i forti diventano fasci incrociati).
    ctx.globalCompositeOperation = 'screen';
    for (let i = 0; i < n; i++) {
      const period = 1.4 + 3.2 * hash01(i * 5.3 + sl.phase);
      const cyc = (t * an.tempo + hash01(i * 9.7) * 10) / period;
      const gen = Math.floor(cyc), u = cyc - gen, life = .5;
      if (u >= life) continue;
      const x = u / life;
      const env = x < .18 ? x / .18 : (1 - (x - .18) / .82) ** 2;
      const sk = i * 31.7 + gen * 7.13 + sl.phase;
      const power = hash01(sk) ** 1.6;
      const ang = hash01(sk + 1.1) * 6.283 + an.rot * .4;
      const dist = .12 + .6 * hash01(sk + 2.2) + .08 * x;
      const p = orbit(ang, dist * an.spread);
      const a = (.35 + .65 * power) * env * (.8 + .4 * an.beat);
      const col = o.fire[Math.floor(hash01(sk + 3.3) * 4.99)];
      blob(p, r * (.12 + .2 * power), WHITE, Math.min(1, a));
      if (power > .45) {
        const len = r * (.35 + .5 * power), tilt = hash01(sk + 4.4) * 3.14 + an.rot * .3;
        streak(p, len, .07, tilt, col, Math.min(1, a * 1.1));
        streak(p, len * .6, .05, tilt + 1.5708, WHITE, Math.min(1, a * .7));
      }
    }
    // Finita: un riflesso che passa.
    if (an.sweep > -2) {
      ctx.save(); ctx.translate(cx + r * an.sweep, cy); ctx.rotate(.5);
      const g = ctx.createLinearGradient(-r * .22, 0, r * .22, 0);
      g.addColorStop(0, rgba(WHITE, 0)); g.addColorStop(.5, rgba(WHITE, .4)); g.addColorStop(1, rgba(WHITE, 0));
      ctx.fillStyle = g; ctx.fillRect(-r * .22, -r * 2, r * .44, r * 4); ctx.restore();
    }
    // Clic: lampo dal centro.
    if (poke >= 0 && poke < 1) blob([cx, cy], r * .95, WHITE, .5 * Math.exp(-7 * poke));
    // Bordo smerigliato.
    const rim = ctx.createRadialGradient(cx, cy, 0, cx, cy, r);
    rim.addColorStop(.78, rgba(WHITE, 0)); rim.addColorStop(1, rgba(WHITE, .4 + .2 * an.beat));
    ctx.fillStyle = rim; ctx.fillRect(cx - r, cy - r, 2 * r, 2 * r);
    ctx.globalCompositeOperation = 'source-over';
    // Volume: più scuro in basso a destra.
    const vol = ctx.createRadialGradient(cx - r * .35, cy - r * .4, 0, cx - r * .35, cy - r * .4, r * 1.5);
    vol.addColorStop(.5, rgba(BLACK, 0)); vol.addColorStop(1, rgba(BLACK, .16));
    ctx.fillStyle = vol; ctx.fillRect(cx - r, cy - r, 2 * r, 2 * r);
    ctx.restore();
  }

  /** Disegna la sfera in un quadrato di lato S (px del canvas) con origine in (0,0). */
  function paint(ctx, S, tSec, state, seed, opts) {
    opts = opts || {};
    const sl = soul(seed);
    const t = tSec + sl.phase * 3;
    const poke = opts.poke == null ? 99 : opts.poke;
    state = OPAL[state] ? state : 'working';
    if (state === 'idle') {
      const an = anima('idle', t, sl.spin, poke);
      core(ctx, S, t, OPAL.idle, an, 1, -.2, sl, poke);
      if (poke >= 0 && poke < 2.5) { // si sveglia per un attimo nel colore "wake"
        const w = poke < .08 ? poke / .08 : Math.exp(-1.6 * (poke - .08));
        ctx.save(); ctx.globalAlpha = w;
        core(ctx, S, t, OPAL[opts.wake || 'working'], an, 6, .2, sl, poke);
        ctx.restore();
      }
      return;
    }
    const an = anima(state, t, sl.spin, poke);
    core(ctx, S, t, OPAL[state], an, SPARKS[state], state === 'working' ? .2 : 0, sl, poke);
  }

  /** Battito/respiro corrente (0…1) di uno stato: utile per sincronizzare aloni e anelli. */
  function beat(state, tSec, seed) {
    const sl = soul(seed);
    return anima(state, tSec + sl.phase * 3, sl.spin, 99).beat;
  }

  /** Gelatina del clic: scala x/y da applicare al contenitore, dato il tempo dal clic. */
  function jelly(poke) {
    const j = poke >= 0 && poke < 1.2 ? .17 * Math.exp(-5 * poke) * Math.sin(24 * poke) : 0;
    return { x: 1 + j, y: 1 - j };
  }

  window.CSphere = { paint, beat, jelly, soul, OPAL, ACCENT, SPECTRUM };

  // ---- <cs-sphere>: elemento pronto, si ferma quando non è visibile ----
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  class CSSphereEl extends HTMLElement {
    static get observedAttributes() { return ['state', 'seed', 'wake']; }
    constructor() {
      super();
      this._pokeAt = -1e9; this._visible = true; this._raf = 0;
      const root = this.attachShadow({ mode: 'open' });
      root.innerHTML = '<style>:host{display:inline-block;position:relative}canvas{width:100%;height:100%;display:block}</style><canvas></canvas>';
      this._c = root.querySelector('canvas');
      this._ctx = this._c.getContext('2d');
    }
    connectedCallback() {
      this._ro = new ResizeObserver(() => this._size()); this._ro.observe(this);
      this._io = new IntersectionObserver((e) => { this._visible = e[0].isIntersecting; this._kick(); });
      this._io.observe(this);
      this._size(); this._kick();
    }
    disconnectedCallback() { this._ro && this._ro.disconnect(); this._io && this._io.disconnect(); cancelAnimationFrame(this._raf); }
    attributeChangedCallback() { this._draw(performance.now()); }
    poke() { this._pokeAt = performance.now(); this._kick(); }
    get pokeAge() { return (performance.now() - this._pokeAt) / 1000; }
    _size() {
      const r = this.getBoundingClientRect(), dpr = Math.min(2, devicePixelRatio || 1);
      const s = Math.max(1, Math.round(Math.min(r.width, r.height) * dpr));
      if (this._c.width !== s) { this._c.width = s; this._c.height = s; }
      this._draw(performance.now());
    }
    _kick() {
      cancelAnimationFrame(this._raf);
      const loop = (now) => {
        this._draw(now);
        const still = reduce.matches && this.pokeAge > 3;
        if (this._visible && !this.hasAttribute('paused') && !still) this._raf = requestAnimationFrame(loop);
      };
      this._raf = requestAnimationFrame(loop);
    }
    _draw(now) {
      const S = this._c.width, ctx = this._ctx;
      ctx.clearRect(0, 0, S, S);
      const t = reduce.matches ? 100 : 100 + now / 1000;
      paint(ctx, S, t, this.getAttribute('state') || 'working', this.getAttribute('seed') || 'demo-b',
        { poke: this.pokeAge, wake: this.getAttribute('wake') || 'working' });
    }
  }
  if (!customElements.get('cs-sphere')) customElements.define('cs-sphere', CSSphereEl);
})();

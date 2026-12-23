// Gli effetti a tutto schermo, in Metal. Ogni funzione f_<scena> restituisce luce premoltiplicata:
// colore più alto dell'alpha = luce che si aggiunge a quello che c'è sotto; alpha = quanto lo copre.
let stageShaders = """
#include <metal_stdlib>
using namespace metal;

struct In { float2 size, center, side; float time, dur, scale, fade, boost, seed; };
struct V { float4 pos [[position]]; };
vertex V stageVertex(uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    return { float4(p * 2 - 1, 0, 1) };
}

// ---- strumenti
constant float PI = 3.14159265;
float h1(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float2 h2(float2 p) { return float2(h1(p), h1(p + 17.31)); }
float vn(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * f * (f * (f * 6 - 15) + 10);
    return mix(mix(h1(i), h1(i + float2(1, 0)), f.x), mix(h1(i + float2(0, 1)), h1(i + float2(1, 1)), f.x), f.y);
}
float fbm(float2 p) { return vn(p) * .55 + vn(p * 2.03 + 7.1) * .28 + vn(p * 4.1 + 3.7) * .17; }
float ss(float a, float b, float x) { float u = saturate((x - a) / (b - a)); return u * u * (3 - 2 * u); }
float gauss(float x, float w) { return exp(-(x * x) / (w * w)); }
// I colori di una bolla di sapone.
float3 film(float x) { return .5 + .5 * cos(6.2832 * (x + float3(0, .33, .67))); }
// Una luce: si aggiunge, ma copre un poco, così si vede anche sul bianco.
float4 glow(float3 c, float cover) { return float4(c, saturate(max(c.r, max(c.g, c.b)) * cover)); }
float4 over(float4 a, float4 b) { return a + b * (1 - a.a); }
// Grana finissima: senza, le sfumature larghe fanno le strisce.
float4 done(float4 c, float4 pos, constant In &u) {
    float n = (h1(pos.xy + fract(u.time) * 61.7) - .5) / 110;
    c.rgb += n * saturate(c.a * 6);
    return max(c, 0) * u.fade;
}

// ---- notte: l'onda corre fuori, scende il buio con le stelle, poi la sfera se lo riprende tutto
fragment float4 f_night(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale, v = p - u.center;
    float d = length(v), t = u.time;
    float2 dir = v / max(d, .001);
    float2 q = max(u.center, u.size - u.center);
    float far = length(q);
    float x = max(0.0, t - .11);
    float open = 1 - exp(-4.6 * x);
    // il fronte è liquido, non un cerchio perfetto
    float wob = (fbm(dir * 2.2 + float2(t * .5, u.seed)) - .5) * (20 + 105 * open) * exp(-.6 * x);
    float R = (far + 260) * open + wob * step(.001, x);
    float s = R - d;
    // il ritorno: accelera verso la sfera
    float k = saturate((t - .95) / .80), kk = k * k * k * (k * .4 + .6);
    float C = (far + 200) * (1 - kk) + (fbm(dir * 3 + float2(u.seed, t)) - .5) * 160 * k * (1 - k);
    float keep = ss(0, 40 + 260 * (1 - kk), C - d) * step(t, 1.80);

    // il cielo: blu profondo con veli d'aurora
    float2 a = p / 620 + float2(t * .05, -t * .03);
    float veil = fbm(a * 1.6 + fbm(a * 2.4 + t * .12) * 1.4);
    float3 sky = mix(float3(.010, .014, .055), float3(.055, .040, .180), veil);
    sky += float3(.10, .16, .42) * pow(veil, 4.0) * 1.3 + float3(.30, .12, .42) * pow(fbm(a * 1.1 + 9), 5.0);
    float dark = ss(0, 260, s) * keep;
    float cover = (.60 + .16 * ss(.3, 1, d / far)) * dark;
    float4 c = float4(sky * cover * 1.5, cover);

    // le stelle nascono dove passa l'onda; al ritorno si allungano e cadono verso la sfera
    float pull = 1 - kk * .92;
    float3 st = 0;
    for (int L = 0; L < 2; L++) {
        float g = L == 0 ? 74 : 43;
        float2 sp = u.center + dir * (d / max(pull, .05));
        float2 id = floor(sp / g), o = (h2(id + 3.7 * L + u.seed) * .7 + .15) * g;
        float2 r = sp - (id * g + o);
        float along = dot(r, dir), across = dot(r, float2(-dir.y, dir.x));
        float len = 1 + 26 * k * k;
        float m = h1(id + 11.3 + L), size = (L == 0 ? 1.25 : .75) * (.5 + m);
        float b = exp(-(along * along / (size * size * len * len) + across * across / (size * size)));
        b += .22 * exp(-(along * along + across * across) / (size * size * 16)) * step(.8, m);
        float tw = .65 + .35 * sin(t * (4 + 6 * m) + m * 40);
        st += b * step(.42, m) * tw * mix(float3(.75, .85, 1), float3(1, .9, .82), h1(id + 5));
    }
    c.rgb += st * dark * u.boost * (.9 + .9 * exp(-max(s - 60, 0.0) / 160));

    // il fronte: un filo più bianco del bianco, i colori dell'opale dietro, qualche increspatura
    float e = exp(-1.15 * x) * step(.001, x) * ss(-20, 40, R);
    float behind = max(s, 0.0), ahead = max(-s, 0.0);
    float body = exp(-behind / (60 + 90 * open)) * exp(-ahead / 9);
    float3 iri = mix(float3(.42, .52, 1), film(behind / 210 - t * .35 + wob * .004), .55);
    float rip = pow(.5 + .5 * cos(behind * .085 - t * 5), 6.0) * exp(-behind / 170) * step(0, s);
    float line = gauss(s - 2, 2.6 + 3 * open), halo = gauss(s, 26);
    float3 l = iri * (body * .85 + rip * .32) + float3(.80, .88, 1) * halo * .35 + line * float3(1, .98, 1) * 1.25 * u.boost;
    l += float3(.70, .72, 1) * exp(-d / 90) * exp(-7 * x) * step(.001, x) * 1.6 * u.boost;   // il lampo da cui parte
    c = over(glow(l * e, .72), c);

    // il bordo del buio che si richiude brilla sempre di più
    float rim = gauss(C - d - 14, 16 + 40 * (1 - kk)) * k * step(t, 1.78);
    c = over(glow(mix(float3(.40, .42, 1), film(d / 260 + .1), .35) * rim * (.35 + .9 * kk) * u.boost, .6), c);
    // e quando arriva, la luce si spegne nella sfera
    float catchT = t - 1.74;
    if (catchT > 0) c = over(glow(float3(.62, .68, 1) * exp(-catchT * 8) * (exp(-d / 46) + .5 * gauss(d - 30 - 260 * catchT, 10)) * u.boost, .6), c);
    return done(c, in.pos, u);
}

// ---- alba: spegni la notte e dalla sfera si allarga il primo sole
fragment float4 f_dawn(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale, v = p - u.center;
    float d = length(v), t = u.time, far = length(max(u.center, u.size - u.center));
    float2 dir = v / max(d, .001);
    float open = 1 - exp(-3.4 * t), R = far * .95 * open;
    float n = fbm(dir * 2.6 + float2(t * .4, u.seed));
    float e = exp(-1.9 * t) * (1 - ss(1.1, 1.5, t));
    float body = exp(-max(d - R * .35, 0.0) / (60 + R * .42));
    float3 col = mix(float3(1, .80, .42), float3(1, .42, .34), ss(0, 1, d / max(R, 1.0) + (n - .5) * .5));
    col = mix(col, float3(.80, .45, .85), ss(.7, 1.5, d / max(R, 1.0)));
    float3 l = col * body * (.55 + .3 * n) + float3(1, .93, .75) * exp(-d / (40 + 160 * open)) * .9 * u.boost;
    return done(glow(l * e, .62), in.pos, u);
}

// ---- tramonto: il sole esce dalla sfera, attraversa lo schermo e si spegne sotto il bordo
fragment float4 f_sunset(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale;
    float t = u.time, W = u.size.x, H = u.size.y, m = min(W, H);
    float env = ss(0, 3.5, t) * (1 - ss(u.dur - 5, u.dur, t));
    float go = ss(.3, 12, t), sink = ss(9.5, u.dur - 3.5, t);
    float r = mix(14, m * .25, ss(.5, 12, t));
    float2 end = float2(mix(u.center.x, W * .5, .78), H - r * 1.25);
    float2 c = mix(u.center, end, float2(go, go * go * (1.6 - .6 * go)));
    c.y += r * 2.25 * sink;
    // scendendo si allarga e si schiaccia, come sull'orizzonte
    float2 q = p - c; q.x /= 1 + 1.7 * sink; q.y /= 1 - .22 * sink;
    float shim = (vn(float2(p.y / 26 - t * .7, u.seed)) - .5) * 7 * sink;
    q.x += shim;
    float d = length(q), up = saturate(.5 - .5 * q.y / max(d, 1.0));   // 1 sopra, 0 sotto
    // nucleo: netto sotto, sfumato sopra
    float soft = mix(r * .03 + 1.5, r * .95, smoothstep(.25, 1.0, up));
    float core = 1 - smoothstep(-soft, soft * .55, d - r);
    float breathe = 1 + .03 * sin(t * .9);
    float hot = exp(-max(d - r * .8, 0.0) / (r * .62 * breathe));
    float wide = exp(-max(d - r, 0.0) / (r * 1.9 * breathe));
    float3 yellow = mix(float3(1, .90, .34), float3(1, .78, .26), sink);
    float3 orange = mix(float3(1, .42, .08), float3(.95, .24, .07), sink);
    float3 red = mix(float3(.72, .16, .04), float3(.46, .07, .16), sink);
    // l'aria: caldo vicino al sole, bruno e poi viola lontano. Pochissimo, per continuare a leggere.
    float low = ss(0, 1, p.y / H);
    float haze = fbm(p / 520 + float2(t * .02, t * .012));
    float3 air = mix(float3(.30, .06, .16), float3(.62, .20, .05), low * (.6 + .5 * haze));
    float edge = length((p / u.size - .5) * float2(1.15, 1.25));
    float cover = (.07 + .13 * low + .19 * ss(.35, .85, edge)) * (.75 + .5 * haze);
    float4 o = float4(air * cover * 1.25, cover);
    // la luce radente che entra: fasci larghi e lentissimi
    float ang = atan2(p.x - c.x, c.y - p.y);
    float rays = pow(vn(float2(ang * 5 + t * .05, t * .06 + u.seed)), 2.0) * exp(-d / (H * .75)) * ss(r, r * 2.4, d) * ss(70, 190, r);
    float3 l = red * wide * .46 + orange * hot * .50 + float3(1, .60, .25) * rays * .34;
    o = over(glow(l, .80), o);
    o = over(float4(yellow * mix(1.0, u.boost, .6) * core * .74, core * .60), o);
    return done(o * env, in.pos, u);
}

// ---- crepa: il vetro dello schermo si rompe intorno alla sfera, poi si salda con l'oro
struct Cell { float edge; float2 id; float2 to; };
// Punti disposti a raggiera, ma celle calcolate nel piano: i bordi restano dritti, come nel vetro.
float2 shardAt(float2 id, float N, float seed) {
    float2 k = h2(float2(fmod(id.x + 4 * N, N), id.y) + seed);
    float a = (id.x + .5 + (k.x - .5) * .95 + .5 * fmod(abs(id.y), 2.0)) / N * 2 * PI - PI;
    float rr = 20 * (exp((id.y + .5 + (k.y - .5) * .85) / 1.2) - 1);
    return float2(cos(a), sin(a)) * rr;
}
Cell shards(float2 v, float seed) {
    float r = length(v), N = 17;
    float2 i = floor(float2((atan2(v.y, v.x) / (2 * PI) + .5) * N, log(r / 20 + 1) * 1.2));
    float2 best = 0, bid = 0; float md = 1e9;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float2 id = i + float2(x, y); if (id.y < 0) continue;
        float2 o = shardAt(id, N, seed) - v; float dd = dot(o, o);
        if (dd < md) { md = dd; best = o; bid = float2(fmod(id.x + 4 * N, N), id.y); }
    }
    float e = 1e3;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float2 id = i + float2(x, y); if (id.y < 0) continue;
        float2 o = shardAt(id, N, seed) - v, k = o - best;
        if (dot(k, k) > 1) e = min(e, dot(.5 * (o + best), normalize(k)));
    }
    return { e, bid, best };
}
fragment float4 f_crack(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale, v = p - u.center;
    float r = length(v), t = u.time;
    if (r > 620) return 0;
    float seed = floor(u.seed) + 1;
    // tre colpi, ognuno più largo
    float reach = 105 * ss(0, .05, t) + 135 * ss(.34, .40, t) + 330 * ss(.78, .90, t);
    Cell c = shards(v, seed);
    float h = h1(c.id + seed), hb = h1(c.id * 1.7 + 4 + seed);
    float lim = reach * (.55 + .5 * h);
    float in_ = 1 - ss(lim - 6, lim + 3, r);
    float far = 1 - ss(170, 560, r);
    // l'oro parte da fuori e torna verso la sfera
    float goldR = 600 * (1 - ss(2.5, 3.7, t));
    float gold = ss(goldR - 20, goldR + 20, r);
    float heal = 1 - ss(4.0, 5.5, t);
    float broken = in_ * (1 - gold);
    // ogni scheggia riflette a modo suo, e il riflesso si muove
    float lit = dot(normalize(float2(h - .5, hb - .5) + .001), c.to / (length(c.to) + 50));
    float tilt = (h - .5) + .22 * sin(t * 1.3 + h * 20) + .25 * lit;
    float face = broken * (.35 + .65 * far);
    float4 o = float4(float3(saturate(tilt)) * .20 * face, abs(tilt) * .20 * face);
    float glint = pow(saturate(1 - abs(fract(h * 3 + t * .35 + dot(v, float2(.0012, .0019))) - .5) * 9), 2.0);
    o = over(glow(float3(.85, .92, 1) * glint * .28 * face, .8), o);
    // la crepa: filo chiaro, ombra accanto
    float w = mix(1.25, .45, ss(40, 480, r)) * (.6 + .8 * hb);
    float ln = 1 - ss(w * .4, w * .4 + 1, c.edge);
    float shade = (1 - ss(w, w + 3.2, c.edge)) * .5;
    o = over(float4(0, 0, 0, shade * broken), o);
    o = over(float4(float3(.94, .97, 1) * ln, ln) * broken * (.45 + .5 * far), o);
    // luce a ogni colpo, che corre lungo le crepe
    float hit = exp(-t * 11) + step(.36, t) * exp(-(t - .36) * 11) + step(.82, t) * 1.5 * exp(-(t - .82) * 8);
    o = over(glow(float3(1, .72, .74) * hit * (exp(-r / 60) * .7 + exp(-c.edge / 3) * in_ * exp(-r / 230) * .8) * u.boost, .6), o);
    // oro
    float g = in_ * gold * heal, seam = exp(-c.edge / 5.5), hotG = gauss(r - goldR, 34) * ss(2.5, 2.7, t) * in_;
    float3 au = float3(1, .66, .20) * seam * .42 + float3(1, .90, .58) * ln * 1.0 * u.boost;
    au *= .75 + .25 * sin(r * .03 - t * 5);
    o = over(glow(au * g * (.5 + .5 * far) + float3(1, .82, .42) * hotG * (seam * 1.1 + .06) * u.boost, .85), o);
    return done(o, in.pos, u);
}

// ---- impaziente: ogni colpo fa tremare la luce sul vetro
fragment float4 f_knock(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale, src = u.center + u.side * 32, v = p - src;
    float d = length(v), t = u.time;
    float2 n = u.side, tan = float2(-n.y, n.x);
    float along = dot(v, tan), depth = -dot(v, n);         // lungo il bordo, e verso l'interno
    float times[5] = { .25, .50, 1.20, 1.42, 1.64 };
    float power[5] = { .62, .75, .72, .85, 1.0 };
    float3 l = 0;
    for (int i = 0; i < 5; i++) {
        float a = t - times[i]; if (a < 0) continue;
        float R = 760 * (1 - exp(-2.3 * a)), e = exp(-3.0 * a) * power[i];
        float s = R - d;
        float wave = (gauss(s, 5 + 22 * a) * .8 + gauss(s - 34 - 40 * a, 7 + 16 * a) * .35 + gauss(s - 72 - 80 * a, 8 + 16 * a) * .16);
        l += mix(float3(1, .74, .30), float3(1, .45, .32), saturate(R / 620)) * wave * e * 1.3;
        l += float3(1, .84, .52) * exp(-d / 42) * exp(-11 * a) * power[i] * u.boost;
        // un brivido che corre lungo il bordo dello schermo
        float run = gauss(abs(along) - R * 1.5, 60 + 170 * a);
        l += float3(1, .62, .24) * run * exp(-max(depth, 0.0) / 13) * e * .95;
    }
    return done(glow(l, .66), in.pos, u);
}

// ---- sbadiglio: le palpebre dello schermo si fanno pesanti
fragment float4 f_yawn(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale / u.size; float t = u.time, H = u.size.y;
    // cala, si riprende, cala di più, poi si sveglia di scatto
    float L = .20 * ss(1.6, 3.3, t) - .13 * ss(3.4, 4.0, t) + .22 * ss(4.2, 5.7, t) - .06 * ss(5.75, 6.05, t) + .14 * ss(6.1, 7.2, t);
    L *= 1 - ss(7.28, 7.46, t);
    float x = p.x * 2 - 1, bow = x * x * .20;
    float top = L * 1.12 + bow * saturate(L * 4) - .10 * (1 - saturate(L * 8));
    float bot = L * .74 + bow * .7 * saturate(L * 4) - .10 * (1 - saturate(L * 8));
    float soft = .16;
    float lid = max(ss(soft, -soft * .5, p.y - top), ss(soft, -soft * .5, (1 - p.y) - bot)) * saturate(L * 9);
    float cover = lid * .66 + .12 * saturate(L * 3);
    float3 c = float3(.030, .012, .050) + float3(.16, .06, .14) * lid * (1 - lid) * 2;
    float4 o = float4(c * cover, cover);
    // il lampo di quando si riapre
    float a = t - 7.36;
    if (a > 0) o = over(glow(float3(.75, .82, 1) * .16 * exp(-6 * a), .7), o);
    return done(o, in.pos, u);
}

// ---- giocoliere: lancia sfere di luce per tutto lo schermo e le riprende
fragment float4 f_juggle(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale; float t = u.time, W = u.size.x, H = u.size.y;
    bool below = u.center.y > H * .5;                        // sfera in basso: le lancia in aria
    float dirX = u.center.x > W * .5 ? -1 : 1, room = max(u.center.x, W - u.center.x);
    if (abs(u.center.x - W * .5) < W * .12) { room = W * .5; }
    float floorY = H - 13;
    float3 fire[5] = { float3(.45, .62, 1), float3(1, .68, .28), float3(.36, .95, .72), float3(1, .42, .62), float3(.72, .52, 1) };
    float4 o = 0; float3 l = 0;
    for (int i = 0; i < 5; i++) {
        float period = 2.5, off = .38 * i, last = 2 - (i > 2 ? 1 : 0);
        float T = (t - .25 - off * 1.25) / period;
        if (T < 0 || T > last + 1) continue;
        float lap = floor(T), f = T - lap;
        float side = abs(u.center.x - W * .5) < W * .12 ? (fmod(i + lap, 2.0) < .5 ? 1 : -1) : dirX;
        float reach = side * room * (.34 + .52 * h1(float2(i * 3.1, lap + 2)));
        float hx = h1(float2(i, lap)) * .25;
        float2 pos = 0, prev = 0; float glowA = 0, trail = 0;
        for (int j = 0; j < 8; j++) {
            float g = max(f - j * .016, 0.0);
            float arc = sin(PI * g) * (1 - hx * sin(2 * PI * g));
            float k = 1 - abs(2 * g - 1);
            float y = below ? u.center.y - (u.center.y - 40) * (.72 + .28 * hx * 4) * 4 * g * (1 - g)
                            : u.center.y + (floorY - 17 - u.center.y) * k * k;
            float2 q = float2(u.center.x + reach * arc, y);
            if (j == 0) { pos = q; prev = q; glowA = exp(-length(p - q) / 34); if (length(p - q) > 420) break; continue; }
            float2 ab = q - prev, ap = p - prev;                 // tratto per tratto, così la scia non fa i puntini
            float m = saturate(dot(ap, ab) / max(dot(ab, ab), .01)), age = (j - 1 + m) / 7;
            float dd = length(ap - ab * m), w = 12 * (1 - age) + 1;
            trail = max(trail, exp(-dd * dd / (w * w)) * (1 - age) * (1 - age));
            prev = q;
        }
        float born = ss(0, .05, f) * (1 - ss(.95, 1, f));
        float3 col = fire[i];
        l += col * (trail * .75 + glowA * .5) * born;
        // la sfera: latte, colore e una luce che gira
        float2 b = p - pos; float R = 17 * (.6 + .4 * born), r = length(b);
        float ball = (1 - ss(R - .8, R + .8, r)) * born;
        float3 milk = mix(col, float3(1), .55 - .45 * saturate((b.x * .4 + b.y) / R * .5 + .5) + .25 * vn(b / 8 + t * 2 + i * 7));
        milk += float3(1) * exp(-length(b + float2(5, 6.5)) / 4) * .5 * u.boost;
        o = over(float4(milk * ball, ball), o);
        if (!below) {        // il rimbalzo: il bordo si accende
            float a = f - .5;
            if (a > 0) {
                float s = a * period, dx = abs(p.x - (u.center.x + reach * (1))), dy = H - p.y;
                l += col * exp(-7 * s) * exp(-dy / 9) * gauss(dx, 40 + 520 * s) * 1.1 * u.boost;
                l += col * exp(-5 * s) * gauss(length(float2(dx, dy)) - 420 * s, 4 + 26 * s) * .7;
            }
        }
        float back = f > .5 ? (1 - f) * period : f * period;  // parte e torna: la sfera grande brilla
        l += col * exp(-back * 9) * exp(-length(p - u.center) / 34) * .8;
    }
    return done(over(o, glow(l, .80)), in.pos, u);
}

// ---- giramento di testa: la luce intorno alla sfera fa il vortice
fragment float4 f_dizzy(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 v = in.pos.xy / u.scale - u.center; float r = length(v), t = u.time, a = atan2(v.y, v.x);
    float e = ss(0, .35, t) * (1 - ss(2.2, u.dur, t));
    float turn = 9 * (1 - exp(-.9 * t));
    float sp = .5 + .5 * cos(3 * a + 5.2 * log(r / 20 + 1) - turn * 2.2);
    float arm = pow(sp, 3.0) * exp(-r / (70 + 130 * e)) * ss(16, 40, r);
    float3 c = mix(float3(.60, .66, 1), film(log(r / 20 + 1) * .5 + a / (2 * PI) - t * .3), .7);
    return done(glow(c * arm * e * .95, .62), in.pos, u);
}

// ---- palla di neve: hai scosso lo schermo, e nevica
fragment float4 f_snow(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale; float t = u.time, H = u.size.y;
    float env = ss(0, .7, t) * (1 - ss(u.dur - 3, u.dur, t));
    float gust = exp(-.55 * t);
    float cold = (.10 + .10 * ss(.2, 1, p.y / H)) * env;
    float4 o = float4(float3(.10, .16, .34) * cold, cold);
    float light = 0;
    for (int L = 0; L < 5; L++) {
        float z = L / 4.0, g = mix(38, 150, z * z), rad = mix(1.0, 5.2, z * z), vel = mix(34, 125, z);
        float2 q = p;
        q.y -= t * vel + 150 * (1 - gust) * z;
        q.x += sin(t * .7 + p.y * .006 + L * 2) * mix(8, 26, z) + 300 * (z * .7 + .3) * gust * sin(t * 6.5 + p.y * .004 + L);
        float2 id = floor(q / g);
        {
            float2 c = id, k = h2(c + L * 13.7 + u.seed);
            float here = step(.38, h1(c + 31.0 + L));
            float2 o2 = (c + .24 + .52 * k) * g; o2.x += sin(t * (1 + k.x) + k.y * 6.3) * g * .14;
            float rr = rad * (.6 + .6 * k.y), dd = length(q - o2);
            float blur = L == 4 ? rr * .9 : .9;                 // quelli vicini sono fuori fuoco
            light += (1 - ss(rr - blur * .6, rr + blur, dd)) * here * (L == 4 ? .45 : mix(.55, .95, z));
        }
    }
    light = saturate(light) * env;
    // si posa sul bordo in basso
    float hill = 26 * ss(1.5, 11, t) * (.62 + .5 * vn(float2(p.x / 120, u.seed)) + .16 * vn(float2(p.x / 21, 3)));
    float pile = ss(H - hill - 1.5, H - hill + 2.5, p.y) * (1 - ss(u.dur - 2.6, u.dur - .4, t)) * step(.5, hill);
    float shadeP = .80 + .20 * ss(26, 0, p.y - (H - hill));
    o = over(float4(float3(.96, .98, 1) * light, light), o);
    o = over(float4(float3(.93, .96, 1) * shadeP * pile, pile) * .96, o);
    return done(o, in.pos, u);
}
"""

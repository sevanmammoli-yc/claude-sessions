// Gli effetti a tutto schermo, in Metal. Ogni funzione restituisce luce premoltiplicata:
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

// ---- tramonto: la sfera è il sole. La luce corre lungo i bordi dello schermo e si scalda; il centro resta libero.
fragment float4 f_sunset(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale; float t = u.time;
    float D = u.dur, far = length(max(u.center, u.size - u.center));
    float env = ss(0, 1.6, t) * (1 - ss(D - 5.5, D, t));
    float late = ss(D * .30, D - 2, t);                                  // da oro a rosa a viola
    float d = length(p - u.center), near = d / far;
    // il bordo, con gli angoli tondi come lo schermo
    float rad = 26; float2 q = abs(p - u.size * .5) - u.size * .5 + rad;
    float edge = -(length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rad);
    // la luce parte dal sole e si allarga; alla fine si ritira verso di lui
    float R = far * 1.25 * (1 - exp(-.62 * t)) * (1 - .75 * ss(D - 6, D, t));
    float lit = 1 - ss(R * .45, R + 60, d);
    float flow = fbm(float2(d / 210 - t * .22, u.seed + p.y / 700)) ;
    float w = mix(30, 9, ss(0, .75, near)) * (.72 + .55 * flow) * (.94 + .06 * sin(t * 1.1));
    float band = exp(-edge / w), line = exp(-edge / 2.2), veil = exp(-edge / (w * 3.4));
    float k = saturate(near * 1.15 + late * .55 + (flow - .5) * .22);
    float3 c0 = float3(1, .83, .34), c1 = float3(1, .50, .14), c2 = float3(.98, .27, .22), c3 = float3(.66, .22, .52);
    float3 col = k < .33 ? mix(c0, c1, k / .33) : (k < .66 ? mix(c1, c2, (k - .33) / .33) : mix(c2, c3, (k - .66) / .34));
    float strength = mix(1.0, .55, ss(0, .9, near));
    float3 l = col * (band * .52 + veil * .15) * strength + mix(col, float3(1, .92, .68), .45) * line * .50 * strength;
    // l'alone intorno al sole
    float halo = exp(-max(d - 22, 0.0) / 34) * .62 + exp(-max(d - 22, 0.0) / 120) * .20;
    float4 o = glow(l * lit, .86);
    o = over(glow(mix(float3(1, .72, .22), float3(1, .36, .26), late) * halo * mix(1.0, u.boost, .4), .80), o);
    return done(o * env, in.pos, u);
}

// ---- queste le disegnano i pezzetti di Physics: qui solo l'aria intorno
fragment float4 f_crack(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float d = length(in.pos.xy / u.scale - u.center), t = u.time, l = 0;
    float b[3] = { .02, .42, .95 };
    for (int i = 0; i < 3; i++) if (t > b[i]) l += exp(-(t - b[i]) * 16) * (.25 + .2 * i);
    return done(glow(float3(.92, .96, 1) * l * exp(-d / 46), .6), in.pos, u);
}
fragment float4 f_juggle(V in [[stage_in]], constant In &u [[buffer(0)]]) { return 0; }
fragment float4 f_snow(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale; float t = u.time;
    float k = ss(0, 3, t) * (1 - ss(u.dur - 6, u.dur, t)) * (.05 + .06 * ss(.1, 1, p.y / u.size.y));
    return done(float4(float3(.42, .52, .74) * k, k), in.pos, u);
}

struct Sprite { float2 pos, half_; float angle, kind, a, b; float4 color; };
struct SV { float4 pos [[position]]; float2 uv; float2 half_ [[flat]]; float angle [[flat]], kind [[flat]], a [[flat]], b [[flat]]; float4 color [[flat]]; };
vertex SV spriteVertex(uint v [[vertex_id]], uint i [[instance_id]], constant Sprite *s [[buffer(1)]], constant In &u [[buffer(0)]]) {
    Sprite q = s[i];
    float2 c = float2(v & 1, v >> 1) * 2 - 1;
    float2 l = c * (q.half_ + 1.5);
    float cs = cos(q.angle), sn = sin(q.angle);
    float2 p = (q.pos + float2(l.x * cs - l.y * sn, l.x * sn + l.y * cs)) / u.size * 2 - 1;
    return { float4(p.x, -p.y, 0, 1), l, q.half_, q.angle, q.kind, q.a, q.b, q.color };
}
fragment float4 spriteFragment(SV in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 l = in.uv, n = l / in.half_; float px = 1 / u.scale;
    if (in.kind < .5) {                                                   // fiocco: un batuffolo irregolare
        float core = max(in.half_.x - in.half_.y, 0.0);
        float d = length(float2(max(abs(l.x) - core, 0.0), l.y)) / in.half_.y;
        d += (vn(l / max(in.half_.y * .55, .6) + in.b) - .5) * .5 * (1 - in.a);
        float soft = mix(.62, .95, in.a);
        float m = 1 - ss(1 - soft, 1, d);
        float a = m * in.color.a * u.fade;
        return float4(mix(float3(.80, .86, .97), float3(1), ss(.1, .7, m)) * a, a);
    }
    if (in.kind < 1.5) {                                                  // pallina: opale, con i colori che rotolano con lei
        float r = length(n); if (r > 1.12) return 0;
        float R = min(in.half_.x, in.half_.y), cover = 1 - ss(1 - px * 1.2 / R, 1 + px * .4 / R, r);
        float cs = cos(in.angle), sn = sin(in.angle);
        float2 w = float2(n.x * cs - n.y * sn, n.x * sn + n.y * cs);        // di nuovo dritta: la luce non ruota
        float z = sqrt(max(1 - r * r, 0.0));
        float ca = cos(in.a), sa = sin(in.a);
        float2 m = float2(w.x * ca + w.y * sa, -w.x * sa + w.y * ca) * (1 + .35 * (1 - z));
        float3 col = in.color.rgb, deep = col * float3(.42, .36, .50);
        float3 warm = mix(col.brg, float3(1, .8, .9), .35);
        float v1 = vn(m * 1.7 + in.b * 5 + .5), v2 = vn(m * 2.6 + 9 + in.b * 3);
        float3 c = mix(col, float3(1), .30);
        c = mix(c, warm, ss(.50, .85, v1) * .75);
        c = mix(c, mix(col, float3(1), .75), ss(.55, .9, v2) * .8);
        float lamb = saturate(dot(float3(w, z), normalize(float3(-.42, -.72, .62))));
        c = mix(deep, c, .34 + .66 * ss(0, .85, lamb));
        c += float3(1) * .18 * pow(1 - z, 3.0) * saturate(.6 - w.y);        // il bordo prende la luce dall'alto
        c += col * .20 * ss(.45, 1, w.y) * (1 - z);                          // e un po' rimbalza da sotto
        c = mix(c, float3(1), .50 * exp(-dot(w - float2(-.30, -.46), w - float2(-.30, -.46)) / .055));
        return float4(saturate(c) * cover, cover) * u.fade;
    }
    if (in.kind < 2.5) {                                                  // ombra
        float a = exp(-dot(n, n) * 2.6) * ss(1.1, .7, length(n)) * in.color.a * u.fade;
        return float4(in.color.rgb * a, a);
    }
    if (in.kind < 3.5) {                                                  // crepa: un taglio sottile, un lato chiaro e uno in ombra
        float w = in.a * .5, dx = max(abs(l.x) - in.b, 0.0), side = l.y * in.color.z;
        float dl = length(float2(dx, l.y));
        float hair = 1 - ss(w - px * .5, w + px * .9, dl);
        float light = hair * (.24 + .72 * in.color.x + .6 * in.color.y);
        float dark = (1 - ss(0, 1.5 + w, length(float2(dx, side + .9)))) * .34;
        float4 o = float4(0, 0, .02, 1) * dark;
        o = over(float4(float3(.95, .975, 1) * light, saturate(light)), o);
        o = over(glow(float3(.75, .86, 1) * exp(-dl / 1.8) * (in.color.x * .13 + in.color.y * .3), .7), o);
        return o * in.color.w * u.fade;
    }
    float2 q = abs(l); float d = q.x * .8 + q.y;                          // scheggia che luccica girando
    float a = (1 - ss(in.b - .4, in.b + .5, d)) * (.25 + .75 * in.a) * in.color.a * u.fade;
    return float4(float3(.93, .97, 1) * a, a);
}

struct Drift { float2 pos; float depth, alpha; };
struct DV { float4 pos [[position]]; float2 p; float depth, up, alpha; };
vertex DV driftVertex(uint v [[vertex_id]], constant Drift *s [[buffer(1)]], constant In &u [[buffer(0)]]) {
    Drift q = s[v / 2]; float top = (v & 1) ? q.depth + 1.5 : 0;
    float2 p = float2(q.pos.x, q.pos.y - top), c = p / u.size * 2 - 1;
    return { float4(c.x, -c.y, 0, 1), p, q.depth, top, q.alpha };
}
fragment float4 driftFragment(DV in [[stage_in]], constant In &u [[buffer(0)]]) {
    float grain = vn(in.p * .9) * .7 + vn(in.p * .33) * .9;
    float m = (1 - ss(in.depth - 1.0 + grain, in.depth + .4 + grain, in.up)) * ss(.15, 1.4, in.depth);
    float under = 1 - ss(0, max(in.depth, 1.0), in.up);
    float3 c = mix(float3(1), float3(.74, .81, .93), under * .75) - (vn(in.p * 1.6) - .5) * .05;
    float a = m * .96 * in.alpha * u.fade;
    return float4(c * a, a);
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

// ---- sbadiglio: palpebre vere. Quella sopra fa quasi tutto il lavoro, pesa, scappa giù e si riprende.
float blink(float t, float c, float w) { return exp(-pow(abs(t - c) / w, 3.0)); }
fragment float4 f_yawn(V in [[stage_in]], constant In &u [[buffer(0)]]) {
    float2 p = in.pos.xy / u.scale / u.size; float t = u.time;
    // quanto è chiuso l'occhio
    float L = .40 * ss(2.3, 4.3, t) - .20 * ss(4.35, 4.72, t) + .44 * ss(4.95, 6.75, t) - .10 * ss(6.78, 6.95, t) + .12 * ss(6.98, 7.18, t);
    L *= 1 - ss(7.22, 7.36, t);
    L += .62 * blink(t, 7.72, .085) + .40 * blink(t, 8.02, .07);
    if (L < .002) return 0;
    float x = (p.x - .5) * 2 + .06;
    // la forma a mandorla: l'arco si appiattisce mentre scende
    float arch = pow(abs(x), 2.2);
    float up = -.34 + L * 1.02 + arch * (.06 + .13 * L) + (vn(float2(p.x * 3, 2)) - .5) * .015;
    float dn = 1.22 - L * .34 - arch * (.04 + .08 * L);
    // penombra larga: l'occhio non mette a fuoco la propria palpebra
    float su = .40 - .06 * L, sd = .34;
    float a = 1 - smoothstep(-su * .25, su, p.y - up), b = 1 - smoothstep(-sd * .25, sd, dn - p.y);
    a = a * a * (1.6 - .6 * a); b = b * b;
    float lid = 1 - (1 - a) * (1 - b * .8);
    float cover = lid * .56 + .07 * saturate(L * 1.4);
    // la luce che passa attraverso la pelle, solo sul margine
    float rim = lid * (1 - lid) * 4;
    float3 c = mix(float3(.030, .016, .022), float3(.085, .040, .045), rim * .8);
    return done(float4(c * cover, cover), in.pos, u);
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

"""

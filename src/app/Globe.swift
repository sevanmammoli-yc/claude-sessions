// Mondi: una sfera, con un tempo diverso dentro per ogni stato. Niente le gira intorno: fa tutto lei.
// La sua espressione è la luce che ha dentro. Può essere tonda, stendersi in una riga, incurvarsi, vibrare, spezzarsi.
// - al lavoro: un vortice che la fa girare; ogni tanto si stringe, ci pensa, e le viene l'idea
// - ti aspetta: la luce sorge, si stende e ti chiama vibrando come una voce; poi ti guarda, curiosa, e sbatte
// - finita: salta, l'aurora sale e la luce si incurva in un sorriso
// - errore: la luce si spezza e sfarfalla, il cuore nero batte; ogni tanto prova a riaccendersi e cede
// - nessuna sessione: una riga sottile che respira; a volte si apre, guarda in giro, e si richiude
import AppKit
import simd

/// La luce dentro la sfera. Ogni misura è una molla: passa da un'espressione all'altra senza strappi.
struct Glow {
    struct Pose {
        var x = 0.0, y = 0.05
        var long = 0.34, thick = 0.34     // uguali = tonda; lunga e sottile = una riga
        var curve = 0.0                   // sopra zero sorride, sotto è triste
        var wave = 0.0                    // quanto vibra
        var tilt = 0.0, jag = 0.0         // inclinata; spezzata
        var power = 0.8
        var all: [Double] { [x, y, long, thick, curve, wave, tilt, jag, power] }
    }
    var s = Pose().all.map { Spring($0) }
    mutating func go(_ p: Pose, _ k: Double, _ damp: Double, _ dt: Double) {
        let c = 2 * k.squareRoot() * damp
        for (i, v) in p.all.enumerated() { s[i].go(v, k, c, dt) }
    }
    subscript(_ i: Int) -> Float { Float(s[i].x) }
}

enum Globe {
    /// Quanto è largo il disegno rispetto allo spazio della figura, e il raggio della sfera (1 = mezzo disegno).
    static let frame: CGFloat = 1.5, radius: Float = 0.555
    private static let easel = Easel("globeFragment", globeShader)
    static func warmUp() { easel.warmUp() }

    static func image(_ a: Actor, side: CGFloat) -> CGImage? {
        let n = min(1024, max(24, Int(side * 3)))
        let k = a.morph, g = a.glow
        let r = Easel.turn(yaw: a.yaw.x + a.turn, pitch: a.pitch.x, roll: a.rot.x)
        var u: [SIMD4<Float>] = [
            [Float(n), Float(1 - (1 - k) * (1 - k)), Float(a.from), Float(a.to)],
            [Float(a.x.x), -Float(a.y.x), Float(a.sx.x), Float(a.sy.x)],
            [Float(a.flow.truncatingRemainder(dividingBy: 4000)), Float(a.seed * 40), Float(a.field.truncatingRemainder(dividingBy: .pi * 2)), radius],
            [Float(a.swirl.x), Float(a.burst), Float(a.jolt), Float(a.beat)],
            r.0, r.1, r.2,
            [g[0], g[1], max(0.05, g[2]), max(0.03, g[3])], [g[4], g[5], g[6], g[7]],
            [max(0, g[8]), Float(a.voice.truncatingRemainder(dividingBy: .pi * 2)), 0, 0]]
        return easel.image(n, &u)
    }
}

/// Passa per tutti i punti (istante, valore) senza mai cambiare velocità di colpo: è quello che rende fluido un gesto.
func keys(_ u: Double, _ k: [(Double, Double)]) -> Double {
    guard u > k[0].0 else { return k[0].1 }
    guard let i = k.indices.dropFirst().first(where: { u < k[$0].0 }) else { return k[k.count - 1].1 }
    func slope(_ n: Int) -> Double {
        guard n > 0, n < k.count - 1 else { return 0 }
        let a = (k[n].1 - k[n - 1].1) / (k[n].0 - k[n - 1].0), b = (k[n + 1].1 - k[n].1) / (k[n + 1].0 - k[n].0)
        return a * b <= 0 ? 0 : 2 * a * b / (a + b)   // sui picchi si ferma, altrove tira dritto
    }
    let a = k[i - 1], b = k[i], d = b.0 - a.0, s = (u - a.0) / d, s2 = s * s, s3 = s2 * s
    return (2 * s3 - 3 * s2 + 1) * a.1 + (s3 - 2 * s2 + s) * d * slope(i - 1) + (3 * s2 - 2 * s3) * b.1 + (s3 - s2) * d * slope(i)
}

/// Sale tra a e b, resta, scende tra c e d.
private func hold(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ u: Double) -> Double { ease(a, b, u) * (1 - ease(c, d, u)) }

extension Actor {
    func stepGlobe(_ t: Double, _ dt: Double, _ look: CGVector?) {
        let u = t - began
        var T = Target(), G = Glow.Pose(), k = 130.0, gk = 170.0, damp = 0.72
        var wind = 0.4, spin = 0.0, twist = 0.0, heart = 0.0, tall = 1.0, blinks = true, hum = 9.0
        turn = 0

        switch state {
        case .working?:
            // gira a ondate, mai uguale. A metà di ogni giro si stringe, trattiene, e lascia andare: l'idea
            let c = u.truncatingRemainder(dividingBy: Rhythm.think)
            let think = hold(5.4, 6.5, 6.9, 7.1, c), idea = hold(6.95, 7.1, 7.3, 8.3, c)
            wind = 1.1; spin = 1.5 + 0.9 * sin(t * 0.8) + 3.6 * think - 0.9 * idea
            twist = 1.5 + 0.35 * sin(t * 0.6) + 1.7 * think - 0.9 * idea
            T.yaw = 0.3 * sin(t * 0.9) * (1 - think); T.pitch = 0.14 * sin(t * 0.67 + 1) * (1 - think); T.rot = 0.1 * sin(t * 0.8)
            T.y = 0.03 * sin(t * 3) * (1 - think) - keys(c, [(6.9, 0), (7.12, 0.2), (7.4, 0), (7.55, 0.04), (7.7, 0)])
            tall = 1 + 0.014 * sin(t * 3 + 1) + keys(c, [(5.4, 0), (6.7, -0.08), (6.92, -0.12), (7.06, 0.09), (7.2, 0), (7.42, -0.07), (7.62, 0.03), (7.8, 0)])
            G = .init(long: 0.42 - 0.24 * think + 0.2 * idea, thick: 0.2 - 0.06 * think + 0.24 * idea, power: 0.55 + 0.3 * think + 0.4 * idea)
            G.tilt = 0; blinks = false; gk = 260
            if c >= 6.98 && c - dt < 6.98 { burst = 0.8 }
        case .waiting?:
            // sorge tonda, si stende, chiama due volte: ehi, ehi? Poi ti guarda e aspetta
            let c = u.truncatingRemainder(dividingBy: Rhythm.waiting), first = u < Rhythm.waiting
            let call = hold(0.55, 0.65, 0.8, 1.0, c) + 1.15 * hold(1.05, 1.15, 1.45, 1.75, c), ask = hold(1.6, 1.9, 3.6, 4.1, c)
            let murmur = 0.4 * hold(7, 7.2, 7.6, 8, c) + 0.4 * hold(13, 13.2, 13.7, 14.1, c), glance = hold(9.4, 9.7, 11.4, 11.7, c)
            let line = first ? ease(0.3, 0.55, u) : 1, rise = first ? ease(0, 0.4, u) : 1
            T.y = keys(c, [(0.42, 0), (0.52, 0.04), (0.7, -0.22), (0.88, 0.03), (1.0, 0.05), (1.22, -0.28), (1.44, 0.03), (1.58, 0)])
            tall = keys(c, [(0.42, 1), (0.52, 0.89), (0.62, 1.06), (0.72, 1), (0.8, 1.04), (0.94, 0.86), (1.1, 1.08), (1.22, 1), (1.34, 1.05), (1.48, 0.88), (1.64, 1.03), (1.8, 1)])
            tall += 0.02 * sin(t * 2.2) * ease(1.8, 2.6, c)
            T.rot = 0.2 * ask + 0.05 * sin(t * 0.9) * ease(4, 5, c); T.pitch = -0.1 - 0.1 * ask
            T.yaw = glance * 0.5 * (1 - 2 * ease(10.3, 10.6, c)); if c < 1.8 { k = 700 }
            let calm = 0.5 + 0.5 * sin(t * 1.1)
            G.y = -0.95 + 1.0 * rise
            G.long = 0.3 + (0.36 + 0.06 * calm) * line - 0.36 * ask - 0.3 * glance
            G.thick = 0.3 - (0.17 - 0.05 * calm) * line + 0.17 * ask + 0.13 * glance
            G.wave = 0.17 * (call + murmur) + 0.03 * line; G.tilt = 0.1 * sin(t * 0.7) * line * (1 - ask) - 0.12 * ask
            G.power = 0.95; hum = 7 + 16 * min(1, call + murmur); gk = c < 2 ? 420 : 200; blinks = c > 2
        case .done?:
            // si carica, salta con un giro, l'aurora sale; atterra e sorride
            let c = u < 4 ? 0 : (u - 4).truncatingRemainder(dividingBy: 9), sigh = hold(5.6, 6.6, 7, 8, c)
            T.y = keys(u, [(0, 0), (0.13, 0.07), (0.4, -0.42), (0.66, 0.04), (0.82, -0.1), (0.98, 0.02), (1.1, 0)])
            tall = keys(u, [(0, 1), (0.13, 0.84), (0.26, 1.09), (0.4, 1), (0.54, 1.06), (0.7, 0.86), (0.86, 1.04), (1.02, 0.96), (1.2, 1)])
            if !calm { turn = ease(0.12, 0.7, u) * .pi * 2 }
            let sway = hold(1.1, 1.5, 2.6, 3.8, u)
            T.rot = 0.15 * sin((u - 1.1) * 5) * sway; T.yaw = 0.2 * sin(u * 0.7) * ease(3, 4, u)
            tall += 0.016 * sin(t * 1.9) * ease(1.2, 2, u) + 0.05 * sigh
            let smile = hold(0.6, 0.85, 3.6, 4.6, u)
            G = .init(y: -0.02 - 0.06 * smile, long: 0.5 + 0.08 * smile, thick: 0.12 + 0.02 * smile, curve: 0.34 + 0.34 * smile + 0.14 * sigh, power: 1)
            if u < 0.6 { G = .init(long: 0.3, thick: 0.3) }
            wind = 0.7; gk = 260; damp = 0.5; if u < 1.2 { k = 700 }
            if c >= 5.8 && c - dt < 5.8 { burst = 0.45 }
        case .error?:
            // un colpo, trema, la luce si spezza; il cuore batte; poi prova a riaccendersi e cede
            let c = u < 5 ? 0 : (u - 5).truncatingRemainder(dividingBy: 10), sag = ease(0.45, 0.95, u)
            let again = hold(4.6, 5.7, 6.0, 6.08, c), fail = c >= 6.02 && c - dt < 6.02
            let b = (u / 1.25).truncatingRemainder(dividingBy: 1)
            heart = exp(-pow((b - 0.12) / 0.06, 2)) + 0.6 * exp(-pow((b - 0.34) / 0.07, 2))
            T.x = 0.16 * exp(-u * 5) * sin(u * 40) + 0.016 * again * sin(t * 50) + (c > 6 ? 0.1 * exp(-(c - 6) * 7) * sin((c - 6) * 42) : 0)
            tall = keys(u, [(0, 1), (0.1, 1.05), (0.45, 1), (0.8, 0.9), (1.05, 0.95)]) + 0.035 * heart * sag + 0.05 * again
            T.rot = 0.11 * sag * (1 - again); T.pitch = 0.2 * sag * (1 - again); T.y = 0.05 * sag
            T.yaw = 0.35 * sin((u - 1.6) * 7) * hold(1.5, 1.7, 2.6, 3.1, u)      // fa di no
            // sfarfalla come un neon: a volte tiene, a volte salta
            let f = sin(t * 23) * sin(t * 7.3) * sin(t * 3.1), flicker = f > 0.12 ? 0.35 : 1.0
            G = .init(y: 0.02 - 0.04 * sag, long: 0.44 + 0.1 * again, thick: 0.095 + 0.05 * again, curve: -0.42 * sag * (1 - again), jag: (0.17 - 0.14 * again) * ease(0, 0.1, u))
            G.power = (0.75 + 0.25 * again) * (again > 0.5 ? 1 : flicker) * (c > 6.02 && c < 7.2 ? 0.2 : 1)
            gk = 600; damp = 0.8; blinks = false; if u < 0.8 || again > 0.01 || (c > 6 && c < 6.8) { k = 900 }
            if u < 0.02 { jolt = 1 } else if fail { jolt = 0.8 }
        case nil:
            // dorme; ogni tanto apre la luce, guarda di qua e di là, e la richiude
            let c = (u + 1).truncatingRemainder(dividingBy: Rhythm.idle), down = ease(0, 0.6, u), peek = hold(6, 6.3, 8.3, 8.8, c)
            let air = sin(t * 1.5)
            wind = 0.15; k = 90; blinks = false
            T.y = 0.06 * down; tall = 1 - 0.02 * down + 0.032 * air; T.pitch = 0.16 * down * (1 - peek)
            T.yaw = 0.45 * (-ease(6.2, 6.5, c) + 2 * ease(7.1, 7.4, c) - ease(8.3, 8.8, c))
            G = .init(long: 0.42 - 0.14 * peek, thick: 0.055 + 0.01 * air + 0.21 * peek, curve: 0.22 * (1 - peek), power: 0.55 + 0.1 * air + 0.2 * peek)
        }
        let b = (t + seed * 9).truncatingRemainder(dividingBy: 4.6)
        let shut = blinks && b < 0.24 ? pow(sin(.pi * b / 0.24), 2) : 0
        if let look, state != nil { T.yaw += Double(look.dx) * 0.6; T.pitch += Double(look.dy) * 0.45 }
        if Actor.reduced { T.yaw = 0; G.wave = 0; spin *= 0.3 }
        T.sy = tall; T.sx = 1 / tall.squareRoot()          // si schiaccia senza cambiare volume
        body(T, k, 0.8, dt)
        yaw.go(T.yaw, 130, 19, dt); pitch.go(T.pitch, 130, 19, dt)
        G.thick *= 1 - 0.85 * shut
        glow.go(G, shut > 0 ? 900 : gk, damp, dt)
        swirl.go(twist, 60, 12, dt)
        beat += (heart - beat) * (1 - exp(-dt * 30))
        morph = min(1, morph + dt / 0.5)
        gust += (wind - gust) * (1 - exp(-dt * 4)); whirl += (spin - whirl) * (1 - exp(-dt * 6)); pitchOfVoice += (hum - pitchOfVoice) * (1 - exp(-dt * 8))
        flow += dt * gust; field += dt * whirl; voice += dt * pitchOfVoice
        burst = max(0, burst - dt * 0.9); jolt = max(0, jolt - dt * 3)
        if let p = popAt, t > p { popAt = nil; burst = 1 }
    }
}

private let globeShader = """
static float3 ramp(float x, float3 a, float3 b, float3 c, float3 d) {
  return x < .333 ? mix(a, b, smoothstep(0., .333, x)) : x < .667 ? mix(b, c, smoothstep(.333, .667, x)) : mix(c, d, smoothstep(.667, 1., x));
}
static float2x2 ro(float a) { float c = cos(a), s = sin(a); return float2x2(float2(c, -s), float2(s, c)); }
/// Il tempo dentro la sfera. q guarda avanti (z), su (y).
static float3 sky(int id, float3 q, float f, float seed, float spin, float swirl, float beat, float burst, float jolt, thread float3 &milk, thread float3 &sun) {
  float3 w = q + seed;
  if (id == 0) {   // vortice: due correnti che si inseguono, più attorcigliate verso il centro
    float r = length(q.xy); float2 p = ro(spin + swirl * (1. - r) * 1.5) * q.xy; if (q.z < 0.) p.x = -p.x;
    float n = fbm(float3(p * 1.2, q.z * .6) + float3(0, 0, f * .25) + seed) - .47;
    float y = p.y + .30 * sin(p.x * 2.6) + n * .55;
    float3 c = ramp(clamp(y * .62 + .5, 0., 1.), float3(.10,.05,.56), float3(.13,.24,1.), float3(.30,.62,1.), float3(.74,.95,1.));
    c = mix(c, float3(.86,.50,1.), .85 * smoothstep(.75, .0, length(p - float2(.50, -.38)) + n * .5));
    c = mix(c, float3(.36,.98,1.), .55 * smoothstep(.55, .0, length(p - float2(-.52, .30)) + n * .4));
    milk = float3(.80,.88,1.); sun = float3(.88,.97,1.); return c;
  }
  if (id == 1) {   // alba
    float n = fbm(w * float3(1.2, 2., 1.2) + float3(f * .3, 0, f * .2)) - .47, y = q.y + n * .65 + .14 * sin(q.x * 2. + f * .7);
    float3 c = ramp(clamp(y * .5 + .5, 0., 1.), float3(.84,.20,.44), float3(1.,.34,.16), float3(1.,.55,.08), float3(1.,.78,.34));
    milk = float3(1.,.89,.74); sun = float3(1.,.97,.74); return c;
  }
  if (id == 2) {   // aurora
    float a = atan2(q.x, q.z + .6), n = fbm(float3(a * 1.6 + f * .25, q.y * .5, f * .14 + seed)), ray = fbm(float3(a * 5. + n * 2., q.y * .35, f * .3));
    float top = .22 + (n - .47) * 1.6 + burst * .9, lit = smoothstep(top + .55, top - .2, q.y) * smoothstep(-.8, .1, q.y) * (.35 + 1.1 * ray);
    float3 c = mix(float3(.02,.50,.40), float3(.02,.36,.54), smoothstep(.15, .95, q.y));
    c = mix(c, mix(float3(.10,.80,.46), float3(.62,1.,.62), smoothstep(.35, 1., lit)), clamp(lit * (1. + burst), 0., 1.));
    float hill = q.y + .50 + .14 * sin(q.x * 2.2 + 1.) + (fbm(w * 2.) - .47) * .3;
    c = mix(c, mix(float3(.02,.50,.32), float3(.50,.82,.22), smoothstep(-.5, .0, hill)), smoothstep(.16, -.14, hill));
    milk = float3(.80,1.,.90); sun = float3(.98,1.,.80); return c;
  }
  if (id == 3) {   // brace
    float n = fbm(w * 1.5 + f * .3) - .47, d = q.z > 0. ? length(q.xy) : 2. - length(q.xy);
    float x = d * (1.02 - .22 * beat) + n * .45;
    float3 c = ramp(clamp((x - .27) / .84, 0., 1.), float3(.34,.0,.12), float3(.88,.03,.18), float3(1.,.30,.16), float3(1.,.54,.68));
    float v = abs(fbm(q * 2.4 + 11.) - .47); c = mix(c, float3(1.,.88,.76), jolt * smoothstep(.05, .0, v));
    milk = float3(1.,.76,.82); sun = float3(1.,.58,.40); return c;
  }
  float n = fbm(w * float3(1., 2.2, 1.) + f * .3) - .47, y = q.y + n * .9;   // nebbia
  float3 c = ramp(clamp(y * .5 + .5, 0., 1.), float3(.22,.22,.32), float3(.38,.38,.50), float3(.50,.49,.62), float3(.66,.66,.76));
  milk = float3(.80,.80,.88); sun = float3(.90,.90,1.); return c;
}
fragment float4 globeFragment(V in [[stage_in]], constant float4 *U [[buffer(0)]]) {
  float res = U[0].x, K = U[0].y, f = U[2].x, seed = U[2].y, spin = U[2].z, R = U[2].w;
  float swirl = U[3].x, burst = U[3].y, jolt = U[3].z, beat = U[3].w;
  float3x3 rot = float3x3(U[4].xyz, U[5].xyz, U[6].xyz);
  float2 uv = (in.pos.xy * 2. - res) / res * float2(1, -1) / R - U[1].xy; uv.y += 1.; uv /= U[1].zw; uv.y -= 1.;
  float r = length(uv), px = 2. / res / R, al = clamp((1. - r) / px + .5, 0., 1.);
  if (al <= 0.) return float4(0);
  float3 n = float3(uv, sqrt(max(0., 1. - r * r)));
  // grana: rompe le sfumature come su una stampa. Sotto una certa misura sparisce da sola.
  float gr = h3(float3(floor(in.pos.xy / max(1., res / 330.)), 3.)) - .5, amt = clamp(res / 230., .3, 1.);
  float3 q = normalize(rot * n), j = q + gr * .07 * amt;
  float3 mA, mB, sA, sB;
  float3 cA = sky(int(U[0].z), j, f, seed, spin, swirl, beat, burst, jolt, mA, sA), cB = sky(int(U[0].w), j, f, seed, spin, swirl, beat, burst, jolt, mB, sB);
  // il tempo nuovo nasce dalla luce e si allarga
  float s = K >= 1. ? 1. : K <= 0. ? 0. : smoothstep(-.3, .3, K * 1.9 - .35 - length(uv - U[7].xy * .5) + (fbm(n * 2. + seed) - .47) * .9);
  float3 c = mix(cA, cB, s), milk = mix(mA, mB, s), sun = mix(sA, sB, s);

  // la luce: una riga morbida che si incurva, vibra, si spezza. Se è corta e spessa è tonda.
  float curve = U[8].x, wave = U[8].y, jag = U[8].w, power = U[9].x, ph = U[9].y;
  float work = (U[0].z < .5 ? 1. - s : 0.) + (U[0].w < .5 ? s : 0.);
  float2 l = ro(U[8].z + work * spin) * (j.xy - U[7].xy); float len = U[7].z, th = U[7].w;
  float e = l.x / len; th *= 1. + wave * 1.1; float env = exp(-e * e * .9);
  float mid = curve * (l.x * l.x - len * len * .35) / max(len, .2) + wave * env * (sin(l.x * 5.6 - ph) * .85 + sin(l.x * 9. + ph * 2.) * .15);
  mid += jag * asin(.93 * sin(l.x * 11. + .8)) * .72 * env;
  float d = (l.y - mid) / th, body = exp(-d * d * .8 - e * e * e * e * .5 - e * e * .35), halo = exp(-d * d * .10 - e * e * .55);
  float front = smoothstep(-.05, .35, j.z);
  c = mix(c, sun, clamp((body * .95 + halo * .26) * power, 0., 1.) * front);
  c = mix(c, milk, burst * .35 * (.5 + .5 * n.y));

  // guscio di latte sul bordo, un po' di volume, nessun riflesso lucido
  float rim = pow(1. - clamp(n.z, 0., 1.), 2.4), li = dot(n, normalize(float3(-.45, .75, .5)));
  c *= .90 + .16 * smoothstep(-.7, .9, li);
  c = mix(c, milk, rim * (.52 + .2 * n.y));
  c += gr * .075 * amt;
  return float4(clamp(c, 0., 1.) * al, al);
}
"""

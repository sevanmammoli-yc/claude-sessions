// Le sorprese che hanno un corpo: palline, neve e vetro. Qui c'è solo la fisica; a disegnare pensa Stage.
// Le tue finestre sono oggetti veri: le palline ci rimbalzano sopra e la neve ci si posa.
// Coordinate in punti, origine in alto a sinistra, y verso il basso.
import AppKit
import simd

typealias P2 = SIMD2<Float>

/// Un pezzetto da disegnare. kind: 0 fiocco, 1 pallina, 2 ombra, 3 crepa, 4 scheggia.
struct Sprite {
    var pos: P2 = .zero
    var half: P2 = .zero          // mezza larghezza e mezza altezza
    var angle: Float = 0
    var kind: Float = 0
    var a: Float = 0, b: Float = 0
    var color: SIMD4<Float> = .one
}
/// Un punto del profilo della neve posata.
struct Drift { var pos: P2; var depth: Float; var alpha: Float }

/// Il bordo in alto di una finestra (la parte che si vede), oppure il fondo dello schermo.
struct Ledge: Equatable {
    var key: Int
    var x0: Float, x1: Float, y: Float
}

enum Desk {
    /// I bordi su cui ci si può appoggiare. Servono solo posizione e misura delle finestre: niente permessi, niente contenuti.
    static func ledges(origin: CGPoint, size: CGSize, floor: Float) -> [Ledge] {
        let me = Int(ProcessInfo.processInfo.processIdentifier)
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var front: [CGRect] = [], out: [Ledge] = []
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? Int) != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.5,
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r0 = CGRect(dictionaryRepresentation: d) else { continue }
            let r = r0.offsetBy(dx: -origin.x, dy: -origin.y)
            guard r.width > 120, r.height > 80 else { continue }
            if r.minY > 44, r.minY < CGFloat(floor) - 60 {
                var free = [(max(r.minX + 9, 0), min(r.maxX - 9, size.width))]
                for f in front where f.minY - 1 <= r.minY && f.maxY >= r.minY {
                    free = free.flatMap { s in [(s.0, min(s.1, f.minX)), (max(s.0, f.maxX), s.1)] }.filter { $0.1 > $0.0 }
                }
                for (i, s) in free.enumerated() where s.1 - s.0 > 36 {
                    out.append(Ledge(key: (w[kCGWindowNumber as String] as? Int ?? 0) * 8 + i, x0: Float(s.0), x1: Float(s.1), y: Float(r.minY)))
                }
            }
            front.append(r)
        }
        out.append(Ledge(key: -1, x0: -40, x1: Float(size.width) + 40, y: floor))
        return out
    }
}

/// Quello che succede a ogni fotogramma.
class Sim {
    let size: P2, home: P2
    var ledges: [Ledge]
    var mouse: P2?                       // dov'è il cursore
    var mouseV: P2 = .zero
    var time: Float = 0
    var done = false
    var onKick: (() -> Void)?            // la sfera sente un colpo: qualcosa parte da lei o ci rientra
    var sprites: [Sprite] = []
    var drifts: [[Drift]] = []
    init(size: P2, home: P2, ledges: [Ledge]) { self.size = size; self.home = home; self.ledges = ledges }

    func moveMouse(_ p: P2?, _ dt: Float) {
        guard let p else { mouse = nil; mouseV = .zero; return }
        if let m = mouse, dt > 0 { mouseV = mix(mouseV, (p - m) / dt, t: 0.4) } else { mouseV = .zero }
        mouse = p
    }
    func step(_ dt: Float) { time += dt }
    func change(ledges l: [Ledge]) { ledges = l }
    /// L'utente ha interrotto: niente di speciale da fare, di base.
}

// MARK: - Palline

/// Scappano dalla sfera, cadono sulle finestre, rotolano, si urtano. Se le tocchi con il cursore le lanci tu.
/// Quando si calmano (o dopo un po') tornano a casa con un salto, una dopo l'altra.
final class BallSim: Sim {
    struct Ball {
        var p: P2, v: P2, r: Float, spin: Float = 0, angle: Float = 0
        var hue: Int, born: Float
        var squash: Float = 0, squashV: Float = 0, axis: Float = 0
        var rest: Float = 0, patience: Float
        var leaving: Float? = nil        // quando si accuccia per tornare
        var arrive: Float? = nil, flight: Float = 0
        var gone = false
    }
    static let g: Float = 2500
    private var balls: [Ball] = []
    private var acc: Float = 0
    private var calledAt: Float?
    private var played: Float = -9       // l'ultima volta che ne hai toccata una

    init(size: P2, home: P2, ledges: [Ledge], count: Int) {
        super.init(size: size, home: home, ledges: ledges)
        let side: Float = home.x > size.x * 0.6 ? -1 : (home.x < size.x * 0.4 ? 1 : 0)
        let low = home.y > size.y * 0.5
        for i in 0..<count {
            let s = side == 0 ? (i % 2 == 0 ? 1 : -1) : side
            let k = Float(size.x / 1512)
            let v = P2(s * .random(in: 260...980) * k, low ? -.random(in: 1300...1900) * (size.y / 982).squareRoot() : -.random(in: 60...420))
            balls.append(Ball(p: home, v: v, r: .random(in: 13...21), spin: .random(in: -9...9), hue: i % 5, born: 0.3 + 0.22 * Float(i), patience: .random(in: 0.9...2.4)))
        }
    }

    override func step(_ dt: Float) {
        super.step(dt)
        let before = balls.map { time - dt >= $0.born }
        acc += min(dt, 1 / 30)
        let h: Float = 1 / 240
        while acc >= h { acc -= h; sub(h) }
        for i in balls.indices where !before[i] && time >= balls[i].born { onKick?() }
        // Il richiamo: dopo 9 secondi, ma se ci stai giocando aspettano (fino a 24).
        if calledAt == nil, time > 24 || (time > 9 && time - played > 2.5) {
            calledAt = time
            let order = balls.indices.sorted { distance(balls[$0].p, home) < distance(balls[$1].p, home) }
            for (n, i) in order.enumerated() { balls[i].leaving = time + 0.24 * Float(n) }
        }
        done = !balls.isEmpty && balls.allSatisfy(\.gone)
        draw()
    }

    private func hit(_ b: inout Ball, _ n: P2, _ speed: Float) {
        guard speed > 60 else { return }
        b.axis = atan2(n.y, n.x)
        b.squashV += min(speed / 95, 11)
    }

    private func sub(_ h: Float) {
        for i in balls.indices where !balls[i].gone && time >= balls[i].born {
            var b = balls[i]
            b.squashV += (-520 * b.squash - 15 * b.squashV) * h      // molla: si schiaccia e torna
            b.squash += b.squashV * h
            b.angle += b.spin * h
            if let l = b.leaving, b.arrive == nil {
                if time >= l + 0.2 {
                    let d = home - b.p, T = 0.62 + length(d) / 2600
                    b.v = P2(d.x / T, d.y / T - Self.g * T / 2)
                    b.arrive = time + T; b.flight = T; b.spin = d.x > 0 ? 9 : -9
                    b.axis = atan2(b.v.y, b.v.x); b.squashV = -9
                } else if time >= l { b.axis = .pi / 2; b.squash += (0.34 - b.squash) * 16 * h; b.v.x *= 1 - 8 * h }   // si accuccia
            }
            b.v.y += Self.g * h
            if let a = b.arrive {                                   // in volo verso casa: passa sopra a tutto
                b.p += b.v * h
                if time >= a { b.gone = true; onKick?() }
                balls[i] = b
                continue
            }
            b.v *= 1 - 0.10 * h
            let was = b.p.y + b.r
            b.p += b.v * h
            var grounded = false
            for l in ledges where b.v.y > 0 && was <= l.y + 1.5 && b.p.y + b.r > l.y && b.p.x > l.x0 - 4 && b.p.x < l.x1 + 4 {
                let vn = b.v.y
                b.p.y = l.y - b.r
                hit(&b, P2(0, 1), vn)
                b.v.y = vn > 70 ? -vn * (0.76 - b.r * 0.006) : 0     // le più grandi sono più pesanti
                // attrito: la velocità diventa rotazione e viceversa
                let slip = b.v.x - b.spin * b.r, grip = min(abs(slip) / 3, 0.35 * max(vn, Self.g * h * 1.4)) * (slip > 0 ? 1 : -1)
                b.v.x -= grip; b.spin += 2 * grip / b.r
                b.v.x *= 1 - 0.35 * h
                grounded = vn < 70
            }
            if b.p.x < b.r, b.v.x < 0 { b.p.x = b.r; hit(&b, P2(1, 0), -b.v.x); b.v.x *= -0.78 }
            if b.p.x > size.x - b.r, b.v.x > 0 { b.p.x = size.x - b.r; hit(&b, P2(1, 0), b.v.x); b.v.x *= -0.78 }
            if b.p.y < b.r, b.v.y < 0 { b.p.y = b.r; hit(&b, P2(0, 1), -b.v.y); b.v.y *= -0.6 }
            // il cursore è solido
            if let m = mouse {
                let d = b.p - m, len = length(d), reach = b.r + Float(L.core / 2)
                if len < reach, len > 0.01 {
                    let n = d / len, rel = dot(b.v - mouseV, n)
                    b.p = m + n * reach
                    if rel < 0 { b.v -= n * rel * 1.75; hit(&b, n, -rel) }
                    let s = length(b.v); if s > 2600 { b.v *= 2600 / s }
                    played = time
                }
            }
            // ferma da un po': non sa stare ferma, fa un saltello
            if grounded, abs(b.v.x) < 40, b.leaving == nil {
                b.rest += h
                if b.rest > b.patience {
                    b.rest = 0; b.patience = .random(in: 1.2...3)
                    b.v = P2(.random(in: -170...170), -.random(in: 380...760)); b.axis = .pi / 2; b.squashV = -6
                }
            } else if !grounded, abs(b.v.y) > 60 { b.rest = 0 }
            balls[i] = b
        }
        // si urtano tra loro
        for i in balls.indices { for j in balls.indices where j > i {
            var a = balls[i], b = balls[j]
            guard !a.gone, !b.gone, a.arrive == nil, b.arrive == nil, time > a.born + 0.25, time > b.born + 0.25 else { continue }
            let d = b.p - a.p, len = length(d), over = a.r + b.r - len
            guard over > 0, len > 0.01 else { continue }
            let n = d / len, ma = a.r * a.r, mb = b.r * b.r, rel = dot(b.v - a.v, n)
            a.p -= n * over * mb / (ma + mb); b.p += n * over * ma / (ma + mb)
            if rel < 0 {
                let k = -1.82 * rel / (1 / ma + 1 / mb)
                a.v -= n * k / ma; b.v += n * k / mb
                hit(&a, n, -rel); hit(&b, n, -rel)
            }
            balls[i] = a; balls[j] = b
        } }
    }

    private static let colors: [SIMD4<Float>] = [[0.40, 0.56, 1, 1], [1, 0.66, 0.26, 1], [0.30, 0.86, 0.66, 1], [1, 0.42, 0.55, 1], [0.70, 0.50, 1, 1]]
    private func draw() {
        sprites.removeAll(keepingCapacity: true)
        for b in balls where !b.gone && time >= b.born {
            // ombra sul piano più vicino sotto di lei, più netta quando è vicina
            let under = ledges.filter { $0.y >= b.p.y + b.r - 2 && b.p.x > $0.x0 && b.p.x < $0.x1 }.min { $0.y < $1.y }
            if let u = under, b.arrive == nil {
                let gap = max(u.y - b.p.y - b.r, 0), k = exp(-gap / 90)
                sprites.append(Sprite(pos: P2(b.p.x, u.y - 0.5), half: P2(b.r * (1.05 + gap / 130), 3 + gap / 60), kind: 2, color: [0, 0, 0, 0.42 * k]))
            }
        }
        for b in balls where !b.gone && time >= b.born {
            var s = min((time - b.born) / 0.14, 1)
            if let a = b.arrive { s *= min((a - time) / (b.flight * 0.16) + 0.25, 1) }
            let r = b.r * s
            sprites.append(Sprite(pos: b.p + P2(0, 5), half: P2(r * 1.5, r * 1.5), kind: 2, color: [0, 0.01, 0.05, 0.20 * s]))
            let q = min(max(b.squash, -0.28), 0.36)
            sprites.append(Sprite(pos: b.p, half: P2(r * (1 - q), r * (1 + q * 0.75)), angle: b.axis, kind: 1, a: b.angle, b: Float(b.hue), color: Self.colors[b.hue]))
        }
    }
}

// MARK: - Neve

/// Fiocchi con peso, aria e vento. Quelli alla distanza giusta si posano sulle finestre e sul fondo; se sposti
/// una finestra, la sua neve cade. Il cursore muove l'aria.
final class SnowSim: Sim {
    struct Flake { var p: P2, v: P2, z: Float, r: Float, seed: Float, on = false }
    private var flakes: [Flake] = []
    private var pile: [Int: (ledge: Ledge, h: [Float])] = [:]
    private var owed: Float = 0
    private static let col: Float = 4
    static let fall: Float = 15, life: Float = 23

    private func terminal(_ f: Flake) -> Float { 62 + 150 * f.z + 16 * f.r.squareRoot() + 14 * sin(f.seed) }

    /// Il vento: vortici larghi e lenti, più una raffica iniziale (l'hai scossa).
    private func wind(_ p: P2, _ z: Float) -> P2 {
        let t = time, a = p.x * 0.0042, b = p.y * 0.0047
        let gust = exp(-0.75 * t)
        var w = P2(sin(b * 1.7 + t * 0.62) * 30 + sin(a * 2.3 - t * 0.9 + b) * 20 + sin(t * 0.21) * 26,
                   cos(a * 1.9 + t * 0.53) * 16 + sin(a * 3.1 + b * 2.2 - t * 0.8) * 10)
        w += P2(sin(t * 7.5 + b * 1.2) * 520, cos(t * 6.1 + a * 1.3) * 210) * gust
        if let m = mouse {
            let k = exp(-length_squared(p - m) / (95 * 95))
            w += mouseV * 0.55 * k
        }
        return w * (0.55 + 0.75 * z)
    }

    private func make(_ y: Float) -> Flake {
        // tanti lontani, pochi vicini (e fuori fuoco)
        let u = Float.random(in: 0...1), z = u < 0.45 ? u / 0.45 * 0.4 : (u < 0.93 ? 0.4 + (u - 0.45) / 0.48 * 0.25 : 0.65 + (u - 0.93) / 0.07 * 0.35)
        let r: Float = z > 0.65 ? 4 + 13 * (z - 0.65) : 0.7 + 2.3 * z * .random(in: 0.7...1.35)
        var f = Flake(p: P2(.random(in: -120...(size.x + 120)), y), v: .zero, z: z, r: r, seed: .random(in: 0...100))
        f.v = P2(0, terminal(f))
        return f
    }

    override func step(_ dt0: Float) {
        super.step(dt0)
        let dt = min(dt0, 1 / 30)
        // intensità: sale, tiene, cala
        let k = min(time / 2.5, 1) * max(0, min(1, (Self.fall - time) / 4))
        owed += 175 * (size.x / 1512) * k * dt
        while owed >= 1 { owed -= 1; flakes.append(make(-24)) }
        for (key, p) in pile where !ledges.contains(p.ledge) { drop(key, p) }
        for l in ledges where pile[l.key] == nil { pile[l.key] = (l, [Float](repeating: 0, count: max(2, Int((l.x1 - l.x0) / Self.col) + 1))) }

        for i in flakes.indices {
            var f = flakes[i]
            let tau: Float = 0.10 + 0.20 * f.z                    // i leggeri seguono subito l'aria
            let flutter = P2(sin(time * (1.6 + 0.02 * f.seed) + f.seed) * 15, cos(time * 2.3 + f.seed * 1.7) * 7)
            let want = P2(0, terminal(f)) + wind(f.p, f.z) + flutter
            f.v += (want - f.v) * min(dt / tau, 1)
            let was = f.p.y
            f.p += f.v * dt
            if f.z > 0.28, f.z < 0.65 {
                for l in ledges where f.p.x > l.x0 && f.p.x < l.x1 {
                    guard let pl = pile[l.key] else { continue }
                    let c = min(max(Int((f.p.x - l.x0) / Self.col), 0), pl.h.count - 1), top = l.y - pl.h[c]
                    if was <= top + 1, f.p.y >= top { settle(l.key, c, f.r); f.on = true; break }
                }
            }
            if f.p.y > size.y + 30 { f.on = true }
            flakes[i] = f
        }
        flakes.removeAll(where: \.on)
        relax(dt)
        done = time > Self.life || (time > Self.fall && flakes.isEmpty && pile.values.allSatisfy { ($0.h.max() ?? 0) < 0.2 })
        draw()
    }

    private func settle(_ key: Int, _ c: Int, _ r: Float) {
        guard var p = pile[key] else { return }
        for d in -3...3 where c + d >= 0 && c + d < p.h.count { p.h[c + d] += r * r * 0.23 * exp(-Float(d * d) / 3.5) }
        pile[key] = p
    }

    /// La neve frana se è troppo ripida, non sta in bilico sugli spigoli, e alla fine si scioglie.
    private func relax(_ dt: Float) {
        let melt: Float = time > Self.fall ? (time - Self.fall) * 1.1 * dt : 0
        for key in Array(pile.keys) {
            var h = pile[key]!.h
            let n = h.count
            for i in 0..<(n - 1) {
                let d = h[i] - h[i + 1], lim = Self.col * 0.45
                if abs(d) > lim { let m = (abs(d) - lim) * 0.25 * (d > 0 ? 1 : -1); h[i] -= m; h[i + 1] += m }
            }
            for i in 0..<n {
                let edge = Float(min(i, n - 1 - i)) * Self.col, cap = key == -1 ? 40 : min(3 * edge.squareRoot(), 16)
                h[i] = max(0, min(h[i], cap) - melt * (1 + 0.3 * sin(Float(i) * 0.7)))
            }
            pile[key]!.h = h
        }
    }

    /// La finestra si è mossa: la neve che c'era sopra viene giù.
    private func drop(_ key: Int, _ p: (ledge: Ledge, h: [Float])) {
        pile[key] = nil
        for (i, h) in p.h.enumerated() where h > 1 && flakes.count < 2600 {
            for _ in 0..<min(Int(h / 2.5) + 1, 4) {
                var f = make(p.ledge.y - .random(in: 0...h))
                f.p.x = p.ledge.x0 + Float(i) * Self.col; f.z = 0.5; f.r = .random(in: 1.2...2.6); f.v = P2(.random(in: -30...30), .random(in: 20...160))
                flakes.append(f)
            }
        }
    }

    private func draw() {
        sprites.removeAll(keepingCapacity: true); drifts.removeAll(keepingCapacity: true)
        let out = max(0, min(1, (Self.life - time) / 1.2))
        for f in flakes {
            // scia dell'otturatore: un fiocco veloce non è un puntino
            let sp = length(f.v), stretch = min(sp / 110, 9) * 0.5
            let near = max(0, (f.z - 0.65) / 0.35)
            let a = (f.z > 0.65 ? 0.36 - 0.14 * near : 0.45 + 0.8 * f.z) * out
            sprites.append(Sprite(pos: f.p, half: P2(f.r * 1.5 + stretch, f.r * 1.5), angle: atan2(f.v.y, f.v.x),
                                  kind: 0, a: near, b: f.seed, color: [1, 1, 1, min(a, 0.95)]))
        }
        for p in pile.values where (p.h.max() ?? 0) > 0.3 {
            var strip: [Drift] = []
            strip.reserveCapacity(p.h.count)
            for i in p.h.indices {
                // profilo morbido: media con i vicini
                let a = p.h[max(i - 1, 0)], b = p.h[i], c = p.h[min(i + 1, p.h.count - 1)]
                strip.append(Drift(pos: P2(p.ledge.x0 + Float(i) * Self.col, p.ledge.y), depth: (a + 2 * b + c) / 4, alpha: out))
            }
            drifts.append(strip)
        }
    }
}

// MARK: - Vetro

/// Una crepa vera: poche linee sottili che partono dal colpo, cambiano direzione, si diramano e si fermano.
/// Si vedono solo per come prendono la luce, che segue il cursore. Poi il vetro si richiude, dalle punte al centro.
final class GlassSim: Sim {
    struct Seg { var a: P2, b: P2, w: Float, t0: Float, t1: Float, far: Float }
    struct Chip { var p: P2, v: P2, r: Float, a: Float, spin: Float }
    private var segs: [Seg] = []
    private var chips: [Chip] = []
    private static let blows: [Float] = [0.02, 0.42, 0.95]        // tre colpi, uno per errore
    private var struck = 0

    override init(size: P2, home: P2, ledges: [Ledge]) {
        super.init(size: size, home: home, ledges: ledges)
        // Raggi quasi dritti dal colpo, a giro e saltando: ogni colpo ne aggiunge tutto intorno.
        let n = 13, k = min(size.y / 982, 1.2)
        var rays: [[(p: P2, t: Float)]] = Array(repeating: [], count: n)
        for i in 0..<n {
            let blow = i < 4 ? 0 : (i < 8 ? 1 : 2), slot = (i * 5) % n
            let a = (Float(slot) + Float.random(in: -0.36...0.36)) / Float(n) * 2 * .pi
            rays[slot] = grow(home + P2(cos(a), sin(a)) * 12, a, ([110, 210, 400][blow] as Float) * k * .random(in: 0.5...1.2), Self.blows[blow], 1.3, 0)
        }
        // Gli anelli: corde spezzate che uniscono due raggi vicini, fitte al centro e rade fuori.
        for i in 0..<n {
            let a = rays[i], b = rays[(i + 1) % n]
            for ring in [24, 38, 60, 96, 150] as [Float] where Float.random(in: 0...1) < (ring < 40 ? 0.85 : (ring < 70 ? 0.55 : 0.26)) {
                let r = ring * .random(in: 0.88...1.12)
                guard let p = Self.along(a, r, home), let q = Self.along(b, r * .random(in: 0.9...1.1), home) else { continue }
                let t = max(p.t, q.t) + 0.03, whole = Float.random(in: 0...1) < 0.75
                let half: P2 = (p.p + q.p) * 0.5, bulge: Float = distance(p.p, q.p) * Float.random(in: 0.02...0.12)
                let mid: P2 = half + normalize(half - home) * bulge
                segs.append(Seg(a: p.p, b: mid, w: 0.8, t0: t, t1: t + 0.02, far: distance(mid, home)))
                if whole { segs.append(Seg(a: mid, b: q.p, w: 0.7, t0: t + 0.02, t1: t + 0.04, far: distance(mid, home))) }
            }
        }
    }

    /// Il punto di una crepa a una certa distanza dal centro.
    private static func along(_ r: [(p: P2, t: Float)], _ d: Float, _ c: P2) -> (p: P2, t: Float)? {
        for (a, b) in zip(r, r.dropFirst()) {
            let x = distance(a.p, c), y = distance(b.p, c)
            if x <= d, y > d { let k = (d - x) / (y - x); return (a.p + (b.p - a.p) * k, b.t) }
        }
        return nil
    }

    @discardableResult
    private func grow(_ p0: P2, _ a0: Float, _ len: Float, _ t0: Float, _ w0: Float, _ depth: Int) -> [(p: P2, t: Float)] {
        var p = p0, a = a0, left = len, t = t0, path = [(p: p0, t: t0)]
        while left > 0 {
            let l = min(Float.random(in: 16...70), left), k = left / len
            // torna sempre verso la sua direzione: il vetro si spezza dritto, con qualche scatto
            a = a0 + (a - a0) * 0.5 + Float.random(in: -0.09...0.09)
            if Float.random(in: 0...1) < 0.16 { a += Float.random(in: -0.3...0.3) }
            let q = p + P2(cos(a), sin(a)) * l
            let dt = l / 3800 * (1 + 2.5 * (1 - k))                // la punta corre, poi rallenta e si ferma
            segs.append(Seg(a: p, b: q, w: w0 * (0.35 + 0.65 * k), t0: t, t1: t + dt, far: distance(q, home)))
            t += dt; p = q; left -= l
            path.append((p, t))
            if depth < 2, k < 0.9, k > 0.15, Float.random(in: 0...1) < (depth == 0 ? 0.3 : 0.12) {
                grow(p, a + (Bool.random() ? 1 : -1) * Float.random(in: 0.3...0.7), left * Float.random(in: 0.25...0.7), t, w0 * 0.62, depth + 1)
            }
        }
        return path
    }

    override func step(_ dt: Float) {
        super.step(dt)
        while struck < 3, time >= Self.blows[struck] {
            onKick?()
            for _ in 0..<[7, 11, 26][struck] {                     // polvere di vetro
                let a = Float.random(in: 0...(2 * .pi)), s = Float.random(in: 60...460)
                chips.append(Chip(p: home + P2(cos(a), sin(a)) * 20, v: P2(cos(a) * s, sin(a) * s - 90), r: .random(in: 0.7...2.3), a: .random(in: 0...6), spin: .random(in: -14...14)))
            }
            struck += 1
        }
        for i in chips.indices { chips[i].v.y += 1700 * dt; chips[i].v *= 1 - 0.9 * dt; chips[i].p += chips[i].v * dt; chips[i].a += chips[i].spin * dt }
        chips.removeAll { $0.p.y > size.y + 10 }
        done = time > 6.4
        draw()
    }

    private func draw() {
        sprites.removeAll(keepingCapacity: true)
        let reach = segs.map(\.far).max() ?? 1
        // si richiude: il fronte torna piano verso la sfera
        let x = min(max((time - 3.6) / 2.4, 0), 1), closed = reach * 1.05 * (1 - x * x * (3 - 2 * x))
        let light = mouse ?? P2(size.x * 0.3, size.y * 0.2)
        for s in segs where time > s.t0 {
            let k = min((time - s.t0) / max(s.t1 - s.t0, 0.001), 1)
            let e = s.a + (s.b - s.a) * k, mid = (s.a + e) / 2, d = e - s.a, len = length(d)
            let shut = min(max((closed - s.far) / 60 + 1, 0), 1)
            guard len > 0.1, shut > 0.01 else { continue }
            // quanto brilla: il taglio riflette solo quando guarda verso la luce
            let toL = normalize(light - mid + P2(0.01, 0)), n = P2(-d.y, d.x) / len
            let spec = pow(abs(dot(n, toL)), 5)
            let fresh = exp(-max(time - s.t1, 0) * 7)
            sprites.append(Sprite(pos: mid, half: P2(len / 2 + 3, 5), angle: atan2(d.y, d.x), kind: 3, a: s.w * (0.4 + 0.6 * shut), b: len / 2,
                                  color: [spec, fresh, n.x + n.y * 1.6 < 0 ? 1 : -1, shut]))
        }
        for c in chips { sprites.append(Sprite(pos: c.p, half: P2(c.r * 2, c.r * 2), angle: c.a, kind: 4, a: abs(cos(c.a * 1.7)), b: c.r, color: [1, 1, 1, 0.85])) }
    }
}

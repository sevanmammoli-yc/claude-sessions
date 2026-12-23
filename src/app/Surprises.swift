// Sorprese: cose che ogni tanto escono dalla sfera e prendono tutto lo schermo.
// Qui c'è quando succedono e come si muove la sfera; la luce sullo schermo la disegna Stage.
// Finiscono da sole, non bloccano i clic e lasciano sempre leggere lo stato.
import AppKit
import SwiftUI

enum Gag: String, CaseIterable {
    case knock, crack, yawn, sunset, juggle, dizzy, snow

    var scene: Scene { Scene(rawValue: rawValue)! }
    var duration: Double { scene.duration }
    var name: String {
        switch self {
        case .knock: "Impaziente"; case .crack: "Si crepa"; case .yawn: "Sbadiglio"; case .sunset: "Tramonto"
        case .juggle: "Giocoliere"; case .dizzy: "Giramento di testa"; case .snow: "Palla di neve"
        }
    }
    struct Play: Equatable { let gag: Gag; let at: Date }

    static let key = "surprises"
    /// Accese di base; spente se sul Mac è attivo "Riduci movimento".
    static var enabled: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? true)
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    /// Voce di menu per provarle senza aspettare: defaults write app.claudesessions.overlay surprisesMenu -bool true
    static var menu: Bool { UserDefaults.standard.bool(forKey: "surprisesMenu") }
}

// MARK: - Curve

/// 0 prima di a, 1 dopo b, morbida in mezzo.
func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let u = min(max((x - a) / (b - a), 0), 1)
    return u * u * (3 - 2 * u)
}

/// Quanto è vicina al bordo mentre bussa (0…1): toc toc, pausa, toc toc toc.
func knockReach(_ e: Double) -> Double {
    [0.25, 0.5, 1.2, 1.42, 1.64].map { c in
        e < c ? ease(c - 0.11, c, e) : 1 - ease(c, c + 0.13, e)
    }.max()!
}

/// Come si deforma la sfera in ogni istante di una sorpresa.
struct Pose {
    var sx: CGFloat = 1, sy: CGFloat = 1, angle = 0.0, x: CGFloat = 0, y: CGFloat = 0, opacity = 1.0

    init(_ g: Gag?, _ e: Double) {
        guard let g, e >= 0, e < g.duration else { return }
        switch g {
        case .yawn:
            // si riempie d'aria, si affloscia, sonnecchia, poi si sveglia di scatto
            let air = ease(0.3, 2.0, e) * (1 - ease(2.7, 3.3, e))
            let limp = ease(2.8, 3.7, e) * (1 - ease(7.2, 7.32, e))
            let doze = limp * sin((e - 3.7) * 2.2) * 0.035
            let u = e - 7.3
            let jolt = u > 0 ? exp(-4 * u) * cos(u * 19) * 0.3 : 0
            sx = CGFloat(1 - 0.08 * air + 0.24 * limp - doze - jolt * 0.6)
            sy = CGFloat(1 + 0.3 * air - 0.4 * limp + doze + jolt)
            y = L.core / 2 * CGFloat(0.4 * limp) - (u > 0 ? CGFloat(5 * exp(-5 * u) * abs(sin(u * 8))) : 0)
            angle = -0.16 * air + 0.1 * limp
        case .dizzy:
            let k = 1 - ease(0.4, 3.6, e)
            angle = 26 * (1 - pow(1 - min(e / 3.2, 1), 3))
            x = CGFloat(5 * k * sin(e * 8)); y = CGFloat(2.4 * k * cos(e * 8))
            sx = 1 + CGFloat(0.12 * k * sin(e * 11)); sy = 1 - CGFloat(0.12 * k * sin(e * 11))
        case .crack:
            // un sobbalzo a ogni colpo, poi trema finché non è riparata
            for (c, k) in [(0.0, 0.6), (0.34, 0.8), (0.78, 1.2)] where e >= c {
                let u = e - c
                x += CGFloat(k * 4 * exp(-9 * u) * sin(u * 70)); sx += CGFloat(k * 0.22 * exp(-8 * u) * cos(u * 24)); sy -= CGFloat(k * 0.18 * exp(-8 * u) * cos(u * 24))
            }
            if e > 1.2, e < 3.6 { x += CGFloat(0.5 * sin(e * 55)) }
            let u = e - 3.75
            if u > 0 { let b = CGFloat(0.28 * exp(-4 * u) * sin(u * 14)); sx += b; sy += b }
        case .sunset:
            // si gonfia mentre il sole esce, poi resta calma
            let b = CGFloat(0.22 * ease(0, 0.9, e) * (1 - ease(1.2, 4, e))); sx += b; sy += b
        case .juggle:
            // un colpo di reni a ogni lancio e a ogni presa
            for i in 0..<5 {
                for lap in 0...(i > 2 ? 2 : 3) {
                    let u = e - (0.25 + 0.475 * Double(i) + 2.5 * Double(lap))
                    if u > 0, u < 1 { let b = CGFloat(0.2 * exp(-9 * u) * cos(u * 26)); sx += b; sy -= b }
                }
            }
        case .snow:
            let k = exp(-2.2 * e)
            x = CGFloat(5 * k * sin(e * 34)); angle = 0.5 * k * sin(e * 34)
        case .knock: break
        }
    }
}

/// La bocca che si apre mentre prende aria, poi la penombra di chi si addormenta.
struct YawnMouth: View {
    let e: Double
    var body: some View {
        let open = CGFloat(ease(0.8, 1.7, e) * (1 - ease(2.6, 3.0, e)))
        ZStack {
            Circle().fill(L.panelBG.opacity(0.45 * ease(3.0, 4.0, e) * (1 - ease(7.2, 7.3, e))))
            Ellipse().fill(Color(red: 0.10, green: 0.05, blue: 0.16).opacity(0.85))
                .frame(width: 4 + 4 * open, height: 9 * open).offset(y: 1.5).opacity(open > 0.02 ? 1 : 0)
        }
        .frame(width: L.core, height: L.core)
    }
}

/// Di notte la sfera diventa una luna: un'ombra le scivola davanti e lascia uno spicchio, con due stelle accanto.
struct MoonShade: View {
    let k: Double          // 0 giorno, 1 notte
    let t: Double
    var body: some View {
        Canvas { ctx, size in
            guard k > 0.001 else { return }
            let c = CGPoint(x: size.width / 2, y: size.height / 2), r = L.core / 2
            var g = ctx
            g.clip(to: Path(ellipseIn: CGRect(x: c.x - r - 0.5, y: c.y - r - 0.5, width: 2 * r + 1, height: 2 * r + 1)))
            let x = c.x + r * 0.62 + r * 2.2 * (1 - CGFloat(k)), y = c.y - r * 0.34 - r * 1.2 * (1 - CGFloat(k)), q = r * 0.98
            g.addFilter(.blur(radius: 0.7))
            g.fill(Path(ellipseIn: CGRect(x: x - q, y: y - q, width: 2 * q, height: 2 * q)),
                   with: .color(Color(red: 0.05, green: 0.05, blue: 0.13).opacity(0.86)))
            for (i, s) in [(CGFloat(6), CGFloat(-6), CGFloat(1.1)), (10.5, 0.5, 0.7), (2.5, -1, 0.6)].enumerated() {
                let tw = 0.55 + 0.45 * sin(t * (1.1 + 0.5 * Double(i)) + Double(i) * 2)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x + s.0 - s.2, y: c.y + s.1 - s.2, width: 2 * s.2, height: 2 * s.2)),
                         with: .color(.white.opacity(ease(0.8, 1, k) * tw)))
            }
        }
        .frame(width: L.dot, height: L.dot)
        .allowsHitTesting(false)
    }
}

// MARK: - Il lancio

/// La sfera lanciata forte: vola, rimbalza sui bordi, rallenta.
struct Flight {
    var p: NSPoint, v: CGVector
    static let minSpeed: CGFloat = 2400
    var speed: CGFloat { hypot(v.dx, v.dy) }

    init(p: NSPoint, v: CGVector) {
        let k = min(1, 5200 / max(hypot(v.dx, v.dy), 1))
        self.p = p; self.v = CGVector(dx: v.dx * k, dy: v.dy * k)
    }
    /// Avanza; se tocca un bordo dice da che parte (angolo) e quanto forte (0…1).
    mutating func step(_ dt: Double, in b: NSRect) -> (angle: Double, force: Double)? {
        let drag = CGFloat(exp(-0.65 * dt))
        v.dx *= drag; v.dy *= drag
        p.x += v.dx * dt; p.y += v.dy * dt
        var hit: (Double, Double)?
        if p.x < b.minX || p.x > b.maxX {
            p.x = min(max(p.x, b.minX), b.maxX); hit = (0, min(1, Double(abs(v.dx)) / 3000)); v.dx *= -0.74
        }
        if p.y < b.minY || p.y > b.maxY {
            p.y = min(max(p.y, b.minY), b.maxY); hit = (.pi / 2, min(1, Double(abs(v.dy)) / 3000)); v.dy *= -0.74
        }
        return hit
    }
}

// MARK: - Quando succedono

/// Decide quando è il momento. Tutto ha un limite, così resta una sorpresa.
struct Mischief {
    private var knocks: [String: (n: Int, at: Date)] = [:]
    private var lastYawn = Date.distantPast
    private var errors = 0
    private var lastError = Date.distantPast
    private static let knockAfter: [Double] = [30, 45, 60]     // minuti di attesa: bussa tre volte in tutto, poi lascia stare

    /// Un errore è una sessione che si è fermata da sola (rete, limiti, API), non un bug nel codice.
    /// Tre di fila, senza nessuna finita in mezzo e a meno di due ore l'una dall'altra: si crepa.
    mutating func saw(_ states: [SState], now: Date = Date()) -> Gag? {
        for s in states {
            if s == .done { errors = 0 }
            if s == .error {
                errors = now.timeIntervalSince(lastError) < 7200 ? errors + 1 : 1
                lastError = now
            }
        }
        guard errors >= 3 else { return nil }
        errors = 0
        return .crack
    }

    mutating func pick(_ ss: [Session], now: Date = Date(), chance: Double = .random(in: 0..<1),
                       store d: UserDefaults = .standard) -> Gag? {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .weekday], from: now)
        let today = "\(c.year!)-\(c.month!)-\(c.day!)", hour = c.hour!
        if c.weekday == 6, hour == 18, d.string(forKey: "lastSunset") != today {
            d.set(today, forKey: "lastSunset"); return .sunset
        }
        let waiting = ss.filter { $0.state == .waiting }
        knocks = knocks.filter { k in waiting.contains { $0.id == k.key } }
        for s in waiting {
            let k = knocks[s.id] ?? (0, .distantPast)
            guard k.n < Self.knockAfter.count, now.timeIntervalSince(s.since) >= Self.knockAfter[k.n] * 60,
                  now.timeIntervalSince(k.at) >= 15 * 60 else { continue }
            for w in waiting { knocks[w.id] = ((knocks[w.id]?.n ?? 0) + 1, now) }   // una bussata vale per tutte
            return .knock
        }
        if (2..<5).contains(hour), now.timeIntervalSince(lastYawn) > 25 * 60 { lastYawn = now; return .yawn }
        // Giocoliere: con tre o più al lavoro, in media dopo due ore, e mai più di una volta al giorno.
        if ss.filter({ $0.state == .working }).count >= 3, chance < 1.0 / 480, d.string(forKey: "lastJuggle") != today {
            d.set(today, forKey: "lastJuggle"); return .juggle
        }
        return nil
    }
    /// Sotto Natale, se la scuoti, è una palla di neve.
    static func shaken(_ now: Date = Date()) -> Gag {
        let c = Calendar.current.dateComponents([.month, .day], from: now)
        return (c.month == 12 && c.day! >= 8) || (c.month == 1 && c.day! <= 6) ? .snow : .dizzy
    }
}

// Sorprese: piccole cose che la sfera fa ogni tanto, e l'onda della modalità notte.
// Durano poco, finiscono da sole e non coprono mai lo stato: l'anello e il numero restano al loro posto.
import AppKit
import SwiftUI

enum Gag: String, CaseIterable {
    case knock, crack, yawn, sunset, juggle, dizzy, snow

    var duration: Double {
        switch self {
        case .knock: 2.4; case .crack: 6; case .yawn: 9; case .sunset: 45
        case .juggle: 11; case .dizzy: 3.8; case .snow: 10
        }
    }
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
private func rnd(_ a: Double) -> Double { let s = sin(a * 12.9898 + 78.233) * 43758.5453; return s - floor(s) }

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
        case .crack: opacity = 0                                                   // la disegna Trick, a pezzi
        case .juggle: opacity = e < 0.02 || e > g.duration - 0.02 ? 1 : 0           // idem, rimpicciolita
        case .sunset, .snow: opacity = 1 - ease(0, 0.8, e) * (1 - ease(g.duration - 1, g.duration, e))
        case .knock: break
        }
    }
}

// MARK: - I disegni

/// Quello che ogni sorpresa disegna dentro il pallino.
struct Trick: View {
    let gag: Gag
    let e: Double          // secondi dall'inizio
    let t: Double
    let state: SState?
    let seed: String

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            ctx.clip(to: Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5)))
            switch gag {
            case .crack: crack(&ctx, c)
            case .yawn: yawn(&ctx, c)
            case .sunset: sunset(&ctx, c)
            case .juggle: juggle(&ctx, c)
            case .dizzy: dizzy(&ctx, c)
            case .snow: snow(&ctx, c)
            case .knock: break
            }
        }
        .frame(width: L.dot, height: L.dot)
        .allowsHitTesting(false)
    }

    /// Una sfera intera, disegnata dove serve.
    private func ball(_ ctx: GraphicsContext, _ at: CGPoint, _ r: CGFloat, _ s: SState?, _ id: String) {
        var g = ctx
        g.translateBy(x: at.x - r, y: at.y - r)
        let soul = Soul(id)
        Sphere.paint(&g, size: CGSize(width: 2 * r, height: 2 * r), t: t + soul.phase * 3, state: s, soul: soul)
    }
    private func dot(_ ctx: GraphicsContext, _ p: CGPoint, _ r: CGFloat, _ col: Color) {
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(col))
    }

    // Si rompe in sei pezzi, poi si ripara con le giunture d'oro.
    private func crack(_ ctx: inout GraphicsContext, _ c: CGPoint) {
        let n = 6, r = L.core / 2
        let grow = ease(0, 0.45, e)
        let apart = ease(0.5, 0.62, e) * (1 - ease(2.7, 3.5, e))
        let gold = ease(3.0, 3.5, e) * (1 - ease(4.4, 6, e))
        let shiver = e < 2.7 ? sin(e * 60) * 0.5 * (e < 0.6 ? 1 : 0.35) : 0
        let hub = CGPoint(x: c.x + 2, y: c.y - 1.5)
        // una crepa: dal centro al bordo, a zig zag
        func seam(_ i: Int) -> [CGPoint] {
            let k = Double(i % n), a = k * 2 * .pi / Double(n) + (rnd(k + 3) - 0.5) * 0.55
            return (0...6).map { j in
                let d = CGFloat(j) / 6 * r * 2, side = j == 0 ? 0 : (rnd(k * 7 + Double(j)) - 0.5) * 5
                return CGPoint(x: hub.x + d * CGFloat(cos(a)) - CGFloat(side * sin(a)),
                               y: hub.y + d * CGFloat(sin(a)) + CGFloat(side * cos(a)))
            }
        }
        for i in 0..<n {
            let a = seam(i), b = seam(i + 1)
            var p = Path(); p.addLines(a + b.reversed()); p.closeSubpath()
            let mid = CGPoint(x: (a[3].x + b[3].x) / 2 - hub.x, y: (a[3].y + b[3].y) / 2 - hub.y)
            let len = max(hypot(mid.x, mid.y), 0.1)
            let push = CGFloat(apart) * (2.6 + 2.2 * CGFloat(rnd(Double(i) + 9)))
            var g = ctx
            g.translateBy(x: mid.x / len * push + CGFloat(shiver), y: mid.y / len * push + CGFloat(apart) * 0.8)
            g.clip(to: p)
            ball(g, c, r, state, seed)
        }
        ctx.clip(to: Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)))
        for i in 0..<n {
            var p = Path(); p.addLines(seam(i))
            let line = p.trimmedPath(from: 0, to: grow * 0.6)
            if apart < 0.05 && e < 1 { ctx.stroke(line, with: .color(.black.opacity(0.75)), lineWidth: 0.9) }
            if gold > 0 {
                ctx.stroke(p, with: .color(Color(red: 1, green: 0.72, blue: 0.25).opacity(0.5 * gold)), lineWidth: 2.4)
                ctx.stroke(p, with: .color(Color(red: 1, green: 0.93, blue: 0.68).opacity(gold)), lineWidth: 0.9)
            }
        }
    }

    // La bocca che si apre mentre prende aria, poi la penombra di chi si addormenta.
    private func yawn(_ ctx: inout GraphicsContext, _ c: CGPoint) {
        let open = ease(0.8, 1.7, e) * (1 - ease(2.6, 3.0, e))
        if open > 0.01 {
            let w = 4 + 4 * CGFloat(open), h = 11 * CGFloat(open)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - h / 2 + 2, width: w, height: h)),
                     with: .color(Color(red: 0.10, green: 0.05, blue: 0.16).opacity(0.85)))
        }
        let sleep = ease(3.0, 4.0, e) * (1 - ease(7.2, 7.3, e))
        if sleep > 0 { ctx.fill(Path(CGRect(x: 0, y: 0, width: 60, height: 60)), with: .color(L.panelBG.opacity(0.45 * sleep))) }
    }

    // Il sole che scende nel mare, il cielo che passa da oro a viola, le prime stelle.
    private func sunset(_ ctx: inout GraphicsContext, _ c: CGPoint) {
        let R: CGFloat = 20, end = Gag.sunset.duration
        let day = ease(1, end - 5, e)
        ctx.opacity = ease(0, 1.4, e) * (1 - ease(end - 2, end, e))
        ctx.clip(to: Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)))
        func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Color {
            Color(red: a.0 + (b.0 - a.0) * day, green: a.1 + (b.1 - a.1) * day, blue: a.2 + (b.2 - a.2) * day)
        }
        let sea = c.y + 6
        ctx.fill(Path(CGRect(x: 0, y: 0, width: 60, height: sea)), with: .linearGradient(
            Gradient(colors: [mix((0.36, 0.42, 0.86), (0.07, 0.06, 0.24)), mix((0.96, 0.52, 0.56), (0.38, 0.17, 0.46)), mix((1.0, 0.80, 0.42), (0.93, 0.36, 0.34))]),
            startPoint: CGPoint(x: 0, y: c.y - R), endPoint: CGPoint(x: 0, y: sea)))
        for i in 0..<7 {
            let k = Double(i), tw = 0.5 + 0.5 * sin(t * 2 + k * 2)
            dot(ctx, CGPoint(x: c.x + CGFloat(rnd(k) - 0.5) * 32, y: c.y - 17 + CGFloat(rnd(k + 5)) * 13), 0.55,
                .white.opacity(ease(0.6, 1, day) * tw))
        }
        let sun = CGPoint(x: c.x, y: c.y - 7 + 21 * CGFloat(day))
        let warm = Color(red: 1, green: 0.88 - 0.36 * day, blue: 0.52 - 0.24 * day)
        var sky = ctx
        sky.clip(to: Path(CGRect(x: 0, y: 0, width: 60, height: sea)))
        sky.fill(Path(ellipseIn: CGRect(x: sun.x - 19, y: sun.y - 19, width: 38, height: 38)),
                 with: .radialGradient(Gradient(colors: [warm.opacity(0.65), warm.opacity(0)]), center: sun, startRadius: 4, endRadius: 19))
        dot(sky, sun, 6.5, warm)
        ctx.fill(Path(CGRect(x: 0, y: sea, width: 60, height: 40)), with: .linearGradient(
            Gradient(colors: [mix((0.90, 0.50, 0.50), (0.32, 0.14, 0.38)), mix((0.24, 0.24, 0.56), (0.05, 0.05, 0.18))]),
            startPoint: CGPoint(x: 0, y: sea), endPoint: CGPoint(x: 0, y: c.y + R)))
        for i in 0..<5 {
            let k = CGFloat(i), w = (9 - k) * (0.75 + 0.25 * CGFloat(sin(t * 2.4 + Double(i) * 1.7)))
            ctx.fill(Path(roundedRect: CGRect(x: c.x - w / 2 + CGFloat(sin(t * 1.3 + Double(i))), y: sea + 1.2 + k * 2.5, width: w, height: 1.1), cornerRadius: 0.6),
                     with: .color(warm.opacity(0.85 * (1 - 0.75 * day) * (1 - Double(i) * 0.13))))
        }
    }

    // La sfera si fa piccola e lancia in aria tre sfere, una per colore.
    private func juggle(_ ctx: inout GraphicsContext, _ c: CGPoint) {
        let end = Gag.juggle.duration
        let k = CGFloat(ease(0, 0.6, e) * (1 - ease(end - 0.7, end, e)))
        let beat = CGFloat(abs(sin(e * .pi * 3 / 1.7)))
        let me = CGPoint(x: c.x, y: c.y + 11 * k - 1.2 * beat * k)
        for i in 0..<3 {
            let cyc = e / 1.7 + Double(i) / 3, u = CGFloat(cyc - floor(cyc))
            let side: CGFloat = (Int(floor(cyc)) + i) % 2 == 0 ? 1 : -1
            let p = CGPoint(x: c.x + side * (u - 0.5) * 24, y: c.y + 6 - 4 * 21 * u * (1 - u))
            let q = CGPoint(x: me.x + (p.x - me.x) * k, y: me.y + (p.y - me.y) * k)   // escono da lei e ci rientrano
            ball(ctx, q, max(0.5, 4.2 * k), [.waiting, .done, .error][i], "palla\(i)")
        }
        ball(ctx, me, L.core / 2 * (1 - 0.42 * k), state, seed)
    }

    // Stelline che le girano intorno alla testa.
    private func dizzy(_ ctx: inout GraphicsContext, _ c: CGPoint) {
        let k = ease(0.2, 0.6, e) * (1 - ease(2.8, 3.8, e))
        for i in 0..<4 {
            let a = e * 5.5 + Double(i) * .pi / 2
            let depth = 0.55 + 0.45 * sin(a)
            dot(ctx, CGPoint(x: c.x + 17 * CGFloat(cos(a)), y: c.y - 9 + 5 * CGFloat(sin(a))), 1 + 0.8 * CGFloat(depth),
                Color(red: 1, green: 0.9, blue: 0.55).opacity(k * depth))
        }
    }

    // Palla di neve: i fiocchi turbinano, poi si posano sul fondo.
    private func snow(_ ctx: inout GraphicsContext, _ c: CGPoint) {
        let end = Gag.snow.duration, R: CGFloat = 13 + 6 * CGFloat(ease(0, 0.4, e) * (1 - ease(end - 0.9, end, e)))
        ctx.opacity = ease(0, 0.3, e) * (1 - ease(end - 0.9, end, e))
        ctx.clip(to: Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)))
        ball(ctx, c, R, state, seed)
        ctx.fill(Path(CGRect(x: 0, y: 0, width: 60, height: 60)), with: .linearGradient(
            Gradient(colors: [Color(red: 0.05, green: 0.08, blue: 0.28).opacity(0.72), Color(red: 0.2, green: 0.26, blue: 0.55).opacity(0.3)]),
            startPoint: CGPoint(x: 0, y: c.y - R), endPoint: CGPoint(x: 0, y: c.y + R)))
        // un alberello, perché è Natale
        let g = Color(red: 0.10, green: 0.42, blue: 0.34)
        for (y, w) in [(CGFloat(-6), CGFloat(7)), (-1.5, 10), (3.5, 13)] {
            var p = Path(); p.addLines([CGPoint(x: c.x, y: c.y + y - 5), CGPoint(x: c.x - w / 2, y: c.y + y + 5), CGPoint(x: c.x + w / 2, y: c.y + y + 5)]); p.closeSubpath()
            ctx.fill(p, with: .color(g))
        }
        dot(ctx, CGPoint(x: c.x, y: c.y - 11), 1.3, Color(red: 1, green: 0.88, blue: 0.45))
        let pile = CGFloat(ease(2, 8, e)) * 4
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 26, y: c.y + 13 - pile, width: 52, height: 24)), with: .color(.white.opacity(0.94)))
        let storm = exp(-0.75 * e)
        for i in 0..<34 {
            let k = Double(i), v = 3.2 + 4 * rnd(k + 0.3)
            let fall = (rnd(k) * 40 + e * v).truncatingRemainder(dividingBy: 40)
            let x = (rnd(k + 2) - 0.5) * 38 + 2 * sin(e * 1.4 + k) + 16 * storm * sin(e * 9 + k * 1.9)
            let y = fall - 20 + 14 * storm * cos(e * 8 + k * 2.3)
            dot(ctx, CGPoint(x: c.x + CGFloat(x), y: c.y + CGFloat(y)), 0.55 + 0.55 * CGFloat(rnd(k + 4)), .white.opacity(0.92))
        }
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

// MARK: - L'onda della notte

/// Accendi: la sfera trattiene il fiato e lancia un'onda di luce su tutto lo schermo; dove passa scende la notte,
/// con le stelle, che poi svanisce. Spegni: l'onda torna indietro e rientra nella sfera.
struct NightWave: View {
    let on: Bool
    let start: Date
    let center: CGPoint
    var at: Double? = nil

    static func duration(_ on: Bool) -> Double { on ? 3.0 : 0.95 }

    var body: some View {
        TimelineView(.animation) { tl in
            let e = at ?? tl.date.timeIntervalSince(start)
            Canvas { ctx, size in Self.paint(&ctx, size, center, on, e) }
        }
        .allowsHitTesting(false)
    }

    static func paint(_ ctx: inout GraphicsContext, _ size: CGSize, _ c: CGPoint, _ on: Bool, _ e: Double) {
        let far = hypot(max(c.x, size.width - c.x), max(c.y, size.height - c.y)) + 160
        let all = Path(CGRect(origin: .zero, size: size))
        let u: Double, power: Double, night: Double
        if on {
            u = 1 - pow(1 - min(max((e - 0.2) / 1.5, 0), 1), 2.2)
            power = e < 0.2 ? 0 : 1 - 0.65 * u
            night = 1 - ease(1.5, 2.9, e)
        } else {
            u = 0.42 * (1 - ease(0, 0.75, e))
            power = ease(0, 0.15, e) * (1 - ease(0.72, 0.8, e)); night = 0
        }
        guard e >= 0, u > 0.001 else { return }
        let r = far * CGFloat(u)
        let fade = on ? 1 - ease(0.85, 1, u) : 1
        let sky = Color(red: 0.03, green: 0.03, blue: 0.13)
        let hue = on ? [Color(red: 0.45, green: 0.40, blue: 1), Color(red: 0.45, green: 0.78, blue: 1), Color(red: 1, green: 0.62, blue: 0.92)]
                     : [Color(red: 1, green: 0.55, blue: 0.32), Color(red: 1, green: 0.80, blue: 0.45), Color(red: 1, green: 0.60, blue: 0.70)]
        let R = r + 60
        func stop(_ d: CGFloat, _ col: Color) -> Gradient.Stop { .init(color: col, location: min(max((r + d) / R, 0), 1)) }
        let p = power * fade
        if on {
            // la notte resta dove l'onda è già passata
            ctx.fill(all, with: .radialGradient(Gradient(stops: [.init(color: sky.opacity(0.5 * night), location: 0),
                                                                 stop(-120, sky.opacity(0.5 * night)), stop(0, sky.opacity(0))]),
                                                center: c, startRadius: 0, endRadius: R))
            for i in 0..<80 {
                let k = Double(i)
                let q = CGPoint(x: size.width * CGFloat(rnd(k)), y: size.height * CGFloat(rnd(k + 0.37)))
                let behind = Double(r - hypot(q.x - c.x, q.y - c.y))
                guard behind > 0 else { continue }
                let a = ease(0, 90, behind) * night * (0.5 + 0.5 * sin(e * 5 + k * 1.7))
                let s = CGFloat(0.8 + 1.5 * rnd(k + 0.71)) * CGFloat(1 + 1.6 * exp(-behind / 90))
                ctx.fill(Path(ellipseIn: CGRect(x: q.x - s, y: q.y - s, width: 2 * s, height: 2 * s)), with: .color(.white.opacity(0.9 * a)))
            }
        }
        // Il fronte: un filo bianco con i colori dell'opale ai lati, e una seconda onda più debole dietro.
        ctx.fill(all, with: .radialGradient(Gradient(stops: [
            stop(-150, hue[0].opacity(0)), stop(-70, hue[0].opacity(0.16 * p)), stop(-22, hue[1].opacity(0.42 * p)),
            stop(-5, .white.opacity(0.85 * p)), stop(3, hue[2].opacity(0.55 * p)), stop(30, hue[2].opacity(0))]),
            center: c, startRadius: 0, endRadius: R))
        let r2 = r - 70
        if r2 > 4 {
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r2, y: c.y - r2, width: 2 * r2, height: 2 * r2)),
                       with: .color(hue[1].opacity(0.35 * p)), lineWidth: 1.5)
        }
    }
}

/// La finestra trasparente su cui corre l'onda: compare, non riceve clic, e si chiude da sola.
final class NightSky {
    private var window: NSPanel?
    func play(on: Bool, from p: NSPoint, screen: NSScreen, below other: NSWindow) {
        window?.orderOut(nil)
        let f = screen.frame
        let w = NSPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
        w.ignoresMouseEvents = true; w.hidesOnDeactivate = false; w.isReleasedWhenClosed = false
        w.level = other.level
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.contentView = NSHostingView(rootView: NightWave(on: on, start: Date(), center: CGPoint(x: p.x - f.minX, y: f.maxY - p.y)))
        w.setFrame(f, display: true)
        w.order(.below, relativeTo: other.windowNumber)
        window = w
        DispatchQueue.main.asyncAfter(deadline: .now() + NightWave.duration(on)) { [weak self] in
            w.orderOut(nil); w.contentView = nil
            if self?.window === w { self?.window = nil }
        }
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

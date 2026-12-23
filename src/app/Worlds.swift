// I mondi della sfera: stessa app, tre modi di vederla.
// Actor è il corpo, uguale per tutti: molle, sguardo e gesti di ogni stato. Ogni mondo lo disegna a modo suo:
// - opale: la sfera di sempre, con la luce interna che fa da sguardo
// - personaggi: un tipo diverso per stato
// - materia: una massa 3D dipinta che si rimodella (Matter.swift)
// Prototipo da cui viene tutto: design/mondi.html
import AppKit
import SwiftUI

enum World: String, CaseIterable, Identifiable {
    case opal, pals, matter
    static let key = "world"
    static var current: World {
        get { World(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .opal }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var id: String { rawValue }
    var name: String { switch self { case .opal: "Opale"; case .pals: "Personaggi"; case .matter: "Materia" } }
    /// Senza pallino scuro intorno: si vede solo la figura.
    var free: Bool { self != .opal }
    /// Ogni mondo ha la sua voce (scripts/sounds.py).
    var voice: String { switch self { case .opal: "night"; case .pals: "pals"; case .matter: "matter" } }
}

/// Il gesto grande si vede quando lo stato cambia. Poi calma, e un richiamo ogni tanto (secondi).
/// "Finita" festeggia una volta sola.
enum Rhythm {
    static let waiting = 20.0, error = 30.0, idle = 40.0, twirl = 20.0, knead = 4.5
}

/// Dove sta la sfera e dove sta il mouse: quando ti avvicini, ti segue con lo sguardo.
enum Gaze {
    static var look: CGVector?
    static func update(dot: NSPoint, mouse: NSPoint) {
        let d = CGVector(dx: mouse.x - dot.x, dy: dot.y - mouse.y), n = hypot(d.dx, d.dy)
        guard n < 260 else { look = nil; return }
        let k = min(1, n / 70) / max(n, 1)
        look = CGVector(dx: d.dx * k, dy: d.dy * k)
    }
}

struct Spring {
    var x: Double, d = 0.0
    init(_ v: Double = 0) { x = v }
    mutating func go(_ to: Double, _ k: Double, _ c: Double, _ dt: Double) { d += (k * (to - x) - c * d) * dt; x += d * dt }
    mutating func hold(_ a: Double, _ b: Double) { x = min(max(x, a), b) }
}

private let tau = Double.pi * 2
private func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
private func clamp(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { min(b, max(a, v)) }
/// Una gobba da a a b, zero fuori.
private func bump(_ u: Double, _ a: Double, _ b: Double) -> Double { u > a && u < b ? sin(.pi * (u - a) / (b - a)) : 0 }
private func chance(_ a: Double) -> Double { let s = sin(a * 12.9898 + 78.233) * 43758.5453; return s - floor(s) }
private func hump(_ v: Double, _ every: Double) -> Double { v.truncatingRemainder(dividingBy: every) }

struct RGB {
    var r: Double, g: Double, b: Double
    init(_ red: Double, _ green: Double, _ blue: Double) { r = red; g = green; b = blue }
    func mixed(_ o: RGB, _ k: Double) -> RGB { RGB(mix(r, o.r, k), mix(g, o.g, k), mix(b, o.b, k)) }
    func color(_ a: Double = 1) -> Color { Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a) }
}

/// L'occhio: tre punti, spessore e spigolo (0 curva, 1 angolo). Passando da uno all'altro cambia espressione.
private enum Eye {
    static func rest(_ s: SState?) -> [[Double]] {
        switch s {
        case .working?: [read, read]; case .waiting?: [wide, wide]; case .done?: [happy, happy]
        case .error?: [sadL, sadR]; case nil: [sleep, sleep]
        }
    }
    static let open = [0, -0.15, 0, 0, 0, 0.15, 0.2, 0], wide = [0, -0.19, 0, 0, 0, 0.19, 0.235, 0]
    static let read = [0, -0.1, 0, 0, 0, 0.1, 0.19, 0]
    static let happy = [-0.14, 0.07, 0, -0.24, 0.14, 0.07, 0.115, 0], sleep = [-0.13, 0, 0, 0.11, 0.13, 0, 0.085, 0]
    static let hurtL = [-0.11, -0.14, 0.12, 0, -0.11, 0.14, 0.115, 1], hurtR = [0.11, -0.14, -0.12, 0, 0.11, 0.14, 0.115, 1]
    static let sadL = [0.06, -0.11, 0, 0, -0.06, 0.11, 0.175, 0], sadR = [-0.06, -0.11, 0, 0, 0.06, 0.11, 0.175, 0]
}

final class Actor {
    struct Target { var x = 0.0, y = 0.0, rot = 0.0, sx = 1.0, sy = 1.0, yaw = 0.0, pitch = 0.0, sat = 0.0, brk = 0.0, clap = 0.0 }
    struct Bit { var x = 0.0, y = -0.2; var vx: Double, vy: Double, r: Double, vr: Double, z: Double; var life = 1.0; var c: Int }

    let world: World
    let seed: Double
    private(set) var state: SState?
    private(set) var began = -999.0          // quando è cominciato lo stato: da lì parte il gesto
    private var last: Double?
    private var seen: Date?                  // l'ultimo cambio di stato già mostrato
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var x = Spring(), y = Spring(), rot = Spring(), sx = Spring(1), sy = Spring(1), yaw = Spring(), pitch = Spring()
    var sat = Spring(), brk = Spring(), clap = Spring(), tw = Spring()
    var turn = 0.0, blink = 1.0
    // personaggi
    var weight: [Spring], eyes: [[Double]] = [Eye.open, Eye.open], spin = 0.0, bits: [Bit] = []
    private var rate = 0.0, popAt: Double?
    // opale
    var field = 0.0, burst = 0.0
    private var fieldV = 0.0
    // materia
    var from: Int, to: Int, morph = 1.0, paint: [RGB], flow: Double
    private var knead: Int, lap = -1, kneaded = true, morphDur = 0.5

    static func index(_ s: SState?) -> Int {
        switch s { case .working?: 0; case .waiting?: 1; case .done?: 2; case .error?: 3; case nil: 4 }
    }

    init(_ world: World, state: SState?, seed: String) {
        self.world = world; self.state = state
        self.seed = Soul(seed).phase / 6.283
        weight = (0..<5).map { Spring($0 == Actor.index(state) ? 1 : 0) }
        knead = Int(self.seed * 3.99)
        let obj = Matter.object(state, knead)
        from = obj; to = obj
        paint = Matter.paint[Actor.index(state)]
        flow = self.seed * 30
        // parte già in posa: se la guardi ferma si riconosce lo stesso
        if world == .matter { yaw = Spring(0.42); pitch = Spring(obj == 1 ? 0.85 : 0.35); brk = Spring(state == .error ? 1 : 0) }
        eyes = Eye.rest(state)
    }

    /// Nuovo stato, o la stessa cosa successa a un'altra sessione: il gesto riparte.
    func sync(_ s: SState?, change: Change?, t: Double) {
        if s != state { enter(s, t) }
        else if let c = change, c.at != seen, c.state == s, Date().timeIntervalSince(c.at) < 1 { enter(s, t) }
        seen = change?.at
    }

    func enter(_ s: SState?, _ t: Double) {
        let same = s == state
        state = s; began = t; popAt = nil
        for i in bits.indices { bits[i].life = min(bits[i].life, 0.25) }
        if !Actor.reduced {
            sy.d = same ? -3 : -7; sx.d = same ? 2 : 5; y.d = s == nil ? 1 : -3.2; rot.d = Double.random(in: -2...2)
            if world == .matter { tw.d = Bool.random() ? 9 : -9 }
            if s == .done { popAt = t + 0.32 }
        }
        if world == .matter {
            yaw.x = (yaw.x + .pi).truncatingRemainder(dividingBy: tau); if yaw.x < 0 { yaw.x += tau }; yaw.x -= .pi
            lap = -1; kneaded = true
            reshape(Matter.object(s, knead), 0.46)
        }
    }

    private func reshape(_ o: Int, _ dur: Double) {
        guard o != to else { return }
        if morph < 0.5 { to = o } else { from = to; to = o; morph = 0 }
        morphDur = dur
    }

    /// Porta il corpo all'istante t, a passi piccoli perché le molle restino stabili.
    func advance(to t: Double, look: CGVector? = nil) {
        guard let l = last else { last = t; return }
        let dt = min(0.05, t - l)
        guard dt > 0 else { return }
        last = t
        let n = max(1, Int((dt / 0.009).rounded(.up)))
        for i in 1...n {
            let h = dt / Double(n)
            world == .matter ? stepMatter(t - dt + h * Double(i), h, look) : stepPal(t - dt + h * Double(i), h, look)
        }
    }

    private func body(_ T: Target, _ k: Double, _ damp: Double, _ dt: Double) {
        let c = 2 * k.squareRoot() * damp
        let T = Actor.reduced ? Target(yaw: T.yaw, pitch: T.pitch, sat: T.sat, brk: T.brk) : T
        x.go(T.x, k, c, dt); y.go(T.y, k, c, dt); rot.go(T.rot, k, c, dt); sx.go(T.sx, k, c, dt); sy.go(T.sy, k, c, dt)
        sy.hold(0.66, 1.18); sx.hold(0.8, 1.28); y.x = max(y.x, -0.42)
        if Actor.reduced { turn = 0 }
    }

    // MARK: Personaggi e opale

    private func stepPal(_ t: Double, _ dt: Double, _ look: CGVector?) {
        let u = t - began, calm = world == .opal
        var T = Target(), L = Eye.open, R = Eye.open, k = 130.0, speed = 0.0
        turn = 0
        let bt = t + seed * 9, b = hump(bt, 3.4)
        var lid = 1 - bump(b, 0, 0.17) - (chance(floor(bt / 3.4)) > 0.6 ? 0.9 * bump(b, 0.24, 0.38) : 0)
        switch state {
        case .working?:
            // legge a scatti, i petali girano come un ingranaggio, ogni tanto una piroetta
            let c = hump(u, Rhythm.twirl), whirl = c > Rhythm.twirl - 1.3 && !calm
            speed = 0.8 + 0.9 * pow(sin(t * 1.1), 2); T.sat = 1
            L = Eye.read; R = Eye.read
            if calm { T.yaw = 0.5 * sin(t * 0.55); T.pitch = 0.12 + 0.12 * sin(t * 0.37) }
            else if whirl { turn = ease(Rhythm.twirl - 1.3, Rhythm.twirl - 0.1, c) * tau; L = Eye.open; R = Eye.open; speed = 5 }
            else { T.yaw = -0.5 + floor(hump(c, 2.2) / 2.2 * 5) * 0.26; T.pitch = 0.2 + 0.05 * hump(floor(c / 2.2), 3) }
            let m = calm ? 0.35 : 0.8
            T.y = 0.03 * m * sin(t * 4.4); T.rot = 0.05 * m * sin(t * 2.2); T.sy = 1 + 0.022 * m * sin(t * 4.4 + 1); T.sx = 2 - T.sy
        case .waiting?:
            // ti guarda, inclina la testa, saltella, controlla in giro; poi aspetta buona
            let c = hump(u, Rhythm.waiting), side = Int(u / Rhythm.waiting) % 2 == 0 ? 1.0 : -1.0
            L = Eye.wide; R = Eye.wide
            if c < 1.3 { T.rot = 0.2 * side; T.pitch = -0.08; T.sy = 1.03 }
            else if c < 2.5 {
                let h = hump(c - 1.3, 0.6) / 0.6
                T.y = -0.24 * sin(.pi * h); T.sy = h < 0.14 || h > 0.88 ? 0.84 : 1.07; T.sx = 2 - T.sy; T.pitch = -0.12; k = 420
            }
            else if c < 3.7 { T.yaw = (c < 3.1 ? -0.6 : 0.6) * side; L = Eye.open; R = Eye.open }
            else if c < 4.6 { T.pitch = 0.03; T.sy = 0.93; T.sx = 1.05; T.rot = -0.1 * side; L = Eye.open; R = Eye.open }
            else { T.rot = 0.07 * sin(t * 0.7); T.pitch = -0.05; T.sy = 1 + 0.018 * sin(t * 1.9); T.sx = 2 - T.sy; k = 70 }
        case .done?:
            // salto con giro completo e coriandoli, una volta sola; poi soddisfatta
            L = Eye.happy; R = Eye.happy
            if u < 1.05 {
                T.y = -0.42 * bump(u, 0.1, 0.85); turn = ease(0.1, 0.95, u) * tau
                T.sy = u < 0.12 ? 0.76 : u < 0.7 ? 1.1 : 0.86; T.sx = 2 - T.sy; k = 300
                if u < 0.8 { L = Eye.open; R = Eye.open }
            }
            else if u < 3.6 { T.rot = 0.13 * sin((u - 1) * 5) * exp(-(u - 1) * 0.5); T.y = -0.05 * abs(sin((u - 1) * 5)) }
            else if hump(u, 14) > 12.4 { T.rot = -0.07 }
            else { L = Eye.open; R = Eye.open; T.yaw = 0.2 * sin(u * 0.6); T.pitch = 0.02; k = 70 }
            T.sy += 0.015 * sin(t * 2.4)
        case .error?:
            // scossa, occhi strizzati, poi si affloscia e fa di no
            let c = hump(u, Rhythm.error)
            if c < 1.1 {
                let q = exp(-c * 2.4)
                T.x = 0.13 * q * sin(c * 46); T.rot = 0.12 * q * sin(c * 39); T.sy = 1.05; k = 900; L = Eye.hurtL; R = Eye.hurtR
            } else {
                L = Eye.sadL; R = Eye.sadR; T.sy = 0.88 + 0.015 * sin(t * 3); T.sx = 1.07; T.rot = -0.09; T.pitch = 0.2; T.y = 0.05
                if c > 1.8 && c < 3.2 { T.yaw = 0.42 * sin((c - 1.8) * 9) }
            }
        case nil:
            // dorme; ogni tanto apre un occhio, guarda, e torna giù
            let c = hump(u + 1, Rhythm.idle)
            T = Target(y: 0.1, rot: 0.05, sx: 1.02 - 0.03 * sin(t * 1.5), sy: 0.95 + 0.06 * sin(t * 1.5), pitch: 0.14)
            L = Eye.sleep; R = Eye.sleep; lid = 1; k = 60
            if c > 5 && c < 6.8 { R = Eye.open; T.yaw = c < 5.9 ? -0.35 : 0.35; T.pitch = 0; k = 110 }
        }
        if let look, state != nil { T.yaw += Double(look.dx) * 0.55; T.pitch += Double(look.dy) * 0.4 }
        body(T, k, 0.5, dt)
        yaw.go(T.yaw, 260, 24, dt); pitch.go(T.pitch, 200, 22, dt); sat.go(T.sat, 60, 13, dt)
        let now = Actor.index(state)
        for i in 0..<5 { weight[i].go(i == now ? 1 : 0, 150, 14, dt) }
        let g = 1 - exp(-dt * 22)
        for j in 0..<8 { eyes[0][j] = mix(eyes[0][j], L[j], g); eyes[1][j] = mix(eyes[1][j], R[j], g) }
        rate = mix(rate, speed, 1 - exp(-dt * 4)); spin += rate * dt; blink = max(0.08, lid)
        // opale: il colore gira, e quando finisce esplode un attimo
        let v = switch state { case .working?: 0.9 + rate * 0.35; case .waiting?: 0.25; case .done?: 0.25 + 5 * burst; case .error?: 0.4; case nil: 0.07 }
        fieldV = mix(fieldV, v, 1 - exp(-dt * 5)); field += fieldV * dt; burst = max(0, burst - dt * 1.1)
        if let p = popAt, t > p {
            popAt = nil
            if world == .opal { burst = 1 } else {
                for i in 0..<11 {
                    let a = -Double.pi / 2 + Double(i - 5) * 0.36 + .random(in: 0...0.2), s = Double.random(in: 2.1...3.2)
                    bits.append(Bit(vx: cos(a) * s, vy: sin(a) * s, r: .random(in: 0...6), vr: .random(in: -4.5...4.5), z: .random(in: 0.07...0.13), c: i % 3))
                }
            }
        }
        for i in bits.indices {
            bits[i].x += bits[i].vx * dt; bits[i].y += bits[i].vy * dt; bits[i].vx *= 1 - 1.9 * dt
            bits[i].vy += (2.6 - bits[i].vy * 1.6) * dt; bits[i].r += bits[i].vr * dt; bits[i].life -= dt * 0.95
        }
        bits.removeAll { $0.life <= 0 }
    }

    // MARK: Materia

    private func stepMatter(_ t: Double, _ dt: Double, _ look: CGVector?) {
        let u = t - began
        var T = Target(yaw: 0.42, pitch: 0.3), k = 130.0, yk = 70.0
        turn = 0
        switch state {
        case .working?:
            // si impasta: si raccoglie, salta, ed è già un'altra cosa
            let v = hump(u, 1e6) + Rhythm.knead - 1.2, c = hump(v, Rhythm.knead), i = Int(v / Rhythm.knead)
            if i != lap { lap = i; kneaded = i == 0 }
            T.yaw = 0.5 + hump(u, 1e6) * 0.6; T.pitch = (to == 1 ? 0.85 : 0.42) + 0.1 * sin(t * 1.3); T.rot = 0.1 * sin(t * 1.1); yk = 40
            if i > 0 && c < 0.22 { T.sy = 0.74; T.sx = 1.17; k = 300 }
            else if i > 0 && c < 0.55 {
                T.sy = 1.09; T.sx = 0.94; T.y = -0.1; k = 300
                if !kneaded { kneaded = true; knead += 1; reshape(Matter.object(state, knead), 0.42); tw.d = knead % 2 == 0 ? -11 : 11 }
            }
        case .waiting?:
            // suona, poi si ferma e ti guarda
            let c = hump(u, Rhythm.waiting), e = c < 4 ? exp(-c * 0.9) : 0
            T.rot = 0.62 * e * sin(c * 8.2); T.clap = -1.25 * e * sin(c * 8.2 - 1.1); T.pitch = 0.16; T.yaw = 0.3 + 0.2 * sin(t * 0.8); k = 420
            if c > 2.3 && c < 3 { T.sy = 0.93; T.sx = 1.05; T.pitch = -0.04; T.yaw = 0 }
        case .done?:
            // salto con giro, atterra pesante, poi si pavoneggia piano
            T.yaw = 0.38; T.pitch = 0.16
            if u < 1 {
                T.y = -0.34 * bump(u, 0.1, 0.8); turn = ease(0.08, 0.86, u) * tau
                T.sy = u < 0.1 ? 0.78 : u < 0.62 ? 1.1 : 0.82; T.sx = 2 - T.sy; k = 300
            } else { T.yaw = 0.38 + 0.4 * sin((u - 1) * 0.7) * ease(1, 2, u); T.rot = 0.1 * sin((u - 1) * 6) * exp(-(u - 1) * 1.3) }
        case .error?:
            // si spezza, trema; ogni tanto prova a ricomporsi e cede di nuovo
            let c = hump(u, Rhythm.error), q = exp(-c * 2.8), mend = c > Rhythm.error - 1.3
            T.brk = mend ? 0.12 : 1; T.yaw = 0.4; T.pitch = 0.12
            if c < 1 { T.x = 0.1 * q * sin(c * 44); T.rot = 0.1 * q * sin(c * 37); k = 800 }
            else if mend { T.x = 0.018 * sin(t * 52); T.sy = 1.04; k = 600 }
            else { T.rot = -0.05; T.sy = 0.95; T.yaw = 0.4 + 0.3 * sin((c - 1) * 6) * exp(-(c - 1) * 0.8) }
        case nil:
            // dorme come un sasso; ogni tanto si gira dall'altra parte
            let c = hump(u, Rhythm.idle), i = hump(floor(u / Rhythm.idle), 1000)
            T = Target(y: 0.16, rot: 0.04, sx: 1.01 - 0.03 * sin(t * 1.4), sy: 0.97 + 0.05 * sin(t * 1.4), yaw: 0.3 + (u < 1e5 ? i * .pi : 0), pitch: 0.34)
            k = 60; yk = 26
            if c < 0.8 && i > 0 && u < 1e5 { T.rot = -0.18 * sin(c * 8); T.sy = 1.05; k = 140 }
        }
        if let look, state != nil { T.yaw += Double(look.dx) * 0.8; T.pitch += Double(look.dy) * 0.5 }
        if Actor.reduced { T.yaw = 0.42 }
        body(T, k, 0.46, dt)
        yaw.go(T.yaw, yk, 2 * yk.squareRoot() * 0.75, dt); pitch.go(T.pitch, 70, 12, dt)
        brk.go(T.brk, T.brk > 0.5 ? 380 : 60, T.brk > 0.5 ? 13 : 14, dt); clap.go(T.clap, 300, 20, dt)
        tw.go(0, 90, 9, dt); tw.hold(-1.1, 1.1)
        morph = min(1, morph + dt / morphDur)
        let g = 1 - exp(-dt * 7), goal = Matter.paint[Actor.index(state)]
        for i in 0..<4 { paint[i] = paint[i].mixed(goal[i], g) }
        flow += dt * (state == .working ? 1.6 : state == nil ? 0.1 : 0.4) + (morph < 1 ? dt * 5 : 0)
    }

    /// Quanto è acceso il contorno del pallino opale: segue il gesto, non pulsa da solo.
    func glow(_ t: Double) -> Double {
        switch state {
        case .waiting?: return min(1, 0.35 + max(0, -y.x) * 2.4)
        case .error?: return exp(-hump(t - began, Rhythm.error) * 2)
        default: return 0.2
        }
    }
}

// MARK: - Disegno dei personaggi

enum Pals {
    private static let skin: [(edge: RGB, core: RGB)] = [
        (RGB(84, 152, 255), RGB(44, 98, 255)), (RGB(255, 170, 40), RGB(255, 132, 10)), (RGB(46, 214, 146), RGB(0, 184, 116)),
        (RGB(255, 84, 124), RGB(250, 36, 84)), (RGB(150, 150, 164), RGB(122, 122, 138))]
    private static let confetti = [RGB(24, 178, 122), RGB(255, 196, 72), RGB(104, 150, 255)]

    private static func sup(_ t: Double, _ a: Double, _ b: Double, _ n: Double) -> Double {
        pow(pow(abs(cos(t) / a), n) + pow(abs(sin(t) / b), n), -1 / n)
    }
    /// Il contorno di ogni personaggio: fiore, fagiolo, quadratone, triangolo, sasso.
    private static let shapes: [[Double]] = (0..<5).map { s in (0..<steps).map { i in shape(s, Double(i) / Double(steps) * tau) } }
    private static let steps = 180
    private static func shape(_ s: Int, _ t: Double) -> Double {
        switch s {
        case 0: return 0.83 + 0.19 * pow(abs(sin(t * 3.5)), 0.62)
        case 1: return sup(t, 0.84, 1.02, 2.35)
        case 2: return sup(t, 0.93, 0.93, 3.7)
        case 3: return 0.66 * pow([Double.pi / 2, .pi * 7 / 6, .pi * 11 / 6].reduce(0) { $0 + pow(max(0, cos(t - $1)), 4.6) }, -1 / 4.6)
        default: return sup(t, 1.04, 0.8, 2.5)
        }
    }

    static func paint(_ ctx: GraphicsContext, _ size: CGSize, _ a: Actor, _ t: Double) {
        let S = Double(min(size.width, size.height)), R = S * 0.3
        let w = a.weight.map(\.x), tot = max(0.001, w.reduce(0) { $0 + max(0, $1) })
        var edge = RGB(0, 0, 0), core = RGB(0, 0, 0)
        for i in 0..<5 {
            let k = max(0, w[i]) / tot, e = skin[i].edge, c = skin[i].core
            edge = RGB(edge.r + e.r * k, edge.g + e.g * k, edge.b + e.b * k); core = RGB(core.r + c.r * k, core.g + c.g * k, core.b + c.b * k)
        }
        var g = ctx
        g.translateBy(x: size.width / 2, y: size.height / 2 + R * 0.08)

        // al lavoro: un pensiero che le gira intorno, davanti e dietro
        func satellite(front: Bool) {
            guard a.sat.x > 0.03 else { return }
            for i in stride(from: 13, through: 0, by: -1) {
                let k = Double(i), q = t.truncatingRemainder(dividingBy: tau * 100) * 2.4 - k * 0.075, z = sin(q)
                guard (z > 0) == front else { continue }
                let x = 1.24 * cos(q), y = 0.34 * z - x * 0.24, r = max(0, (0.115 + 0.035 * z) * a.sat.x * (1 - k / 15)) * R
                g.fill(Path(ellipseIn: CGRect(x: x * R - r, y: y * R - r, width: 2 * r, height: 2 * r)),
                       with: .color(RGB(255, 122, 206).mixed(RGB(146, 106, 255), k / 13).color(i == 0 ? 1 : 0.55 * (1 - k / 14))))
            }
        }
        satellite(front: false)
        for b in a.bits {
            let z = b.z * R * min(1, b.life * 2.2) * 1.15
            var p = Path(); p.move(to: CGPoint(x: z, y: 0))
            for k in 1...4 {
                let q = Double(k) * .pi / 2
                p.addQuadCurve(to: CGPoint(x: cos(q) * z, y: sin(q) * z), control: CGPoint(x: cos(q - .pi / 4) * z * 0.52, y: sin(q - .pi / 4) * z * 0.52))
            }
            var h = g; h.translateBy(x: b.x * R, y: b.y * R); h.rotate(by: .radians(b.r)); h.fill(p, with: .color(confetti[b.c].color()))
        }

        var h = g
        h.translateBy(x: a.x.x * R, y: a.y.x * R); h.rotate(by: .radians(a.rot.x))
        h.translateBy(x: 0, y: R * 0.8); h.scaleBy(x: a.sx.x, y: a.sy.x); h.translateBy(x: 0, y: -R * 0.8)
        var outline = Path()
        for i in 0..<steps {
            let q = Double(i) / Double(steps) * tau
            var r = w[0] * (abs(w[0]) > 0.002 ? shape(0, q - a.spin) : 0)
            for s in 1..<5 where abs(w[s]) > 0.002 { r += w[s] * shapes[s][i] }
            let p = CGPoint(x: cos(q) * r * R, y: sin(q) * r * R)
            i == 0 ? outline.move(to: p) : outline.addLine(to: p)
        }
        outline.closeSubpath()
        h.fill(outline, with: .radialGradient(Gradient(colors: [core.color(), edge.color()]), center: CGPoint(x: 0, y: R * 0.05), startRadius: R * 0.1, endRadius: R * 1.08))
        h.clip(to: outline)

        // la faccia è dipinta su un volume che gira: gli occhi scivolano sul bordo e spariscono dietro
        let gap = 0.235 + 0.05 * chance(a.seed * 5), down = 0.12 * max(0, w[3]) + 0.02
        for (i, E) in a.eyes.enumerated() {
            let yw = a.yaw.x + a.turn + (i == 1 ? gap : -gap), cz = cos(yw)
            guard cz > 0.06 else { continue }
            let pt = a.pitch.x - 0.12 + down
            var e = h
            e.translateBy(x: sin(yw) * 0.92 * R, y: sin(pt) * 0.95 * R)
            e.rotate(by: .radians(sin(yw) * pt * -0.6))
            e.scaleBy(x: max(0.12, cz) * 1.02, y: cos(pt) * mix(a.blink, 1, clamp((abs(E[0]) - 0.02) * 12)))
            var line = Path()
            for j in 0...14 {
                let q = Double(j) / 14, m = 1 - q
                func at(_ o: Int) -> Double {
                    let curve = m * m * E[o] + 2 * m * q * E[o + 2] + q * q * E[o + 4]
                    let sharp = q < 0.5 ? mix(E[o], E[o + 2], q * 2) : mix(E[o + 2], E[o + 4], q * 2 - 1)
                    return mix(curve, sharp, E[7]) * R * 1.15
                }
                let p = CGPoint(x: at(0), y: at(1))
                j == 0 ? line.move(to: p) : line.addLine(to: p)
            }
            e.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: E[6] * R * 1.06, lineCap: .round, lineJoin: .round))
        }
        satellite(front: true)
    }
}

// MARK: - Lo sguardo dell'opale

extension Anima {
    /// Con un corpo la sfera non respira e non batte in continuo: il movimento lo decide il gesto.
    mutating func follow(_ a: Actor, t: Double, soul: Soul, poke: Double) {
        let hit = poke >= 0 && poke < 3 ? exp(-3 * poke) : 0
        rot = a.field * soul.spin + a.turn + (hit > 0 ? 16 * poke * exp(-4 * poke) * soul.spin : 0)
        scale = 1; sweep = -9; drift = 0.3; tempo = tempo * 0.7
        beat = max(hit, a.burst, a.state == .waiting ? 0.35 + 0.2 * sin(t * 1.9) : a.state == .error ? a.glow(t) : 0)
        spread = 1 + 0.3 * CGFloat(max(hit, a.burst))
    }
}

extension Sphere {
    /// Una luce diffusa dentro il latte che si sposta, si stringe e si chiude come uno sguardo. Mai un riflesso lucido.
    static func gaze(_ ctx: GraphicsContext, size: CGSize, actor a: Actor, o: (milk: Color, base: Color, fire: [Color])) {
        let r = Double(min(size.width, size.height)) / 2, yw = a.yaw.x + a.turn, cz = cos(yw)
        guard cz > 0.05 else { return }
        let E = a.eyes[1], flat = clamp((abs(E[0]) - 0.02) * 12)
        let open = mix(clamp(hypot(E[4] - E[0], E[5] - E[1]) / 0.3, 0.3, 1.3) * a.blink, 0.34, flat)
        let dim = a.state == nil ? mix(0.75, 0.16, flat) : 0.9
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let p = CGPoint(x: c.x + sin(yw) * 0.8 * r, y: c.y + sin(a.pitch.x) * 0.85 * r)
        let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        var g = ctx
        g.clip(to: disc)
        // dal lato opposto si fa più profonda: la direzione si legge anche piccola
        g.fill(disc, with: .radialGradient(Gradient(colors: [o.base.opacity(0), o.base.opacity(0.6)]), center: p, startRadius: r * 0.35, endRadius: r * 1.75))
        g.blendMode = .screen
        for (w, h, col, al) in [(1.15, 0.55 + 0.6 * open, o.fire[0], 0.42), (0.8, 0.24 + 0.56 * open, o.milk, 0.5), (0.46, 0.1 + 0.4 * open, Color.white, 0.2)] {
            var e = g
            e.translateBy(x: p.x, y: p.y); e.scaleBy(x: w * max(0.15, cz), y: h)
            let k = al * dim
            e.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
                   with: .radialGradient(Gradient(stops: [.init(color: col.opacity(k), location: 0), .init(color: col.opacity(k * 0.72), location: 0.35),
                                                          .init(color: col.opacity(0), location: 1)]), center: .zero, startRadius: 0, endRadius: r))
        }
    }
}

// MARK: - Viste

/// La figura dei mondi senza pallino. Esce un po' dal suo spazio: serve per saltare.
struct Figure: View {
    let actor: Actor
    let t: Double
    var size: CGFloat = 45
    var body: some View {
        let s = size * (actor.world == .matter ? 1.6 : 1.5)
        Canvas { ctx, box in Figure.paint(ctx, box, actor, t) }
            .frame(width: s, height: s)
            .frame(width: size, height: size)
            .allowsHitTesting(false)
    }
    static func paint(_ ctx: GraphicsContext, _ box: CGSize, _ actor: Actor, _ t: Double) {
        if actor.world == .matter {
            if let img = Matter.shared.image(actor, side: box.width) { ctx.draw(Image(decorative: img, scale: 1), in: CGRect(origin: .zero, size: box)) }
        } else { Pals.paint(ctx, box, actor, t) }
    }
}

/// Tiene in vita il corpo tra un fotogramma e l'altro, e lo cambia se cambi mondo.
final class Stagehand {
    private(set) var current: Actor?
    func actor(_ w: World, _ s: SState?, _ seed: String, change: Change? = nil, t: Double, look: Bool = true) -> Actor {
        let a: Actor
        if let c = current, c.world == w { a = c } else {
            a = Actor(w, state: s, seed: seed)
            if current != nil { a.enter(s, t) }   // hai cambiato mondo: entra in scena con il suo gesto
            current = a
        }
        a.sync(s, change: change, t: t)
        a.advance(to: t, look: look ? Gaze.look : nil)
        return a
    }
}

/// La stessa figura, piccola, nelle righe del pannello.
struct Mini: View {
    let state: SState?
    let seed: String
    let size: CGFloat
    @AppStorage(World.key) private var world: World = .opal
    @State private var hand = Stagehand()
    var body: some View {
        if world == .opal { Sphere(state: state, seed: seed).frame(width: size, height: size) }
        else if state == nil { figure(Date()) }   // dorme, ed è minuscola: ferma
        else { TimelineView(.animation(minimumInterval: 1.0 / 30)) { figure($0.date) } }
    }
    private func figure(_ d: Date) -> some View {
        let t = d.timeIntervalSinceReferenceDate
        return Figure(actor: hand.actor(world, state, seed, t: t, look: false), t: t, size: size)
    }
}

/// Di notte, accanto alla figura: uno spicchio di luna e due stelle.
struct NightMark: View {
    let k: Double, t: Double
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width * 0.12, y: size.height * 0.12), r = size.width * 0.12 * k
            let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            let bite = Path(ellipseIn: CGRect(x: c.x - r * 0.35, y: c.y - r * 1.3, width: 2 * r, height: 2 * r))
            ctx.fill(disc.subtracting(bite), with: .color(Night.tint.opacity(k)))
            for (i, s) in [(0.3, 0.02, 0.8), (0.02, 0.34, 0.65)].enumerated() {
                let a = k * (0.55 + 0.4 * sin(t * (0.9 + 0.4 * Double(i)) + Double(i) * 2))
                ctx.fill(Path(ellipseIn: CGRect(x: size.width * s.0 - s.2, y: size.height * s.1 - s.2, width: 2 * s.2, height: 2 * s.2)), with: .color(.white.opacity(a)))
            }
        }
        .frame(width: L.dot, height: L.dot)
        .allowsHitTesting(false)
    }
}

// MARK: - Verifiche

/// CS_WORLDS=cartella: fa vivere ogni mondo per qualche secondo e ne salva i fotogrammi, uno stato per riga.
@MainActor func renderWorlds(to dir: String) {
    let times = [0.06, 0.2, 0.35, 0.5, 0.7, 0.95, 1.5, 2.1, 3.4, 4.3, 8, 13]
    for w in World.allCases {
        var rows: [[AnyView]] = [], cost = 0.0, n = 0
        for s in [SState.working, .waiting, .done, .error, nil] {
            let hand = Stagehand(); var row: [AnyView] = [], t = 1000.0, i = 0
            _ = hand.actor(w, s == .working ? nil : .working, "demo", t: t)
            for _ in 0..<60 { t += 1.0 / 60; _ = hand.actor(w, s == .working ? nil : .working, "demo", t: t, look: false) }
            let t0 = t
            while i < times.count {
                t += 1.0 / 60
                let a = hand.actor(w, s, "demo", t: t, look: false)
                guard t - t0 >= times[i] else { continue }
                i += 1
                let size: CGFloat = 45
                if w == .opal {
                    let sx = a.sx.x, sy = a.sy.x, rot = a.rot.x, x = a.x.x, y = a.y.x
                    let v = Canvas { c, z in Sphere.paint(&c, size: z, t: t, state: s, soul: Soul("demo"), actor: a) }.frame(width: 26, height: 26)
                    let r = ImageRenderer(content: v); r.scale = 6
                    if let img = r.cgImage {
                        row.append(AnyView(ZStack { Circle().fill(Color(white: 0.07)); Image(decorative: img, scale: 6)
                            .scaleEffect(x: sx, y: sy, anchor: .bottom).rotationEffect(.radians(rot)).offset(x: x * 13, y: y * 13) }.frame(width: size, height: size).padding(12)))
                    }
                } else {
                    let r = ImageRenderer(content: Figure(actor: a, t: t, size: size).padding(14)); r.scale = 6
                    if let img = r.cgImage { row.append(AnyView(Image(decorative: img, scale: 6))) }
                    if w == .matter { let b = CACurrentMediaTime(); _ = Matter.shared.image(a, side: 72); cost += CACurrentMediaTime() - b; n += 1 }
                }
            }
            rows.append(row)
        }
        let sheet = VStack(spacing: 0) { ForEach(rows.indices, id: \.self) { r in HStack(spacing: 0) { ForEach(rows[r].indices, id: \.self) { rows[r][$0] } } } }
            .background(Color(white: 0.24))
        let r = ImageRenderer(content: sheet); r.scale = 2
        if let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir + "/" + w.rawValue + ".png"))
        }
        if n > 0 { print("materia: \(String(format: "%.2f", cost / Double(n) * 1000)) ms per fotogramma") }
    }
}

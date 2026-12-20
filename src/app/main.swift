// Claude Sessions: un oggetto vivo sempre in primo piano che mostra lo stato
// delle sessioni di Claude Code. Al passaggio del mouse si apre la lista.
import AppKit
import SwiftUI
import ServiceManagement

// MARK: - Modello

enum SState: String {
    case working, waiting, done, error

    var rank: Int {
        switch self { case .waiting: 0; case .error: 1; case .working: 2; case .done: 3 }
    }
    var label: String {
        switch self {
        case .waiting: "Ti aspetta"
        case .error: "Errore"
        case .working: "Al lavoro"
        case .done: "Finita"
        }
    }
    /// Palette della sfera: luce principale, fondo profondo, riflesso.
    var palette: (light: Color, deep: Color, glint: Color) {
        switch self {
        case .working: (Color(red: 0.42, green: 0.58, blue: 1.00), Color(red: 0.16, green: 0.14, blue: 0.52), Color(red: 0.92, green: 0.52, blue: 1.00))
        case .waiting: (Color(red: 1.00, green: 0.74, blue: 0.28), Color(red: 0.78, green: 0.26, blue: 0.08), Color(red: 1.00, green: 0.50, blue: 0.58))
        case .done:    (Color(red: 0.40, green: 0.93, blue: 0.70), Color(red: 0.04, green: 0.34, blue: 0.36), Color(red: 0.88, green: 0.97, blue: 0.62))
        case .error:   (Color(red: 1.00, green: 0.28, blue: 0.38), Color(red: 0.42, green: 0.04, blue: 0.14), Color(red: 0.98, green: 0.36, blue: 0.84))
        }
    }
    var accent: Color { palette.light }
    /// Velocità del gradiente dentro la sfera (la sfera non si sposta mai).
    var speed: Double {
        switch self { case .working: 1.1; case .waiting: 0.45; case .done: 0.12; case .error: 0.6 }
    }
}

struct Session: Identifiable, Equatable {
    let id: String
    var state: SState
    var title: String
    var project: String?
    var since: Date
    var detail: String?
    var entry: String
    var term: String?
    var file: URL
}

final class Store: ObservableObject {
    @Published var sessions: [Session] = []
    @Published var readyAt: Date?          // ultima volta che una task è diventata pronta
    let dir: URL
    private var titleCache: [String: (Date, String?)] = [:]
    private var metaCache: [String: (Date, [String: Any])] = [:]
    private var metaPaths: [String: URL] = [:]
    private let appSessionsRoot = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Claude/claude-code-sessions")
    private var source: DispatchSourceFileSystemObject?
    private var timer: Timer?

    init() {
        let env = ProcessInfo.processInfo.environment
        dir = URL(fileURLWithPath: env["CS_STATUS_DIR"] ?? (NSHomeDirectory() + "/.claude/session-status"), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
        watch()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.load() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func watch() {
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in self?.load() }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    func load() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let now = Date()
        frontHostToken = nil
        var out: [Session] = []
        for f in files where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let st = SState(rawValue: o["state"] as? String ?? "") else { continue }
            let updated = Date(timeIntervalSince1970: o["updated"] as? Double ?? 0)
            // Pulizia: sessioni dimenticate aperte da molte ore.
            let maxAge: TimeInterval = (st == .working || st == .waiting) ? 6 * 3600 : 12 * 3600
            if now.timeIntervalSince(updated) > maxAge { try? fm.removeItem(at: f); continue }

            // Sessioni dell'app Claude: titolo, archiviazione e "l'hai aperta?" vengono dall'app.
            let meta = (o["host"] as? String).flatMap { self.meta(for: $0) }
            if meta?["isArchived"] as? Bool == true { try? fm.removeItem(at: f); continue }
            let stateSince = o["stateSince"] as? Double ?? (o["updated"] as? Double ?? 0)
            if st == .done || st == .error, let meta, let host = o["host"] as? String,
               seen(meta, host: host, since: stateSince) {
                try? fm.removeItem(at: f); continue
            }
            // Fermata col tasto stop: Claude Code non manda "Stop", ma l'app segna la fine del turno.
            // L'hai fermata tu, quindi l'hai vista: la tolgo.
            if st == .working || st == .waiting, let meta,
               let edge = meta["lastTurnEdgeAt"] as? Double {
                let edgeS = edge / 1000
                let userS = (meta["latestUserFrameAt"] as? Double ?? 0) / 1000
                if edgeS > max(userS, stateSince) + 1, now.timeIntervalSince1970 - edgeS > 5 {
                    try? fm.removeItem(at: f); continue
                }
            }

            let id = o["id"] as? String ?? f.deletingPathExtension().lastPathComponent
            let cwd = o["cwd"] as? String
            var project: String? = cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
            if let p = project, p.hasPrefix("scratch-") || p == NSUserName() { project = nil }
            let title = (meta?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? transcriptTitle(o["transcript"] as? String)
                ?? (o["prompt"] as? String)
                ?? project ?? "Sessione"
            out.append(Session(
                id: id, state: st, title: title, project: project,
                since: Date(timeIntervalSince1970: stateSince),
                detail: o["detail"] as? String, entry: o["entry"] as? String ?? "cli",
                term: o["term"] as? String, file: f))
        }
        out.sort { a, b in
            a.state.rank != b.state.rank ? a.state.rank < b.state.rank : a.since > b.since
        }
        let before = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.state) })
        let justDone = out.contains { s in
            s.state == .done && (before[s.id].map { $0 != .done }
                ?? (!sessions.isEmpty && now.timeIntervalSince(s.since) < 8))
        }
        if justDone { readyAt = now }
        if out != sessions { sessions = out }
    }

    /// Metadati che l'app Claude tiene per ogni sessione (titolo, lastFocusedAt, isArchived).
    private func meta(for host: String) -> [String: Any]? {
        let fm = FileManager.default
        var url = metaPaths[host]
        if url == nil || !fm.fileExists(atPath: url!.path) {
            url = nil
            for a in (try? fm.contentsOfDirectory(at: appSessionsRoot, includingPropertiesForKeys: nil)) ?? [] {
                for o in (try? fm.contentsOfDirectory(at: a, includingPropertiesForKeys: nil)) ?? [] {
                    let u = o.appendingPathComponent(host + ".json")
                    if fm.fileExists(atPath: u.path) { url = u }
                }
            }
            guard let found = url else { return nil }
            metaPaths[host] = found
        }
        guard let u = url else { return nil }
        let mtime = (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? .distantPast
        if let c = metaCache[host], c.0 == mtime { return c.1 }
        guard let d = try? Data(contentsOf: u),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return metaCache[host]?.1 }
        metaCache[host] = (mtime, o)
        return o
    }

    /// L'hai già vista? Sì se l'hai aperta nell'app dopo che ha finito, oppure se
    /// Claude è in primo piano e questa sessione è nella finestra che hai davanti.
    private func seen(_ meta: [String: Any], host: String, since: Double) -> Bool {
        let focused = (meta["lastFocusedAt"] as? Double ?? 0) / 1000
        if focused > since + 0.5 { return true }
        if frontHostToken == nil { frontHostToken = .some(frontHost()) }
        return frontHostToken! == host
    }
    /// Calcolato una volta per ogni giro di load().
    private var frontHostToken: String??

    /// La sessione nella finestra di Claude in primo piano. Le finestre staccate (popout)
    /// si riconoscono dalla posizione salvata dall'app; la finestra principale mostra
    /// l'ultima sessione selezionata (lastFocusedAt più recente tra quelle non staccate).
    private func frontHost() -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == "com.anthropic.claudefordesktop" else { return nil }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        guard let front = list.first(where: {
            ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier
                && ($0[kCGWindowLayer as String] as? Int) == 0
                && (($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0) > 200
        }), let b = front[kCGWindowBounds as String] as? [String: Any] else { return nil }
        let fx = b["X"] as? Double ?? 0, fy = b["Y"] as? Double ?? 0
        let fw = b["Width"] as? Double ?? 0, fh = b["Height"] as? Double ?? 0

        var popouts: Set<String> = []
        let pURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Claude/session-popouts.json")
        if let d = try? Data(contentsOf: pURL),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
           let wins = o["windows"] as? [[String: Any]] {
            for w in wins {
                guard let key = w["key"] as? String else { continue }
                popouts.insert(key)
                if let r = (w["frame"] as? [String: Any])?["bounds"] as? [String: Any],
                   abs((r["x"] as? Double ?? -1e9) - fx) < 3, abs((r["y"] as? Double ?? -1e9) - fy) < 3,
                   abs((r["width"] as? Double ?? 0) - fw) < 3, abs((r["height"] as? Double ?? 0) - fh) < 3 {
                    return key
                }
            }
        }
        // Finestra principale.
        let fm = FileManager.default
        var files: [(Date, URL)] = []
        for a in (try? fm.contentsOfDirectory(at: appSessionsRoot, includingPropertiesForKeys: nil)) ?? [] {
            for o in (try? fm.contentsOfDirectory(at: a, includingPropertiesForKeys: nil)) ?? [] {
                for u in (try? fm.contentsOfDirectory(at: o, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                where u.pathExtension == "json" && u.lastPathComponent.hasPrefix("local_")
                    && !popouts.contains(u.deletingPathExtension().lastPathComponent) {
                    let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    files.append((m, u))
                }
            }
        }
        var best = (0.0, nil as String?)
        for (_, u) in files.sorted(by: { $0.0 > $1.0 }).prefix(12) {
            if let d = try? Data(contentsOf: u),
               let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                let f = o["lastFocusedAt"] as? Double ?? 0
                if f > best.0 { best = (f, u.deletingPathExtension().lastPathComponent) }
            }
        }
        return best.1
    }

    /// Il titolo che l'app Claude dà alla sessione vive nel transcript (riga "custom-title").
    private func transcriptTitle(_ path: String?) -> String? {
        guard let path else { return nil }
        let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast
        if let c = titleCache[path], c.0 == mtime { return c.1 }
        var found: String?
        if let h = FileHandle(forReadingAtPath: path) {
            let size = (try? h.seekToEnd()) ?? 0
            let chunk: UInt64 = 512 * 1024
            try? h.seek(toOffset: size > chunk ? size - chunk : 0)
            if let data = try? h.readToEnd(), let text = String(data: data, encoding: .utf8) {
                for line in text.split(separator: "\n").reversed() where line.contains("\"custom-title\"") {
                    if let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                       let t = o["customTitle"] as? String, !t.isEmpty { found = t; break }
                }
            }
            try? h.close()
        }
        titleCache[path] = (mtime, found)
        return found
    }

    func dismiss(_ s: Session) {
        try? FileManager.default.removeItem(at: s.file)
        load()
    }
}

final class UIState: ObservableObject {
    @Published var expanded = false
    @Published var leading = false
    @Published var top = true
    @Published var summoned = false   // aperta a mano: visibile anche senza sessioni
}

// MARK: - Misure

enum L {
    static let margin: CGFloat = 16          // spazio nella finestra per l'ombra
    static let dot: CGFloat = 45             // il pallino chiuso
    static let core: CGFloat = 24            // la sfera ferma al centro
    static let panelW: CGFloat = 272
    static let pad: CGFloat = 7
    static var headerH: CGFloat { dot + 2 * pad }
    static let maxRows = 10
    static func rowH(_ s: Session) -> CGFloat { s.detail == nil ? 36 : 48 }
    static func panelH(_ ss: [Session]) -> CGFloat {
        headerH + ss.prefix(maxRows).reduce(0) { $0 + rowH($1) } + 6
    }
    static var windowSize: CGSize {
        CGSize(width: panelW + 2 * margin, height: headerH + CGFloat(maxRows) * 48 + 6 + 2 * margin)
    }
}

// MARK: - Sfera: bordo netto, colore che vive dentro, posizione ferma

/// Il carattere di ogni sessione: ricavato dal suo id, sempre lo stesso.
struct Soul {
    let hue: Double        // spostamento di tinta dentro la famiglia dello stato (gradi)
    let phase: Double      // da dove parte il movimento
    let spin: Double       // verso e velocità della corrente interna
    let lobes: Int         // quante correnti di luce
    let tilt: Double       // inclinazione del riflesso
    init(_ id: String) {
        var h: UInt64 = 1469598103934665603
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        func f(_ k: UInt64) -> Double { Double((h >> k) & 0xFFFF) / 65535 }
        hue = (f(0) - 0.5) * 44
        phase = f(16) * 6.283
        spin = (f(32) > 0.5 ? 1 : -1) * (0.8 + 0.5 * f(40))
        lobes = 2 + Int(f(48) * 2.99)
        tilt = (f(24) - 0.5) * 0.9
    }
}

struct Sphere: View {
    var state: SState
    var seed: String = ""
    var at: Double? = nil     // solo per le anteprime: istante fisso
    var body: some View {
        let soul = Soul(seed)
        TimelineView(.animation) { tl in
            let t = (at ?? tl.date.timeIntervalSinceReferenceDate) + soul.phase * 3
            Canvas { ctx, size in
                let p = state.palette
                var r = min(size.width, size.height) / 2
                if state == .waiting { r *= 0.88 + 0.12 * pow(sin(t * 2.4), 2) }   // respira, non si sposta
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                ctx.clip(to: disc)
                ctx.fill(disc, with: .color(p.deep))

                var la = 1.0   // intensità della luce
                switch state {
                case .error:
                    let k = floor(t * 9); let s = sin(k * 12.9898) * 43758.5453
                    la = (s - floor(s)) > 0.2 ? 1 : 0.3
                case .waiting: la = 0.75 + 0.25 * sin(t * 2.4 - 0.6)
                case .done: la = 0.85 + 0.15 * sin(t * 0.8)
                case .working: la = 0.9 + 0.1 * sin(t * 5.2)
                }
                func glow(_ at: CGPoint, _ rad: CGFloat, _ col: Color) {
                    ctx.fill(disc, with: .radialGradient(Gradient(colors: [col, col.opacity(0)]),
                                                         center: at, startRadius: 0, endRadius: rad))
                }
                func orbit(_ a: Double, _ d: CGFloat) -> CGPoint {
                    CGPoint(x: c.x + CGFloat(cos(a)) * r * d, y: c.y + CGFloat(sin(a)) * r * d)
                }

                ctx.drawLayer { g in
                    g.blendMode = .screen
                    let ctx2 = g
                    func glow2(_ at: CGPoint, _ rad: CGFloat, _ col: Color) {
                        ctx2.fill(disc, with: .radialGradient(Gradient(colors: [col, col.opacity(0)]),
                                                              center: at, startRadius: 0, endRadius: rad))
                    }
                    switch state {
                    case .working:
                        // Corrente che gira: una fascia di luce ruota come un pianeta,
                        // e le correnti (2-4, diverse per ogni sessione) orbitano a velocità diverse.
                        let rot = t * 2.6 * soul.spin
                        for j in 0..<4 {   // cometa: luce che corre lungo il bordo con la scia
                            let k = CGFloat(j)
                            glow2(orbit(rot - soul.spin * Double(j) * 0.38, 0.6), r * (0.62 - 0.08 * k),
                                  (j == 0 ? Color.white : p.light).opacity(la * (0.75 - 0.15 * Double(j))))
                        }
                        for i in 0..<soul.lobes {
                            let k = Double(i)
                            let a = t * soul.spin * (1.6 + 0.7 * k) + k * 2.1
                            let d = 0.35 + 0.25 * sin(t * (1.1 + 0.3 * k) + k)
                            glow2(orbit(a, d), r * (0.75 - 0.08 * k), (i % 2 == 0 ? p.light : p.glint).opacity(0.7 * la))
                        }
                    case .waiting:
                        // Luce che sale e scende, come un respiro trattenuto.
                        let y = c.y + r * 0.45 * CGFloat(sin(t * 2.4 + .pi))
                        glow2(CGPoint(x: c.x + r * 0.15 * CGFloat(sin(t * 0.9)), y: y), r * 1.15, p.light.opacity(la))
                        glow2(orbit(t * 0.7 * soul.spin, 0.5), r * 0.8, p.glint.opacity(0.8 * la))
                    case .done:
                        // Calma: due luci che si scambiano lentamente.
                        glow2(orbit(t * 0.35 * soul.spin, 0.4), r * 1.2, p.light.opacity(la))
                        glow2(orbit(t * 0.35 * soul.spin + .pi, 0.5), r * 0.8, p.glint.opacity(0.75 * la))
                    case .error:
                        let j = CGFloat(sin(t * 31) * 0.06)
                        glow2(CGPoint(x: c.x + r * (0.2 + j), y: c.y - r * 0.1), r * 1.2, p.light.opacity(la))
                        glow2(orbit(t * 1.4 * soul.spin, 0.5), r * 0.8, p.glint.opacity(0.85 * la))
                    }
                }
                // Volume: riflesso netto in alto, ombra sul bordo.
                glow(CGPoint(x: c.x - r * (0.36 + soul.tilt * 0.2), y: c.y - r * 0.44), r * 0.7, .white.opacity(0.32))
                ctx.fill(disc, with: .radialGradient(Gradient(colors: [.clear, .black.opacity(0.32)]),
                                                     center: c, startRadius: r * 0.55, endRadius: r))
            }
        }
        .hueRotation(.degrees(soul.hue))
        .allowsHitTesting(false)
    }
}

/// Il pallino chiuso: cerchio scuro con contorno, sfera ferma al centro.
/// - al lavoro: una scia di luce gira sul contorno
/// - ti aspetta / errore: il contorno pulsa nel colore dello stato
/// - appena una task è pronta: la sfera fa un piccolo salto e partono due onde verdi
/// - se c'è qualcosa di pronto mentre altro lavora: un puntino verde sul bordo
struct Dot: View {
    var state: SState?
    var seed: String = ""
    var readyAt: Date? = nil
    var hasReady = false

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let e = readyAt.map { tl.date.timeIntervalSince($0) } ?? 99
            let pop = e < 0.5 ? 1 + 0.32 * sin(.pi * e / 0.5) : 1
            let green = SState.done.accent
            ZStack {
                Circle().fill(Color(red: 0.07, green: 0.07, blue: 0.08))
                if let state {
                    Sphere(state: state, seed: seed)
                        .frame(width: L.core, height: L.core)
                        .scaleEffect(pop)
                }
                ring(t: t, e: e)
                if e < 0.9 {
                    Circle().strokeBorder(green.opacity(1 - e / 0.9), lineWidth: 2)
                }
                if hasReady && state != .done {
                    Circle()
                        .fill(green)
                        .overlay(Circle().strokeBorder(Color(red: 0.07, green: 0.07, blue: 0.08), lineWidth: 1.5))
                        .frame(width: 12, height: 12)
                        .offset(x: L.dot * 0.35, y: -L.dot * 0.35)
                }
            }
        }
        .frame(width: L.dot, height: L.dot)
        .allowsHitTesting(false)
    }

    @ViewBuilder private func ring(t: Double, e: Double) -> some View {
        switch state {
        case .waiting?, .error?:
            let k = (sin(t * 2.6) + 1) / 2
            Circle().strokeBorder(state!.accent.opacity(0.45 + 0.45 * k), lineWidth: 1.6)
        case .working?:
            ZStack {
                Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1.2)
                Circle()
                    .inset(by: 1)
                    .trim(from: 0, to: 0.32)
                    .stroke(AngularGradient(colors: [SState.working.accent.opacity(0), SState.working.accent, .white],
                                            center: .center, startAngle: .degrees(0), endAngle: .degrees(115)),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(t * 320))
            }
        default:
            Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1.2)
        }
    }
}

/// Due onde che escono dal pallino quando una task è pronta (fuori dal ritaglio del pannello).
struct ReadyRipple: View {
    var readyAt: Date?
    var body: some View {
        TimelineView(.animation) { tl in
            let e = readyAt.map { tl.date.timeIntervalSince($0) } ?? 99
            ZStack {
                ForEach(0..<2) { i in
                    let p = min(max((e - Double(i) * 0.3) / 0.9, 0), 1)
                    if p > 0 && p < 1 {
                        Circle()
                            .stroke(SState.done.accent.opacity(0.8 * (1 - p)), lineWidth: 1.5)
                            .scaleEffect(1 + 0.85 * p)
                    }
                }
            }
        }
        .frame(width: L.dot, height: L.dot)
        .allowsHitTesting(false)
    }
}

// MARK: - Trascinamento (resta chiuso mentre lo sposti)

final class DragNSView: NSView {
    var onStart: (() -> Void)?
    var onEnd: (() -> Void)?
    private var startMouse: NSPoint?
    private var startOrigin: NSPoint?
    private var moved = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startOrigin = window?.frame.origin
        moved = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let s = startMouse, let o = startOrigin, let w = window else { return }
        let m = NSEvent.mouseLocation
        let dx = m.x - s.x, dy = m.y - s.y
        if !moved {
            guard hypot(dx, dy) > 3 else { return }
            moved = true
            onStart?()
        }
        w.setFrameOrigin(NSPoint(x: o.x + dx, y: o.y + dy))
    }
    override func mouseUp(with event: NSEvent) {
        if moved { onEnd?() }
        startMouse = nil
        moved = false
    }
}

struct DragHandle: NSViewRepresentable {
    var onStart: () -> Void
    var onEnd: () -> Void
    func makeNSView(context: Context) -> DragNSView { let v = DragNSView(); update(v); return v }
    func updateNSView(_ v: DragNSView, context: Context) { update(v) }
    private func update(_ v: DragNSView) { v.onStart = onStart; v.onEnd = onEnd }
}

// MARK: - Viste

struct Row: View {
    let s: Session
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Sphere(state: s.state, seed: s.id).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                if let d = s.detail {
                    Text(d)
                        .font(.system(size: 10.5))
                        .foregroundStyle(s.state.accent)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if hover && (s.state == .done || s.state == .error) {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Togli dalla lista")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: L.rowH(s))
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(hover ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: onOpen)
    }
}

struct OverlayView: View {
    @ObservedObject var store: Store
    @ObservedObject var ui: UIState
    var onOpen: (Session) -> Void
    var onDragStart: () -> Void
    var onDragEnd: () -> Void
    var onResetPosition: () -> Void

    var body: some View {
        let ss = store.sessions
        let hidden = ss.isEmpty && !ui.summoned
        let hA: HorizontalAlignment = ui.leading ? .leading : .trailing
        let align = Alignment(horizontal: hA, vertical: ui.top ? .top : .bottom)
        let w = ui.expanded ? L.panelW : L.dot
        let h = ui.expanded ? L.panelH(ss) : L.dot
        let corner: CGFloat = ui.expanded ? 20 : L.dot / 2
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)

        ZStack(alignment: align) {
            Color.clear
            ZStack(alignment: align) {
                shape.fill(Color(red: 0.07, green: 0.07, blue: 0.08))
                VStack(alignment: hA, spacing: 0) {
                    if ui.top { header; rows } else { rows; header }
                }
            }
            .frame(width: w, height: h, alignment: align)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(ui.expanded ? 0.16 : 0), lineWidth: 1))
            .overlay(alignment: align) {
                ReadyRipple(readyAt: store.readyAt).padding(ui.expanded ? L.pad : 0)
            }
            .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
            .padding(L.margin)
            .opacity(hidden ? 0 : 1)
            .scaleEffect(hidden ? 0.5 : 1, anchor: UnitPoint(x: ui.leading ? 0 : 1, y: ui.top ? 0 : 1))
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.9), value: ui.expanded)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: ss)
        .animation(.easeOut(duration: 0.2), value: hidden)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        let pad = ui.expanded ? L.pad : 0
        return HStack(spacing: 8) {
            if !ui.leading { Spacer(minLength: 0) }
            if ui.leading { Dot(state: store.sessions.first?.state, seed: store.sessions.first?.id ?? "", readyAt: store.readyAt, hasReady: store.sessions.contains { $0.state == .done }) }
            if ui.expanded {
                summaryView
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .transition(.opacity.animation(.easeOut(duration: 0.12)))
            }
            if !ui.leading { Dot(state: store.sessions.first?.state, seed: store.sessions.first?.id ?? "", readyAt: store.readyAt, hasReady: store.sessions.contains { $0.state == .done }) }
            if ui.leading { Spacer(minLength: 0) }
        }
        .padding(pad)
        .frame(height: L.dot + 2 * pad)
        .background { if !snapshotMode { DragHandle(onStart: onDragStart, onEnd: onDragEnd) } }
        .contextMenu {
            Button("Riporta in alto a destra", action: onResetPosition)
            Toggle("Apri all'avvio del Mac", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { on in try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }))
            Toggle("Collegata a Claude Code", isOn: Binding(
                get: { HookSetup.isInstalled() },
                set: { on in
                    // fuori dal menu, così la finestra di conferma non si blocca
                    DispatchQueue.main.async { on ? HookSetup.connectInteractively() : HookSetup.disconnectInteractively() }
                }))
            Divider()
            Button("Esci") { NSApp.terminate(nil) }
        }
    }

    @ViewBuilder private var rows: some View {
        if ui.expanded {
            VStack(spacing: 0) {
                ForEach(Array(store.sessions.prefix(L.maxRows))) { s in
                    Row(s: s, onOpen: { onOpen(s) }, onDismiss: { store.dismiss(s) })
                }
            }
            .padding(.horizontal, 5)
            .padding(ui.top ? .bottom : .top, 6)
            .frame(width: L.panelW)
            .transition(.opacity.animation(.easeOut(duration: 0.14)))
        }
    }

    private var summaryView: Text {
        let all = store.sessions
        let n = all.count
        if n == 0 { return Text("Nessuna sessione attiva").foregroundColor(.white.opacity(0.45)) }
        let total = Text(n == 1 ? "1 sessione" : "\(n) sessioni").foregroundColor(.white.opacity(0.45))
        guard let lead = all.first?.state, lead == .waiting || lead == .error else { return total }
        let c = all.filter { $0.state == lead }.count
        let word = lead == .waiting ? (c == 1 ? "ti aspetta" : "ti aspettano") : (c == 1 ? "errore" : "errori")
        return Text("\(c) \(word)").foregroundColor(lead.accent) + Text("  ·  ").foregroundColor(.white.opacity(0.25)) + total
    }
}

// MARK: - Collegamento a Claude Code

/// L'app porta con sé il ricevitore degli hook (Contents/MacOS/cs-hook): al primo avvio,
/// col tuo permesso, lo copia in ~/.claude/bin e aggiunge i suoi hook in ~/.claude/settings.json.
/// Prima di scrivere fa sempre un backup e non tocca gli altri hook.
enum HookSetup {
    static let claudeDir = URL(fileURLWithPath: NSHomeDirectory() + "/.claude", isDirectory: true)
    static let settingsURL = claudeDir.appendingPathComponent("settings.json")
    static let hookDest = claudeDir.appendingPathComponent("bin/cs-hook")
    static var bundledHook: URL? { Bundle.main.url(forAuxiliaryExecutable: "cs-hook") }
    static let tag = "cs-hook"
    static let declinedKey = "hookSetupDeclined"
    static let events: [(String, String?)] = [
        ("UserPromptSubmit", nil),
        ("PreToolUse", "AskUserQuestion|ExitPlanMode"),
        ("PermissionRequest", "*"),
        ("Notification", nil),
        ("PostToolUse", "*"),
        ("PostToolUseFailure", "*"),
        ("Stop", nil),
        ("StopFailure", nil),
        ("SessionEnd", nil),
    ]

    struct SetupError: LocalizedError {
        let errorDescription: String?
        init(_ m: String) { errorDescription = m }
    }

    static var claudeCodeFound: Bool { FileManager.default.fileExists(atPath: claudeDir.path) }

    static func readSettings() throws -> [String: Any] {
        guard let data = try? Data(contentsOf: settingsURL), !data.isEmpty else { return [:] }
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SetupError("Non riesco a leggere ~/.claude/settings.json (non è un JSON valido). Non l'ho toccato.")
        }
        return o
    }

    private static func isOurs(_ group: Any) -> Bool {
        ((group as? [String: Any])?["hooks"] as? [[String: Any]] ?? [])
            .contains { ($0["command"] as? String ?? "").contains(tag) }
    }

    static func isInstalled() -> Bool {
        guard FileManager.default.isExecutableFile(atPath: hookDest.path),
              let hooks = (try? readSettings())?["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { ($0 as? [Any] ?? []).contains(where: isOurs) }
    }

    /// Copia (o aggiorna) il ricevitore degli hook in ~/.claude/bin.
    static func copyHook() throws {
        guard let src = bundledHook else { throw SetupError("Nell'app manca il ricevitore degli hook (cs-hook).") }
        let fm = FileManager.default
        if let a = try? Data(contentsOf: src), let b = try? Data(contentsOf: hookDest), a == b { return }
        try fm.createDirectory(at: hookDest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = hookDest.appendingPathExtension("new")
        try? fm.removeItem(at: tmp)
        try fm.copyItem(at: src, to: tmp)
        // Il file viene da un'app che hai già aperto tu: niente avviso di "scaricato da internet".
        removexattr(tmp.path, "com.apple.quarantine", 0)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
        _ = try fm.replaceItemAt(hookDest, withItemAt: tmp)
    }

    private static func writeSettings(_ change: (inout [String: Any]) -> Void) throws {
        var cfg = try readSettings()
        let fm = FileManager.default
        if fm.fileExists(atPath: settingsURL.path) {
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
            let bak = claudeDir.appendingPathComponent("settings.json.bak-" + f.string(from: Date()))
            if !fm.fileExists(atPath: bak.path) { try fm.copyItem(at: settingsURL, to: bak) }
        }
        var hooks = cfg["hooks"] as? [String: Any] ?? [:]
        // Togli sempre le nostre voci, così rifarlo non duplica nulla.
        for (ev, groups) in hooks {
            let kept = (groups as? [Any] ?? []).filter { !isOurs($0) }
            hooks[ev] = kept.isEmpty ? nil : kept
        }
        cfg["hooks"] = hooks
        change(&cfg)
        if (cfg["hooks"] as? [String: Any])?.isEmpty ?? true { cfg["hooks"] = nil }
        var data = try JSONSerialization.data(withJSONObject: cfg, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: settingsURL, options: .atomic)
    }

    static func install() throws {
        guard claudeCodeFound else {
            throw SetupError("Non trovo Claude Code su questo Mac (manca la cartella ~/.claude). Installalo e aprilo almeno una volta, poi riprova.")
        }
        try copyHook()
        let p = hookDest.path
        let cmd = p.contains(" ") ? "\"\(p)\"" : p
        try writeSettings { cfg in
            var hooks = cfg["hooks"] as? [String: Any] ?? [:]
            for (ev, matcher) in events {
                var group: [String: Any] = ["hooks": [["type": "command", "command": cmd, "timeout": 5]]]
                if let m = matcher { group["matcher"] = m }
                hooks[ev] = (hooks[ev] as? [Any] ?? []) + [group]
            }
            cfg["hooks"] = hooks
        }
        UserDefaults.standard.removeObject(forKey: declinedKey)
    }

    static func remove() throws {
        try writeSettings { _ in }
        try? FileManager.default.removeItem(at: hookDest)
        UserDefaults.standard.set(true, forKey: declinedKey)
    }

    private static func alert(_ title: String, _ text: String, buttons: [String] = ["OK"]) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        if let icon = NSApp.applicationIconImage { a.icon = icon }
        buttons.forEach { a.addButton(withTitle: $0) }
        return a.runModal()
    }

    static func connectInteractively() {
        do {
            try install()
            _ = alert("Fatto, Claude Sessions è collegata",
                      "Le sessioni di Claude Code che apri da adesso compariranno nella sfera.")
        } catch {
            _ = alert("Collegamento non riuscito", error.localizedDescription)
        }
    }

    static func disconnectInteractively() {
        do { try remove() } catch { _ = alert("Scollegamento non riuscito", error.localizedDescription) }
    }

    /// All'avvio: se è già collegata aggiorna il ricevitore, altrimenti chiede (una volta).
    static func checkOnLaunch() {
        if isInstalled() { try? copyHook(); return }
        if UserDefaults.standard.bool(forKey: declinedKey) { return }
        let r = alert("Collegare Claude Sessions a Claude Code?",
                      "Per mostrarti lo stato delle sessioni, Claude Sessions aggiunge un piccolo programma in ~/.claude/bin e alcuni hook in ~/.claude/settings.json (prima ne fa una copia di backup). Gli altri tuoi hook restano come sono.\n\nPuoi scollegarla quando vuoi dal menu della sfera (clic destro).",
                      buttons: ["Collega", "Non ora"])
        if r == .alertFirstButtonReturn { connectInteractively() }
        else { UserDefaults.standard.set(true, forKey: declinedKey) }
    }
}

// MARK: - Finestra e controllo

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class Controller: NSObject {
    let store = Store()
    let ui = UIState()
    var panel: OverlayPanel!
    private var timer: Timer?
    private var enterAt: Date?
    private var leaveAt: Date?
    private var holdUntil: Date?
    private var dragging = false
    private var waitForExit = false      // dopo uno spostamento non si apre finché non esci
    private let forceExpanded = ProcessInfo.processInfo.environment["CS_FORCE_EXPANDED"] == "1"

    func start() {
        let size = L.windowSize
        panel = OverlayPanel(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true

        let view = OverlayView(store: store, ui: ui,
                               onOpen: { [weak self] s in self?.open(s) },
                               onDragStart: { [weak self] in self?.dragStarted() },
                               onDragEnd: { [weak self] in self?.dragEnded() },
                               onResetPosition: { [weak self] in self?.resetPosition() })
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host

        restorePosition()
        panel.orderFrontRegardless()
        if forceExpanded { ui.expanded = true } else { summon() }

        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Rettangolo visibile (pallino o pannello) in coordinate schermo.
    private func contentRect() -> NSRect {
        let w = ui.expanded ? L.panelW : L.dot
        let h = ui.expanded ? L.panelH(store.sessions) : L.dot
        let f = panel.frame
        let x = ui.leading ? f.minX + L.margin : f.maxX - L.margin - w
        let y = ui.top ? f.maxY - L.margin - h : f.minY + L.margin
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private func tick() {
        if forceExpanded || dragging { panel.ignoresMouseEvents = false; return }
        let now = Date()
        if let h = holdUntil {
            if now < h { panel.ignoresMouseEvents = false; return }
            holdUntil = nil; leaveAt = now; ui.summoned = false
        }
        let empty = store.sessions.isEmpty
        let inside = !empty && contentRect().insetBy(dx: -3, dy: -3).contains(NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !inside
        if inside {
            leaveAt = nil
            if !ui.expanded && !waitForExit && NSEvent.pressedMouseButtons == 0 {
                if enterAt == nil { enterAt = now }
                if now.timeIntervalSince(enterAt!) > 0.06 { ui.expanded = true }
            }
        } else {
            enterAt = nil
            waitForExit = false
            if ui.expanded {
                if leaveAt == nil { leaveAt = now }
                if now.timeIntervalSince(leaveAt!) > 0.25 || empty { ui.expanded = false; leaveAt = nil }
            }
        }
    }

    private func dragStarted() {
        dragging = true
        holdUntil = nil
        ui.summoned = false
        ui.expanded = false
    }

    private func dragEnded() {
        dragging = false
        waitForExit = true
        enterAt = nil
        snapAfterDrag()
    }

    private func open(_ s: Session) {
        let ws = NSWorkspace.shared
        var bundle = "com.anthropic.claudefordesktop"
        if s.entry != "claude-desktop" {
            switch s.term ?? "" {
            case "Apple_Terminal": bundle = "com.apple.Terminal"
            case "iTerm.app": bundle = "com.googlecode.iterm2"
            case "ghostty": bundle = "com.mitchellh.ghostty"
            case "vscode": bundle = "com.microsoft.VSCode"
            case "WarpTerminal": bundle = "dev.warp.Warp-Stable"
            case "cursor": bundle = "com.todesktop.230313mzl4w4u92"
            default: break
            }
        }
        if let url = ws.urlForApplication(withBundleIdentifier: bundle) {
            ws.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        if s.state == .done { store.dismiss(s) }   // "finita" resta finché non la apri
        ui.expanded = false
        waitForExit = true
    }

    /// Aprendo l'app (doppio clic, Spotlight) il pallino viene sullo schermo dove hai il mouse
    /// e mostra la lista per qualche secondo.
    func summon() {
        resetPosition()
        ui.summoned = true
        ui.expanded = true
        holdUntil = Date().addingTimeInterval(3)
        panel.orderFrontRegardless()
    }

    // Posizione: salvo l'angolo "ancorato" del pallino, così l'apertura parte sempre da lì.
    private func place(corner c: NSPoint) {
        let s = L.windowSize
        let x = ui.leading ? c.x - L.margin : c.x + L.margin - s.width
        let y = ui.top ? c.y + L.margin - s.height : c.y - L.margin
        panel.setFrame(NSRect(x: x, y: y, width: s.width, height: s.height), display: true)
    }

    private func save(corner c: NSPoint) {
        let d = UserDefaults.standard
        d.set([c.x, c.y], forKey: "corner")
        d.set(ui.leading, forKey: "leading")
        d.set(ui.top, forKey: "top")
    }

    private func restorePosition() {
        let d = UserDefaults.standard
        if let c = d.array(forKey: "corner") as? [Double], c.count == 2 {
            ui.leading = d.bool(forKey: "leading")
            ui.top = d.object(forKey: "top") as? Bool ?? true
            let p = NSPoint(x: c[0], y: c[1])
            if NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -20, dy: -20).contains(p) }) {
                place(corner: p); return
            }
        }
        resetPosition()
    }

    private func resetPosition() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let vf = screen?.visibleFrame else { return }
        ui.leading = false
        ui.top = true
        let c = NSPoint(x: vf.maxX - 14, y: vf.maxY - 10)
        place(corner: c)
        save(corner: c)
    }

    private func snapAfterDrag() {
        let r = contentRect()   // chiuso: è il pallino
        let mid = NSPoint(x: r.midX, y: r.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(mid) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        ui.leading = mid.x < vf.midX
        ui.top = mid.y > vf.midY
        let c = NSPoint(x: ui.leading ? r.minX : r.maxX, y: ui.top ? r.maxY : r.minY)
        place(corner: c)
        save(corner: c)
    }
}

// MARK: - Avvio

let snapshotMode = ProcessInfo.processInfo.environment["CS_SNAPSHOT"] != nil

/// Solo per verifiche: disegna l'overlay su PNG senza mostrarlo.
@MainActor func renderSnapshots(to dir: String) {
    let store = Store()
    func write<V: View>(_ v: V, _ name: String) {
        let r = ImageRenderer(content: v)
        r.scale = 3
        if let img = r.nsImage, let tiff = img.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
        }
    }
    for (name, expanded, wall) in [("collapsed-dark", false, Color(white: 0.12)),
                                   ("collapsed-light", false, Color(white: 0.93)),
                                   ("expanded", true, Color(white: 0.93))] {
        let ui = UIState(); ui.expanded = expanded
        write(OverlayView(store: store, ui: ui, onOpen: { _ in }, onDragStart: {}, onDragEnd: {}, onResetPosition: {})
                .frame(width: L.windowSize.width, height: L.windowSize.height).background(wall), name)
    }
    let strip = HStack(spacing: 18) {
        ForEach([SState.working, .waiting, .done, .error], id: \.self) { st in
            VStack(spacing: 8) { Dot(state: st); Text(st.label).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)) }
        }
        VStack(spacing: 8) { Dot(state: .working, hasReady: true); Text("Lavora + pronta").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)) }
        VStack(spacing: 8) {
            ZStack { ReadyRipple(readyAt: Date().addingTimeInterval(-0.45)); Dot(state: .done, readyAt: Date().addingTimeInterval(-0.25)) }
            Text("Appena pronta").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
        }
    }.padding(20).background(Color(white: 0.2))
    write(strip, "states-dark")
    // Anime: 4 sessioni diverse per stato, e 6 istanti di una sessione al lavoro.
    let seeds = ["demo-a", "demo-b", "demo-c", "demo-d"]
    let souls = VStack(alignment: .leading, spacing: 14) {
        ForEach([SState.working, .waiting, .done, .error], id: \.self) { st in
            HStack(spacing: 14) {
                ForEach(seeds, id: \.self) { sd in Sphere(state: st, seed: sd, at: 100).frame(width: 64, height: 64) }
                Text(st.label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }
        }
        HStack(spacing: 14) {
            ForEach(0..<6) { i in Sphere(state: .working, seed: "demo-c", at: 100 + Double(i) * 0.25).frame(width: 64, height: 64) }
        }
    }.padding(20).background(Color(white: 0.07))
    write(souls, "souls")
    write(strip.background(Color(white: 0.95)).environment(\.colorScheme, .light), "states")
}

/// L'icona dell'app: la stessa sfera, su una tessera scura come le icone del Mac.
struct AppIcon: View {
    var state: SState = .working
    var seed: String = "Claude Sessions"
    var at: Double = 100
    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 186, style: .continuous)
        ZStack {
            tile.fill(LinearGradient(colors: [Color(red: 0.13, green: 0.13, blue: 0.16), Color(red: 0.035, green: 0.035, blue: 0.045)],
                                     startPoint: .top, endPoint: .bottom))
            // alone di luce attorno alla sfera
            Circle().fill(RadialGradient(colors: [state.palette.light.opacity(0.45), .clear],
                                         center: .center, startRadius: 150, endRadius: 400))
                .hueRotation(.degrees(Soul(seed).hue))
            Sphere(state: state, seed: seed, at: at).frame(width: 520, height: 520)
            tile.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 3)
        }
        .frame(width: 824, height: 824)
        .clipShape(tile)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 10)
        .frame(width: 1024, height: 1024)
    }
}

if let out = ProcessInfo.processInfo.environment["CS_ICON"] {
    // CS_ICON=percorso.png [CS_ICON_SEED=..] [CS_ICON_AT=..] [CS_ICON_STATE=..]
    let env = ProcessInfo.processInfo.environment
    MainActor.assumeIsolated {
        let r = ImageRenderer(content: AppIcon(state: SState(rawValue: env["CS_ICON_STATE"] ?? "") ?? .working,
                                               seed: env["CS_ICON_SEED"] ?? "Claude Sessions",
                                               at: Double(env["CS_ICON_AT"] ?? "") ?? 100))
        r.scale = 1
        if let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: out))
        }
    }
    exit(0)
}

if let dir = ProcessInfo.processInfo.environment["CS_SNAPSHOT"] {
    MainActor.assumeIsolated { renderSnapshots(to: dir) }
    exit(0)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller: Controller
    init(_ c: Controller) { controller = c }
    // Riaprire l'app già accesa la richiama dove sei.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.summon()
        return false
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller()
let delegate = AppDelegate(controller)
app.delegate = delegate
controller.start()
DispatchQueue.main.async { HookSetup.checkOnLaunch() }
app.run()

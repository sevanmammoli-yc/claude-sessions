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
    var host: String?          // id della sessione nell'app Claude (local_…)
    var file: URL
}

/// Una sessione che ha appena cambiato stato verso qualcosa che ti riguarda.
struct Change: Equatable {
    let id: String
    let state: SState
    let title: String
    let at: Date
}

extension SState {
    /// Quanto conta un cambio di stato: l'errore prima di tutto.
    var urgency: Int {
        switch self { case .error: 0; case .waiting: 1; case .done: 2; case .working: 3 }
    }
    var headline: String {
        switch self {
        case .done: "Finita"
        case .error: "Errore"
        case .waiting: "Ti aspetta"
        case .working: "Al lavoro"
        }
    }
    var symbol: String {
        switch self {
        case .done: "checkmark"
        case .error: "exclamationmark"
        case .waiting: "hand.raised.fill"
        case .working: "sparkle"
        }
    }
}

final class Store: ObservableObject {
    @Published var sessions: [Session] = []
    @Published var change: Change?         // ultimo cambio di stato importante
    private var loadedOnce = false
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
                term: o["term"] as? String, host: o["host"] as? String, file: f))
        }
        out.sort { a, b in
            a.state.rank != b.state.rank ? a.state.rank < b.state.rank : a.since > b.since
        }
        // Cambi di stato da segnalare: finita, errore, ti aspetta.
        var before: [String: SState] = [:]
        for s in sessions { before[s.id] = s.state }
        if loadedOnce {
            let fresh = out.filter { s in
                guard s.state != .working else { return false }
                if let prev = before[s.id] { return prev != s.state }
                return now.timeIntervalSince(s.since) < 8
            }
            if let top = fresh.min(by: { $0.state.urgency < $1.state.urgency }) {
                change = Change(id: top.id, state: top.state, title: top.title, at: now)
            }
        }
        loadedOnce = true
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
    @Published var summoned = false   // aperta a mano
    @Published var poke: Date?        // ultimo clic sulla sfera, per gioco
    @Published var boops = UserDefaults.standard.integer(forKey: "boops")   // quante volte l'hai svegliata
    @Published var quip = Int.random(in: 0..<Quips.all.count)
    /// Il colore con cui la sfera spenta si sveglia: cambia a ogni clic.
    var wake: SState { [SState.working, .done, .waiting, .error][boops % 4] }
}

/// Le frasi del pannello vuoto: una diversa ogni volta che lo apri.
enum Quips {
    static let all = [
        "Tutto tace. Sospetto.",
        "Nessuna sessione. Claude medita, o aspetta te.",
        "Zero task. Ora il collo di bottiglia sei tu.",
        "La sfera dorme. Puoi svegliarla, se vuoi.",
        "Inbox zero, versione Claude.",
        "Qui non succede niente. Ancora.",
        "Hai finito tutto? Sospetto anche questo.",
        "Pronta quando lo sei tu.",
        "Silenzio operoso. Senza operosità.",
    ]
    /// Cosa dire del giochino, in base a quante volte l'hai svegliata.
    static func boops(_ n: Int) -> String {
        switch n {
        case 0: "Clicca la sfera: si sveglia."
        case 1: "Svegliata 1 volta."
        case 2..<10: "Svegliata \(n) volte."
        case 10..<25: "Svegliata \(n) volte. Le piace."
        case 25..<50: "Svegliata \(n) volte. Adesso è sveglia davvero."
        case 50..<100: "Svegliata \(n) volte. Dovresti lavorare."
        default: "Svegliata \(n) volte. Leggenda."
        }
    }
}

// MARK: - Misure

enum L {
    static let margin: CGFloat = 28          // spazio nella finestra per ombra e onde
    static let dot: CGFloat = 45             // il pallino chiuso
    static let core: CGFloat = 26            // la sfera al centro
    static let panelW: CGFloat = 284
    static let pad: CGFloat = 7
    /// Angoli concentrici: pannello = raggio del pallino + margine; riga = pannello − margine.
    static var corner: CGFloat { dot / 2 + pad }
    static var rowCorner: CGFloat { corner - pad }
    static var headerH: CGFloat { dot + 2 * pad }
    static let maxRows = 10
    static func rowH(_ s: Session) -> CGFloat { s.detail == nil ? 46 : 56 }
    static let emptyH: CGFloat = 108
    static func panelH(_ ss: [Session]) -> CGFloat {
        ss.isEmpty ? headerH + emptyH + pad : headerH + ss.prefix(maxRows).reduce(0) { $0 + rowH($1) } + pad
    }
    static var windowSize: CGSize {
        CGSize(width: panelW + 2 * margin, height: headerH + CGFloat(maxRows) * 56 + pad + 2 * margin)
    }
}

extension SState {
    /// Lo spettro dell'anello quando lavora: blu, viola, rosa, ciano.
    static let spectrum: [Color] = [
        Color(red: 0.36, green: 0.55, blue: 1.00),
        Color(red: 0.62, green: 0.40, blue: 1.00),
        Color(red: 1.00, green: 0.48, blue: 0.86),
        Color(red: 0.36, green: 0.88, blue: 1.00),
        Color(red: 0.36, green: 0.55, blue: 1.00),
    ]
    var ringColors: [Color] {
        switch self {
        case .working: SState.spectrum
        default: [palette.light, palette.glint, palette.light, palette.deep, palette.light]
        }
    }
}

// MARK: - Sfera: una biglia di vetro con la luce che vive dentro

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
        h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33   // id simili, caratteri diversi
        func f(_ k: UInt64) -> Double { Double((h >> k) & 0xFFFF) / 65535 }
        hue = (f(0) - 0.5) * 44
        phase = f(16) * 6.283
        spin = (f(32) > 0.5 ? 1 : -1) * (0.8 + 0.5 * f(40))
        lobes = 2 + Int(f(48) * 2.99)
        tilt = (f(24) - 0.5) * 0.9
    }
}

extension SState {
    /// Opale: corpo lattiginoso, base profonda e riflessi di colore che giocano dentro.
    var opal: (milk: Color, base: Color, fire: [Color]) {
        switch self {
        case .working:
            (Color(red: 0.84, green: 0.87, blue: 1.00), Color(red: 0.30, green: 0.33, blue: 0.82),
             [Color(red: 0.42, green: 0.90, blue: 1.00), Color(red: 0.72, green: 0.55, blue: 1.00),
              Color(red: 1.00, green: 0.56, blue: 0.86), Color(red: 0.36, green: 0.56, blue: 1.00),
              Color(red: 0.52, green: 1.00, blue: 0.86)])
        case .waiting:
            (Color(red: 1.00, green: 0.92, blue: 0.78), Color(red: 0.82, green: 0.42, blue: 0.12),
             [Color(red: 1.00, green: 0.80, blue: 0.30), Color(red: 1.00, green: 0.55, blue: 0.22),
              Color(red: 1.00, green: 0.52, blue: 0.58), Color(red: 1.00, green: 0.95, blue: 0.52),
              Color(red: 0.95, green: 0.38, blue: 0.26)])
        case .done:
            (Color(red: 0.84, green: 1.00, blue: 0.94), Color(red: 0.08, green: 0.52, blue: 0.48),
             [Color(red: 0.40, green: 1.00, blue: 0.75), Color(red: 0.42, green: 0.88, blue: 1.00),
              Color(red: 0.80, green: 1.00, blue: 0.52), Color(red: 0.20, green: 0.80, blue: 0.70),
              Color(red: 0.72, green: 0.72, blue: 1.00)])
        case .error:
            (Color(red: 1.00, green: 0.84, blue: 0.87), Color(red: 0.68, green: 0.08, blue: 0.22),
             [Color(red: 1.00, green: 0.30, blue: 0.36), Color(red: 1.00, green: 0.36, blue: 0.76),
              Color(red: 1.00, green: 0.52, blue: 0.30), Color(red: 1.00, green: 0.62, blue: 0.72),
              Color(red: 0.72, green: 0.36, blue: 1.00)])
        }
    }
}

/// Il carattere di ogni stato: come si muove la luce dentro la sfera.
/// - al lavoro: il colore gira, gli strati interni più veloci di quelli esterni
/// - ti aspetta: respira, si gonfia e si accende insieme
/// - finita: deriva calma, ogni tanto un riflesso le passa sopra
/// - errore: batte come un cuore agitato, con un sussulto a ogni colpo
/// - nessuna sessione (nil): dorme, quasi ferma
/// Un clic (poke, secondi da quando l'hai cliccata) fa un mulinello e la accende.
struct Anima {
    var rot = 0.0          // rotazione del campo di colore (radianti)
    var drift = 0.3        // quanto vagano le macchie
    var scale: CGFloat = 1 // raggio
    var beat = 0.0         // 0…1: battito o respiro, accende colori e alone
    var spread: CGFloat = 1 // quanto le macchie si allontanano dal centro
    var tempo = 1.0        // velocità delle scintille
    var sweep = -9.0       // posizione del riflesso che passa (solo finita)

    init(_ s: SState?, t: Double, spin: Double, poke: Double = 99) {
        switch s {
        case nil:
            rot = t * 0.07 * spin; drift = 0.12; tempo = 0.3
        case .working?:
            rot = t * 0.95 * spin; drift = 0.55; tempo = 1.0
        case .waiting?:
            let b = pow(sin(t * 1.7), 2)
            rot = t * 0.18 * spin; drift = 0.25; tempo = 0.75
            beat = b; scale = 0.9 + 0.1 * CGFloat(b); spread = 0.78 + 0.4 * CGFloat(b)
        case .done?:
            rot = t * 0.14 * spin; drift = 0.22; tempo = 0.5
            let u = (t / 5.5).truncatingRemainder(dividingBy: 1)
            sweep = u < 0.3 ? -1.5 + 3.0 * u / 0.3 : -9
        case .error?:
            let p = (t / 1.15).truncatingRemainder(dividingBy: 1)
            let g = { (c: Double, w: Double) -> Double in exp(-pow((p - c) / w, 2)) }
            let b = min(1, g(0.04, 0.05) + 0.65 * g(0.24, 0.05))
            rot = t * 0.4 * spin + 0.35 * sin(t * 2.3) * b
            drift = 0.5; tempo = 1.25
            beat = b; scale = 0.93 + 0.07 * CGFloat(b); spread = 0.9 + 0.35 * CGFloat(b)
        }
        if poke >= 0 && poke < 3 {
            rot += 16 * poke * exp(-4 * poke) * spin      // mulinello che torna a posto
            let k = exp(-3 * poke)
            beat = max(beat, k); spread = max(spread, 1 + 0.3 * CGFloat(k)); tempo += 2 * k
        }
    }
}

extension SState {
    /// La sfera spenta: pietra di latte grigio-lilla, colori smorzati.
    static let idleOpal: (milk: Color, base: Color, fire: [Color]) =
        (Color(red: 0.80, green: 0.80, blue: 0.86), Color(red: 0.24, green: 0.24, blue: 0.31),
         [Color(red: 0.58, green: 0.60, blue: 0.74), Color(red: 0.68, green: 0.60, blue: 0.76),
          Color(red: 0.60, green: 0.70, blue: 0.76), Color(red: 0.52, green: 0.55, blue: 0.68),
          Color(red: 0.70, green: 0.70, blue: 0.80)])
}

private func hash01(_ a: Double) -> Double {
    let s = sin(a * 12.9898 + 78.233) * 43758.5453
    return s - floor(s)
}

/// La sfera è un opale: lattiginosa, traslucida, coi colori che si muovono dentro e
/// lampi di luce di forza diversa. Niente riflessi lucidi da plastica.
struct Sphere: View {
    var state: SState?        // nil: nessuna sessione, la sfera dorme
    var seed: String = ""
    var at: Double? = nil     // solo per le anteprime: istante fisso
    var poke: Date? = nil     // quando l'hai cliccata
    var wake: SState = .working   // il colore con cui si sveglia, se dorme
    var body: some View {
        let soul = Soul(seed)
        TimelineView(.animation) { tl in
            let now = at ?? tl.date.timeIntervalSinceReferenceDate
            let pk = poke.map { tl.date.timeIntervalSince($0) } ?? 99
            Canvas { ctx, size in
                Sphere.paint(&ctx, size: size, t: now + soul.phase * 3, state: state, soul: soul, poke: pk, wake: wake)
            }
        }
        .allowsHitTesting(false)
    }

    static func paint(_ ctx: inout GraphicsContext, size: CGSize, t: Double, state: SState?, soul: Soul,
                      poke: Double = 99, wake: SState = .working) {
        guard let state else {
            // Dorme. Al clic si accende per un attimo in uno dei colori degli stati.
            let an = Anima(nil, t: t, spin: soul.spin, poke: poke)
            core(&ctx, size: size, t: t, o: SState.idleOpal, an: an, sparks: 1, bonus: -0.2, soul: soul, poke: poke)
            if poke >= 0 && poke < 2.5 {
                let w = poke < 0.08 ? poke / 0.08 : exp(-1.6 * (poke - 0.08))
                ctx.drawLayer { g in
                    var l = g
                    l.opacity = w
                    core(&l, size: size, t: t, o: wake.opal, an: an, sparks: 6, bonus: 0.2, soul: soul, poke: poke)
                }
            }
            return
        }
        let an = Anima(state, t: t, spin: soul.spin, poke: poke)
        let n: Int
        switch state { case .working: n = 6; case .error: n = 5; case .waiting: n = 4; case .done: n = 3 }
        core(&ctx, size: size, t: t, o: state.opal, an: an, sparks: n, bonus: state == .working ? 0.2 : 0, soul: soul, poke: poke)
    }

    private static func core(_ ctx: inout GraphicsContext, size: CGSize, t: Double, o: (milk: Color, base: Color, fire: [Color]),
                             an: Anima, sparks n: Int, bonus: Double, soul: Soul, poke: Double) {
        let r = min(size.width, size.height) / 2 * an.scale
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        ctx.clip(to: disc)
        let lit: Double = 0.72 + 0.28 * an.beat + bonus

        func orbit(_ a: Double, _ d: CGFloat) -> CGPoint {
            CGPoint(x: c.x + CGFloat(cos(a)) * r * d, y: c.y + CGFloat(sin(a)) * r * d)
        }
        func blob(_ g: GraphicsContext, _ at: CGPoint, _ rad: CGFloat, _ col: Color) {
            g.fill(disc, with: .radialGradient(Gradient(colors: [col, col.opacity(0)]),
                                               center: at, startRadius: 0, endRadius: rad))
        }
        func streak(_ g: GraphicsContext, _ at: CGPoint, _ len: CGFloat, _ thin: CGFloat, _ ang: Double, _ col: Color, _ a: Double) {
            var f = g
            f.translateBy(x: at.x, y: at.y)
            f.rotate(by: .radians(ang))
            f.scaleBy(x: 1, y: thin)
            f.fill(Path(ellipseIn: CGRect(x: -len, y: -len, width: 2 * len, height: 2 * len)),
                   with: .radialGradient(Gradient(stops: [.init(color: col.opacity(a), location: 0),
                                                          .init(color: col.opacity(a * 0.55), location: 0.45),
                                                          .init(color: col.opacity(0), location: 1)]),
                                         center: .zero, startRadius: 0, endRadius: len))
        }

        // Corpo: lattiginoso in alto, più profondo verso il basso.
        ctx.fill(disc, with: .linearGradient(Gradient(stops: [.init(color: o.milk, location: 0.2), .init(color: o.base, location: 1.15)]),
                                             startPoint: CGPoint(x: c.x - r * 0.4, y: c.y - r),
                                             endPoint: CGPoint(x: c.x + r * 0.3, y: c.y + r)))

        ctx.drawLayer { g in
            // Macchie di colore: girano col campo, quelle interne più in fretta.
            for (i, col) in o.fire.enumerated() {
                let k = Double(i)
                let a: Double = an.rot * (1.25 - 0.12 * k) + k * 1.257 + soul.phase + 0.6 * sin(t * an.drift * (0.6 + 0.2 * k) + k)
                let wob: Double = 0.5 + 0.5 * sin(t * an.drift * (0.7 + 0.2 * k) + k * 2)
                let d: CGFloat = (0.26 + 0.34 * CGFloat(wob)) * an.spread
                blob(g, orbit(a, d), r * (0.58 - 0.04 * k), col.opacity(0.7 * min(1, lit)))
            }
            // Schegge di fuoco: ognuna con la sua forza, che sale e scende piano.
            for j in 0..<9 {
                let k = Double(j)
                let col = o.fire[(j * 3 + Int(soul.phase * 10)) % o.fire.count]
                let frac: Double = (k * 0.618 + soul.phase).truncatingRemainder(dividingBy: 1)
                let power: Double = 0.35 + 0.65 * hash01(k + soul.phase * 7)
                let breathe: Double = 0.55 + 0.45 * sin(t * (0.5 + 1.1 * hash01(k * 3.1 + soul.phase)) + k * 2.2)
                let a: Double = soul.phase * 2 + k * 2.39 + an.rot * (0.6 + 0.12 * k)
                let d: CGFloat = (0.15 + 0.68 * CGFloat(frac)) * an.spread
                let len: CGFloat = r * CGFloat(0.2 + 0.24 * power)
                let thin: CGFloat = CGFloat(0.26 + 0.16 * frac)
                streak(g, orbit(a, d), len, thin, k * 1.3 + soul.phase + an.rot * 0.5, col, 0.9 * power * breathe * min(1, lit))
            }
        }
        // Velo di latte: rende tutto traslucido e pastello.
        ctx.fill(disc, with: .radialGradient(Gradient(colors: [o.milk.opacity(0.28), o.milk.opacity(0)]),
                                             center: CGPoint(x: c.x - r * 0.25, y: c.y - r * 0.35),
                                             startRadius: 0, endRadius: r * 0.95))
        ctx.drawLayer { g in
            g.blendMode = .screen
            // Lampi di luce: ognuno nasce in un punto diverso, con forza e durata sue.
            // Molti deboli, pochi forti; quelli forti sono fasci allungati.
            for i in 0..<n {
                let k = Double(i)
                let period: Double = 1.4 + 3.2 * hash01(k * 5.3 + soul.phase)
                let cyc: Double = (t * an.tempo + hash01(k * 9.7) * 10) / period
                let gen: Double = floor(cyc)
                let u: Double = cyc - gen
                let life = 0.5
                guard u < life else { continue }
                let x: Double = u / life
                let env: Double = x < 0.18 ? x / 0.18 : pow(1 - (x - 0.18) / 0.82, 2)
                let seedK: Double = k * 31.7 + gen * 7.13 + soul.phase
                let power: Double = pow(hash01(seedK), 1.6)
                let ang: Double = hash01(seedK + 1.1) * 6.283 + an.rot * 0.4
                let dist: CGFloat = 0.12 + 0.6 * CGFloat(hash01(seedK + 2.2)) + 0.08 * CGFloat(x)
                let p = orbit(ang, dist * an.spread)
                let a: Double = (0.35 + 0.65 * power) * env * (0.8 + 0.4 * an.beat)
                let col = o.fire[Int(hash01(seedK + 3.3) * 4.99)]
                blob(g, p, r * CGFloat(0.12 + 0.2 * power), Color.white.opacity(min(1, a)))
                if power > 0.45 {
                    let len: CGFloat = r * CGFloat(0.35 + 0.5 * power)
                    let tilt: Double = hash01(seedK + 4.4) * 3.14 + an.rot * 0.3
                    streak(g, p, len, 0.07, tilt, col, min(1, a * 1.1))
                    streak(g, p, len * 0.6, 0.05, tilt + 1.5708, .white, min(1, a * 0.7))
                }
            }
            // Finita: ogni tanto un riflesso di luce le passa sopra.
            if an.sweep > -2 {
                var f = g
                f.translateBy(x: c.x + r * CGFloat(an.sweep), y: c.y)
                f.rotate(by: .radians(0.5))
                f.fill(Path(CGRect(x: -r * 0.22, y: -r * 2, width: r * 0.44, height: r * 4)),
                       with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(0.4), .white.opacity(0)]),
                                             startPoint: CGPoint(x: -r * 0.22, y: 0), endPoint: CGPoint(x: r * 0.22, y: 0)))
            }
            // Clic: un lampo morbido dal centro.
            if poke >= 0 && poke < 1 {
                blob(g, c, r * 0.95, .white.opacity(0.5 * exp(-7 * poke)))
            }
            // Bordo smerigliato: un filo di luce morbida.
            g.fill(disc, with: .radialGradient(Gradient(stops: [.init(color: .clear, location: 0.78), .init(color: .white.opacity(0.4 + 0.2 * an.beat), location: 1)]),
                                               center: c, startRadius: 0, endRadius: r))
        }
        // Volume appena accennato: più scuro in basso a destra.
        ctx.fill(disc, with: .radialGradient(Gradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black.opacity(0.16), location: 1)]),
                                             center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.4), startRadius: 0, endRadius: r * 1.5))
    }
}

// MARK: - Effetti del cambio di stato

/// Le curve di un cambio di stato, dato il tempo passato (e) in secondi. Discrete:
/// un piccolo salto; l'errore in più trema un attimo.
struct FX {
    let pop: CGFloat, flash: Double, shake: CGFloat
    init(e: Double, state: SState?) {
        guard let s = state, s != .working, e >= 0, e < 1.2 else { pop = 1; flash = 0; shake = 0; return }
        let strong = s == .error
        pop = e < 0.5 ? 1 + (strong ? 0.36 : 0.3) * CGFloat(sin(.pi * e / 0.5)) : 1
        flash = max(0, 1 - e / 0.9)
        shake = strong && e < 0.6 ? CGFloat(3 * exp(-5 * e) * sin(40 * e)) : 0
    }
}

/// Il pallino chiuso: cerchio scuro, sfera al centro e un anello che dice lo stato.
/// - al lavoro: una scia iridescente gira sul contorno
/// - ti aspetta / errore: il contorno pulsa nel colore dello stato
/// - cambio di stato: la sfera fa un piccolo salto e il contorno si accende
struct Dot: View {
    var state: SState?
    var seed: String = ""
    var change: Change? = nil
    var at: Double? = nil
    var poke: Date? = nil          // clic per gioco: si schiaccia e rimbalza come una gelatina
    var wake: SState = .working    // il colore con cui si sveglia se dorme

    var body: some View {
        TimelineView(.animation) { tl in
            let t = at ?? tl.date.timeIntervalSinceReferenceDate
            let e = change.map { tl.date.timeIntervalSince($0.at) } ?? 99
            let fx = FX(e: e, state: change?.state)
            let pk = poke.map { tl.date.timeIntervalSince($0) } ?? 99
            let jelly: CGFloat = pk >= 0 && pk < 1.2 ? CGFloat(0.17 * exp(-5 * pk) * sin(24 * pk)) : 0
            let pokeColor = (state ?? wake).accent
            ZStack {
                Circle().fill(Color(red: 0.07, green: 0.07, blue: 0.08))
                if let c = change?.state, fx.flash > 0 {
                    Circle().fill(c.opal.fire[0].opacity(0.16 * fx.flash))
                        .frame(width: L.core * 1.25, height: L.core * 1.25)
                        .blur(radius: 6)
                }
                Sphere(state: state, seed: seed, at: at, poke: poke, wake: wake)
                    .frame(width: L.core, height: L.core)
                    .scaleEffect(x: fx.pop * (1 + jelly), y: fx.pop * (1 - jelly))
                ring(t: t)
                if let c = change?.state, fx.flash > 0 {
                    Circle().strokeBorder(c.accent.opacity(fx.flash), lineWidth: 2)
                }
                if pk >= 0 && pk < 1 {
                    Circle().strokeBorder(pokeColor.opacity(0.8 * exp(-5 * pk)), lineWidth: 1.6)
                }
            }
            .scaleEffect(x: 1 - jelly * 0.25, y: 1 + jelly * 0.25)
            .offset(x: fx.shake)
        }
        .frame(width: L.dot, height: L.dot)
        .allowsHitTesting(false)
    }

    @ViewBuilder private func ring(t: Double) -> some View {
        switch state {
        case .working?:
            let s = SState.spectrum
            ZStack {
                Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1.2)
                Circle()
                    .inset(by: 1)
                    .trim(from: 0, to: 0.34)
                    .stroke(AngularGradient(colors: [s[3].opacity(0), s[1], s[2], .white],
                                            center: .center, startAngle: .degrees(0), endAngle: .degrees(122)),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(t * 320))
            }
        case .waiting?, .error?:
            // a tempo con la sfera: respiro per "ti aspetta", battito per l'errore
            let soul = Soul(seed)
            let k = Anima(state!, t: t + soul.phase * 3, spin: soul.spin).beat
            Circle().strokeBorder(state!.accent.opacity(0.4 + 0.55 * k), lineWidth: 1.6)
        case .done?:
            Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1.2)
        case nil:
            Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1.2)   // dorme: contorno appena visibile
        }
    }
}

/// Alone dietro il pallino (fuori dal ritaglio), come nella V2 ma più leggero al lavoro.
/// Respira e batte a tempo con la sfera; nel cambio di stato fa un lampo.
struct DotAura: View {
    var state: SState?
    var seed: String = ""
    var change: Change?
    var at: Double? = nil
    var body: some View {
        TimelineView(.animation) { tl in
            let soul = Soul(seed)
            let t = at ?? tl.date.timeIntervalSinceReferenceDate
            let e = change.map { tl.date.timeIntervalSince($0.at) } ?? 99
            let fx = FX(e: e, state: change?.state)
            let beat = state.map { Anima($0, t: t + soul.phase * 3, spin: soul.spin).beat } ?? 0
            ZStack {
                switch state {
                case .working?:
                    Circle()
                        .stroke(AngularGradient(colors: SState.spectrum, center: .center, angle: .degrees(t * 140)), lineWidth: 5)
                        .blur(radius: 7)
                        .opacity(0.5)
                case .waiting?, .error?:
                    Circle().fill(state!.accent.opacity(0.22 + 0.33 * beat)).blur(radius: 10)
                case .done?:
                    Circle().fill(SState.done.accent.opacity(0.16)).blur(radius: 9)
                default:
                    EmptyView()
                }
                if let c = change?.state, fx.flash > 0 {
                    Circle().fill(c.accent.opacity(0.8 * fx.flash))
                        .blur(radius: 14)
                        .scaleEffect(1.2 + 0.6 * CGFloat(e))
                }
            }
        }
        .frame(width: L.dot, height: L.dot)
        .allowsHitTesting(false)
    }
}

/// Onde che escono dal pallino quando una sessione cambia stato (fuori dal ritaglio del pannello).
struct ChangeRings: View {
    var change: Change?
    var body: some View {
        TimelineView(.animation) { tl in
            let e = change.map { tl.date.timeIntervalSince($0.at) } ?? 99
            ZStack {
                if let c = change, c.state != .working, e < 1.6 {
                    let strong = c.state == .error
                    ForEach(0..<(strong ? 3 : 2), id: \.self) { i in
                        let p = min(max((e - Double(i) * 0.25) / 0.9, 0), 1)
                        if p > 0 && p < 1 {
                            Circle()
                                .stroke(c.state.accent.opacity(0.8 * (1 - p)), lineWidth: 1.5)
                                .scaleEffect(1 + (strong ? 1.0 : 0.85) * p)
                        }
                    }
                }
            }
        }
        .frame(width: L.dot, height: L.dot)
        .allowsHitTesting(false)
    }
}

/// Quante sessioni hanno finito: numero verde sul bordo del pallino.
struct CountBadge: View {
    let n: Int
    var color: Color = SState.done.accent
    var body: some View {
        let s = n > 99 ? "99+" : "\(n)"
        Text(s)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(Color(red: 0.02, green: 0.16, blue: 0.12))
            .fixedSize()
            .offset(x: s.hasPrefix("1") && s.count == 1 ? -0.5 : 0)   // l'"1" pesa a destra
            .padding(.horizontal, s.count > 1 ? 4 : 0)
            .frame(minWidth: 16, minHeight: 16)
            .background(Capsule().fill(color))
            .padding(1.5)
            .background(Capsule().fill(Color(red: 0.07, green: 0.07, blue: 0.08)))
            .allowsHitTesting(false)
    }
}

// MARK: - Trascinamento (resta chiuso mentre lo sposti)

final class DragNSView: NSView {
    var onStart: (() -> Void)?
    var onEnd: (() -> Void)?
    var onTap: ((NSPoint, NSSize) -> Void)?      // clic senza spostare: punto nella vista
    var snap: ((NSPoint) -> NSPoint)?            // calamita: corregge l'origine della finestra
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
        var p = NSPoint(x: o.x + dx, y: o.y + dy)
        if let snap { p = snap(p) }
        w.setFrameOrigin(p)
    }
    override func mouseUp(with event: NSEvent) {
        if moved { onEnd?() }
        else if startMouse != nil { onTap?(convert(event.locationInWindow, from: nil), bounds.size) }
        startMouse = nil
        moved = false
    }
}

struct DragHandle: NSViewRepresentable {
    var onStart: () -> Void
    var onEnd: () -> Void
    var onTap: (NSPoint, NSSize) -> Void
    var snap: (NSPoint) -> NSPoint
    func makeNSView(context: Context) -> DragNSView { let v = DragNSView(); update(v); return v }
    func updateNSView(_ v: DragNSView, context: Context) { update(v) }
    private func update(_ v: DragNSView) { v.onStart = onStart; v.onEnd = onEnd; v.onTap = onTap; v.snap = snap }
}

// MARK: - Viste

/// "ora", "4 min", "2 h": da quanto la sessione è in questo stato.
func age(_ d: Date, now: Date = Date()) -> String {
    let s = max(0, now.timeIntervalSince(d))
    if s < 60 { return "ora" }
    if s < 3600 { return "\(Int(s / 60)) min" }
    return "\(Int(s / 3600)) h"
}

struct Row: View {
    let s: Session
    var flash: Date? = nil
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(L.rowCorner, L.rowH(s) / 2), style: .continuous)
        HStack(spacing: 10) {
            Sphere(state: s.state, seed: s.id).frame(width: 18, height: 18)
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
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .help("Togli dalla lista")
            } else {
                TimelineView(.periodic(from: .now, by: 20)) { tl in
                    Text(age(s.since, now: tl.date))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(s.state == .done ? s.state.accent.opacity(0.7) : .white.opacity(0.32))
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 14)
        .frame(height: L.rowH(s))
        .background {
            ZStack {
                shape.fill(.white.opacity(hover ? 0.08 : 0))
                if let flash { RowFlash(at: flash, color: s.state.accent, shape: shape) }
            }
        }
        .contentShape(shape)
        .onHover { hover = $0 }
        .onTapGesture(perform: onOpen)
    }
}

/// La riga che ha appena cambiato stato si accende e poi si spegne piano.
struct RowFlash: View {
    let at: Date
    let color: Color
    let shape: RoundedRectangle
    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: Date().timeIntervalSince(at) > 3)) { tl in
            let e = tl.date.timeIntervalSince(at)
            let k = e < 0 ? 0 : max(0, 1 - e / 3)
            ZStack {
                shape.fill(color.opacity(0.12 * k))
                shape.strokeBorder(color.opacity(0.35 * k), lineWidth: 1)
            }
        }
    }
}

struct OverlayView: View {
    @ObservedObject var store: Store
    @ObservedObject var ui: UIState
    var onOpen: (Session) -> Void
    var onDragStart: () -> Void
    var onDragEnd: () -> Void
    var onResetPosition: () -> Void
    var onAction: (OverlayAction) -> Void = { _ in }
    var snap: (NSPoint) -> NSPoint = { $0 }

    var body: some View {
        let ss = store.sessions
        let hA: HorizontalAlignment = ui.leading ? .leading : .trailing
        let align = Alignment(horizontal: hA, vertical: ui.top ? .top : .bottom)
        let w = ui.expanded ? L.panelW : L.dot
        let h = ui.expanded ? L.panelH(ss) : L.dot
        let corner: CGFloat = ui.expanded ? L.corner : L.dot / 2
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let dotInset = ui.expanded ? L.pad : 0
        let done = ss.filter { $0.state == .done }.count

        ZStack(alignment: align) {
            Color.clear
            ZStack(alignment: align) {
                shape.fill(Color(red: 0.06, green: 0.06, blue: 0.075))
                VStack(alignment: hA, spacing: 0) {
                    if ui.top { header; rows } else { rows; header }
                }
            }
            .frame(width: w, height: h, alignment: align)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(ui.expanded ? 0.14 : 0), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
            .background(alignment: align) {
                DotAura(state: ss.first?.state, seed: ss.first?.id ?? "", change: store.change).padding(dotInset)
            }
            .overlay(alignment: align) {
                ZStack {
                    ChangeRings(change: store.change)
                    if done > 0 {
                        CountBadge(n: done).offset(x: L.dot * 0.36, y: -L.dot * 0.36)
                    }
                }
                .frame(width: L.dot, height: L.dot)
                .padding(dotInset)
            }
            .padding(L.margin)

        }
        .animation(ui.expanded ? .spring(response: 0.2, dampingFraction: 0.86)       // apertura: parte subito
                               : .spring(response: 0.3, dampingFraction: 1), value: ui.expanded)  // chiusura: morbida
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: ss)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        let pad = ui.expanded ? L.pad : 0
        let lead = store.sessions.first
        let dot = Dot(state: lead?.state, seed: lead?.id ?? "empty", change: store.change, poke: ui.poke, wake: ui.wake)
        return HStack(spacing: 0) {
            if ui.leading { dot }
            if ui.expanded {
                summaryView
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .transition(.opacity.animation(.easeOut(duration: 0.12)))
            }
            Spacer(minLength: 0)
            if !ui.leading { dot }
        }
        .padding(pad)
        .frame(height: L.dot + 2 * pad)
        .background {
            if !snapshotMode {
                DragHandle(onStart: onDragStart, onEnd: onDragEnd,
                           onTap: { p, size in
                               // clic sulla sfera (non sul resto della testata): reagisce per gioco
                               let cx = ui.leading ? pad + L.dot / 2 : size.width - pad - L.dot / 2
                               if hypot(p.x - cx, p.y - size.height / 2) <= L.dot / 2 + 3 { onAction(.poke) }
                           },
                           snap: snap)
            }
        }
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
        if ui.expanded && store.sessions.isEmpty {
            EmptyPanel(ui: ui, onNew: { onAction(.newSession) }, onResume: { onAction(.resume) })
                .padding(.horizontal, L.pad)
                .padding(ui.top ? .bottom : .top, L.pad)
                .frame(width: L.panelW)
                .transition(.opacity.animation(.easeOut(duration: 0.14)))
        } else if ui.expanded {
            VStack(spacing: 0) {
                ForEach(Array(store.sessions.prefix(L.maxRows))) { s in
                    Row(s: s, flash: store.change?.id == s.id ? store.change?.at : nil,
                        onOpen: { onOpen(s) }, onDismiss: { store.dismiss(s) })
                }
            }
            .padding(.horizontal, L.pad)
            .padding(ui.top ? .bottom : .top, L.pad)
            .frame(width: L.panelW)
            .transition(.opacity.animation(.easeOut(duration: 0.14)))
        }
    }

    /// Un conteggio per stato: "1 ti aspetta  2 al lavoro  3 finite".
    private var summaryView: some View {
        let all = store.sessions
        let groups: [(SState, Int)] = [SState.waiting, .error, .working, .done].compactMap { st in
            let n = all.filter { $0.state == st }.count
            return n > 0 ? (st, n) : nil
        }
        let compact = groups.count >= 2   // con un solo stato la parola aiuta; con più stati basta il colore
        return HStack(spacing: compact ? 11 : 12) {
            if groups.isEmpty {
                Text("Nessuna sessione")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
            ForEach(groups, id: \.0) { st, n in
                HStack(spacing: 5) {
                    Circle().fill(st.accent)
                        .frame(width: 7, height: 7)
                        .shadow(color: st.accent.opacity(0.9), radius: 3)
                    Text("\(n)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.95))
                    if !compact {
                        Text(word(st, n))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                .help("\(n) \(word(st, n))")
            }
        }
    }

    private func word(_ st: SState, _ n: Int) -> String {
        switch st {
        case .waiting: n == 1 ? "ti aspetta" : "ti aspettano"
        case .error: n == 1 ? "errore" : "errori"
        case .working: "al lavoro"
        case .done: n == 1 ? "finita" : "finite"
        }
    }
}

enum OverlayAction { case poke, newSession, resume }

/// Pannello quando non c'è nessuna sessione: una frase, due azioni e il giochino della sfera.
struct EmptyPanel: View {
    @ObservedObject var ui: UIState
    var onNew: () -> Void
    var onResume: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Quips.all[ui.quip % Quips.all.count])
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            HStack(spacing: 6) {
                PillButton(title: "Nuova sessione", icon: "plus", primary: true, action: onNew)
                PillButton(title: "Riprendi l'ultima", icon: "arrow.uturn.backward", primary: false, action: onResume)
            }
            .padding(.top, 6)
            Text(Quips.boops(ui.boops))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.36))
                .padding(.top, 10)
                .contentTransition(.numericText())
                .animation(.snappy, value: ui.boops)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .frame(height: L.emptyH, alignment: .top)
    }
}

struct PillButton: View {
    let title: String
    let icon: String
    let primary: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(primary ? Color.black.opacity(0.85) : .white.opacity(0.9))
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(Capsule().fill(primary ? .white.opacity(hover ? 1 : 0.9) : .white.opacity(hover ? 0.14 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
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

// MARK: - Segnaposto per l'aggancio

/// Mentre trascini la sfera, sullo schermo compaiono dei piccoli cerchi dove la puoi appoggiare.
/// Quello a cui ti avvicini si accende: lasciandola lì, ci scivola dentro.
final class SnapModel: ObservableObject {
    @Published var points: [CGPoint] = []
    @Published var active: Int?
    @Published var shown = false
}

struct SnapGuideView: View {
    @ObservedObject var m: SnapModel
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(m.points.enumerated()), id: \.offset) { i, p in
                let on = m.active == i
                ZStack {
                    Circle().fill(.black.opacity(0.28)).blur(radius: 8)
                    Circle().fill(.white.opacity(on ? 0.16 : 0.07))
                    Circle().strokeBorder(.white.opacity(on ? 0.75 : 0.3),
                                          style: StrokeStyle(lineWidth: on ? 1.5 : 1, dash: on ? [] : [3, 3.5]))
                }
                .frame(width: L.dot, height: L.dot)
                .scaleEffect(m.shown ? (on ? 1.12 : 1) : 0.5)
                .opacity(m.shown ? 1 : 0)
                .animation(.spring(response: 0.34, dampingFraction: 0.78).delay(m.shown ? Double(i) * 0.03 : 0), value: m.shown)
                .animation(.spring(response: 0.26, dampingFraction: 0.7), value: on)
                .position(p)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

final class SnapGuide {
    let m = SnapModel()
    private let win: NSPanel

    init() {
        win = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.level = .statusBar
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        win.contentView = NSHostingView(rootView: SnapGuideView(m: m))
    }

    /// Mostra i punti (in coordinate schermo) sotto la finestra della sfera.
    func show(on screen: NSScreen, anchors: [NSPoint], active: Int?, below other: NSWindow) {
        let f = screen.frame
        if win.frame != f { win.setFrame(f, display: false) }
        let pts = anchors.map { CGPoint(x: $0.x - f.minX, y: f.maxY - $0.y) }
        if m.points != pts { m.points = pts }
        if m.active != active { m.active = active }
        if !win.isVisible { win.order(.below, relativeTo: other.windowNumber) }
        if !m.shown { DispatchQueue.main.async { self.m.shown = true } }
    }

    func hide() {
        m.shown = false
        m.active = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            if self?.m.shown == false { self?.win.orderOut(nil) }
        }
    }
}

// MARK: - Aggiornamenti automatici

/// Ogni 6 ore guarda su GitHub se c'è una versione più nuova. Se c'è, la scarica e la
/// prepara; appena non stai usando la sfera, si sostituisce e si riapre dov'era.
final class Updater {
    static let repo = "sevanmammoli-yc/claude-sessions"
    static let asset = "Claude-Sessions.zip"
    private let isIdle: () -> Bool
    private var timers: [Timer] = []
    private var busy = false
    private var ready: (dir: URL, app: URL, version: String)?

    init(isIdle: @escaping () -> Bool) { self.isIdle = isIdle }

    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    func start() {
        // Solo per l'app vera (non per le prove dal terminale) e se puoi sostituirla.
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", ProcessInfo.processInfo.environment["CS_NO_UPDATE"] == nil,
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.check() }
        for (every, job) in [(6 * 3600.0, { [weak self] in self?.check() }), (30.0, { [weak self] in self?.installIfIdle() })] {
            let t = Timer(timeInterval: every, repeats: true) { _ in job() }
            RunLoop.main.add(t, forMode: .common)
            timers.append(t)
        }
    }

    /// "0.10.0" è più nuova di "0.9.2".
    static func isNewer(_ a: String, than b: String) -> Bool {
        let parts = { (s: String) in s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let u = i < x.count ? x[i] : 0, v = i < y.count ? y[i] : 0
            if u != v { return u > v }
        }
        return false
    }

    func check() {
        guard !busy, ready == nil else { return }
        busy = true
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("ClaudeSessions-Updater", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self else { return }
            guard let data, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = o["tag_name"] as? String,
                  let assets = o["assets"] as? [[String: Any]],
                  let link = assets.first(where: { $0["name"] as? String == Self.asset })?["browser_download_url"] as? String,
                  let zip = URL(string: link), zip.host == "github.com" else { return self.finish() }
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            // Una versione che non si è riuscita a installare non si riprova all'infinito.
            guard Self.isNewer(version, than: Self.current),
                  UserDefaults.standard.string(forKey: "updateTried") != version else { return self.finish() }
            URLSession.shared.downloadTask(with: zip) { file, resp, _ in
                defer { self.finish() }
                guard let file, (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
                self.prepare(zip: file, version: version)
            }.resume()
        }.resume()
    }

    private func finish() { DispatchQueue.main.async { self.busy = false } }

    /// Scompatta lo zip accanto all'app e controlla che sia davvero Claude Sessions, integra.
    private func prepare(zip file: URL, version: String) {
        let fm = FileManager.default
        let dest = Bundle.main.bundleURL
        guard let dir = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: dest, create: true) else { return }
        let zip = dir.appendingPathComponent(Self.asset)
        let app = dir.appendingPathComponent(dest.lastPathComponent)
        func fail() { try? fm.removeItem(at: dir) }
        guard (try? fm.moveItem(at: file, to: zip)) != nil,
              Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, dir.path]) == 0,
              let b = Bundle(url: app), b.bundleIdentifier == Bundle.main.bundleIdentifier,
              b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
              Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else { return fail() }
        DispatchQueue.main.async {
            self.ready = (dir, app, version)
            self.installIfIdle()
        }
    }

    /// Sostituisce l'app appena si chiude e la riapre. Se lo scambio non riesce, rimette la vecchia.
    func installIfIdle() {
        guard let r = ready, isIdle() else { return }
        ready = nil
        UserDefaults.standard.set(r.version, forKey: "updateTried")
        let dest = Bundle.main.bundleURL
        let old = r.dir.appendingPathComponent("old.app")
        let script = """
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
        if mv "$1" "$3"; then
          mv "$2" "$1" || mv "$3" "$1"
        fi
        xattr -dr com.apple.quarantine "$1" 2>/dev/null
        open "$1" --args --updated
        rm -rf "$4"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", dest.path, r.app.path, old.path, r.dir.path]
        guard (try? p.run()) != nil else { return }
        NSApp.terminate(nil)
    }

    @discardableResult static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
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
    private var leaveAt: Date?
    private var holdUntil: Date?
    private var dragging = false
    private var waitForExit = false      // dopo uno spostamento non si apre finché non esci
    private var dragOffset = NSPoint.zero   // centro del pallino rispetto all'origine della finestra
    private var snappedTo: Int?
    private let guide = SnapGuide()
    private var trail: [(t: TimeInterval, p: NSPoint)] = []   // ultimi punti del trascinamento, per la velocità
    private var glide: Timer?
    private var updater: Updater?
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
                               onResetPosition: { [weak self] in self?.resetPosition() },
                               onAction: { [weak self] a in self?.act(a) },
                               snap: { [weak self] o in self?.snap(o) ?? o })
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host

        restorePosition()
        panel.orderFrontRegardless()
        if forceExpanded { ui.expanded = true }
        else if CommandLine.arguments.contains("--updated") { ui.poke = Date() }   // dopo l'aggiornamento: resta dov'era e saluta
        else { summon() }

        updater = Updater(isIdle: { [weak self] in self?.isIdle() ?? false })
        updater?.start()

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
        let inside = contentRect().insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !inside
        if inside {
            leaveAt = nil
            if !ui.expanded && !waitForExit && NSEvent.pressedMouseButtons == 0 {
                if store.sessions.isEmpty {   // una frase nuova ogni volta che apri il pannello vuoto
                    ui.quip = (ui.quip + Int.random(in: 1..<Quips.all.count)) % Quips.all.count
                }
                ui.expanded = true   // apre appena entri nella zona, senza attese
            }
        } else {
            waitForExit = false
            if ui.expanded {
                if leaveAt == nil { leaveAt = now }
                if now.timeIntervalSince(leaveAt!) > 0.25 { ui.expanded = false; leaveAt = nil }
            }
        }
    }

    private func dragStarted() {
        dragging = true
        holdUntil = nil
        ui.summoned = false
        ui.expanded = false
        snappedTo = nil
        trail = []
        glide?.invalidate(); glide = nil
        let r = contentRect(), f = panel.frame
        dragOffset = NSPoint(x: r.midX - f.minX, y: r.midY - f.minY)
        _ = snap(f.origin)   // fa comparire subito i segnaposto
    }

    /// I punti d'appoggio di uno schermo, come centro della sfera.
    private func anchors(_ vf: NSRect) -> [NSPoint] {
        let h = L.dot / 2
        let left = vf.minX + 14 + h, right = vf.maxX - 14 - h, top = vf.maxY - 10 - h, bottom = vf.minY + 12 + h
        return [NSPoint(x: right, y: top), NSPoint(x: right, y: bottom), NSPoint(x: left, y: top),
                NSPoint(x: left, y: bottom), NSPoint(x: vf.midX, y: top), NSPoint(x: vf.midX, y: bottom)]
    }

    /// Velocità del trascinamento negli ultimi 0,1 s (zero se ti sei fermato).
    private func velocity(_ now: TimeInterval) -> CGVector {
        trail.removeAll { now - $0.t > 0.1 }
        guard let a = trail.first, let b = trail.last, b.t - a.t > 0.012, now - b.t < 0.06 else { return .zero }
        return CGVector(dx: (b.p.x - a.p.x) / (b.t - a.t), dy: (b.p.y - a.p.y) / (b.t - a.t))
    }

    /// Dove andrebbe la sfera se la lasciassi adesso.
    /// - dentro il cerchio del segnaposto: lì, anche se ti muovi piano
    /// - gesto veloce: guardo dove sta andando (come un lancio) e, se punta a un segnaposto, va lì
    /// - piano e fuori dal cerchio: resta dove la lasci, così la puoi posare vicino senza attaccarla
    private func target(_ c: NSPoint, _ v: CGVector, _ pts: [NSPoint]) -> Int? {
        func nearest(_ q: NSPoint) -> (Int, CGFloat) {
            let b = pts.enumerated().min { hypot($0.1.x - q.x, $0.1.y - q.y) < hypot($1.1.x - q.x, $1.1.y - q.y) }!
            return (b.0, hypot(b.1.x - q.x, b.1.y - q.y))
        }
        let here = nearest(c)
        if here.1 < L.dot * 0.5 { return here.0 }
        guard hypot(v.dx, v.dy) > 380 else { return nil }
        let thrown = nearest(NSPoint(x: c.x + v.dx * 0.18, y: c.y + v.dy * 0.18))
        return thrown.1 < 90 ? thrown.0 : nil
    }

    /// Punti d'appoggio: i 4 angoli e il centro del bordo in alto e in basso, mostrati come
    /// segnaposto mentre trascini. Si accende quello dove finirà la sfera se la lasci ora;
    /// la sfera segue sempre il mouse, senza calamite, e al rilascio ci scivola dentro.
    private func snap(_ origin: NSPoint) -> NSPoint {
        let c = NSPoint(x: origin.x + dragOffset.x, y: origin.y + dragOffset.y)
        let now = ProcessInfo.processInfo.systemUptime
        trail.append((now, c))
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(c) }) ?? NSScreen.main else { return origin }
        let pts = anchors(screen.visibleFrame)
        let next = target(c, velocity(now), pts)
        if next != snappedTo {
            snappedTo = next
            if next != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
        guide.show(on: screen, anchors: pts, active: next, below: panel)
        return origin
    }

    /// Fa scivolare la finestra fino a un punto, rallentando alla fine.
    private func slide(to target: NSPoint, done: @escaping () -> Void) {
        let from = panel.frame.origin, start = Date(), dur = 0.42
        glide?.invalidate()
        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] tm in
            guard let self else { tm.invalidate(); return }
            let u = min(1, Date().timeIntervalSince(start) / dur)
            let e = 1 - pow(1 - u, 4)   // parte svelta e si posa piano
            self.panel.setFrameOrigin(NSPoint(x: from.x + (target.x - from.x) * e, y: from.y + (target.y - from.y) * e))
            if u >= 1 { tm.invalidate(); self.glide = nil; done() }
        }
        RunLoop.main.add(t, forMode: .common)
        glide = t
    }

    private func act(_ a: OverlayAction) {
        switch a {
        case .poke:
            if store.sessions.isEmpty {
                ui.boops += 1
                UserDefaults.standard.set(ui.boops, forKey: "boops")
            }
            ui.poke = Date()
        case .newSession: openClaude("claude://code/new?source=desktop_action")
        case .resume: openClaude("claude://code/continue?session=last")
        }
    }

    /// Apre un link dell'app Claude; se non va, apre almeno l'app.
    private func openClaude(_ link: String) {
        ui.expanded = false
        waitForExit = true
        let ws = NSWorkspace.shared
        if let u = URL(string: link), ws.urlForApplication(toOpen: u) != nil, ws.open(u) { return }
        if let app = ws.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
            ws.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Non la stai usando: chiusa, ferma, col mouse lontano e senza effetti in corso.
    private func isIdle() -> Bool {
        guard !ui.expanded, !dragging, holdUntil == nil else { return false }
        if let c = store.change, Date().timeIntervalSince(c.at) < 5 { return false }
        return !contentRect().insetBy(dx: -120, dy: -120).contains(NSEvent.mouseLocation)
    }

    private func dragEnded() {
        waitForExit = true
        guide.hide()
        let r = contentRect()
        let c = NSPoint(x: r.midX, y: r.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(c) }) ?? NSScreen.main
        // Decido al rilascio: se ti eri fermato conta solo se sei dentro il cerchio.
        if let screen { snappedTo = target(c, velocity(ProcessInfo.processInfo.systemUptime), anchors(screen.visibleFrame)) }
        if let i = snappedTo, let screen {
            let a = anchors(screen.visibleFrame)[i]
            slide(to: NSPoint(x: a.x - dragOffset.x, y: a.y - dragOffset.y)) { [weak self] in
                self?.dragging = false
                self?.snapAfterDrag()
            }
        } else {
            dragging = false
            snapAfterDrag()
        }
        snappedTo = nil
    }

    private func open(_ s: Session) {
        let ws = NSWorkspace.shared
        defer {
            if s.state == .done || s.state == .error { store.dismiss(s) }   // restano finché non le apri
            ui.expanded = false
            waitForExit = true
        }
        // App Claude: il link porta dritto alla sessione, non solo all'app.
        if s.entry == "claude-desktop" {
            var c = URLComponents(string: "claude://code/continue")!
            if let h = s.host, h.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil {
                c.queryItems = [URLQueryItem(name: "session", value: h), URLQueryItem(name: "source", value: "url_external")]
            } else {
                c = URLComponents(string: "claude://code/main-window")!
            }
            if let url = c.url, ws.open(url) { return }
        }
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
        let r = ImageRenderer(content: v.environment(\.colorScheme, .dark))
        r.scale = 3
        if let img = r.nsImage, let tiff = img.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
        }
    }
    let wall = Color(white: 0.16)
    for (name, expanded) in [("collapsed", false), ("expanded", true)] {
        let ui = UIState(); ui.expanded = expanded
        write(OverlayView(store: store, ui: ui, onOpen: { _ in }, onDragStart: {}, onDragEnd: {}, onResetPosition: {})
                .frame(width: L.windowSize.width, height: L.windowSize.height).background(wall), name)
    }
    // Pallino per stato, con alone e numero di finite.
    let label = { (s: String) in Text(s).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)) }
    let strip = HStack(spacing: 34) {
        ForEach([SState.working, .waiting, .done, .error], id: \.self) { st in
            VStack(spacing: 14) {
                ZStack {
                    Dot(state: st, seed: "demo-b", at: 100)
                    if st == .done { CountBadge(n: 3).offset(x: L.dot * 0.36, y: -L.dot * 0.36) }
                }
                label(st.label)
            }
        }
    }.padding(40).background(wall)
    write(strip, "states")
    // Cambio di stato: istanti dopo l'errore e dopo la fine.
    let moments = VStack(alignment: .leading, spacing: 30) {
        ForEach([SState.done, .error], id: \.self) { st in
            HStack(spacing: 44) {
                ForEach([0.05, 0.2, 0.4, 0.7], id: \.self) { e in
                    let c = Change(id: "x", state: st, title: "Demo", at: Date().addingTimeInterval(-e))
                    ZStack {
                        Dot(state: st, seed: "demo-b", change: c)
                        ChangeRings(change: c)
                    }
                }
            }
        }
    }.padding(60).background(wall)
    write(moments, "moments")
    // Clic per gioco: sfera spenta che si sveglia, e sfera al lavoro, in istanti dopo il clic.
    let pokes = VStack(alignment: .leading, spacing: 30) {
        ForEach([SState?.none, .working], id: \.self) { st in
            HStack(spacing: 44) {
                ForEach([99, 0.04, 0.1, 0.2, 0.4, 0.9], id: \.self) { e in
                    Dot(state: st, seed: "empty", at: 100, poke: Date().addingTimeInterval(-e), wake: .done)
                }
            }
        }
    }.padding(60).background(wall)
    write(pokes, "pokes")
    let souls = VStack(alignment: .leading, spacing: 14) {
        ForEach([SState.working, .waiting, .done, .error], id: \.self) { st in
            HStack(spacing: 14) {
                ForEach(["demo-a", "demo-b", "demo-c", "demo-d"], id: \.self) { sd in Sphere(state: st, seed: sd, at: 100).frame(width: 64, height: 64) }
                label(st.label)
            }
        }
    }.padding(20).background(Color(white: 0.07))
    write(souls, "souls")
}

/// L'icona dell'app: solo la gemma, niente anello. Tre fondi da provare (variant 0, 1, 2).
struct AppIcon: View {
    var state: SState = .working
    var seed: String = "Claude Sessions"
    var at: Double = 100
    var variant: Int = 1
    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 186, style: .continuous)
        let size: CGFloat = variant == 0 ? 560 : 520
        ZStack {
            switch variant {
            case 0:   // nero profondo, la gemma che si illumina da sola
                tile.fill(Color(red: 0.02, green: 0.02, blue: 0.03))
            case 2:   // latte iridescente, chiaro
                tile.fill(LinearGradient(colors: [Color(red: 0.96, green: 0.95, blue: 1.0), Color(red: 0.84, green: 0.86, blue: 0.97)],
                                         startPoint: .top, endPoint: .bottom))
                Circle().fill(RadialGradient(colors: [Color(red: 1, green: 0.75, blue: 0.92).opacity(0.5), .clear],
                                             center: .center, startRadius: 0, endRadius: 360)).offset(x: -160, y: 200)
                Circle().fill(RadialGradient(colors: [Color(red: 0.6, green: 0.9, blue: 1).opacity(0.55), .clear],
                                             center: .center, startRadius: 0, endRadius: 360)).offset(x: 180, y: -200)
            default:  // indaco notte, come la prima versione
                tile.fill(RadialGradient(colors: [Color(red: 0.2, green: 0.17, blue: 0.36), Color(red: 0.05, green: 0.045, blue: 0.09)],
                                         center: .init(x: 0.5, y: 0.42), startRadius: 40, endRadius: 560))
            }
            // bagliore colorato: la luce della gemma che si spande intorno
            Sphere(state: state, seed: seed, at: at).frame(width: size, height: size)
                .scaleEffect(1.12).blur(radius: 60).opacity(variant == 2 ? 0.55 : 0.75)
            // ombra sotto
            Ellipse().fill(.black.opacity(variant == 2 ? 0.22 : 0.5)).frame(width: size * 0.8, height: size * 0.2)
                .blur(radius: 24).offset(y: size * 0.5)
            Sphere(state: state, seed: seed, at: at).frame(width: size, height: size)
            tile.fill(LinearGradient(colors: [.white.opacity(variant == 2 ? 0.25 : 0.06), .clear], startPoint: .top, endPoint: .center))
            tile.strokeBorder(LinearGradient(colors: [.white.opacity(variant == 2 ? 0.7 : 0.2), .white.opacity(variant == 2 ? 0.2 : 0.03)],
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
                                               at: Double(env["CS_ICON_AT"] ?? "") ?? 100,
                                               variant: Int(env["CS_ICON_VARIANT"] ?? "") ?? 1))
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

// L'anteprima di una sorpresa, in piccolo: una scrivania finta su cui gira l'effetto vero.
// Fa vedere cosa potrebbe succedere. Quando e perché, no.
import AppKit
import QuartzCore
import SwiftUI

struct GagPreview: View {
    let gag: Gag
    var playing: Bool

    /// La scrivania finta, in punti: l'effetto crede che lo schermo sia grande così.
    static let desk = CGSize(width: 640, height: 400)
    private static let home = CGPoint(x: 604, y: 36)
    private static let windows = [CGRect(x: 54, y: 120, width: 270, height: 230), CGRect(x: 352, y: 176, width: 210, height: 170)]
    static var ledges: [Ledge] {
        windows.enumerated().map { Ledge(key: $0.offset * 8, x0: Float($0.element.minX + 6), x1: Float($0.element.maxX - 6), y: Float($0.element.minY)) }
            + [Ledge(key: -1, x0: -40, x1: Float(desk.width) + 40, y: Float(desk.height))]
    }
    @State private var play: Gag.Play?
    @State private var kick: Date?

    var body: some View {
        GeometryReader { g in
            let k = g.size.width / Self.desk.width
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(red: 0.42, green: 0.46, blue: 0.60), Color(red: 0.17, green: 0.22, blue: 0.36)], startPoint: .topTrailing, endPoint: .bottomLeading)
                ForEach(0..<Self.windows.count, id: \.self) { i in
                    let r = Self.windows[i]
                    RoundedRectangle(cornerRadius: 9).fill(i == 0 ? Color(white: 0.96) : Color(white: 0.13))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                }
                Effect(gag: gag, playing: playing, home: Self.home, onStart: { play = $0 }, onKick: { kick = Date() })
                TimelineView(.animation(paused: gag != .knock || play == nil)) { tl in
                    let push = play.map { gag == .knock ? 10 * knockReach(tl.date.timeIntervalSince($0.at)) : 0 } ?? 0
                    Dot(state: .working, seed: gag.rawValue, gag: play, kick: kick)
                        .frame(width: L.dot, height: L.dot)
                        .offset(x: Self.home.x - L.dot / 2 + push, y: Self.home.y - L.dot / 2)
                }
            }
            .frame(width: Self.desk.width, height: Self.desk.height)
            .scaleEffect(k, anchor: .topLeading)
        }
        .aspectRatio(Self.desk.width / Self.desk.height, contentMode: .fit)
        .clipped()
        .accessibilityLabel("Anteprima: \(gag.name)")
    }

    private struct Effect: NSViewRepresentable {
        let gag: Gag, playing: Bool, home: CGPoint
        let onStart: (Gag.Play?) -> Void, onKick: () -> Void
        func makeNSView(context: Context) -> EffectView { EffectView() }
        func updateNSView(_ v: EffectView, context: Context) {
            v.onStart = onStart; v.onKick = onKick; v.home = home
            v.set(gag, playing)
        }
        static func dismantleNSView(_ v: EffectView, coordinator: ()) { v.set(nil, false) }
    }
}

/// Disegna un effetto dentro una vista. Esiste solo mentre gira.
final class EffectView: NSView {
    var onStart: ((Gag.Play?) -> Void)?, onKick: (() -> Void)?
    var home = CGPoint.zero
    private var gag: Gag?
    private var act: Act?
    private var start = 0.0
    private var link: CADisplayLink?
    private let metal = CAMetalLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        metal.device = Stage.device; metal.pixelFormat = Pipes.format; metal.isOpaque = false
        metal.colorspace = CGColorSpace(name: CGColorSpace.extendedSRGB)
        layer = metal; wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { if window == nil { set(nil, false) } }

    func set(_ g: Gag?, _ playing: Bool) {
        let want = playing ? g : nil
        guard want != gag else { return }
        gag = want
        link?.invalidate(); link = nil; act = nil
        guard want != nil else {
            // ripulisce l'ultimo fotogramma
            metal.isHidden = true
            DispatchQueue.main.async { [weak self] in self?.onStart?(nil) }
            return
        }
        metal.isHidden = false
        begin()
        let l = displayLink(target: self, selector: #selector(frame(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func begin() {
        guard let gag else { return }
        var u = StageInput()
        u.size = [Float(GagPreview.desk.width), Float(GagPreview.desk.height)]
        u.center = [Float(home.x), Float(home.y)]; u.side = [1, 0]
        u.dur = Float(gag.duration); u.seed = .random(in: 0..<50)
        let a = Act(gag.scene, u, ledges: GagPreview.ledges, balls: 4)
        a.sim?.onKick = { [weak self] in DispatchQueue.main.async { self?.onKick?() } }
        act = a; start = CACurrentMediaTime()
        let p = Gag.Play(gag: gag, at: Date())
        DispatchQueue.main.async { [weak self] in self?.onStart?(p) }
    }

    @objc private func frame(_ l: CADisplayLink) {
        guard let act, let pipes = Stage.pipes, bounds.width > 0 else { return }
        // quanti pixel veri servono: la vista può essere rimpicciolita da SwiftUI
        let real = convertToBacking(bounds).width, scale = min(max(real / bounds.width, 1), 2)
        let px = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        if metal.drawableSize != px { metal.drawableSize = px }
        act.input.scale = Float(scale)
        // anche qui il cursore è solido
        let m = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }
        act.advance(to: Float(l.targetTimestamp - start), mouse: m.map { P2(Float($0.x), Float($0.y)) })
        if act.done { begin(); return }                    // ricomincia finché la guardi
        guard let d = metal.nextDrawable(), let cmd = Stage.queue?.makeCommandBuffer() else { return }
        act.encode(cmd, pipes, to: d.texture)
        cmd.present(d); cmd.commit()
    }
}

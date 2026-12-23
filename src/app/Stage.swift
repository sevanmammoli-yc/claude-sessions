// Il palcoscenico: una finestra trasparente grande quanto lo schermo su cui la scheda grafica disegna
// gli effetti che escono dalla sfera. Non riceve clic, non cattura lo schermo e quando è ferma non esiste.
// Gira su un thread suo, alla frequenza dello schermo: se l'app è occupata, l'animazione non se ne accorge.
import AppKit
import Metal
import QuartzCore

enum Scene: String, CaseIterable {
    case night, dawn, sunset, crack, knock, yawn, juggle, dizzy, snow

    var duration: Double {
        switch self {
        case .night: 2.3; case .dawn: 1.5; case .sunset: 15; case .crack: 6.5; case .knock: 2.6
        case .yawn: 9; case .juggle: 27; case .dizzy: 3.8; case .snow: 23.5
        }
    }
}

/// I dati per lo shader. Tutto in punti, con l'origine in alto a sinistra.
struct StageInput {
    var size: SIMD2<Float> = .zero
    var center: SIMD2<Float> = .zero     // la sfera
    var side: SIMD2<Float> = .zero       // verso il bordo contro cui bussa
    var time: Float = 0
    var dur: Float = 1
    var scale: Float = 2
    var fade: Float = 1
    var boost: Float = 1                 // quanto lo schermo può andare oltre il bianco (HDR)
    var seed: Float = 0
}

/// Gli shader pronti all'uso.
struct Pipes {
    var full: [Scene: MTLRenderPipelineState] = [:]
    var sprite: MTLRenderPipelineState?
    var drift: MTLRenderPipelineState?
    static let format = MTLPixelFormat.rgba16Float

    static func compile(_ device: MTLDevice?) -> Pipes? {
        guard let device else { return nil }
        do {
            let lib = try device.makeLibrary(source: stageShaders, options: nil)
            func make(_ v: String, _ f: String, blend: Bool) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: v)
                d.fragmentFunction = lib.makeFunction(name: f)
                let c = d.colorAttachments[0]!
                c.pixelFormat = format
                c.isBlendingEnabled = blend
                c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                return try device.makeRenderPipelineState(descriptor: d)
            }
            var p = Pipes()
            for s in Scene.allCases { p.full[s] = try make("stageVertex", "f_" + s.rawValue, blend: false) }
            p.sprite = try make("spriteVertex", "spriteFragment", blend: true)
            p.drift = try make("driftVertex", "driftFragment", blend: true)
            return p
        } catch { NSLog("Claude Sessions, shader: \(error)"); return nil }
    }
}

/// Un effetto in scena: i suoi dati, la sua fisica se ce l'ha, e come si disegna su una superficie qualsiasi.
final class Act {
    let scene: Scene
    var input: StageInput
    let sim: Sim?
    private var buffers: [MTLBuffer?] = [nil, nil, nil, nil]
    private var turn = 0
    private var last: Float = 0

    init(_ s: Scene, _ input: StageInput, ledges: [Ledge], balls: Int = 5) {
        scene = s; self.input = input
        switch s {
        case .juggle: sim = BallSim(size: input.size, home: input.center, ledges: ledges, count: balls)
        case .snow: sim = SnowSim(size: input.size, home: input.center, ledges: ledges)
        case .crack: sim = GlassSim(size: input.size, home: input.center, ledges: ledges)
        default: sim = nil
        }
    }
    var done: Bool { sim?.done ?? false || input.time > input.dur }

    func advance(to t: Float, mouse: P2?) {
        input.time = t
        guard let sim else { return }
        let dt = max(t - last, 0)
        last = t
        guard dt > 0 else { return }
        sim.moveMouse(mouse, dt)
        sim.step(min(dt, 0.1))
    }

    func encode(_ cmd: MTLCommandBuffer, _ pipes: Pipes, to tex: MTLTexture) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let full = pipes.full[scene], let e = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { e.endEncoding() }
        var u = input
        let n = MemoryLayout<StageInput>.stride
        e.setRenderPipelineState(full)
        e.setFragmentBytes(&u, length: n, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        guard let sim, let sprite = pipes.sprite, let drift = pipes.drift else { return }

        // Tutti i pezzetti in un solo buffer, a turno tra quattro: la scheda grafica può ancora leggere i precedenti.
        let points = sim.drifts.reduce(0) { $0 + $1.count }
        let sBytes = sim.sprites.count * MemoryLayout<Sprite>.stride, need = sBytes + points * MemoryLayout<Drift>.stride
        guard need > 0 else { return }
        turn = (turn + 1) % buffers.count
        if (buffers[turn]?.length ?? 0) < need { buffers[turn] = cmd.device.makeBuffer(length: need * 2, options: .storageModeShared) }
        guard let buf = buffers[turn] else { return }
        sim.sprites.withUnsafeBytes { if let b = $0.baseAddress { memcpy(buf.contents(), b, sBytes) } }
        e.setVertexBytes(&u, length: n, index: 0)
        var at = sBytes
        e.setRenderPipelineState(drift)
        for d in sim.drifts where d.count > 1 {
            let len = d.count * MemoryLayout<Drift>.stride
            d.withUnsafeBytes { _ = memcpy(buf.contents() + at, $0.baseAddress!, len) }
            e.setVertexBuffer(buf, offset: at, index: 1)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: d.count * 2)
            at += len
        }
        if !sim.sprites.isEmpty {
            e.setRenderPipelineState(sprite)
            e.setVertexBuffer(buf, offset: 0, index: 1)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sim.sprites.count)
        }
    }
}

final class Stage: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    static let device = MTLCreateSystemDefaultDevice()
    static let queue = device?.makeCommandQueue()
    /// Compilati una volta sola, anche per le anteprime.
    static let pipes = Pipes.compile(device)
    private var pipes: Pipes?
    private let lock = NSLock()
    private var window: NSPanel?
    private var layer: CAMetalLayer?
    private var thread: Thread?
    private var link: CAMetalDisplayLink?
    private var token = 0

    // Letti dal thread che disegna, sempre con il lock.
    private var act: Act?
    private var world: (origin: CGPoint, size: CGSize, floor: Float) = (.zero, .zero, 0)   // schermo in coordinate globali
    private var onEnd: (() -> Void)?
    private var lastLook = 0.0
    private var start = 0.0
    private var stopAt: Double?
    private(set) var frames = 0, late = 0, gpuMax = 0.0      // per le verifiche
    private var lastFrame = 0.0

    /// Prepara gli shader all'avvio, in sottofondo: al clic è già tutto pronto.
    func warmUp() {
        DispatchQueue.global(qos: .utility).async { [self] in
            let p = Self.pipes
            lock.lock(); pipes = p; lock.unlock()
        }
    }

    /// Una sola finestra, riusata: crearla al momento del clic farebbe perdere i primi fotogrammi.
    private func setUp() -> (NSPanel, CAMetalLayer) {
        if let window, let layer { return (window, layer) }
        let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
        w.ignoresMouseEvents = true; w.hidesOnDeactivate = false; w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let l = CAMetalLayer()
        l.device = Self.device
        l.pixelFormat = Pipes.format
        l.isOpaque = false
        l.framebufferOnly = true
        l.wantsExtendedDynamicRangeContent = true
        l.colorspace = CGColorSpace(name: CGColorSpace.extendedSRGB)
        let v = NSView()
        v.layer = l; v.wantsLayer = true
        w.contentView = v
        window = w; layer = l
        return (w, l)
    }

    /// Un effetto alla volta: il nuovo prende il posto del vecchio.
    func play(_ s: Scene, from p: NSPoint, side: CGVector = .zero, balls: Int = 5, screen: NSScreen, below other: NSWindow,
              onKick: (() -> Void)? = nil, onEnd: (() -> Void)? = nil) {
        lock.lock(); let ready = pipes != nil; let old = self.onEnd; self.onEnd = nil; lock.unlock()
        old?()
        guard ready else { onEnd?(); return }
        let (w, l) = setUp()
        let f = screen.frame
        // Le luci sfumate non hanno bisogno di tutti i pixel; crepe, stelle e fiocchi sì.
        let scale: CGFloat = switch s {
        case .sunset, .yawn, .dawn, .dizzy: 1
        case .night: min(1.5, screen.backingScaleFactor)
        default: screen.backingScaleFactor
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        w.level = other.level
        w.setFrame(f, display: false)
        l.frame = CGRect(origin: .zero, size: f.size)
        l.contentsScale = scale
        l.drawableSize = CGSize(width: f.width * scale, height: f.height * scale)
        CATransaction.commit()

        lock.lock()
        token += 1
        let mine = token
        var input = StageInput()
        input.size = [Float(f.width), Float(f.height)]
        input.center = [Float(p.x - f.minX), Float(f.maxY - p.y)]
        input.side = [Float(side.dx), Float(-side.dy)]
        input.dur = Float(s.duration)
        input.scale = Float(scale)
        input.boost = Float(min(max(screen.maximumPotentialExtendedDynamicRangeColorComponentValue, 1), 1.8))
        input.seed = Float.random(in: 0..<50)
        let tall = NSScreen.screens.first?.frame.maxY ?? f.maxY          // le finestre si misurano dallo schermo principale
        // Il fondo è sopra il Dock, se c'è.
        world = (CGPoint(x: f.minX, y: tall - f.maxY), f.size, Float(f.maxY - screen.visibleFrame.minY))
        let a = Act(s, input, ledges: [.juggle, .snow].contains(s) ? Desk.ledges(origin: world.origin, size: world.size, floor: world.floor) : [], balls: balls)
        if let onKick { a.sim?.onKick = { DispatchQueue.main.async(execute: onKick) } }
        act = a; self.onEnd = onEnd; lastLook = CACurrentMediaTime(); stopAt = nil
        start = CACurrentMediaTime()
        frames = 0; late = 0; gpuMax = 0; lastFrame = 0
        lock.unlock()

        w.order(.below, relativeTo: other.windowNumber)
        run(l)
        CATransaction.flush()      // parte adesso, non quando l'app ha finito quello che sta facendo
        DispatchQueue.main.asyncAfter(deadline: .now() + s.duration + 0.05) { [weak self] in self?.close(mine) }
    }

    /// Interrompe con una dissolvenza veloce.
    func stop() {
        lock.lock()
        let mine = token
        let active = act != nil && stopAt == nil
        if active { stopAt = CACurrentMediaTime() }
        lock.unlock()
        if active { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.close(mine) } }
    }

    private func close(_ t: Int) {
        lock.lock()
        guard t == token, act != nil else { lock.unlock(); return }
        act = nil
        let end = onEnd; onEnd = nil
        lock.unlock()
        end?()
        link?.isPaused = true
        window?.orderOut(nil)
        layer?.drawableSize = CGSize(width: 1, height: 1)   // libera i fotogrammi a tutto schermo (circa 100 MB)
    }

    private func run(_ l: CAMetalLayer) {
        if let link { link.isPaused = false; return }
        let k = CAMetalDisplayLink(metalLayer: l)
        k.delegate = self
        k.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        k.preferredFrameLatency = 2
        link = k
        let t = Thread {
            k.add(to: .current, forMode: .default)
            while !Thread.current.isCancelled { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        t.name = "claude-sessions.stage"
        t.qualityOfService = .userInteractive
        t.start()
        thread = t
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        lock.lock()
        guard let act, let pipes else { lock.unlock(); return }
        let when = update.targetPresentationTimestamp
        if lastFrame > 0, when - lastFrame > 1.0 / 50 { late += 1 }
        lastFrame = when; frames += 1
        // Ogni tanto riguardo dove sono le finestre: se ne sposti una, palline e neve se ne accorgono.
        if act.sim != nil, act.scene != .crack, when - lastLook > 0.25 {
            lastLook = when
            let w = world, mine = token
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let l = Desk.ledges(origin: w.origin, size: w.size, floor: w.floor)
                guard let self else { return }
                self.lock.lock(); if self.token == mine { self.act?.sim?.change(ledges: l) }; self.lock.unlock()
            }
        }
        let m = act.sim == nil ? nil : CGEvent(source: nil)?.location
        act.advance(to: Float(max(0, when - start)), mouse: m.map { P2(Float($0.x - world.origin.x), Float($0.y - world.origin.y)) })
        if let stopAt { act.input.fade = Float(max(0, 1 - (when - stopAt) / 0.3)) }
        if act.done { let mine = token; DispatchQueue.main.async { [weak self] in self?.close(mine) } }
        guard let cmd = Self.queue?.makeCommandBuffer() else { lock.unlock(); return }
        act.encode(cmd, pipes, to: update.drawable.texture)
        lock.unlock()
        cmd.addCompletedHandler { [weak self] c in
            guard let self else { return }
            self.lock.lock(); self.gpuMax = max(self.gpuMax, c.gpuEndTime - c.gpuStartTime); self.lock.unlock()
        }
        cmd.present(update.drawable)
        cmd.commit()
    }
}

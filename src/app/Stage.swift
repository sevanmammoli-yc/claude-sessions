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
        case .night: 2.3; case .dawn: 1.5; case .sunset: 32; case .crack: 5.6; case .knock: 2.6
        case .yawn: 9; case .juggle: 9.6; case .dizzy: 3.8; case .snow: 15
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

final class Stage: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private var pipes: [Scene: MTLRenderPipelineState] = [:]
    private let lock = NSLock()
    private var window: NSPanel?
    private var layer: CAMetalLayer?
    private var thread: Thread?
    private var loop: CFRunLoop?
    private var link: CAMetalDisplayLink?
    private var token = 0

    // Letti dal thread che disegna, sempre con il lock.
    private var scene: Scene?
    private var input = StageInput()
    private var start = 0.0
    private var stopAt: Double?
    private(set) var frames = 0, late = 0, gpuMax = 0.0      // per le verifiche
    private var lastFrame = 0.0

    static let format = MTLPixelFormat.rgba16Float

    /// Prepara gli shader all'avvio, in sottofondo: al clic è già tutto pronto.
    func warmUp() {
        DispatchQueue.global(qos: .utility).async { [self] in
            let p = Self.compile(device)
            lock.lock(); pipes = p; lock.unlock()
        }
    }

    static func compile(_ device: MTLDevice?) -> [Scene: MTLRenderPipelineState] {
        guard let device else { return [:] }
        do {
            let lib = try device.makeLibrary(source: stageShaders, options: nil)
            var out: [Scene: MTLRenderPipelineState] = [:]
            for s in Scene.allCases {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: "stageVertex")
                d.fragmentFunction = lib.makeFunction(name: "f_" + s.rawValue)
                d.colorAttachments[0].pixelFormat = format
                out[s] = try device.makeRenderPipelineState(descriptor: d)
            }
            return out
        } catch { NSLog("Claude Sessions, shader: \(error)"); return [:] }
    }

    static func encode(_ cmd: MTLCommandBuffer, _ pipe: MTLRenderPipelineState, _ input: StageInput, to tex: MTLTexture) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let e = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = input
        e.setRenderPipelineState(pipe)
        e.setFragmentBytes(&u, length: MemoryLayout<StageInput>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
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
        l.device = device
        l.pixelFormat = Self.format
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
    func play(_ s: Scene, from p: NSPoint, side: CGVector = .zero, screen: NSScreen, below other: NSWindow) {
        lock.lock(); let ready = pipes[s] != nil; lock.unlock()
        guard ready else { return }
        let (w, l) = setUp()
        let f = screen.frame
        // Le luci sfumate non hanno bisogno di tutti i pixel; crepe, stelle e fiocchi sì.
        let scale: CGFloat = switch s {
        case .sunset, .yawn, .dawn, .dizzy: 1
        case .night, .juggle: min(1.5, screen.backingScaleFactor)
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
        input = StageInput()
        input.size = [Float(f.width), Float(f.height)]
        input.center = [Float(p.x - f.minX), Float(f.maxY - p.y)]
        input.side = [Float(side.dx), Float(-side.dy)]
        input.dur = Float(s.duration)
        input.scale = Float(scale)
        input.boost = Float(min(max(screen.maximumPotentialExtendedDynamicRangeColorComponentValue, 1), 1.8))
        input.seed = Float.random(in: 0..<50)
        scene = s; stopAt = nil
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
        let active = scene != nil && stopAt == nil
        if active { stopAt = CACurrentMediaTime() }
        lock.unlock()
        if active { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.close(mine) } }
    }

    private func close(_ t: Int) {
        lock.lock()
        guard t == token, scene != nil else { lock.unlock(); return }
        scene = nil
        lock.unlock()
        link?.isPaused = true
        window?.orderOut(nil)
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
        guard let s = scene, let pipe = pipes[s] else { lock.unlock(); return }
        var u = input
        let when = update.targetPresentationTimestamp
        u.time = Float(max(0, when - start))
        if let stopAt { u.fade = Float(max(0, 1 - (when - stopAt) / 0.3)) }
        if lastFrame > 0, when - lastFrame > 1.0 / 50 { late += 1 }
        lastFrame = when; frames += 1
        lock.unlock()
        guard let cmd = queue?.makeCommandBuffer() else { return }
        Self.encode(cmd, pipe, u, to: update.drawable.texture)
        cmd.addCompletedHandler { [weak self] c in
            guard let self else { return }
            self.lock.lock(); self.gpuMax = max(self.gpuMax, c.gpuEndTime - c.gpuStartTime); self.lock.unlock()
        }
        cmd.present(update.drawable)
        cmd.commit()
    }
}

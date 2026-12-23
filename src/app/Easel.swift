// Il cavalletto: disegna una figura con la scheda grafica e la restituisce come immagine.
// Lo usano Materia (Matter.swift) e Mondi (Globe.swift): cambia solo lo shader.
import AppKit
import Metal
import simd

final class Easel {
    private let fragment: String, source: String
    init(_ fragment: String, _ source: String) { self.fragment = fragment; self.source = source }

    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private lazy var pipe: MTLRenderPipelineState? = {
        guard let device else { return nil }
        do {
            let lib = try device.makeLibrary(source: common + source, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "easelVertex")
            d.fragmentFunction = lib.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try device.makeRenderPipelineState(descriptor: d)
        } catch { NSLog("Claude Sessions, \(fragment): \(error)"); return nil }
    }()
    private var targets: [Int: (tex: MTLTexture, buf: MTLBuffer, row: Int)] = [:]

    /// Compilare lo shader richiede un attimo: meglio prima che serva.
    func warmUp() { _ = pipe }

    private func target(_ n: Int) -> (tex: MTLTexture, buf: MTLBuffer, row: Int)? {
        if let t = targets[n] { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: n, height: n, mipmapped: false)
        d.usage = .renderTarget; d.storageMode = .private
        let row = (n * 4 + 255) / 256 * 256
        guard let tex = device?.makeTexture(descriptor: d), let buf = device?.makeBuffer(length: row * n, options: .storageModeShared) else { return nil }
        targets[n] = (tex, buf, row)
        return targets[n]
    }

    /// Le colonne della rotazione che porta dallo sguardo dello spettatore al corpo.
    static func turn(yaw: Double, pitch: Double, roll: Double) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
        let Y = Float(yaw), X = Float(pitch), Z = Float(roll)
        let ry = simd_float3x3([cos(Y), 0, sin(Y)], [0, 1, 0], [-sin(Y), 0, cos(Y)])
        let rx = simd_float3x3([1, 0, 0], [0, cos(X), -sin(X)], [0, sin(X), cos(X)])
        let rz = simd_float3x3([cos(Z), sin(Z), 0], [-sin(Z), cos(Z), 0], [0, 0, 1])
        let m = ry * rx * rz
        func col(_ c: SIMD3<Float>) -> SIMD4<Float> { [c.x, c.y, c.z, 0] }
        return (col(m.columns.0), col(m.columns.1), col(m.columns.2))
    }

    /// Un fotogramma quadrato di n pixel. È piccolo: il disegno sta ben sotto il millisecondo.
    func image(_ n: Int, _ u: inout [SIMD4<Float>]) -> CGImage? {
        guard let pipe, let t = target(n), let cmd = queue?.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = t.tex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let r = cmd.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        r.setRenderPipelineState(pipe)
        r.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        r.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        r.endEncoding()
        guard let b = cmd.makeBlitCommandEncoder() else { return nil }
        b.copy(from: t.tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: n, height: n, depth: 1),
               to: t.buf, destinationOffset: 0, destinationBytesPerRow: t.row, destinationBytesPerImage: t.row * n)
        b.endEncoding()
        cmd.commit(); cmd.waitUntilCompleted()
        guard let data = CFDataCreate(nil, t.buf.contents().assumingMemoryBound(to: UInt8.self), t.row * n),
              let src = CGDataProvider(data: data), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: t.row, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: src, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

private let common = """
#include <metal_stdlib>
using namespace metal;
struct V { float4 pos [[position]]; };
vertex V easelVertex(uint i [[vertex_id]]) { float2 p = float2(i == 1 ? 3 : -1, i == 2 ? 3 : -1); return { float4(p, 0, 1) }; }
static float h3(float3 p) { p = fract(p * .3183 + .1); p *= 17.; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
static float ns(float3 x) {
  float3 i = floor(x), f = fract(x); f = f * f * (3. - 2. * f);
  return mix(mix(mix(h3(i), h3(i + float3(1,0,0)), f.x), mix(h3(i + float3(0,1,0)), h3(i + float3(1,1,0)), f.x), f.y),
             mix(mix(h3(i + float3(0,0,1)), h3(i + float3(1,0,1)), f.x), mix(h3(i + float3(0,1,1)), h3(i + float3(1,1,1)), f.x), f.y), f.z);
}
static float fbm(float3 p) { float a = .5, s = 0.; for (int i = 0; i < 4; i++) { s += a * ns(p); p = p * 2.03 + 7.1; a *= .5; } return s; }
"""

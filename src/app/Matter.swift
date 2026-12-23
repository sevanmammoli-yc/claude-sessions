// Materia: un'unica massa dipinta, disegnata dalla scheda grafica, che si rimodella in un oggetto per stato.
// Le forme sono campi di distanza (SDF): mescolando due distanze un oggetto si scioglie nell'altro.
import AppKit
import Metal
import simd

final class Matter {
    static let shared = Matter()

    /// 0 cubo, 1 anello, 2 croce, 3 colonna ritorta: al lavoro passa dall'una all'altra.
    /// 4 campana, 5 spunta, 6 punto esclamativo, 7 sasso.
    static func object(_ s: SState?, _ knead: Int) -> Int {
        switch s { case .working?: [0, 2, 1, 3][knead % 4]; case .waiting?: 4; case .done?: 5; case .error?: 6; case nil: 7 }
    }
    static let paint: [[RGB]] = [
        [RGB(28, 64, 232), RGB(132, 70, 255), RGB(40, 196, 255), RGB(255, 150, 220)],
        [RGB(255, 132, 0), RGB(255, 204, 40), RGB(255, 84, 40), RGB(255, 240, 190)],
        [RGB(0, 164, 104), RGB(88, 236, 168), RGB(6, 120, 150), RGB(208, 246, 90)],
        [RGB(226, 20, 58), RGB(255, 96, 62), RGB(206, 22, 128), RGB(255, 196, 160)],
        [RGB(132, 132, 146), RGB(178, 178, 192), RGB(92, 92, 108), RGB(214, 214, 224)]]

    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private lazy var pipe: MTLRenderPipelineState? = {
        guard let device else { return nil }
        do {
            let lib = try device.makeLibrary(source: matterShader, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "matterVertex")
            d.fragmentFunction = lib.makeFunction(name: "matterFragment")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try device.makeRenderPipelineState(descriptor: d)
        } catch { NSLog("Claude Sessions, materia: \(error)"); return nil }
    }()
    private var targets: [Int: (tex: MTLTexture, buf: MTLBuffer, row: Int)] = [:]

    /// Prepara lo shader prima che serva: compilarlo richiede un attimo.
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

    /// Un fotogramma, a tre pixel per punto. L'immagine è piccola: il disegno sta ben sotto il millisecondo.
    func image(_ a: Actor, side: CGFloat) -> CGImage? {
        let n = min(1024, max(24, Int(side * 3)))
        guard let pipe, let t = target(n), let cmd = queue?.makeCommandBuffer() else { return nil }
        let Y = Float(a.yaw.x + a.turn), X = Float(a.pitch.x), Z = Float(a.rot.x)
        let ry = simd_float3x3([cos(Y), 0, sin(Y)], [0, 1, 0], [-sin(Y), 0, cos(Y)])
        let rx = simd_float3x3([1, 0, 0], [0, cos(X), -sin(X)], [0, sin(X), cos(X)])
        let rz = simd_float3x3([cos(Z), sin(Z), 0], [-sin(Z), cos(Z), 0], [0, 0, 1])
        let m = ry * rx * rz
        let pivot: Float = a.state == .waiting ? 0.78 : 0     // la campana oscilla appesa al suo anello
        let k = a.morph, e = k < 0.5 ? 4 * k * k * k : 1 - pow(-2 * k + 2, 3) / 2
        func v(_ c: RGB) -> SIMD4<Float> { [Float(c.r / 255), Float(c.g / 255), Float(c.b / 255), 1] }
        func col(_ c: SIMD3<Float>) -> SIMD4<Float> { [c.x, c.y, c.z, 0] }
        var u: [SIMD4<Float>] = [
            [Float(n), Float(e), Float(a.from), Float(a.to)],
            [Float(a.x.x) - pivot * sin(Z), -Float(a.y.x) + pivot * (1 - cos(Z)), Float(a.sx.x), Float(a.sy.x)],
            [Float(a.brk.x), Float(a.clap.x), Float(a.flow.truncatingRemainder(dividingBy: 4000)), Float(0.09 * sin(.pi * e))],
            [Float(a.tw.x), 0, 0, 0],
            v(a.paint[0]), v(a.paint[1]), v(a.paint[2]), v(a.paint[3]),
            col(m.columns.0), col(m.columns.1), col(m.columns.2)]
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

private let matterShader = """
#include <metal_stdlib>
using namespace metal;
struct V { float4 pos [[position]]; };
vertex V matterVertex(uint i [[vertex_id]]) { float2 p = float2(i == 1 ? 3 : -1, i == 2 ? 3 : -1); return { float4(p, 0, 1) }; }

struct M { float K, A, B, brk, clap, puff, tw; };
static float h3(float3 p) { p = fract(p * .3183 + .1); p *= 17.; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
static float ns(float3 x) {
  float3 i = floor(x), f = fract(x); f = f * f * (3. - 2. * f);
  return mix(mix(mix(h3(i), h3(i + float3(1,0,0)), f.x), mix(h3(i + float3(0,1,0)), h3(i + float3(1,1,0)), f.x), f.y),
             mix(mix(h3(i + float3(0,0,1)), h3(i + float3(1,0,1)), f.x), mix(h3(i + float3(0,1,1)), h3(i + float3(1,1,1)), f.x), f.y), f.z);
}
static float fbm(float3 p) { float a = .5, s = 0.; for (int i = 0; i < 4; i++) { s += a * ns(p); p = p * 2.03 + 7.1; a *= .5; } return s; }
static float smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.) / k; return min(a, b) - h * h * k * .25; }
static float box(float3 p, float3 b, float r) { float3 q = abs(p) - b + r; return length(max(q, 0.)) + min(max(q.x, max(q.y, q.z)), 0.) - r; }
static float2x2 ro(float a) { float c = cos(a), s = sin(a); return float2x2(float2(c, -s), float2(s, c)); }
static float bar(float3 p, float2 a, float2 b, float w, float d) {
  float2 m = (a + b) * .5, v = b - a; float l = length(v); v /= l; p.xy -= m;
  p.xy = float2(dot(p.xy, v), dot(p.xy, float2(-v.y, v.x))); return box(p, float3(l * .5 + w, w, d), .055);
}
static float cone(float3 p, float r1, float r2, float h) {
  float2 q = float2(length(p.xz), p.y); float b = (r1 - r2) / h, a = sqrt(1. - b * b), k = dot(q, float2(-b, a));
  if (k < 0.) return length(q) - r1; if (k > a * h) return length(q - float2(0, h)) - r2; return dot(q, float2(a, b)) - r1;
}
static float shape(float id, float3 p, thread const M &m) {
  if (id < .5) return box(p, float3(.56), .13);
  if (id < 1.5) { p.yz = ro(.35) * p.yz; float2 q = float2(length(p.xz) - .53, p.y); return length(q) - .27; }
  if (id < 2.5) { float a = box(p, float3(.82,.22,.22), .12), b = box(p, float3(.22,.82,.22), .12), c = box(p, float3(.22,.22,.82), .12); return smin(a, smin(b, c, .16), .16); }
  if (id < 3.5) { p.xz = ro(p.y * 1.7) * p.xz; float w = .4 + .16 * p.y * p.y; return box(p, float3(w, .78, w), .1) * .62; }
  if (id < 4.5) {
    float3 q = p - float3(0, -.02, 0); float d = cone(q - float3(0, -.36, 0), .5, .36, .66);
    float l = length(float2(length(q.xz) - .5, (q.y + .47) * 1.15)) - .155; d = smin(d, l, .24); d = max(d, -(q.y + .6));
    d = max(d, -cone(q - float3(0, -.5, 0), .4, .22, .55));
    d = smin(d, length(float2(length(p.xy - float2(0, .76)) - .13, p.z)) - .062, .06);
    float3 c = p - float3(sin(m.clap) * .5, -.66 + .1 * abs(m.clap), 0); return min(d, length(c) - .175);
  }
  if (id < 5.5) return min(bar(p, float2(-.55, .02), float2(-.17, -.36), .155, .2), bar(p, float2(-.17, -.36), float2(.56, .43), .155, .2));
  if (id < 6.5) {
    float3 q = p; q.xy -= float2(.05, -.12) * m.brk; q.y += .12; q.xy = ro(-.55 * m.brk) * q.xy; q.y -= .12;
    float w = .175 + .1 * (q.y + .1), d = box(q - float3(0, .29, 0), float3(w, .47, w * .95), .06) * .88;
    return min(d, length(p - float3(-.13 * m.brk, -.58, .1 * m.brk)) - .205);
  }
  float3 r = float3(.8, .47, .64); float k0 = length(p / r), k1 = length(p / (r * r));
  return k0 * (k0 - 1.) / k1 * .9 + .03 * sin(p.x * 5. + 1.) * sin(p.y * 4.) * sin(p.z * 5.);
}
static float field(float3 p, thread const M &m) {
  p.xz = ro(p.y * m.tw) * p.xz;
  float d = m.K <= 0. ? shape(m.A, p, m) : m.K >= 1. ? shape(m.B, p, m) : mix(shape(m.A, p, m), shape(m.B, p, m), m.K);
  return d - m.puff;
}
static float3 normalAt(float3 p, thread const M &m) {
  float2 e = float2(.004, -.004);
  return normalize(e.xyy * field(p + e.xyy, m) + e.yyx * field(p + e.yyx, m) + e.yxy * field(p + e.yxy, m) + e.xxx * field(p + e.xxx, m));
}
fragment float4 matterFragment(V in [[stage_in]], constant float4 *U [[buffer(0)]]) {
  float res = U[0].x, flow = U[2].z; M m = { U[0].y, U[0].z, U[0].w, U[2].x, U[2].y, U[2].w, U[3].x };
  float3 c0 = U[4].rgb, c1 = U[5].rgb, c2 = U[6].rgb, c3 = U[7].rgb;
  float3x3 rot = float3x3(U[8].xyz, U[9].xyz, U[10].xyz);
  float2 uv = (in.pos.xy * 2. - res) / res * float2(1.42, -1.42) - U[1].xy; uv.y += .8; uv /= U[1].zw; uv.y -= .8;
  float3 o = rot * float3(uv * .86, 4.), d = rot * normalize(float3(uv * .045, -1.));
  float t = 2.6, near = 9.; bool hit = false;
  for (int i = 0; i < 72; i++) { float h = field(o + d * t, m); near = min(near, h); if (h < .0015) { hit = true; break; } t += h * .82; if (t > 5.8) break; }
  float px = 2.84 / res; if (!hit && near > px) return float4(0);
  float3 p = o + d * t, n = normalAt(p, m), q = p * 1.05 + float3(flow * .13, 0, flow * .07);
  // pittura: velature larghe, macchie nette, pennellate allungate
  float3 w = float3(fbm(q * 1.3 + 3.), fbm(q * 1.3 + 9.), fbm(q * 1.3 + 15.));
  float a = fbm(q * 1.5 + w * 2.2), b = fbm(q * float3(1.1, 2.6, 1.1) + w * 1.7 + 20.), s = fbm(q * float3(3., 13., 3.) + w * 5.);
  float3 c = mix(c0, c1, smoothstep(.42, .53, a)); c = mix(c, c2, smoothstep(.49, .54, b + (s - .5) * .22));
  c = mix(c, c3, smoothstep(.585, .635, a * .55 + b * .35 + s * .24) * .9); c *= .88 + .26 * s;
  float3 g = float3(fbm(p * 9.), fbm(p * 9. + 31.), fbm(p * 9. + 57.)) - .47; n = normalize(n + g * .22);
  float3 L = rot * normalize(float3(-.5, .8, .62)), v = -d, H = normalize(L + v);
  float gr = h3(float3(floor(in.pos.xy / max(1., res / 520.)), 1.));
  float li = smoothstep(-.55, .95, dot(n, L) + (gr - .5) * .26 * clamp(res / 420., .3, 1.));
  float ao = clamp(.35 + field(p + n * .12, m) / .12 * .65, 0., 1.) * clamp(.5 + field(p + n * .3, m) / .3 * .5, 0., 1.);
  float3 sh = c * c * mix(float3(.7, .6, .9), float3(1), .35);
  float3 col = mix(mix(sh, c, .35) * .72, c * 1.16, li) * mix(.62, 1., ao);
  col += c * .22 * pow(1. - max(dot(n, v), 0.), 2.5) + float3(1, .97, .92) * .2 * pow(max(dot(n, H), 0.), 16.) * (.5 + s) + (gr - .5) * .05;
  float al = hit ? 1. : 1. - near / px; return float4(clamp(col, 0., 1.) * al, al);
}
"""

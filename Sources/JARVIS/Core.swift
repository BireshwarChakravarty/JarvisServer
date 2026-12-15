#if os(macOS)
import AppKit
import JarvisKit
import Metal
import QuartzCore
import SwiftUI

/// His light, drawn by the Mac's graphics chip: a glass sphere with living light inside. Its colour
/// says who's talking or what he's doing; its energy follows the voices. Rendered in Metal on its
/// own thread, so waiting for the screen never holds up the window, the voice or the conversation.
/// It can also be drawn off screen for checks.
final class CoreRenderer: @unchecked Sendable {
    struct Look: Equatable {
        var color: SIMD3<Float>
        var accent: SIMD3<Float>
        var energy: Float          // 0 calm … 1 vivid
        var swirl: Float           // how fast the light moves

        static func of(_ phase: Phase, _ theme: Theme) -> Look {
            func c(_ x: Design.RGB) -> SIMD3<Float> { SIMD3(Float(x.r), Float(x.g), Float(x.b)) }
            let col = c(theme.color(phase))
            // the filaments: the light's colour lifted towards white, so they read as brighter light
            let accent = theme.light == .dots ? col : col + (SIMD3<Float>(1, 1, 1) - col) * 0.45
            switch phase {
            case .standby: return Look(color: col, accent: accent, energy: 0.45, swirl: 0.35)
            case .listening: return Look(color: col, accent: accent, energy: 0.8, swirl: 0.6)
            case .thinking: return Look(color: col, accent: accent, energy: 0.7, swirl: 1.6)
            case .speaking: return Look(color: col, accent: accent, energy: 0.95, swirl: 0.8)
            case .off: return Look(color: col * 0.7, accent: col * 0.5, energy: 0.12, swirl: 0.08)
            case .problem: return Look(color: col, accent: accent, energy: 0.6, swirl: 0.5)
            }
        }
    }

    struct Uniforms {
        var size: SIMD2<Float>
        var time: Float
        var level: Float
        var color: SIMD4<Float>
        var accent: SIMD4<Float>
        var energy: Float
        var swirl: Float
        var phaseTime: Float
        var style: Float = 0           // 0: plasma, 1: LED dots
    }

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var theme = Theme.arc
    private var phase = Phase.standby
    private var look = Look.of(.standby, .arc)
    private var target = Look.of(.standby, .arc)
    private var level: Float = 0
    private var levelTarget: Float = 0
    private var flow: Float = 0               // accumulated swirl, so speed changes never jump
    private var last = CACurrentMediaTime()
    private let start = CACurrentMediaTime()
    /// Everything above is read by the render thread and written by the window: one lock guards it.
    private let lock = NSLock()

    init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { return nil }
        device = d
        queue = q
        do {
            let lib = try d.makeLibrary(source: Self.shader, options: nil)
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = lib.makeFunction(name: "coreVertex")
            p.fragmentFunction = lib.makeFunction(name: "coreFragment")
            let a = p.colorAttachments[0]!
            a.pixelFormat = .bgra8Unorm
            a.isBlendingEnabled = true                       // premultiplied light over the room
            a.sourceRGBBlendFactor = .one
            a.destinationRGBBlendFactor = .oneMinusSourceAlpha
            a.sourceAlphaBlendFactor = .one
            a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try d.makeRenderPipelineState(descriptor: p)
        } catch {
            NSLog("JARVIS: the light's shader didn't build: \(error)")
            return nil
        }
    }

    func set(phase: Phase) { lock.withLock { self.phase = phase; target = .of(phase, theme) } }
    func set(theme: Theme) { lock.withLock { self.theme = theme; target = .of(phase, theme) } }
    func set(level: Float) { lock.withLock { levelTarget = max(0, min(1, level)) } }

    /// Moves the look toward its target: colour over most of a second, sound almost at once.
    private func step() -> Float {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.1, now - last))
        last = now
        let k = 1 - exp(-dt * 3.2)
        look.color += (target.color - look.color) * k
        look.accent += (target.accent - look.accent) * k
        look.energy += (target.energy - look.energy) * k
        look.swirl += (target.swirl - look.swirl) * k
        let attack: Float = levelTarget > level ? 18 : 6
        level += (levelTarget - level) * (1 - exp(-dt * attack))
        flow += dt * look.swirl
        return Float(now - start)
    }

    private func uniforms(_ size: CGSize, time: Float) -> Uniforms {
        Uniforms(size: SIMD2(Float(size.width), Float(size.height)), time: time, level: level,
                 color: SIMD4(look.color, 1), accent: SIMD4(look.accent, 1),
                 energy: look.energy, swirl: look.swirl, phaseTime: flow, style: theme.light == .dots ? 1 : 0)
    }

    /// Draws the next frame into a Metal layer. Called on the light's own thread; waiting for the
    /// next drawable only ever blocks that thread.
    func render(to layer: CAMetalLayer) {
        let u: Uniforms = lock.withLock {
            let t = step()
            return uniforms(layer.drawableSize, time: t)
        }
        guard let drawable = layer.nextDrawable(), let buf = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = buf.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uu = u
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&uu, length: MemoryLayout<Uniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        buf.present(drawable)
        buf.commit()
    }

    /// Draws one frame off screen (for checks and photographs): the light as it looks in `phase`.
    func image(_ phase: Phase, theme: Theme = .arc, size: Int, level: Float = 0.5, time: Float = 3) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        let saved = (look, target, self.level, self.theme)
        defer { (look, target, self.level, self.theme) = saved }
        self.theme = theme
        look = .of(phase, theme); target = look; self.level = level
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: d), let buf = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: theme.ink.r, green: theme.ink.g, blue: theme.ink.b, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = buf.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var u = uniforms(CGSize(width: size, height: size), time: time)
        u.phaseTime = time * look.swirl
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        buf.commit()
        buf.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        tex.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct VOut { float4 pos [[position]]; float2 p; };
    struct U { float2 size; float time; float level; float4 color; float4 accent; float energy; float swirl; float flow; float style; };

    vertex VOut coreVertex(uint id [[vertex_id]]) {
        float2 v[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
        VOut o; o.pos = float4(v[id], 0, 1); o.p = v[id]; return o;
    }

    float hash(float3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
    float noise(float3 x) {
        float3 i = floor(x), f = fract(x); f = f * f * (3.0 - 2.0 * f);
        return mix(mix(mix(hash(i + float3(0,0,0)), hash(i + float3(1,0,0)), f.x),
                       mix(hash(i + float3(0,1,0)), hash(i + float3(1,1,0)), f.x), f.y),
                   mix(mix(hash(i + float3(0,0,1)), hash(i + float3(1,0,1)), f.x),
                       mix(hash(i + float3(0,1,1)), hash(i + float3(1,1,1)), f.x), f.y), f.z);
    }
    float fbm(float3 p) {
        float s = 0, a = 0.5;
        for (int i = 0; i < 5; i++) { s += a * noise(p); p = p * 2.03 + float3(1.7, 9.2, 3.1); a *= 0.5; }
        return s;
    }
    float3 rotY(float3 p, float a) { float c = cos(a), s = sin(a); return float3(c * p.x + s * p.z, p.y, -s * p.x + c * p.z); }

    float4 shade(float2 p, constant U& u) {
        float m = min(u.size.x, u.size.y);
        // the sphere fills 36% of the view's half-width, leaving room for its glow to fade out
        float R = 0.36 * (1.0 + 0.03 * u.level + 0.01 * sin(u.time * 1.3));
        float r = length(p);
        float px = 2.0 / m;                                 // one pixel, for antialiasing
        float3 col = u.color.rgb, acc = u.accent.rgb;
        float e = 0.45 + 0.4 * u.energy + 0.45 * u.level;

        // inside the glass
        float3 inside = float3(0);
        if (r < R + px) {
            float rr = min(r, R);
            float z = sqrt(max(0.0, R * R - rr * rr));
            float3 n = float3(p / R, z / R);
            float depth = n.z;                               // 1 facing you, 0 at the edge
            // two shells of light at different depths turn at different speeds: parallax gives volume
            float3 q1 = rotY(n * 1.6, u.flow * 0.30);
            float3 w1 = float3(fbm(q1 + u.flow * 0.10), fbm(q1 + float3(5.2, 1.3, 2.8)), fbm(q1 + float3(2.1, 7.7, 4.4) - u.flow * 0.08));
            float f1 = fbm(q1 * 1.4 + 2.2 * w1);
            float3 q2 = rotY(n * 0.9 + float3(3.0), -u.flow * 0.18);
            float f2 = fbm(q2 * 2.0 + 1.5 * w1.zxy);
            float v1 = pow(max(0.0, 1.0 - abs(f1 - 0.52) * 7.0), 3.0);   // thin bright filaments
            float v2 = pow(max(0.0, 1.0 - abs(f2 - 0.5) * 5.0), 2.0) * 0.55;
            float heart = exp(-(rr * rr) / (R * R) * (11.0 - 4.0 * u.energy - 3.0 * u.level));
            float rim = pow(1.0 - depth, 3.0);
            float3 c = col * 0.05                                      // dark tinted glass
                     + col * (0.18 + 0.25 * depth) * smoothstep(0.35, 0.75, f1) * e
                     + mix(col, acc, 0.5) * v1 * (1.0 + 0.8 * u.level) * e * (0.35 + 0.65 * depth)
                     + acc * v2 * e * depth
                     + mix(col, float3(1.0), 0.35) * heart * (0.45 + 0.45 * u.energy + 0.45 * u.level)
                     + col * rim * (0.55 + 0.5 * u.energy);
            float spec = pow(max(0.0, dot(n, normalize(float3(-0.5, 0.6, 0.62)))), 60.0);
            c += float3(spec) * 0.45;
            inside = 1.0 - exp(-c * 1.6);                              // soft highlights, never flat white
        }
        float cover = smoothstep(R + px, R - px, r);                  // antialiased edge

        // the light it throws into the room, starting right at the glass with no seam
        float d = max(0.0, r - R) * (0.54 / 0.36);                  // the glow's falloff, in sphere terms
        float halo = exp(-d * (9.0 - 3.0 * u.energy - 2.5 * u.level)) * (0.22 + 0.22 * u.energy + 0.3 * u.level);
        float ringR = R * (1.13 + 0.05 * u.level);
        float ring = exp(-pow((r - ringR) / (px * 1.6 + 0.004), 2.0)) * (0.18 + 0.4 * u.level) * u.energy;
        float3 glow = col * (halo + ring) * smoothstep(1.0, 0.78, r);  // gone before the view's edge
        float3 outc = inside * cover + glow * (1.0 - cover);
        float outa = cover + (1.0 - cover) * clamp(max(max(glow.r, glow.g), glow.b), 0.0, 1.0);
        return float4(min(outc, float3(1.0)), outa);
    }

    // Dot Matrix: the same light seen through an LED panel, a grid of round dots that grow and
    // brighten with it, and faint unlit dots around them.
    fragment float4 coreFragment(VOut in [[stage_in]], constant U& u [[buffer(0)]]) {
        float m = min(u.size.x, u.size.y);
        float2 p = in.p * u.size / m;                       // square units, centred
        if (u.style < 0.5) { return shade(p, u); }
        float cell = 0.026;
        float2 c = (floor(p / cell) + 0.5) * cell;
        float4 s = shade(c, u);
        float lum = clamp(max(max(s.r, s.g), s.b), 0.0, 1.0);
        float d = length(p - c);
        float px = 2.0 / m;
        float r = cell * (0.16 + 0.28 * sqrt(lum));
        float dotMask = smoothstep(r + px, r - px, d);
        float on = clamp(lum * 1.4, 0.0, 1.0);
        float3 led = mix(u.color.rgb, float3(1.0), 0.2 * lum);
        float3 rgb = led * on * dotMask;
        float a = dotMask * on;
        float panel = smoothstep(0.46, 0.40, length(p));
        float unlit = smoothstep(cell * 0.16 + px, cell * 0.16 - px, d) * 0.08 * panel;
        rgb += float3(unlit);
        a = max(a, unlit);
        return float4(min(rgb, float3(1.0)), clamp(a, 0.0, 1.0));
    }
    """
}

/// The light in a SwiftUI view.
struct CoreView: NSViewRepresentable {
    let renderer: CoreRenderer

    func makeNSView(context: Context) -> CoreLayerView { CoreLayerView(renderer: renderer) }
    func updateNSView(_ v: CoreLayerView, context: Context) {}
}

/// A view backed by a Metal layer, drawn ~60 times a second on the light's own thread while the
/// window is visible, and not at all while it's hidden or covered.
final class CoreLayerView: NSView {
    private let renderer: CoreRenderer
    private let renderQueue = DispatchQueue(label: "jarvis.light", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private let state = RenderState()

    /// What the render thread needs from the window, behind its own lock.
    final class RenderState: @unchecked Sendable {
        private let lock = NSLock()
        private var _visible = false
        private var _size = CGSize.zero
        var visible: Bool { get { lock.withLock { _visible } } set { lock.withLock { _visible = newValue } } }
        var size: CGSize { get { lock.withLock { _size } } set { lock.withLock { _size = newValue } } }
    }

    init(renderer: CoreRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func makeBackingLayer() -> CALayer {
        let l = CAMetalLayer()
        l.device = renderer.device
        l.pixelFormat = .bgra8Unorm
        l.isOpaque = false
        l.framebufferOnly = true
        l.maximumDrawableCount = 3
        return l
    }

    private var metal: CAMetalLayer? { layer as? CAMetalLayer }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        state.size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let w = window else { stop(); return }
        metal?.contentsScale = w.backingScaleFactor
        let update: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.updateVisibility() }
        }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main, using: update))
        }
        updateVisibility()
        startLoop()
    }

    private func updateVisibility() {
        guard let w = window else { state.visible = false; return }
        state.visible = w.isVisible && !w.isMiniaturized && w.occlusionState.contains(.visible)
    }

    private func startLoop() {
        guard timer == nil, let layer = metal else { return }
        let t = DispatchSource.makeTimerSource(queue: renderQueue)
        t.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        // the layer belongs to this view, but from here on only the render thread draws into it
        final class Target: @unchecked Sendable { let layer: CAMetalLayer; init(_ l: CAMetalLayer) { layer = l } }
        let target = Target(layer)
        let renderer = self.renderer, state = self.state
        t.setEventHandler { @Sendable in
            guard state.visible else { return }
            let size = state.size
            guard size.width > 0, size.height > 0 else { return }
            if target.layer.drawableSize != size { target.layer.drawableSize = size }
            renderer.render(to: target.layer)
        }
        t.resume()
        timer = t
    }

    private func stop() {
        timer?.cancel()
        timer = nil
    }

}
#endif

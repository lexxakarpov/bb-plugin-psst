import AppKit
import Metal
import QuartzCore

/// The light on the lower edge while the island listens. It lies there like the glow of something just below the
/// window, drifts slowly by itself, and rises a little with the voice; every sound runs from the middle to both sides.
/// It is there to be noticed from the corner of the eye, not to be looked at.
final class VoiceWaveView: LayerView {
    /// What is drawn, in points: above the edge and below it. The picture keeps its size and is stretched to the
    /// width of the island, so nothing is allocated while the window grows.
    private static let above: CGFloat = 32, below: CGFloat = 12, width: CGFloat = 640
    private let canvas = CAMetalLayer()
    private var link: CADisplayLink?
    private var on = false
    private var level: Float = 0
    /// How loud it was, the last first. It rises at once and sinks slowly.
    private var trail = [Float](repeating: 0, count: Wave.trail)
    private var shown: Float = 0, time: Float = .random(in: 0...100), last = 0.0

    override var isFlipped: Bool { true }

    override init() {
        super.init()
        canvas.device = Wave.shared?.device
        canvas.pixelFormat = .bgra8Unorm
        canvas.isOpaque = false
        canvas.contentsScale = 2
        canvas.drawableSize = CGSize(width: Self.width * 2, height: (Self.above + Self.below) * 2)
        canvas.isHidden = true
        layer?.addSublayer(canvas)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.frame = CGRect(x: 0, y: bounds.height - Self.above, width: bounds.width, height: Self.above + Self.below)
        CATransaction.commit()
    }

    func speak(_ next: Float?) {
        level = next ?? 0
        guard on != (next != nil) else { return }
        on = next != nil
        if on, link == nil, Wave.shared != nil {
            last = 0
            link = displayLink(target: self, selector: #selector(step(_:)))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link?.add(to: .main, forMode: .common)
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp, passed = Float(min(0.05, last > 0 ? now - last : 0.016))
        last = now
        shown += ((on ? 1 : 0) - shown) * min(1, passed * (on ? 6 : 9))
        // The sound moves on by a place every so often; between two places the shader blends.
        trail[0] += (level - trail[0]) * min(1, passed * (level > trail[0] ? 10 : 4))
        for place in stride(from: trail.count - 1, to: 0, by: -1) { trail[place] += (trail[place - 1] - trail[place]) * min(1, passed * 34) }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { time += passed * (0.45 + 0.35 * trail[4]) }
        if !on, shown < 0.01 {
            self.link?.invalidate()
            self.link = nil
            canvas.isHidden = true
            trail = [Float](repeating: 0, count: Wave.trail)
            return
        }
        if canvas.isHidden { canvas.isHidden = false }
        Wave.shared?.draw(on: canvas, Wave.Frame(size: SIMD2(Float(Self.width), Float(Self.above + Self.below)), edge: Float(Self.above), time: time, shown: shown), trail)
    }
    override func viewDidMoveToWindow() { if window == nil { link?.invalidate(); link = nil; on = false } }
}

/// Draws the light on the graphics card. The program is compiled once, before it is needed.
final class Wave: Sendable {
    static let trail = 24
    struct Frame { var size: SIMD2<Float>, edge: Float, time: Float, shown: Float }
    static let shared = Wave()
    let device: any MTLDevice
    private let queue: any MTLCommandQueue, pipeline: any MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.program, options: nil) else { return nil }
        let plan = MTLRenderPipelineDescriptor()
        plan.vertexFunction = library.makeFunction(name: "corner")
        plan.fragmentFunction = library.makeFunction(name: "light")
        plan.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: plan) else { return nil }
        (self.device, self.queue, self.pipeline) = (device, queue, pipeline)
    }

    func draw(on canvas: CAMetalLayer, _ frame: Frame, _ trail: [Float]) {
        guard let drawable = canvas.nextDrawable(), let commands = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        withUnsafeBytes(of: frame) { encoder.setFragmentBytes($0.baseAddress!, length: MemoryLayout<Frame>.stride, index: 0) }
        trail.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    private static let program = """
    #include <metal_stdlib>
    using namespace metal;
    struct Frame { float2 size; float edge; float time; float shown; };
    struct Spot { float4 place [[position]]; float2 at; };

    vertex Spot corner(uint index [[vertex_id]]) {
        float2 at = float2(index & 1, index >> 1);
        return { float4(at.x * 2 - 1, 1 - at.y * 2, 0, 1), at };
    }

    // Slow and never the same twice.
    static float drift(float x, float t) {
        return sin(x * 2.1 + t * 0.9) * 0.5 + sin(x * 3.7 - t * 1.3 + 1.7) * 0.3 + sin(x * 6.3 + t * 1.9 + 4.1) * 0.2;
    }
    static float heard(constant float *trail, float way) {
        float place = clamp(way, 0.0, 1.0) * \(Wave.trail - 2);
        int before = int(place);
        return mix(trail[before], trail[before + 1], smoothstep(0.0, 1.0, place - before));
    }

    fragment float4 light(Spot spot [[stage_in]], constant Frame &frame [[buffer(0)]], constant float *trail [[buffer(1)]]) {
        float2 at = spot.at * frame.size;
        float x = spot.at.x * 2 - 1, up = frame.edge - at.y, t = frame.time;
        // Gone long before the round corners begin.
        float ends = pow(saturate(1 - x * x * 1.35), 2.0);
        float voice = heard(trail, abs(x + 0.06 * drift(0.4, t * 0.7)));
        float sway = drift(x * 1.3, t);
        // How far the light reaches up at this place: a few points, so it never gets to the words above it.
        float reach = 1.6 + 0.4 * sway + voice * (4.2 + 1.6 * sway);
        float light = up >= 0 ? exp(-up / reach) * (0.34 + 0.30 * voice) : exp(up / 2.5) * (0.12 + 0.10 * voice);
        light *= ends * (up > 0 ? smoothstep(frame.edge, frame.edge * 0.4, up) : smoothstep(frame.edge - frame.size.y, 0.0, up));
        // A bit of noise, or the soft parts show steps.
        float grain = fract(sin(dot(at, float2(12.9898, 78.233)) + t) * 43758.5453) - 0.5;
        float all = saturate(1 - exp(-light * 1.25)) * frame.shown;
        all = saturate(all + grain * (1.6 / 255.0) * step(0.004, all));
        return float4(all);
    }
    """
}

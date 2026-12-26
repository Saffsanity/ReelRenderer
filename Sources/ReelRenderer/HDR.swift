// HDR.swift — an HDR film as a setting of a render (README, HDR). The ordinary picture is composed exactly as for the
// ordinary film, but in floating point; it is then turned into light, a scene's `shines` lift the light of what they
// cover, and the light stays linear and in floating point until the one step that writes it: BT.2020 primaries, the PQ
// curve, ten bits a channel. Nothing here runs unless a render asks for HDR.
import CoreImage
import CoreVideo
import Metal
import SwiftUI

struct HDRError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

/// Light in nits (candela per square metre), and the PQ curve (SMPTE ST 2084, ITU-R BT.2100) that writes it in a file.
enum Light {
    /// Where the ordinary film's white stands: ITU-R BT.2408's graphics white, and what Core Image takes PQ's own white for.
    static let white = 203.0
    /// How an Apple screen reads ordinary video: a level, 0 to 1, to this power is its share of white.
    static let screen = 1.961
    static let brightest = 10_000.0

    static func toPQ(_ nits: Double) -> Double {
        let p = pow(min(max(nits / brightest, 0), 1), 0.1593017578125)
        return pow((0.8359375 + 18.8515625 * p) / (1 + 18.6875 * p), 78.84375)
    }
    static func fromPQ(_ v: Double) -> Double {
        let p = pow(max(v, 0), 1 / 78.84375)
        return brightest * pow(max(p - 0.8359375, 0) / (18.8515625 - 18.6875 * p), 1 / 0.1593017578125)
    }
    /// The light `x` of the way (0 to 1) from one light to another in steps an eye finds equal, PQ's. For a scene whose
    /// lights stand for amounts: equal steps here look like equal steps on the screen.
    static func between(_ low: Double, _ high: Double, _ x: Double) -> Double {
        fromPQ(toPQ(low) + (toPQ(high) - toPQ(low)) * clamp01(x))
    }
    /// The nits of each of ten bits' 1,024 steps.
    static let steps: [Double] = (0..<1024).map { fromPQ(Double($0) / 1023) }
}

/// Something in a scene that shines: brighter than the ordinary film's white (203 nits) in an HDR film, and nothing at
/// all in the ordinary one. The scene draws the thing as always, in its base or its overlay, and says here where it
/// shines and how much.
///
/// `view` is the full canvas, drawn in white on nothing. Under its full white, what the picture shows in white stands at
/// `nits`; a colour keeps its colour and shines in proportion; black stays black, and so does dark type. Under a half
/// (grey, or half see-through) it is lifted by half the stops, so a soft edge falls off evenly to the eye.
struct Shine {
    var view: AnyView
    var nits: Double
    /// Which layer shines. A base's shine is blurred, scaled and dimmed with it, and what the overlay draws over it
    /// covers it; an overlay's shine lies on top.
    var layer: Layer = .base
    enum Layer { case base, overlay }

    init(_ view: some View, nits: Double, layer: Layer = .base) {
        self.view = AnyView(view)
        self.nits = nits
        self.layer = layer
    }
    var stops: Double { log2(nits / Light.white) }
}

struct HDRSettings {
    /// The most any colour channel of a pixel may reach, and the screen the file says it was made for.
    var peak = 1000.0

    func check(_ shines: [Shine]) throws {
        for s in shines where !(s.nits >= Light.white && s.nits <= peak) {
            throw HDRError(String(format: "a scene shines at %.0f nits: it can be from %.0f, the ordinary white, to the film's peak, %.0f (--peak)", s.nits, Light.white, peak))
        }
    }
    init(peak: Double = 1000) throws {
        guard peak >= Light.white, peak <= Light.brightest else {
            throw HDRError(String(format: "--peak is from %.0f to %.0f nits", Light.white, Light.brightest))
        }
        self.peak = peak
    }
}

/// The last step of an HDR frame, on the GPU, in 32-bit floating point: light to BT.2020, PQ and ten bits.
final class LightFinish {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipe: MTLComputePipelineState
    /// TEST ONLY: `REEL_HDR_OFF=1.05` makes every light 5 % too strong, to see `hdrtest` fail. Never a delivered render.
    static let testFactor = ProcessInfo.processInfo.environment["REEL_HDR_OFF"].map { Float($0) ?? 1 } ?? 1

    private struct Frame { var peak: Float; var white: Float; var screen: Float; var off: Float; var index: UInt32; var isLight: UInt32; var shines: UInt32 }

    init() throws {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { throw HDRError("no GPU") }
        device = d; queue = q
        let library = try d.makeLibrary(source: Self.source, options: nil)
        pipe = try d.makeComputePipelineState(function: library.makeFunction(name: "finish")!)
    }

    static func buffer(_ width: Int, _ height: Int, _ format: OSType) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:], kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ] as CFDictionary, &pb)
        guard let pb else { throw HDRError("no pixel buffer of \(width) × \(height)") }
        return pb
    }

    private func texture(_ pb: CVPixelBuffer, _ usage: MTLTextureUsage) throws -> MTLTexture {
        let formats: [OSType: MTLPixelFormat] = [kCVPixelFormatType_128RGBAFloat: .rgba32Float, kCVPixelFormatType_64RGBAHalf: .rgba16Float,
                                                 kCVPixelFormatType_ARGB2101010LEPacked: .bgr10a2Unorm]
        guard let format = formats[CVPixelBufferGetPixelFormatType(pb)], let surface = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() else {
            throw HDRError("a pixel buffer the HDR step cannot read")
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb), mipmapped: false)
        d.usage = usage; d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d, iosurface: surface, plane: 0) else { throw HDRError("no texture for a pixel buffer") }
        return t
    }

    /// `picture`: the ordinary picture's levels (`isLight` false), with `shines`, the stops each pixel is lifted by; or
    /// linear light with BT.709 primaries, 1 at the ordinary white, beyond it for what shines, below 0 for the colours
    /// outside BT.709 (`isLight` true). `out`: a ten-bit buffer, l10r.
    func run(_ picture: CVPixelBuffer, isLight: Bool, shines: CVPixelBuffer?, settings: HDRSettings, frame: Int, into out: CVPixelBuffer) throws {
        let a = try texture(picture, .shaderRead), b = try shines.map { try texture($0, .shaderRead) }, o = try texture(out, .shaderWrite)
        var f = Frame(peak: Float(settings.peak), white: Float(Light.white), screen: Float(Light.screen), off: Self.testFactor,
                      index: UInt32(truncatingIfNeeded: frame), isLight: isLight ? 1 : 0, shines: b == nil ? 0 : 1)
        guard let c = queue.makeCommandBuffer(), let e = c.makeComputeCommandEncoder() else { throw HDRError("the GPU takes no work") }
        e.setComputePipelineState(pipe)
        e.setTexture(a, index: 0); e.setTexture(b ?? a, index: 1); e.setTexture(o, index: 2)
        e.setBytes(&f, length: MemoryLayout<Frame>.stride, index: 0)
        e.dispatchThreads(MTLSize(width: o.width, height: o.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 8, depth: 1))
        e.endEncoding(); c.commit(); c.waitUntilCompleted()
        if c.status != .completed { throw c.error ?? HDRError("the GPU stopped") }
        for (key, value) in Self.tags { CVBufferSetAttachment(out, key, value, .shouldPropagate) }
    }

    static let tags: [(CFString, CFString)] = [
        (kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020),
        (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ),
        (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020),
    ]

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Frame { float peak, white, screen, off; uint index, isLight, shines; };
    constant float3 LUMA = float3(0.2126, 0.7152, 0.0722);
    constant float3x3 TO_2020 = float3x3(float3(0.627404, 0.069097, 0.016391), float3(0.329283, 0.919540, 0.088013), float3(0.043313, 0.011362, 0.895595));
    constant float3 LUMA_2020 = float3(0.2627, 0.6780, 0.0593);
    static float3 toPQ(float3 nits) {
        float3 p = precise::pow(clamp(nits / 10000, 0.0, 1.0), 0.1593017578125);
        return precise::pow((0.8359375 + 18.8515625 * p) / (1 + 18.6875 * p), 78.84375);
    }
    static float noise(uint2 id, uint seed) {
        uint h = id.x * 0x9E3779B1u ^ (id.y * 0x85EBCA77u + seed * 0xC2B2AE3Du);
        h ^= h >> 15; h *= 0x2C1B3C6Du; h ^= h >> 12; h *= 0x297A2D39u; h ^= h >> 15;
        return (float(h & 0xFFFF) + float(h >> 16)) / 65535 - 1;                     // triangular, -1 to 1
    }
    kernel void finish(uint2 id [[thread_position_in_grid]], texture2d<float, access::read> picture [[texture(0)]],
                       texture2d<float, access::read> shines [[texture(1)]], texture2d<float, access::write> out [[texture(2)]], constant Frame &f [[buffer(0)]]) {
        float3 light = picture.read(id).rgb;                                         // linear from here on, 1 at the ordinary white
        if (!f.isLight) light = precise::pow(clamp(light, 0.0, 1.0), f.screen) * (f.shines ? exp2(max(shines.read(id).r, 0.0)) : 1.0);
        float3 wide = max(TO_2020 * light, 0.0) * f.white * f.off;                   // nits, BT.2020's primaries
        // A colour past the peak goes toward white and keeps its light; it does not go dark.
        float most = max(wide.r, max(wide.g, wide.b)), y = dot(wide, LUMA_2020), top = f.peak;
        if (most > top) wide = y < top ? mix(float3(y), wide, (top - y) / (most - y)) : float3(top);
        // A dither of one step of the ten bits, everywhere but in black.
        float3 v = toPQ(wide), by = float3(noise(id, f.index * 3), noise(id, f.index * 3 + 1), noise(id, f.index * 3 + 2));
        float near = smoothstep(0.0, 0.014, toPQ(float3(y)).x);
        float limit = floor(toPQ(float3(f.peak)).x * 1023 + 0.0005);
        out.write(float4(clamp(floor(v * 1023 + by * near + 0.5), 0.0, limit) / 1023, 1), id);
    }
    """
}

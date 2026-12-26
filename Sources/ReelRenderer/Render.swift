// Render.swift — per-frame composition: SwiftUI (ImageRenderer) layers into IOSurface buffers, then a
// GPU Core Image pass for the rack focus, the grain and the vignette (§3.6), into the writer's buffers.
import AVFoundation
import CoreImage
import CoreVideo
import Metal
import SwiftUI
import VideoToolbox

/// What a shot hands the compositor for one frame.
struct FrameLayers {
    var base: AnyView                          // full canvas, opaque (black where empty)
    var rack: Rack? = nil                      // rack focus applied to `base` on the GPU
    var overlay: AnyView? = nil                // sharp layer over the (racked) base: type
    var baseBlur: Double = 0                   // extra GPU blur of the base (S19's background)
    var grain = true
    var vignette = true
    /// A second base to mix in (cross-dissolves), with its weight.
    var mix: (AnyView, Double)? = nil
    /// What shines in an HDR film (HDR.swift). The ordinary film never looks at it.
    var shines: [Shine] = []
}

struct Rack { var blur: Double; var brightness: Double; var scale: Double }

/// §3.5 rack focus: blur 0→28, brightness 1→0.32, scale 1→0.97 over 0.30 s appleOut.
func rackState(_ t: Double, start: Double) -> Rack {
    let p = ease(t, start, 0.30, .appleOut)
    return Rack(blur: 28 * p, brightness: 1 - 0.68 * p, scale: 1 - 0.03 * p)
}

@MainActor
final class Compositor {
    let ci: CIContext
    let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private var bufA: CVPixelBuffer!
    private var bufB: CVPixelBuffer!
    private var bufC: CVPixelBuffer!
    /// Set for an HDR film: the layers are drawn and composed in floating point, and `composeHDR` finishes a frame.
    let hdr: HDRSettings?
    private var light: HDRPass?
    private let renderer = ImageRenderer(content: AnyView(EmptyView()))
    private(set) var vignette: CIImage!
    private var grainTiles: [CIImage] = []
    private var ditherTiles: [CIImage] = []
    var grainAmplitude: Double = 3      // ±n/255 around mid-grey, soft-light
    var dither = true                   // ±1.5/255 before the 8-bit write, faded out toward pure black
    /// Additive dither scaled by the pixel's luma (0 at pure black, full from 12/255), so the glows'
    /// 8-bit steps break up while #000 stays #000.
    private let ditherKernel = CIColorKernel(source: """
        kernel vec4 sillDither(__sample img, __sample noise) {
            float luma = dot(img.rgb, vec3(0.2126, 0.7152, 0.0722));
            float m = clamp(luma * 21.0, 0.0, 1.0);
            return vec4(img.rgb + (noise.rgb - 0.5) * m, img.a);
        }
        """)

    init(hdr: HDRSettings? = nil) {
        self.hdr = hdr
        let device = MTLCreateSystemDefaultDevice()!
        var options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            .cacheIntermediates: false,
        ]
        if hdr != nil { options[.workingFormat] = CIFormat.RGBAf.rawValue; dither = false }      // HDR dithers its own ten bits
        ci = CIContext(mtlDevice: device, options: options)
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(Stage.size)
        bufA = makeBuffer(); bufB = makeBuffer(); bufC = makeBuffer()
        buildVignette()
        buildGrain()
    }

    private func makeBuffer() -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, Stage.width, Stage.height, hdr == nil ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_64RGBAHalf, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ] as CFDictionary, &pb)
        return pb!
    }

    /// Radial darkening, 0 % at the centre to 18 % at the corners (quadratic).
    private func buildVignette() {
        let w = Stage.width, h = Stage.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let cx = Double(w) / 2, cy = Double(h) / 2, R = (cx * cx + cy * cy).squareRoot()
        for y in 0..<h {
            for x in 0..<w {
                let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy
                let r = (dx * dx + dy * dy).squareRoot() / R
                let a = 0.18 * r * r
                px[(y * w + x) * 4 + 3] = UInt8((a * 255).rounded())      // black, premultiplied
            }
        }
        let provider = CGDataProvider(data: Data(px) as CFData)!
        let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: sRGB,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        vignette = CIImage(cgImage: cg)
    }

    /// Eight 512×512 monochrome noise tiles around mid-grey (triangular distribution, ±amplitude/255),
    /// and eight RGB dither tiles (±1.5/255, triangular) stored in float so no step is lost.
    private func buildGrain() {
        grainTiles = []
        ditherTiles = []
        var drng = SplitMix64(seed: 0xD17E)
        for _ in 0..<8 {
            var px = [Float](repeating: 1, count: 512 * 512 * 4)
            for i in 0..<(512 * 512) {
                for c in 0..<3 {
                    let u = Double(drng.next() % 100_000) / 100_000, v = Double(drng.next() % 100_000) / 100_000
                    px[i * 4 + c] = Float(0.5 + (u + v - 1) * 1.5 / 255)
                }
            }
            let data = Data(bytes: px, count: px.count * 4)
            ditherTiles.append(CIImage(bitmapData: data, bytesPerRow: 512 * 16, size: CGSize(width: 512, height: 512),
                                       format: .RGBAf, colorSpace: nil))
        }
        var rng = SplitMix64(seed: 0x5111)
        for _ in 0..<8 {
            var px = [UInt8](repeating: 255, count: 512 * 512 * 4)
            for i in 0..<(512 * 512) {
                let u = Double(rng.next() % 10_000) / 10_000, v = Double(rng.next() % 10_000) / 10_000
                let n = (u + v - 1) * grainAmplitude           // triangular in [−a, a]
                let g = UInt8(max(0, min(255, (128 + n).rounded())))
                px[i * 4] = g; px[i * 4 + 1] = g; px[i * 4 + 2] = g
            }
            let provider = CGDataProvider(data: Data(px) as CFData)!
            let cg = CGImage(width: 512, height: 512, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512 * 4, space: sRGB,
                             bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                             provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
            grainTiles.append(CIImage(cgImage: cg))
        }
    }

    /// Renders a SwiftUI view into a buffer (cleared to transparent, or black when `opaque`).
    func draw(_ view: AnyView, into pb: CVPixelBuffer, opaque: Bool) {
        CVPixelBufferLockBaseAddress(pb, [])
        let ctx = hdr == nil
            ? CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Stage.width, height: Stage.height,
                        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            : CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Stage.width, height: Stage.height,
                        bitsPerComponent: 16, bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)!
        if opaque {
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(origin: .zero, size: Stage.size))
        } else {
            ctx.clear(CGRect(origin: .zero, size: Stage.size))
        }
        ctx.interpolationQuality = .high
        // 0.6.0: glyphs at their exact fractional positions wherever Core Graphics draws text (the reel's type is
        // glyph outlines, GlyphText.swift; this covers any text Core Text draws itself, such as an emoji's bitmap).
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSubpixelQuantization(false)
        ctx.setShouldSubpixelQuantizeFonts(false)
        renderer.content = view
        renderer.render { _, render in render(ctx) }
        if hdr != nil { HDRPass.hold(pb) }
        CVPixelBufferUnlockBaseAddress(pb, [])
    }

    /// Composes one frame into `out` (a writer pool buffer).
    func compose(_ layers: FrameLayers, frame index: Int, into out: CVPixelBuffer) {
        let img = composeImage(layers, frame: index)
        let canvas = CGRect(origin: .zero, size: Stage.size)
        ci.render(img, to: out, bounds: canvas, colorSpace: sRGB)
    }

    /// The finished frame as a Core Image graph (SwiftUI layers already drawn into buffers).
    func composeImage(_ layers: FrameLayers, frame index: Int) -> CIImage {
        TypeProbe.shared.set { $0.layer = .base }              // typecheck: which layer each glyph is drawn in
        draw(layers.base, into: bufA, opaque: true)
        var img = CIImage(cvPixelBuffer: bufA, options: [.colorSpace: sRGB])
        let canvas = CGRect(origin: .zero, size: Stage.size)
        if let (other, w) = layers.mix, w > 0.001 {
            TypeProbe.shared.set { $0.layer = .mix }
            draw(other, into: bufC, opaque: true)
            let b = CIImage(cvPixelBuffer: bufC, options: [.colorSpace: sRGB])
            img = CIFilter(name: "CIDissolveTransition", parameters: [kCIInputImageKey: img, kCIInputTargetImageKey: b,
                                                                      kCIInputTimeKey: w])!.outputImage!.cropped(to: canvas)
        }
        if layers.baseBlur > 0.05 {
            img = img.clampedToExtent().applyingGaussianBlur(sigma: layers.baseBlur).cropped(to: canvas)
        }
        if let r = layers.rack, r.blur > 0.01 || r.scale < 0.9999 || r.brightness < 0.9999 {
            if abs(r.scale - 1) > 1e-5 {
                let s = CGFloat(r.scale)
                img = img.transformed(by: CGAffineTransform(translationX: 960, y: 540).scaledBy(x: s, y: s).translatedBy(x: -960, y: -540))
                    .composited(over: CIImage(color: .black).cropped(to: canvas))
            }
            if r.blur > 0.01 {
                img = img.clampedToExtent().applyingGaussianBlur(sigma: r.blur).cropped(to: canvas)
            }
            let b = CGFloat(r.brightness)
            img = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: b, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: b, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        }
        if let overlay = layers.overlay {
            TypeProbe.shared.set { $0.layer = .overlay }
            draw(overlay, into: bufB, opaque: false)
            let o = CIImage(cvPixelBuffer: bufB, options: [.colorSpace: sRGB])
            img = o.composited(over: img)
        }
        if layers.vignette { img = vignette.composited(over: img) }
        if layers.grain {
            var rng = SplitMix64(seed: UInt64(index) &* 0x9E3779B97F4A7C15 &+ 7)
            let ox = CGFloat(rng.next() % 512), oy = CGFloat(rng.next() % 512)
            let tile = grainTiles[index % 8]
            // Tile the 512² noise across the canvas from a random offset.
            var tiled = CIImage.empty()
            var ty: CGFloat = -oy
            while ty < CGFloat(Stage.height) {
                var tx: CGFloat = -ox
                while tx < CGFloat(Stage.width) {
                    tiled = tile.transformed(by: CGAffineTransform(translationX: tx, y: ty)).composited(over: tiled)
                    tx += 512
                }
                ty += 512
            }
            tiled = tiled.cropped(to: canvas)
            img = tiled.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: canvas)
        }
        if dither, let k = ditherKernel {
            var rng = SplitMix64(seed: UInt64(index) &* 0xA24BAED4963EE407 &+ 3)
            let ox = CGFloat(rng.next() % 512), oy = CGFloat(rng.next() % 512)
            var noise = CIImage.empty()
            var ty: CGFloat = -oy
            while ty < CGFloat(Stage.height) {
                var tx: CGFloat = -ox
                while tx < CGFloat(Stage.width) {
                    noise = ditherTiles[(index + 3) % 8].transformed(by: CGAffineTransform(translationX: tx, y: ty)).composited(over: noise)
                    tx += 512
                }
                ty += 512
            }
            if let d = k.apply(extent: canvas, arguments: [img, noise.cropped(to: canvas)]) { img = d }
        }
        return img.cropped(to: canvas)
    }

    /// One frame of an HDR film into `out`, a ten-bit buffer (HDR.swift): the ordinary picture in floating point, turned
    /// into light, and lifted where the scene shines.
    func composeHDR(_ layers: FrameLayers, frame index: Int, into out: CVPixelBuffer) throws {
        guard let hdr else { throw HDRError("this compositor draws the ordinary film") }
        try hdr.check(layers.shines)
        if light == nil { light = try HDRPass() }
        let pass = light!, canvas = CGRect(origin: .zero, size: Stage.size)
        ci.render(composeImage(layers, frame: index), to: pass.picture, bounds: canvas, colorSpace: sRGB)
        // Each shine is drawn as the stops it lifts by; where two overlap, the brighter one counts.
        var stops: CIImage?
        for (k, shine) in layers.shines.enumerated() where shine.stops > 0 {
            if pass.drawn.count == k { pass.drawn.append(makeBuffer()) }
            draw(shine.view, into: pass.drawn[k], opaque: true)
            var img = CIImage(cvPixelBuffer: pass.drawn[k], options: [.colorSpace: sRGB])
            var share = shine.stops
            if shine.layer == .base {
                if layers.baseBlur > 0.05 { img = img.clampedToExtent().applyingGaussianBlur(sigma: layers.baseBlur).cropped(to: canvas) }
                if let r = layers.rack {                      // its brightness is in the picture already
                    let s = CGFloat(r.scale)
                    img = img.transformed(by: CGAffineTransform(translationX: 960, y: 540).scaledBy(x: s, y: s).translatedBy(x: -960, y: -540))
                        .composited(over: CIImage(color: .black).cropped(to: canvas))
                    if r.blur > 0.01 { img = img.clampedToExtent().applyingGaussianBlur(sigma: r.blur).cropped(to: canvas) }
                }
                if let (_, w) = layers.mix { share *= 1 - clamp01(w) }
                if layers.overlay != nil {                    // still in its buffer from composeImage
                    let cover = CIImage(cvPixelBuffer: bufB, options: [.colorSpace: sRGB])
                    img = img.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: cover])
                        .composited(over: CIImage(color: .black).cropped(to: canvas))
                }
            }
            let k = CGFloat(share), row = CIVector(x: 0.2126 * k, y: 0.7152 * k, z: 0.0722 * k, w: 0)
            img = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": row, "inputGVector": row, "inputBVector": row,
                                                                   "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            stops = stops.map { img.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? img
        }
        if let stops { ci.render(stops.cropped(to: canvas), to: pass.stops, bounds: canvas, colorSpace: sRGB) }
        try pass.finish.run(pass.picture, isLight: false, shines: stops == nil ? nil : pass.stops, settings: hdr, frame: index, into: out)
    }

    /// An HDR frame as a 16-bit picture in PQ, to look at on a screen that shows HDR.
    func stillHDR(_ layers: FrameLayers, frame index: Int) throws -> CGImage {
        let out = try LightFinish.buffer(Stage.width, Stage.height, kCVPixelFormatType_ARGB2101010LEPacked)
        try composeHDR(layers, frame: index, into: out)
        return try LightReading.picture(out)
    }

    /// Renders layers to a CGImage (for stills and checks), with the same finish.
    func still(_ layers: FrameLayers, frame index: Int) -> CGImage {
        let img = composeImage(layers, frame: index)
        return ci.createCGImage(img, from: CGRect(origin: .zero, size: Stage.size), format: .RGBA8, colorSpace: sRGB)!
    }
}

/// What an HDR compositor keeps between frames.
final class HDRPass {
    let finish: LightFinish
    let picture: CVPixelBuffer, stops: CVPixelBuffer
    var drawn: [CVPixelBuffer] = []
    /// Holds a layer's half floats between 0 and 1, as eight bits do by themselves: light added to light (`.plusLighter`)
    /// stops at white in the ordinary film, before the grain and the vignette, and so it has to here. By their bits: half
    /// floats are in order, 0x3C00 is 1, and from 0x8000 on they are below 0.
    static func hold(_ pb: CVPixelBuffer) {
        let w = CVPixelBufferGetWidth(pb) * 4, row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!
        for y in 0..<CVPixelBufferGetHeight(pb) {
            let p = (base + y * row).assumingMemoryBound(to: UInt16.self)
            for x in 0..<w { let v = p[x]; p[x] = v >= 0x8000 ? 0 : min(v, 0x3C00) }
        }
    }
    init() throws {
        finish = try LightFinish()
        picture = try LightFinish.buffer(Stage.width, Stage.height, kCVPixelFormatType_128RGBAFloat)
        stops = try LightFinish.buffer(Stage.width, Stage.height, kCVPixelFormatType_128RGBAFloat)
    }
}

/// What a render hands its frames to: the ordinary film's writer below, or the HDR film's (HDRWriter.swift).
protocol FrameWriter {
    func append(frame index: Int, fill: (CVPixelBuffer) throws -> Void) throws
    func finish() throws
}

/// The writer of a render's film, ordinary or HDR.
func filmWriter(_ url: URL, hdr: HDRSettings?, keyframes: Set<Int> = []) throws -> FrameWriter {
    if let hdr { return try HDRWriter(url: url, width: Stage.width, height: Stage.height, settings: hdr) }
    return try VideoWriter(url: url, keyframes: keyframes)
}

struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

// MARK: - Writer (§1: H.264 High, 24 Mbps, keyframe every 120, no reordering, BT.709)

final class VideoWriter: FrameWriter {
    let writer: AVAssetWriter
    /// v2 final: Apple's software H.264 encoder by default, so a render never competes with Sill.app (which
    /// shares the Mac's hardware encoder, and whose hardware session hung twice during the captures).
    /// `SILL_HW_ENCODER=1` goes back to VideoToolbox's default (hardware) choice.
    static let software = ProcessInfo.processInfo.environment["SILL_HW_ENCODER"] == nil
    static let softwareEncoderID = "com.apple.videotoolbox.videoencoder.h264"

    // v3.1's path: AVAssetWriter compresses (no way to ask for a key frame on a given frame).
    private var input: AVAssetWriterInput!
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor!

    // v4.1's path (`keyframes` given): the same software encoder through a VTCompressionSession, with the same settings,
    // its samples written as they are; a key frame is forced on each frame in `keyframes`. The 0.6 film ends on 0.47 s of
    // true black after the sill line retracts: with AVAssetWriter the encoder left the faint glow's last near-black
    // blocks skipped there (luma 15 and 17 where 16 is wanted), and v4 was clean only because a key frame fell in its
    // tail by chance; a key frame on the first all-black frame makes the black exact.
    private var session: VTCompressionSession?
    private var forced: Set<Int> = []
    private let lock = NSLock()
    private var encoded: [CMSampleBuffer] = []
    private var encodeError: OSStatus = noErr
    private var passthrough: AVAssetWriterInput?

    init(url: URL, keyframes: Set<Int> = []) throws {
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        print("video encoder: \(VideoWriter.software ? "software H.264 (\(VideoWriter.softwareEncoderID))" : "VideoToolbox default (hardware H.264)")")
        if keyframes.isEmpty {
            var settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Stage.width,
                AVVideoHeightKey: Stage.height,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 24_000_000,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
                    AVVideoMaxKeyFrameIntervalKey: 120,
                    AVVideoExpectedSourceFrameRateKey: 60,
                    AVVideoAllowFrameReorderingKey: false,
                ],
            ]
            if VideoWriter.software {
                settings[AVVideoEncoderSpecificationKey] = [
                    kVTVideoEncoderSpecification_EncoderID as String: VideoWriter.softwareEncoderID,
                    kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false,
                ] as [String: Any]
            }
            input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Stage.width,
                kCVPixelBufferHeightKey as String: Stage.height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ])
            writer.add(input)
            guard writer.startWriting() else { throw writer.error ?? NSError(domain: "Writer", code: 1) }
            writer.startSession(atSourceTime: .zero)
            return
        }
        forced = keyframes
        let spec: [String: Any] = VideoWriter.software ? [
            kVTVideoEncoderSpecification_EncoderID as String: VideoWriter.softwareEncoderID,
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false,
        ] : [:]
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Stage.width,
            kCVPixelBufferHeightKey as String: Stage.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        var s: VTCompressionSession?
        let created = VTCompressionSessionCreate(allocator: nil, width: Int32(Stage.width), height: Int32(Stage.height),
                                                 codecType: kCMVideoCodecType_H264, encoderSpecification: spec as CFDictionary,
                                                 imageBufferAttributes: attributes as CFDictionary, compressedDataAllocator: nil,
                                                 outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        guard created == noErr, let session = s else {
            throw NSError(domain: "Writer", code: 5, userInfo: [NSLocalizedDescriptionKey: "VTCompressionSessionCreate \(created)"])
        }
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_H264EntropyMode: kVTH264EntropyMode_CABAC,
            kVTCompressionPropertyKey_AverageBitRate: 24_000_000,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 120,
            kVTCompressionPropertyKey_ExpectedFrameRate: 60,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ]
        for (k, v) in properties {
            let st = VTSessionSetProperty(session, key: k, value: v as CFTypeRef)
            guard st == noErr else { throw NSError(domain: "Writer", code: 6, userInfo: [NSLocalizedDescriptionKey: "VTSessionSetProperty \(k) \(st)"]) }
        }
        VTCompressionSessionPrepareToEncodeFrames(session)
        self.session = session
        print("video encoder: through a compression session, key frames forced at \(keyframes.sorted().map(String.init).joined(separator: ", "))")
    }

    func append(frame index: Int, fill: (CVPixelBuffer) throws -> Void) throws {
        if let session {
            guard let pool = VTCompressionSessionGetPixelBufferPool(session) else {
                throw NSError(domain: "Writer", code: 2, userInfo: [NSLocalizedDescriptionKey: "no pixel buffer pool"])
            }
            var pb: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let buffer = pb else {
                throw NSError(domain: "Writer", code: 2, userInfo: [NSLocalizedDescriptionKey: "no pixel buffer"])
            }
            VideoWriter.tag(buffer)
            try fill(buffer)
            let options: CFDictionary? = forced.contains(index) ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary : nil
            let st = VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: CMTime(value: CMTimeValue(index), timescale: 60),
                                                     duration: CMTime(value: 1, timescale: 60), frameProperties: options, infoFlagsOut: nil) { [weak self] status, _, sample in
                guard let self else { return }
                self.lock.lock()
                if status != noErr { self.encodeError = status } else if let sample { self.encoded.append(sample) }
                self.lock.unlock()
            }
            guard st == noErr else { throw NSError(domain: "Writer", code: 3, userInfo: [NSLocalizedDescriptionKey: "VTCompressionSessionEncodeFrame \(st)"]) }
            try drain()
            return
        }
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.001) }
        var pb: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let buffer = pb else {
            throw NSError(domain: "Writer", code: 2, userInfo: [NSLocalizedDescriptionKey: "no pixel buffer"])
        }
        VideoWriter.tag(buffer)
        try fill(buffer)
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 60)) else {
            throw writer.error ?? NSError(domain: "Writer", code: 3)
        }
    }

    private static func tag(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    /// The compression session's path: writes every sample the encoder has finished, in order (it reorders nothing),
    /// starting the file with the first one's format.
    private func drain() throws {
        lock.lock()
        let ready = encoded
        encoded.removeAll(keepingCapacity: true)
        let err = encodeError
        lock.unlock()
        if err != noErr { throw NSError(domain: "Writer", code: 7, userInfo: [NSLocalizedDescriptionKey: "encoder \(err)"]) }
        for sample in ready {
            if passthrough == nil {
                let i = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: CMSampleBufferGetFormatDescription(sample))
                i.expectsMediaDataInRealTime = false
                writer.add(i)
                guard writer.startWriting() else { throw writer.error ?? NSError(domain: "Writer", code: 1) }
                writer.startSession(atSourceTime: .zero)
                passthrough = i
            }
            while !passthrough!.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.001) }
            guard passthrough!.append(sample) else { throw writer.error ?? NSError(domain: "Writer", code: 3) }
        }
    }

    func finish() throws {
        if let session {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            try drain()
            VTCompressionSessionInvalidate(session)
            self.session = nil
            passthrough?.markAsFinished()
        } else {
            input.markAsFinished()
        }
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        if writer.status != .completed { throw writer.error ?? NSError(domain: "Writer", code: 4) }
    }
}

func writePNG(_ image: CGImage, to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

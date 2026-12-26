// HDRLight.swift — reading light back: out of a frame as it was drawn, or out of a finished film, HDR or ordinary. And
// `hdr-encode`, which takes light from another program and makes the film.
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation

/// One frame's light: what a ten-bit HDR buffer holds, or what an Apple screen makes of an ordinary one (white at 203).
struct LightReading {
    let width: Int, height: Int
    /// Red, green and blue of each pixel in nits; an HDR frame's by BT.2020's primaries, an ordinary one's by BT.709's.
    private(set) var nits: [Float]
    let hdr: Bool

    private static let hdrSteps = Light.steps.map(Float.init)
    private static let plainSteps = (0..<256).map { Float(pow(Double($0) / 255, Light.screen) * Light.white) }

    private static func pixels(_ pb: CVPixelBuffer, _ body: (Int, UInt32) -> Void) throws {
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { throw HDRError("a frame cannot be read") }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
        for y in 0..<h {
            let p = (base + y * row).assumingMemoryBound(to: UInt32.self)
            for x in 0..<w { body(y * w + x, UInt32(littleEndian: p[x])) }
        }
    }

    init(_ pb: CVPixelBuffer) throws {
        width = CVPixelBufferGetWidth(pb); height = CVPixelBufferGetHeight(pb)
        let format = CVPixelBufferGetPixelFormatType(pb)
        guard format == kCVPixelFormatType_ARGB2101010LEPacked || format == kCVPixelFormatType_32BGRA else { throw HDRError("a frame in a format the check does not read") }
        hdr = format == kCVPixelFormatType_ARGB2101010LEPacked
        let bits: UInt32 = hdr ? 10 : 8, mask: UInt32 = hdr ? 1023 : 255, table = hdr ? Self.hdrSteps : Self.plainSteps
        var all = [Float](repeating: 0, count: width * height * 3)
        try all.withUnsafeMutableBufferPointer { a in
            try Self.pixels(pb) { i, v in
                a[i * 3] = table[Int(v >> (2 * bits) & mask)]; a[i * 3 + 1] = table[Int(v >> bits & mask)]; a[i * 3 + 2] = table[Int(v & mask)]
            }
        }
        nits = all
    }

    /// The brightest pixel of an HDR frame and the average of all, both by a pixel's strongest channel. (Quick: every frame of a film goes by here.)
    static func level(_ pb: CVPixelBuffer) throws -> (pixel: Double, frame: Double) {
        var count = [Int](repeating: 0, count: 1024)
        try count.withUnsafeMutableBufferPointer { c in try pixels(pb) { _, v in c[Int(max(v >> 20 & 1023, max(v >> 10 & 1023, v & 1023)))] += 1 } }
        let sum = zip(count, Light.steps).reduce(0) { $0 + Double($1.0) * $1.1 }
        return (Light.steps[count.lastIndex { $0 > 0 } ?? 0], sum / Double(CVPixelBufferGetWidth(pb) * CVPixelBufferGetHeight(pb)))
    }

    /// The light (luminance) of a pixel.
    private func light(_ i: Int) -> Float {
        hdr ? nits[i * 3] * 0.2627 + nits[i * 3 + 1] * 0.6780 + nits[i * 3 + 2] * 0.0593 : nits[i * 3] * 0.2126 + nits[i * 3 + 1] * 0.7152 + nits[i * 3 + 2] * 0.0722
    }
    /// A part of the frame, in its pixels from the top left: its brightest part (all but the topmost half per cent of its
    /// pixels, so no single one decides), its average and its darkest pixel, as light.
    func spot(_ r: CGRect) -> (bright: Double, average: Double, dark: Double) {
        let r = r.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !r.isEmpty else { return (0, 0, 0) }
        var all: [Float] = []
        for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) { all.append(light(y * width + x)) } }
        all.sort()
        return (Double(all[Int(Double(all.count - 1) * 0.995)]), all.reduce(0) { $0 + Double($1) } / Double(all.count), Double(all[0]))
    }
    /// The average of each channel over a part of the frame.
    func colour(_ r: CGRect) -> [Double] {
        var sum = [0.0, 0, 0], n = 0.0
        for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) { for c in 0..<3 { sum[c] += Double(nits[(y * width + x) * 3 + c]) }; n += 1 } }
        return sum.map { $0 / n }
    }

    /// A ten-bit HDR frame as a 16-bit picture that says it is PQ.
    static func picture(_ pb: CVPixelBuffer) throws -> CGImage {
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        var out = [UInt16](repeating: 0xFFFF, count: w * h * 4)
        try out.withUnsafeMutableBufferPointer { o in
            try pixels(pb) { i, v in for c in 0..<3 { let x = v >> UInt32(20 - 10 * c) & 1023; o[i * 4 + c] = UInt16((x * 65_535 + 511) / 1023) } }
        }
        let data = out.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let space = CGColorSpace(name: CGColorSpace.itur_2100_PQ), let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: w * 8, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { throw HDRError("no picture of an HDR frame") }
        return image
    }
}

/// A finished film's light: what it says of itself, and its frames one after another.
final class FilmLight {
    let hdr: Bool, says: String, size: CGSize, level: (pixel: Int, frame: Int)?, screen: Double?, wrong: [String]
    private let asset: AVURLAsset, track: AVAssetTrack

    init(_ url: URL) throws {
        let asset = AVURLAsset(url: url)
        guard let track = try loadSync({ try await asset.loadTracks(withMediaType: .video).first }),
              let format = try loadSync({ try await track.load(.formatDescriptions) }).first else { throw HDRError("no picture in \(url.lastPathComponent)") }
        self.asset = asset; self.track = track
        size = try loadSync { try await track.load(.naturalSize) }
        func get(_ k: CFString) -> Any? { CMFormatDescriptionGetExtension(format, extensionKey: k) }
        let primaries = get(kCMFormatDescriptionExtension_ColorPrimaries) as? String ?? "?", transfer = get(kCMFormatDescriptionExtension_TransferFunction) as? String ?? "?"
        let matrix = get(kCMFormatDescriptionExtension_YCbCrMatrix) as? String ?? "?"
        hdr = transfer == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String
        let l = get(kCMFormatDescriptionExtension_ContentLightLevelInfo) as? Data, m = get(kCMFormatDescriptionExtension_MasteringDisplayColorVolume) as? Data
        level = l.flatMap { d in d.count == 4 ? (Int(d[d.startIndex]) << 8 | Int(d[d.startIndex + 1]), Int(d[d.startIndex + 2]) << 8 | Int(d[d.startIndex + 3])) : nil }
        screen = m.flatMap { d in d.count == 24 ? Double(d[(d.startIndex + 16)..<(d.startIndex + 20)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) / 10_000 : nil }
        var bad: [String] = []
        if hdr {
            if primaries != kCVImageBufferColorPrimaries_ITU_R_2020 as String || matrix != kCVImageBufferYCbCrMatrix_ITU_R_2020 as String { bad.append("its colours are not marked as BT.2020") }
            if level == nil { bad.append("it does not say its brightest pixel and frame") }
            if screen == nil { bad.append("it does not say the screen it was made for") }
        }
        wrong = bad
        says = "\(url.lastPathComponent): \(Int(size.width)) × \(Int(size.height)), " + (hdr ? "HDR" : "ordinary") + " (\(primaries), \(transfer), \(matrix))"
            + (screen.map { String(format: ", made for a screen of %.0f nits", $0) } ?? "") + (level.map { ", brightest pixel \($0.pixel) and whole frame \($0.frame) nits" } ?? "")
    }

    /// Every frame from `from` to `to` (seconds), with its time. An HDR one comes in ten bits, as it was handed to the encoder.
    func frames(from: Double, to: Double, _ body: (Double, CVPixelBuffer) throws -> Bool) throws {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 6000), end: to.isFinite ? CMTime(seconds: to, preferredTimescale: 6000) : .positiveInfinity)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_ARGB2101010LEPacked : kCVPixelFormatType_32BGRA])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? HDRError("the film cannot be read") }
        while let s = out.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(s) else { continue }
            if try !body(CMSampleBufferGetPresentationTimeStamp(s).seconds, pb) { reader.cancelReading(); return }
        }
        if reader.status == .failed { throw reader.error ?? HDRError("the film cannot be read to its end") }
    }
}

/// `light <movie> [--from s] [--to s] [--at t,x,y,w,h]…` or `light drawn [--peak n] …`: how bright a film is, in nits: its brightest pixel
/// and whole frame, and the light of any part of it (`--at`: a time, and a rectangle on the 1920 × 1080 canvas from its top left).
/// `drawn` is the renderer's own film in HDR, drawn now and never encoded. An ordinary film is read as an Apple screen shows it.
/// Exits 1 if an HDR film is not marked as one should be.
@MainActor
func lightCommand(args: [String]) throws {
    guard let what = args.first else { throw HDRError("light <movie|drawn> [--from s] [--to s] [--every n] [--at t,x,y,w,h]…") }
    var from = 0.0, to = Double.infinity, every = 1, peak = 1000.0, spots: [(Double, CGRect)] = []
    var i = 1
    while i + 1 < args.count {
        switch args[i] {
        case "--from": from = Double(args[i + 1])!
        case "--to": to = Double(args[i + 1])!
        case "--every": every = max(1, Int(args[i + 1])!)
        case "--peak": peak = Double(args[i + 1])!
        case "--at":
            let v = args[i + 1].split(separator: ",").compactMap { Double($0) }
            guard v.count == 5 else { throw HDRError("--at is a time and a rectangle: 48.4,900,500,40,40") }
            spots.append((v[0], CGRect(x: v[1], y: v[2], width: v[3], height: v[4])))
        default: throw HDRError("light does not know \(args[i])")
        }
        i += 2
    }
    var level = LightLevel(), at = (0.0, 0.0), n = 0
    func look(_ t: Double, _ pb: CVPixelBuffer, _ hdr: Bool) throws {
        for (when, r) in spots where abs(when - t) < 0.5 / 60 {
            let k = Double(CVPixelBufferGetWidth(pb)) / Stage.size.width
            let s = try LightReading(pb).spot(CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k))
            print(String(format: "  %.2f s, %.0f,%.0f %.0f × %.0f: brightest %.0f nits, average %.0f, darkest %.0f", t, r.minX, r.minY, r.width, r.height, s.bright, s.average, s.dark))
        }
        if hdr {
            let one = try LightReading.level(pb)
            if one.pixel > level.pixel { at.0 = t }; if one.frame > level.frame { at.1 = t }
            level.add(one)
        }
        n += 1
    }
    var film: FilmLight?
    if what == "drawn" {
        let comp = Compositor(hdr: try HDRSettings(peak: peak)), env = try makeEnv(comp)
        let out = try LightFinish.buffer(Stage.width, Stage.height, kCVPixelFormatType_ARGB2101010LEPacked)
        for f in stride(from: Int((from * 60).rounded()), to: min(Stage.frames, to.isFinite ? Int((to * 60).rounded()) : Stage.frames), by: every) {
            try comp.composeHDR(try layers(frame: f, env: env), frame: f, into: out)
            try look(Double(f) / 60, out, true)
        }
    } else {
        film = try FilmLight(URL(fileURLWithPath: what))
        print(film!.says)
        var k = 0
        try film!.frames(from: from, to: to) { t, pb in if k % every == 0 { try look(t, pb, film!.hdr) }; k += 1; return true }
    }
    if what == "drawn" || film!.hdr {
        print(String(format: "  %d frames: brightest pixel %.0f nits at %.2f s, brightest whole frame %.1f nits at %.2f s", n, level.pixel, at.0, level.frame, at.1))
        print(level.text)
    }
    if let film, !film.wrong.isEmpty { throw HDRError(film.wrong.joined(separator: "; ")) }
}

/// `hdr-encode <out.mp4> --size 3840x2160 [--peak 1000] [--megabits n] [--fps 60] [--count n] [--no-video]`: an HDR film from frames another program
/// draws and writes to this one's standard input, one after another with nothing between them: linear light in half
/// floats, red, green, blue and one more that is not read, row by row from the top; BT.709's primaries, 1 the ordinary
/// white, more for what shines. Its last line is the brightest pixel and frame. `--count` is how many
/// must come; `--no-video` only measures.
func hdrEncode(args: [String]) throws {
    guard let path = args.first, !path.hasPrefix("--") else { throw HDRError("hdr-encode <out.mp4> --size 3840x2160 [--peak n] [--megabits n] [--fps n] [--no-video]") }
    var size: [Int] = [], peak = 1000.0, megabits: Double?, fps = 60, count: Int?, video = true
    var i = 1
    while i < args.count {
        if args[i] == "--no-video" { video = false; i += 1; continue }
        guard i + 1 < args.count else { throw HDRError("\(args[i]) needs a value") }
        switch args[i] {
        case "--size": size = args[i + 1].split(separator: "x").compactMap { Int($0) }
        case "--peak": peak = Double(args[i + 1]) ?? 0
        case "--megabits": megabits = Double(args[i + 1])
        case "--fps": fps = Int(args[i + 1]) ?? 60
        case "--count": count = Int(args[i + 1])
        default: throw HDRError("hdr-encode does not know \(args[i])")
        }
        i += 2
    }
    guard size.count == 2, size[0] > 0, size[1] > 0 else { throw HDRError("--size is the frames' width and height in pixels: 3840x2160") }
    let settings = try HDRSettings(peak: peak), finish = try LightFinish(), w = size[0], h = size[1]
    let into = try LightFinish.buffer(w, h, kCVPixelFormatType_64RGBAHalf), dry = video ? nil : try LightFinish.buffer(w, h, kCVPixelFormatType_ARGB2101010LEPacked)
    let writer = video ? try HDRWriter(url: URL(fileURLWithPath: path), width: w, height: h, settings: settings, megabits: megabits, fps: fps) : nil
    var level = LightLevel(), n = 0
    /// One frame out of the pipe; false at its end.
    func next() throws -> Bool {
        CVPixelBufferLockBaseAddress(into, []); defer { CVPixelBufferUnlockBaseAddress(into, []) }
        let base = CVPixelBufferGetBaseAddress(into)!, row = CVPixelBufferGetBytesPerRow(into)
        for y in 0..<h {
            var got = 0
            while got < w * 8 {
                let r = read(STDIN_FILENO, base + y * row + got, w * 8 - got)
                if r < 0 { if errno == EINTR { continue }; throw HDRError("the frames cannot be read: \(String(cString: strerror(errno)))") }
                if r == 0 {
                    if y == 0 && got == 0 { return false }
                    throw HDRError("the frames stop in the middle of frame \(n): is --size right?")
                }
                got += r
            }
        }
        return true
    }
    while try next() {
        if let writer {
            try writer.append(frame: n) { try finish.run(into, isLight: true, shines: nil, settings: settings, frame: n, into: $0) }
        } else {
            try finish.run(into, isLight: true, shines: nil, settings: settings, frame: n, into: dry!)
            level.add(try LightReading.level(dry!))
        }
        n += 1
    }
    guard n > 0 else { throw HDRError("no frames came") }
    try writer?.finish()
    if let count, count != n { throw HDRError("\(n) frames came, not \(count)") }
    print("\(n) frames" + (video ? " → \(path)" : ", measured only"))
    print((writer?.light ?? level).text)
}

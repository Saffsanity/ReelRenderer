// HDRWriter.swift — an HDR10 film: ten-bit HEVC (Main 10), BT.2020, PQ, by Apple's software encoder, with the screen it
// was made for and the brightest pixel and frame it holds. Those two are measured on every frame as it goes by, so they
// are the film's own, and written into the finished file (`hdr-label` below).
import AVFoundation
import CoreVideo
import Foundation
import VideoToolbox

/// The brightest pixel and the brightest whole frame of a film, as CTA-861.3 counts them: by the strongest channel of
/// each pixel, in nits; the frame's is the average over its pixels.
struct LightLevel {
    var pixel = 0.0, frame = 0.0
    mutating func add(_ one: (pixel: Double, frame: Double)) { pixel = max(pixel, one.pixel); frame = max(frame, one.frame) }
    /// In whole nits, upwards. (A pair HEVC would have to write with an extra byte in it goes up by the nit that spares it.)
    var whole: (pixel: Int, frame: Int) {
        let p = min(65_535, max(1, Int((pixel - 0.01).rounded(.up)))), f = min(65_535, max(1, Int((frame - 0.01).rounded(.up))))
        return p & 255 == 0 && f < 4 ? (p, 4) : (p, f)
    }
    var text: String { "\(whole.pixel),\(whole.frame)" }

    /// ContentLightLevelInfo's four bytes.
    static func data(_ v: (pixel: Int, frame: Int)) -> Data { Data([UInt8(v.pixel >> 8), UInt8(v.pixel & 255), UInt8(v.frame >> 8), UInt8(v.frame & 255)]) }
    /// MasteringDisplayColorVolume's 24 (SMPTE ST 2086): Display P3's green, blue and red and D65 in steps of 0.00002, then
    /// the screen's brightest and darkest light, `peak` and 0.005 nits, in steps of 0.0001.
    static func screen(_ peak: Double) -> Data {
        var d = Data()
        for v: UInt16 in [13250, 34500, 7500, 3000, 34000, 16000, 15635, 16450] { d.append(UInt8(v >> 8)); d.append(UInt8(v & 255)) }
        for v in [UInt32((peak * 10_000).rounded()), 50] { for k in [24, 16, 8, 0] { d.append(UInt8(v >> UInt32(k) & 255)) } }
        return d
    }
}

/// Always Apple's software encoder, whatever SILL_HW_ENCODER says: Sill streams on the Mac's one hardware encoder.
final class HDRWriter: FrameWriter {
    static let encoderID = "com.apple.videotoolbox.videoencoder.hevc.vcp"
    private let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let url: URL, fps: Int
    private(set) var light = LightLevel()
    static let guess = (pixel: 0x0302, frame: 0x0101)            // until the film is over; `hdr-label` puts the real ones there

    init(url: URL, width: Int, height: Int, settings: HDRSettings, megabits: Double? = nil, fps: Int = 60) throws {
        guard width % 2 == 0, height % 2 == 0 else { throw HDRError("an HDR film's width and height are even: \(width) × \(height) is not") }
        self.url = url; self.fps = fps
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // YouTube asks for 15 Mbit/s at 1080p60 and 66 to 85 at 4K60 in HDR.
        let rate = (megabits ?? (width * height > 1920 * 1080 ? 66 : 24)) * 1e6
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(rate),
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
                AVVideoMaxKeyFrameIntervalKey: 120, AVVideoExpectedSourceFrameRateKey: fps, AVVideoAllowFrameReorderingKey: false,
                kVTCompressionPropertyKey_MasteringDisplayColorVolume as String: LightLevel.screen(settings.peak),
                kVTCompressionPropertyKey_ContentLightLevelInfo as String: LightLevel.data(Self.guess),
            ],
            AVVideoEncoderSpecificationKey: [
                kVTVideoEncoderSpecification_EncoderID as String: Self.encoderID,
                kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_ARGB2101010LEPacked,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:], kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? HDRError("cannot write \(url.path)") }
        writer.startSession(atSourceTime: .zero)
        print("video encoder: software HEVC Main 10 (\(Self.encoderID)), \(String(format: "%.0f", rate / 1e6)) Mbit/s, BT.2020, PQ, made for \(Int(settings.peak)) nits")
    }

    func append(frame index: Int, fill: (CVPixelBuffer) throws -> Void) throws {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw writer.error ?? HDRError("the writer stopped") }
            Thread.sleep(forTimeInterval: 0.001)
        }
        var pb: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let buffer = pb else {
            throw HDRError("no pixel buffer")
        }
        try fill(buffer)
        light.add(try LightReading.level(buffer))
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))) else {
            throw writer.error ?? HDRError("frame \(index) was not taken")
        }
    }

    func finish() throws {
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        if writer.status != .completed { throw writer.error ?? HDRError("the film was not finished") }
        let n = try HDRLabel.write(light.whole, into: url)
        print("HDR: brightest pixel \(light.whole.pixel) nits, brightest whole frame \(light.whole.frame) nits on average, measured on every frame and written in \(n) places")
    }
}

/// What an HDR film says of its own light. It says it in three kinds of place: a `clli` box in the file, the decoder's
/// setup beside it, and a message (SEI 144) ahead of every key frame. Each is four bytes, so new ones go where the old
/// ones were and nothing else in the file moves.
enum HDRLabel {
    /// Writes `level` over what the film said before; the number of places.
    @discardableResult
    static func write(_ level: (pixel: Int, frame: Int), into url: URL) throws -> Int {
        let places = try find(url)
        // Two zero bytes and a small one inside a message would need an escape, and the message would grow.
        guard (1...65_535).contains(level.pixel), (1...65_535).contains(level.frame), !(level.pixel & 255 == 0 && level.frame < 4) else {
            throw HDRError("\(level.pixel),\(level.frame) cannot be written as a film's light")
        }
        let file = try FileHandle(forUpdating: url), bytes = LightLevel.data(level)
        for at in places { try file.seek(toOffset: UInt64(at)); try file.write(contentsOf: bytes) }
        try file.close()
        return places.count
    }

    /// Where the film says it: the offset of each four bytes.
    static func find(_ url: URL) throws -> [Int] {
        let asset = AVURLAsset(url: url)
        guard let track = try loadSync({ try await asset.loadTracks(withMediaType: .video).first }) else { throw HDRError("no picture in \(url.lastPathComponent)") }
        guard let format = try loadSync({ try await track.load(.formatDescriptions) }).first,
              (CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_ContentLightLevelInfo) as? Data)?.count == 4,
              CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC else {
            throw HDRError("\(url.lastPathComponent) is no HEVC film that says how bright it is")
        }
        let d = try Data(contentsOf: url, options: .alwaysMapped)
        var places: [Int] = []
        // The box, and the message in `hvcC`: both inside the video track's sample description.
        for at in setup(d) { places.append(at) }
        guard places.count >= 1 else { throw HDRError("\(url.lastPathComponent) has no place for its light") }
        // The message ahead of each key frame.
        guard let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else { throw HDRError("the film's frames cannot be found") }
        repeat {
            guard cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue else { continue }
            let r = cursor.currentSampleStorageRange
            var p = Int(r.offset)
            let end = min(d.count, p + Int(r.length))
            while p + 4 < end {
                let n = Int(d[p]) << 24 | Int(d[p + 1]) << 16 | Int(d[p + 2]) << 8 | Int(d[p + 3])
                guard n > 0, p + 4 + n <= end else { break }
                if let at = message(d, p + 4, n) { places.append(at) }
                if d[p + 4] >> 1 & 63 < 32 { break }                     // the picture itself: no message comes after it
                p += 4 + n
            }
        } while cursor.stepInDecodeOrder(byCount: 1) == 1
        return places
    }

    /// Whether the film says one thing of its light everywhere. One joined from pieces says each piece's own until `write`.
    static func agrees(_ url: URL) throws -> Bool {
        let d = try Data(contentsOf: url, options: .alwaysMapped)
        return Set(try find(url).map { Data(d[$0..<($0 + 4)]) }).count == 1
    }

    /// The four bytes in one message of the stream, if that is what it is: SEI 144, four bytes long.
    private static func message(_ d: Data, _ at: Int, _ length: Int) -> Int? {
        length >= 9 && d[at] >> 1 & 63 == 39 && d[at + 2] == 144 && d[at + 3] == 4 ? at + 4 : nil
    }

    private static func setup(_ d: Data) -> [Int] {
        var found: [Int] = []
        func number(_ p: Int, _ n: Int) -> Int { (0..<n).reduce(0) { $0 << 8 | Int(d[p + $1]) } }
        func walk(_ start: Int, _ end: Int) {
            var p = start
            while p + 8 <= end {
                var size = number(p, 4), head = 8
                let type = String(bytes: d[(p + 4)..<(p + 8)], encoding: .isoLatin1)!
                if size == 1, p + 16 <= end { size = number(p + 8, 8); head = 16 } else if size == 0 { size = end - p }
                guard size >= head, p + size <= end else { return }
                switch type {
                case "moov", "trak", "mdia", "minf", "stbl": walk(p + head, p + size)
                case "stsd": walk(p + head + 8, p + size)
                case "hvc1", "hev1": walk(p + head + 78, p + size)
                case "clli": if size == head + 4 { found.append(p + head) }
                case "hvcC":
                    var q = p + head + 22
                    guard q < p + size else { break }
                    let arrays = Int(d[q]); q += 1
                    for _ in 0..<arrays where q + 3 <= p + size {
                        let n = number(q + 1, 2); q += 3
                        for _ in 0..<n where q + 2 <= p + size {
                            let length = number(q, 2); q += 2
                            guard q + length <= p + size else { return }
                            if let at = message(d, q, length) { found.append(at) }
                            q += length
                        }
                    }
                default: break
                }
                p += size
            }
        }
        walk(0, d.count)
        return found
    }
}

/// `hdr-label <movie>` says what a film says of its light; `hdr-label <movie> <pixel,frame>` writes it, in whole nits.
/// For a film put together from pieces: the brightest of theirs.
func hdrLabel(args: [String]) throws {
    guard let path = args.first else { throw HDRError("hdr-label <movie> [<brightest pixel>,<brightest frame>]") }
    let url = URL(fileURLWithPath: path)
    if args.count > 1 {
        let v = args[1].split(separator: ",").compactMap { Double($0) }
        guard v.count == 2 else { throw HDRError("the light is two numbers of nits: 1000,24") }
        let n = try HDRLabel.write(LightLevel(pixel: v[0], frame: v[1]).whole, into: url)
        print("written in \(n) places")
    }
    print(try FilmLight(url).says)
    if try !HDRLabel.agrees(url) { throw HDRError("its pieces say different things of their light: hdr-label \(path) <pixel>,<frame> writes the brightest of them") }
}

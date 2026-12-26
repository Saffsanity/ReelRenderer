// PublishKitDraw.swift — the publishing kit's pictures: the thumbnails, each a picture with words over it, the sheet that
// shows them at the size a phone's feed gives them, and the small copy of the film.
import AppKit
import AVFoundation
import CoreText
import ImageIO
import SwiftUI
import VideoToolbox

enum KitDraw {
    static func canvas(_ width: Int, _ height: Int) throws -> CGContext {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw KitError("no canvas of \(width) × \(height)")
        }
        ctx.interpolationQuality = .high
        return ctx
    }

    static func load(_ url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw KitError("no picture at \(url.path)")
        }
        return img
    }

    static func jpeg(_ image: CGImage, to url: URL, quality: Double = 0.93) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { throw KitError("cannot write \(url.path)") }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw KitError("cannot write \(url.path)") }
    }

    static func color(_ hex: String?) throws -> UInt32 {
        guard let hex else { return Palette.text1 }
        guard let v = UInt32(hex.replacingOccurrences(of: "#", with: ""), radix: 16), v <= 0xFFFFFF else { throw KitError("“\(hex)” is not a color (#RRGGBB)") }
        return v
    }

    private static func style(_ w: KitPlan.Words) throws -> TypeStyle {
        let weights: [String: Font.Weight] = ["regular": .regular, "medium": .medium, "semibold": .semibold, "bold": .bold, "heavy": .heavy]
        guard let weight = weights[w.weight ?? "bold"] else { throw KitError("“\(w.weight ?? "")” is not a weight (\(weights.keys.sorted().joined(separator: ", ")))") }
        return TypeStyle(size: w.size, weight: weight, tracking: -0.03 * w.size, color: try color(w.color))
    }

    /// Where a line of words sits on the 1920 × 1080 canvas: from its capitals' tops to its descenders.
    static func box(_ w: KitPlan.Words) throws -> CGRect {
        let width = ShapedText.shape(w.text, try style(w)).width + 0.03 * w.size       // without the last letter's tracking
        let left: Double
        switch w.align ?? "left" {
        case "left": left = w.x
        case "center": left = w.x - width / 2
        case "right": left = w.x - width
        default: throw KitError("“\(w.align ?? "")” is not left, center or right")
        }
        return CGRect(x: left, y: w.y - 0.72 * w.size, width: width, height: 0.93 * w.size)
    }

    /// The picture with its shade and its words, as large as the picture is. The words are the films' own type: glyph
    /// outlines (GlyphText.swift), with a soft shadow so they hold on any picture.
    static func thumbnail(_ picture: CGImage, shade: [Double]?, words: [KitPlan.Words]) throws -> CGImage {
        let W = picture.width, H = picture.height, k = Double(W) / 1920
        let ctx = try canvas(W, H)
        ctx.draw(picture, in: CGRect(x: 0, y: 0, width: W, height: H))
        ctx.translateBy(x: 0, y: Double(H)); ctx.scaleBy(x: k, y: -k)                 // the canvas' own points, y down
        if let shade {
            guard shade.count == 2, shade[1] > shade[0] else { throw KitError("a shade is two heights, the first above the second") }
            let g = CGGradient(colorsSpace: nil, colors: [CGColor.hex(0, 0), CGColor.hex(0, 0.94)] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: shade[0]), end: CGPoint(x: 0, y: shade[1]), options: .drawsAfterEndLocation)
        }
        for w in words {
            let s = try style(w), shape = ShapedText.shape(w.text, s), left = try box(w).minX, path = CGMutablePath()
            for g in shape.glyphs {
                guard let o = g.outline else { continue }
                path.addPath(o, transform: CGAffineTransform(translationX: left + g.position.x, y: w.y + g.position.y))
            }
            ctx.saveGState()
            // A shadow's offset and blur are in the picture's pixels, whatever the transform.
            ctx.setShadow(offset: CGSize(width: 0, height: -4 * k), blur: 0.16 * w.size * k, color: CGColor.hex(0, 0.75))
            ctx.addPath(path); ctx.setFillColor(.hex(s.color)); ctx.fillPath()
            ctx.restoreGState()
        }
        return ctx.makeImage()!
    }

    /// Words inside the picture, clear of the length YouTube prints in the corner, and large enough for a phone's list.
    static func check(_ id: String, _ words: [KitPlan.Words]) throws -> [KitFinding] {
        var out: [KitFinding] = []
        /// The corner the length covers on a thumbnail shown `points` wide: 42 points by 24 across the screen, 38 by 21 in the list.
        func corner(_ w: Double, _ h: Double, _ points: Double) -> CGRect {
            let k = 1920 / points
            return CGRect(x: 1920 - w * k, y: 1080 - h * k, width: w * k, height: h * k)
        }
        for w in words {
            let b = try box(w)
            if b.minX < 40 || b.maxX > 1880 || b.minY < 30 || b.maxY > 1060 { out.append(.problem("On the thumbnail “\(id)”, “\(w.text)” runs too near the edge.")) }
            if b.intersects(corner(42, 24, Phone.wide)) { out.append(.problem("On the thumbnail “\(id)”, “\(w.text)” is under the video’s length, which sits in the bottom right corner.")) }
            else if b.intersects(corner(38, 21, Phone.small)) { out.append(.note("On the thumbnail “\(id)”, the video’s length covers the end of “\(w.text)” in a phone’s list.")) }
            let capitals = 0.7 * w.size * Phone.small / 1920
            if capitals < 5 { out.append(.note(String(format: "On the thumbnail “%@”, “%@” is %.1f points tall in a phone’s list, too small to read there.", id, w.text, capitals))) }
        }
        return out
    }

    // MARK: The sheet

    /// The sizes a thumbnail has on a phone 390 points wide: across the screen in the feed, and in the list beside a title.
    enum Phone { static let wide = 390.0, small = 160.0 }

    /// Every option as a phone shows it, large and small, on dark and on light. The length in the corner is drawn as YouTube
    /// draws it, so what it covers can be seen.
    static func sheet(_ options: [(picture: CGImage, title: String)], length: String, to url: URL) throws {
        let scale = 2.0, gap = 28.0, wide = Phone.wide, tall = wide * 9 / 16, small = Phone.small, low = small * 9 / 16
        let band = gap + tall + 60 + 22 + low + gap
        let W = gap + Double(options.count) * (wide + gap), H = band * 2
        let ctx = try canvas(Int(W * scale), Int(H * scale))
        ctx.scaleBy(x: scale, y: scale)
        func text(_ s: String, _ x: Double, _ y: Double, _ size: Double, _ weight: NSFont.Weight, _ color: UInt32, width: Double, lines: Int) {
            let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(cgColor: .hex(color))!])
            let setter = CTTypesetterCreateWithAttributedString(a), all = a.length
            var from = 0, down = y
            for n in 0..<lines where from < all {
                let count = CTTypesetterSuggestLineBreak(setter, from, width)
                var line = CTTypesetterCreateLine(setter, CFRange(location: from, length: count))
                if n == lines - 1 && from + count < all {                 // more than fits: the last line ends in “…”, as a phone's does
                    let rest = CTTypesetterCreateLine(setter, CFRange(location: from, length: all - from))
                    let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: a.attributes(at: 0, effectiveRange: nil)))
                    line = CTLineCreateTruncatedLine(rest, width, .end, dots) ?? line
                }
                ctx.textPosition = CGPoint(x: x, y: H - down - size)
                CTLineDraw(line, ctx)
                from += count; down += size * 1.3
            }
        }
        func picture(_ img: CGImage, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ radius: Double, _ badge: Double) {
            let r = CGRect(x: x, y: H - y - h, width: w, height: h)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); ctx.clip()
            ctx.draw(img, in: r)
            ctx.restoreGState()
            let label = NSAttributedString(string: length, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)])
            let bw = label.size().width + 8, b = CGRect(x: r.maxX - bw - badge, y: r.minY + badge, width: bw, height: 17)
            ctx.addPath(CGPath(roundedRect: b, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.setFillColor(.hex(0, 0.8)); ctx.fillPath()
            text(length, b.minX + 4, H - b.maxY + 1, 12, .semibold, 0xFFFFFF, width: 80, lines: 1)
        }
        for (k, theme) in [(ground: UInt32(0x0F0F0F), ink: UInt32(0xF1F1F1)), (ground: 0xFFFFFF, ink: 0x0F0F0F)].enumerated() {
            let top = Double(k) * band
            ctx.setFillColor(.hex(theme.ground)); ctx.fill(CGRect(x: 0, y: H - top - band, width: W, height: band))
            for (i, o) in options.enumerated() {
                let x = gap + Double(i) * (wide + gap), y = top + gap
                picture(o.picture, x, y, wide, tall, 12, 7)
                text(o.title, x + 2, y + tall + 10, 16, .medium, theme.ink, width: wide - 4, lines: 2)
                let y2 = y + tall + 60 + 22
                picture(o.picture, x, y2, small, low, 8, 4)
                text(o.title, x + small + 12, y2 + 2, 15, .medium, theme.ink, width: wide - small - 12, lines: 3)
            }
        }
        writePNG(ctx.makeImage()!, to: url)
    }

    // MARK: The film

    struct Film { let width: Int, height: Int, seconds: Double, sound: Bool, hdr: String?, findings: [KitFinding] }

    /// The film file as it is: its shape, its length, whether it has its sound, and whether it is marked as HDR the way
    /// YouTube asks (support.google.com/youtube/answer/7126552: Rec. 2020 with PQ or HLG).
    static func film(_ url: URL) throws -> Film {
        guard FileManager.default.fileExists(atPath: url.path) else { throw KitError("no film at \(url.path)") }
        let asset = AVURLAsset(url: url)
        let (seconds, videos, sounds) = try loadSync { () async throws -> (Double, [AVAssetTrack], Int) in
            (try await asset.load(.duration).seconds, try await asset.loadTracks(withMediaType: .video), try await asset.loadTracks(withMediaType: .audio).count)
        }
        guard let track = videos.first else { throw KitError("no video in \(url.path)") }
        let (size, turned, formats) = try loadSync { try await track.load(.naturalSize, .preferredTransform, .formatDescriptions) }
        let shown = size.applying(turned)
        func tag(_ key: CFString) -> String { formats.first.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: key) as? String } ?? "" }
        let curve = tag(kCMFormatDescriptionExtension_TransferFunction)
        let hdr = curve == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String ? "PQ" : curve == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String ? "HLG" : nil
        var findings: [KitFinding] = []
        if hdr != nil, tag(kCMFormatDescriptionExtension_ColorPrimaries) != kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String
            || tag(kCMFormatDescriptionExtension_YCbCrMatrix) != kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String {
            findings.append(.problem("The film is HDR, but its colors are not marked Rec. 2020, which YouTube asks for."))
        }
        return Film(width: Int(abs(shown.width).rounded()), height: Int(abs(shown.height).rounded()), seconds: seconds, sound: sounds > 0, hdr: hdr, findings: findings)
    }

    static func frame(_ film: URL, at t: Double) throws -> CGImage {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: film))
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        gen.appliesPreferredTrackTransform = true
        return try loadSync { try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
    }

    /// The small copy: the film's frames at `height`, in H.264 through Apple's software encoder as the films are
    /// (Render.swift), and its sound as it is.
    static func small(_ film: URL, height: Int, megabits: Double, to url: URL) throws {
        let asset = AVURLAsset(url: film), about = try self.film(film)
        let width = Int((Double(height) * Double(about.width) / Double(about.height) / 2).rounded()) * 2
        let (video, audio) = try loadSync { (try await asset.loadTracks(withMediaType: .video)[0], try await asset.loadTracks(withMediaType: .audio).first) }
        let reader = try AVAssetReader(asset: asset), writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let frames = AVAssetReaderTrackOutput(track: video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            AVVideoColorPropertiesKey: rec709])
        var settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoColorPropertiesKey: rec709,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(megabits * 1_000_000), AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                                              AVVideoMaxKeyFrameIntervalKey: 120]]
        if VideoWriter.software {
            settings[AVVideoEncoderSpecificationKey] = [
                kVTVideoEncoderSpecification_EncoderID as String: VideoWriter.softwareEncoderID,
                kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false] as [String: Any]
        }
        var pairs = [(frames, AVAssetWriterInput(mediaType: .video, outputSettings: settings))]
        if let audio {
            let format = try loadSync { try await audio.load(.formatDescriptions).first }
            pairs.append((AVAssetReaderTrackOutput(track: audio, outputSettings: nil), AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)))
        }
        for (out, input) in pairs { out.alwaysCopiesSampleData = false; input.expectsMediaDataInRealTime = false; reader.add(out); writer.add(input) }
        guard writer.startWriting() else { throw writer.error ?? KitError("cannot write \(url.path)") }
        guard reader.startReading() else { throw reader.error ?? KitError("cannot read \(film.path)") }
        writer.startSession(atSourceTime: .zero)
        let group = DispatchGroup()
        for (k, (out, input)) in pairs.enumerated() {
            group.enter()
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "kit.small.\(k)")) {
                while input.isReadyForMoreMediaData {
                    guard let sample = out.copyNextSampleBuffer(), input.append(sample) else { input.markAsFinished(); group.leave(); return }
                }
            }
        }
        group.wait()
        guard reader.status == .completed else { throw reader.error ?? writer.error ?? KitError("the small copy stopped half way") }
        try loadSync { await writer.finishWriting() }
        guard writer.status == .completed else { throw writer.error ?? KitError("the small copy was not finished") }
    }
    private static let rec709 = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                 AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
}

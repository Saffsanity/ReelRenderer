// HDRTest.swift — `hdrtest`: the HDR output's own check. It draws a scene whose light is known, reads the light back out
// of the drawn frames, and holds it to the nits the scene asked for; it shows that the ordinary film does not change; and
// with `--out` it encodes the scene and reads the light back out of the file.
import Accelerate
import AVFoundation
import CoreImage
import SwiftUI

@MainActor
enum HDRTest {
    /// A patch of the scene: what it shows, what shines on it, and the light that has to come out, in BT.709's channels.
    struct Patch {
        var name: String, x: Double, y: Double
        var colour = (1.0, 1.0, 1.0)                 // levels, as in the ordinary film
        var shine: (nits: Double, under: Double)?    // `under`: how white the shine is drawn there
        var cover: (Double, Double, Double)?         // drawn over it by the overlay
        var over = false                             // the shine lies on the overlay
        var rect: CGRect { CGRect(x: x, y: y, width: 200, height: 140) }
        /// The middle, clear of the edges.
        var middle: CGRect { rect.insetBy(dx: 30, dy: 30) }
        var channels: [Double] {
            let c = cover ?? colour, lift = shine.map { cover != nil && !over ? 1 : pow($0.nits / Light.white, $0.under) } ?? 1
            return [c.0, c.1, c.2].map { pow($0, Light.screen) * Light.white * lift }
        }
        var light: Double { zip(channels, [0.2126, 0.7152, 0.0722]).reduce(0) { $0 + $1.0 * $1.1 } }
    }
    static let patches: [Patch] = [
        Patch(name: "ordinary white", x: 80, y: 80),
        Patch(name: "white at 400", x: 380, y: 80, shine: (400, 1)),
        Patch(name: "white at 1,000", x: 680, y: 80, shine: (1000, 1)),
        Patch(name: "white under half a shine of 1,000", x: 980, y: 80, shine: (1000, 128.0 / 255)),
        Patch(name: "grey under a shine of 1,000", x: 1280, y: 80, colour: (0.6, 0.6, 0.6), shine: (1000, 1)),
        Patch(name: "blue under a shine of 1,000", x: 1580, y: 80, colour: (0x9B / 255.0, 0xB7 / 255.0, 1), shine: (1000, 1)),
        Patch(name: "black under a shine of 1,000", x: 80, y: 300, colour: (0, 0, 0), shine: (1000, 1)),
        Patch(name: "the overlay's grey over a shine", x: 380, y: 300, shine: (1000, 1), cover: (0.4, 0.4, 0.4)),
        Patch(name: "the overlay's own shine", x: 680, y: 300, colour: (0, 0, 0), shine: (600, 1), cover: (1, 1, 1), over: true),
        Patch(name: "ordinary grey", x: 980, y: 300, colour: (0.5, 0.5, 0.5)),
        Patch(name: "two shines, the brighter counts", x: 1280, y: 300, shine: (800, 1)),
        Patch(name: "ordinary red", x: 1580, y: 300, colour: (1, 0, 0)),
    ]

    private static func canvas(_ list: [(CGRect, Color)], _ back: Color) -> some View {
        Canvas { g, _ in for (r, c) in list { g.fill(Path(r), with: .color(c)) } }.frame(width: 1920, height: 1080).background(back)
    }
    private static func colour(_ c: (Double, Double, Double)) -> Color { Color(.sRGB, red: c.0, green: c.1, blue: c.2) }
    private static func white(_ level: Double) -> Color { Color(.sRGB, white: level) }

    /// The scene, without grain and vignette, so that every light in it is known.
    static func layers(shining: Bool = true) -> FrameLayers {
        let line = LineSpec("Ordinary words.", .T1, baseline: 860, snap: -5, holdEnd: -4)
        var l = FrameLayers(base: AnyView(ZStack { canvas(patches.map { ($0.rect, colour($0.colour)) }, .black); TypeLayer(lines: [line], t: 1) }.canvas()),
                            overlay: AnyView(canvas(patches.compactMap { p in p.cover.map { (p.rect, colour($0)) } }, .clear)))
        l.grain = false; l.vignette = false
        guard shining else { return l }
        l.shines = patches.compactMap { p in p.shine.map { s in Shine(canvas([(p.rect, white(s.under))], .clear), nits: s.nits, layer: p.over ? .overlay : .base) } }
        l.shines.append(Shine(canvas([(patches[10].rect, .white)], .clear), nits: 500))
        return l
    }
    /// The same with the finish every shot has, and a glow whose steps the ordinary film dithers.
    static func finished(shining: Bool) -> FrameLayers {
        var l = layers(shining: shining); l.grain = true; l.vignette = true
        l.base = AnyView(ZStack { Backdrop(glow: 0.08); l.base.blendMode(.plusLighter) }.canvas())
        return l
    }

    static func run(args: [String]) throws {
        var file: URL?
        if let i = args.firstIndex(of: "--out"), i + 1 < args.count { file = URL(fileURLWithPath: args[i + 1]) }
        if LightFinish.testFactor != 1 { print("TEST: REEL_HDR_OFF: every light is \(LightFinish.testFactor) times what it should be (never a delivered render)") }
        var passed = 0, failed = 0
        func expect(_ what: String, _ ok: Bool) { if ok { passed += 1 } else { failed += 1; print("  FAILED: \(what)") } }
        func near(_ what: String, _ got: Double, _ want: Double, _ share: Double, _ least: Double = 0.05) {
            expect(String(format: "%@: %.2f nits, not %.2f", what, got, want), abs(got - want) <= max(least, want * share))
        }

        // The curve, at the values its standards print (ITU-R BT.2100 and BT.2408).
        for (nits, level) in [(0.0, 0.0), (100, 0.5081), (203, 0.5807), (1000, 0.7518), (4000, 0.9026), (10_000, 1)] {
            expect("PQ of \(nits) nits is \(level)", abs(Light.toPQ(nits) - level) < 0.0002)
            near("PQ and back", Light.fromPQ(Light.toPQ(nits)), nits, 1e-6, 1e-3)
        }
        near("half the way from 40 to 1,000 nits, for the eye", Light.between(40, 1000, 0.5), 215, 0.02)

        // Every patch of a drawn frame, by its light and by each of its colours. A step of ten bits is about 1 %.
        let settings = try HDRSettings(peak: 1000), comp = Compositor(hdr: settings), plain = Compositor()
        let pb = try LightFinish.buffer(Stage.width, Stage.height, kCVPixelFormatType_ARGB2101010LEPacked)
        func draw(_ l: FrameLayers, _ f: Int = 0) throws -> LightReading { try comp.composeHDR(l, frame: f, into: pb); return try LightReading(pb) }
        let apple = CIContext(options: [.workingFormat: CIFormat.RGBAf.rawValue, .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])
        func check(_ r: LightReading, _ within: Double, _ where_: String) {
            for p in patches {
                near("\(p.name)\(where_)", r.spot(p.middle).average, p.light, within, where_.isEmpty ? 0.02 : 0.1)
                for (got, want) in zip(r.colour(p.middle), to2020(p.channels)) { near("\(p.name)\(where_), a colour of it", got, want, within * 1.5, where_.isEmpty ? 0.1 : 1.5) }
            }
        }
        let shown = try draw(layers())
        check(shown, 0.004, "")
        for p in patches { print(String(format: "  %@: %.1f nits (asked for %.1f)", p.name, shown.spot(p.middle).average, p.light)) }
        expect("black is black, to the bit", shown.spot(patches[6].middle).bright == 0 && shown.spot(CGRect(x: 80, y: 500, width: 1700, height: 200)).bright == 0)
        // And by Apple's own reading of the same buffer, which knows nothing of this code. Its measure is a buffer filled with
        // BT.2408's level for white, 594 of 1,023, because what Core Image calls 1 depends on the program: 203 nits in one built
        // for macOS 15 or later, 100 in an older one, as `swift build` marks this package (macOS 14).
        func apples(_ b: CVPixelBuffer, _ m: CGRect) -> Double {
            var v = [Float](repeating: 0, count: 4)
            let box = CGRect(x: m.minX, y: CGFloat(CVPixelBufferGetHeight(b)) - m.maxY, width: m.width, height: m.height)
            let mean = CIImage(cvPixelBuffer: b).applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: box)])
            apple.render(mean, toBitmap: &v, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)
            return 0.2126 * Double(v[0]) + 0.7152 * Double(v[1]) + 0.0722 * Double(v[2])
        }
        let level594 = try LightFinish.buffer(64, 64, kCVPixelFormatType_ARGB2101010LEPacked)
        CVPixelBufferLockBaseAddress(level594, [])
        for y in 0..<64 { let row = (CVPixelBufferGetBaseAddress(level594)! + y * CVPixelBufferGetBytesPerRow(level594)).assumingMemoryBound(to: UInt32.self)
            for x in 0..<64 { row[x] = 3 << 30 | 594 << 20 | 594 << 10 | 594 } }
        CVPixelBufferUnlockBaseAddress(level594, [])
        for (key, value) in LightFinish.tags { CVBufferSetAttachment(level594, key, value, .shouldPropagate) }
        let one = apples(level594, CGRect(x: 0, y: 0, width: 64, height: 64))
        for p in patches where p.light > 1 { near("\(p.name), as Core Image reads it", apples(pb, p.middle) / one * Light.white, p.light, 0.01) }
        let level = try LightReading.level(pb)
        near("the brightest pixel", level.pixel, 1000, 0.02)
        expect("nothing passes the peak", level.pixel <= 1000.5)
        near("the frame's average", level.frame, zip(shown.nits.indices, shown.nits).reduce(into: [Double](repeating: 0, count: 1920 * 1080)) { $0[$1.0 / 3] = max($0[$1.0 / 3], Double($1.1)) }.reduce(0, +) / Double(1920 * 1080), 0.001)

        // The words, and everything else that is ordinary, are as bright as in the ordinary film; and that film has no shine in it.
        func levels(_ l: FrameLayers) -> [UInt8] {
            let out = try! LightFinish.buffer(Stage.width, Stage.height, kCVPixelFormatType_32BGRA)
            plain.compose(l, frame: 7, into: out)
            CVPixelBufferLockBaseAddress(out, .readOnly); defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
            let row = CVPixelBufferGetBytesPerRow(out), p = CVPixelBufferGetBaseAddress(out)!.assumingMemoryBound(to: UInt8.self)
            var a = [UInt8](); a.reserveCapacity(1920 * 1080 * 3)
            for y in 0..<1080 { for x in 0..<1920 { for c in [2, 1, 0] { a.append(p[y * row + x * 4 + c]) } } }
            return a
        }
        let ordinary = levels(finished(shining: false))
        expect("the ordinary film is the same to the byte with shines and without", ordinary == levels(finished(shining: true)))
        for (what, scene) in [("bare", layers(shining: false)), ("finished", finished(shining: false))] {
            let want = levels(scene), lit = try draw(scene, 7)
            var worst = 0.0, sum = 0.0, n = 0.0
            for i in 0..<(1920 * 1080) {
                let back = from2020([Double(lit.nits[i * 3]), Double(lit.nits[i * 3 + 1]), Double(lit.nits[i * 3 + 2])])
                for c in 0..<3 where want[i * 3 + c] >= 8 {                       // under that a step of either film's dither is most of the light
                    let off = pow(max(back[c], 0) / Light.white, 1 / Light.screen) * 255 - Double(want[i * 3 + c])
                    worst = max(worst, abs(off)); sum += off; n += 1
                }
            }
            print(String(format: "  the %@ scene without a shine, against the ordinary film: %+.3f levels of 255 on average, %.1f at most (both films dither)", what, sum / n, worst))
            expect("ordinary light stays where it is, \(what)", abs(sum / n) < 0.2 && worst < 8)
        }
        let word = CGRect(x: 960 - 400, y: 760, width: 800, height: 100)
        near("ordinary words", try draw(layers()).spot(word).bright, pow(0.965, Light.screen) * Light.white, 0.02)

        // A shine goes with its layer: dimmed and blurred by a rack focus, handed over by a cross-dissolve.
        var racked = layers(); racked.rack = Rack(blur: 0, brightness: 0.5, scale: 1)
        near("a shine in a rack focus", try draw(racked).spot(patches[2].middle).average, 1000 * pow(0.5, Light.screen), 0.01)
        racked.rack = Rack(blur: 0, brightness: 1, scale: 0.5)          // clear of where it was, and of what the overlay draws
        let moved = CGRect(x: 960 + (patches[10].rect.midX - 960) * 0.5 - 30, y: 540 + (patches[10].rect.midY - 540) * 0.5 - 20, width: 60, height: 40)
        near("a shine in a layer that is drawn smaller", try draw(racked).spot(moved).average, 800, 0.01)
        var mixed = layers(); mixed.mix = (mixed.base, 0.5)
        near("a shine half way through a dissolve", try draw(mixed).spot(patches[2].middle).average, Light.white * pow(1000 / Light.white, 0.5), 0.01)

        // What cannot be shown is refused, with a reason.
        for bad in [100.0, 1200] {
            var l = layers(); l.shines = [Shine(Color.white, nits: bad)]
            expect("a shine of \(bad) nits is refused", (try? comp.composeHDR(l, frame: 0, into: pb)) == nil)
        }
        expect("a peak under white is refused", (try? HDRSettings(peak: 100)) == nil)

        // Light from another program (hdr-encode): up to the peak as it is; past it, to white, and never darker.
        let half = try LightFinish.buffer(64, 64, kCVPixelFormatType_64RGBAHalf), small = try LightFinish.buffer(64, 64, kCVPixelFormatType_ARGB2101010LEPacked), finish = try LightFinish()
        func pipe(_ c: [Double]) throws -> LightReading {
            CVPixelBufferLockBaseAddress(half, [])
            for y in 0..<64 { let p = (CVPixelBufferGetBaseAddress(half)! + y * CVPixelBufferGetBytesPerRow(half)).assumingMemoryBound(to: UInt16.self)
                for x in 0..<64 { for k in 0..<3 { p[x * 4 + k] = halfFloat(c[k] / Light.white) }; p[x * 4 + 3] = 0x3C00 } }
            CVPixelBufferUnlockBaseAddress(half, [])
            try finish.run(half, isLight: true, shines: nil, settings: settings, frame: 0, into: small)
            return try LightReading(small)
        }
        let all = CGRect(x: 0, y: 0, width: 64, height: 64)
        for (got, want) in zip(try pipe([700, 300, 50]).colour(all), to2020([700, 300, 50])) { near("light handed over", got, want, 0.005) }
        let hot = try pipe([3000, 300, 100]), light = 0.2126 * 3000 + 0.7152 * 300 + 7.22
        near("a red past the peak keeps its light", hot.spot(all).average, light, 0.01)
        near("and its red stands at the peak", hot.colour(all)[0], 1000, 0.01)
        near("white past the peak", try pipe([4000, 4000, 4000]).spot(all).average, 1000, 0.01)

        // Out of a file.
        if let file {
            let writer = try HDRWriter(url: file, width: Stage.width, height: Stage.height, settings: settings)
            for f in 0..<60 { try writer.append(frame: f) { try comp.composeHDR(layers(), frame: f, into: $0) } }
            try writer.finish()
            let film = try FilmLight(file); print("  " + film.says)
            expect("the film is marked as HDR: \(film.wrong)", film.hdr && film.wrong.isEmpty && film.screen == 1000)
            expect("it says the light that was measured", film.level.map { $0 == writer.light.whole } ?? false)
            var frames = 0
            try film.frames(from: 0, to: .infinity) { _, b in frames += 1; if frames == 1 || frames == 45 { check(try LightReading(b), 0.02, ", in the file") }; return true }
            expect("60 frames, not \(frames)", frames == 60)
            // The label again, on a copy: another light, then the first one, and the file is the same to the byte.
            let copy = file.deletingLastPathComponent().appendingPathComponent(".hdrtest-copy.mp4"); defer { try? FileManager.default.removeItem(at: copy) }
            try? FileManager.default.removeItem(at: copy); try FileManager.default.copyItem(at: file, to: copy)
            try HDRLabel.write((1998, 45), into: copy)
            expect("a label is written over", try FilmLight(copy).level.map { $0 == (1998, 45) } ?? false)
            // And over a film joined from pieces, which says two things of its light: here the last place is made to differ.
            let places = try HDRLabel.find(copy), one = try FileHandle(forUpdating: copy)
            try one.seek(toOffset: UInt64(places.last!)); try one.write(contentsOf: LightLevel.data((700, 12))); try one.close()
            expect("a film that says two things of its light is noticed", try places.count >= 3 && !HDRLabel.agrees(copy))
            try HDRLabel.write(writer.light.whole, into: copy)
            expect("the label goes over both", try HDRLabel.agrees(copy))
            expect("and changes nothing else", try Data(contentsOf: copy) == Data(contentsOf: file))
            // A render without --hdr still writes a film, the ordinary one.
            let ordinary = file.deletingLastPathComponent().appendingPathComponent(".hdrtest-ordinary.mp4"); defer { try? FileManager.default.removeItem(at: ordinary) }
            let usual = try filmWriter(ordinary, hdr: nil)
            for f in 0..<10 { try usual.append(frame: f) { plain.compose(layers(), frame: f, into: $0) } }
            try usual.finish()
            let normal = try FilmLight(ordinary); frames = 0
            try normal.frames(from: 0, to: .infinity) { _, b in
                frames += 1
                if frames == 5 { near("ordinary white in the ordinary film", try LightReading(b).spot(patches[0].middle).average, Light.white, 0.02) }
                return true
            }
            expect("the ordinary film is written, and is no HDR film", !normal.hdr && frames == 10)
        }
        print("hdrtest: \(passed) of \(passed + failed) passed" + (file == nil ? ", on drawn frames (--out f.mp4 also reads a film back)" : ""))
        if failed > 0 { throw HDRError("\(failed) of the HDR output's rules do not hold") }
    }

    /// A half float's bits (Swift's own Float16 is missing on Intel Macs).
    static func halfFloat(_ v: Double) -> UInt16 {
        var f = Float(v), h: UInt16 = 0
        withUnsafeMutablePointer(to: &f) { a in withUnsafeMutablePointer(to: &h) { b in
            var from = vImage_Buffer(data: a, height: 1, width: 1, rowBytes: 4), to = vImage_Buffer(data: b, height: 1, width: 1, rowBytes: 2)
            vImageConvert_PlanarFtoPlanar16F(&from, &to, 0)
        } }
        return h
    }
    static func to2020(_ c: [Double]) -> [Double] {
        [0.627404 * c[0] + 0.329283 * c[1] + 0.043313 * c[2], 0.069097 * c[0] + 0.919540 * c[1] + 0.011362 * c[2], 0.016391 * c[0] + 0.088013 * c[1] + 0.895595 * c[2]]
    }
    static func from2020(_ c: [Double]) -> [Double] {
        [1.660491 * c[0] - 0.587641 * c[1] - 0.072850 * c[2], -0.124550 * c[0] + 1.132900 * c[1] - 0.008349 * c[2], -0.018151 * c[0] - 0.100579 * c[1] + 1.118730 * c[2]]
    }
}

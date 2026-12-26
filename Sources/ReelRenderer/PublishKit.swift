// PublishKit.swift — what a film's publishing kit says and the rules it is held to (README, The publishing kit).
// Foundation alone: the description file, the facts filled into it, the captions, and YouTube's rules as its own
// help pages gave them on 2026-12-26. The pictures are PublishKitDraw.swift's, the folder PublishKitWrite.swift's.
import Foundation

// MARK: - The description file

/// A film's kit, as its JSON file describes it. Paths are relative to that file. `{name}` in any text a person reads is
/// filled from `facts`, so a number is never typed in.
struct KitPlan: Decodable {
    /// One thumbnail: what it is drawn from, and the words over it.
    struct Thumbnail: Decodable {
        let id: String
        /// What is in it, in a few words, for the checklist.
        let about: String?
        /// Where the picture comes from, one of three: a picture file; a moment of the cut this renderer draws (`REEL`),
        /// drawn again without compression; or a moment of the finished film file.
        let picture: String?
        let scene: Double?
        let frame: Double?
        /// A dark wash under the words, from clear at the first height to nearly black at the second (1080 = the bottom).
        let shade: [Double]?
        let words: [Words]?
    }
    /// A line over a thumbnail, placed on a 1920 × 1080 canvas whatever the picture's size.
    struct Words: Decodable {
        let text: String
        let size: Double
        /// Its left edge, middle or right edge, as `align` says; and its baseline.
        let x: Double
        let y: Double
        let align: String?
        let weight: String?
        let color: String?
    }
    struct Title: Decodable { let id: String; let text: String }
    /// One of the options of the test. The first is what everybody sees if nothing wins.
    struct Option: Decodable { let thumbnail: String; let title: String? }
    struct Chapter: Decodable { let at: Double; let title: String }
    /// A small copy of the film: a file that is there already, or how to make one from the film.
    enum Small: Decodable {
        case file(String)
        case make(height: Int, megabits: Double)
        private enum Key: String, CodingKey { case height, megabits }
        init(from d: Decoder) throws {
            if let s = try? d.singleValueContainer().decode(String.self) { self = .file(s); return }
            let c = try d.container(keyedBy: Key.self)
            self = .make(height: try c.decode(Int.self, forKey: .height), megabits: try c.decode(Double.self, forKey: .megabits))
        }
    }
    /// The captions: a .vtt or .srt file, or the lines themselves.
    enum Captions: Decodable {
        case file(String)
        case lines([Cue])
        init(from d: Decoder) throws {
            if let s = try? d.singleValueContainer().decode(String.self) { self = .file(s); return }
            self = .lines(try [Cue](from: d))
        }
    }
    /// A file of facts, or the facts themselves.
    enum Facts: Decodable {
        case file(String)
        case values([String: Fact])
        init(from d: Decoder) throws {
            if let s = try? d.singleValueContainer().decode(String.self) { self = .file(s); return }
            self = .values(try [String: Fact](from: d))
        }
    }

    let name: String
    let film: String?
    let small: Small?
    /// The film's length, for a kit made before the film is; the film's own once there is one.
    let seconds: Double?
    let facts: Facts?
    let thumbnails: [Thumbnail]
    let titles: [Title]
    let test: [Option]
    let description: [String]
    let captions: Captions?
    /// The language the captions are in, as YouTube Studio lists it.
    let language: String?
    /// The quickest a caption may ask anybody to read, in characters a second.
    let readingSpeed: Double?
    let chapters: [Chapter]?
    let comment: [String]?
}

/// A fact: text, or a number written as it is to be read (grouped by thousands).
struct Fact: Decodable {
    let text: String
    init(_ s: String) { text = s }
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let s = try? c.decode(String.self) { text = s; return }
        if let n = try? c.decode(Int.self) { text = Fact.grouped(n); return }
        text = String(try c.decode(Double.self))
    }
    static func grouped(_ n: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US"); f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }
}

/// Something a check found. A problem has to be mended before the film goes up; a note is only worth knowing.
struct KitFinding: Equatable {
    enum Kind { case problem, note }
    let kind: Kind
    let text: String
    static func problem(_ s: String) -> KitFinding { KitFinding(kind: .problem, text: s) }
    static func note(_ s: String) -> KitFinding { KitFinding(kind: .note, text: s) }
}

// MARK: - YouTube's rules

/// YouTube's own numbers, read from its help pages on 2026-12-26. Each with the page it is on: read them again when a kit
/// is refused.
enum YouTubeRules {
    /// support.google.com/youtube/answer/16391400: "Upload up to 3 thumbnails and/or titles to test."
    static let options = 3
    /// The same page: with any thumbnail under this, "all experiment thumbnails will be downscaled to 480p".
    static let testWidth = 1280, testHeight = 720
    /// The same page: square or taller, and up to three minutes, is a Short, and a Short cannot be tested.
    static let shortSeconds = 180.0
    /// support.google.com/youtube/answer/72431: 3840 × 2160 recommended, 50 MB at most from a computer, 16:9.
    static let bestWidth = 3840, bestHeight = 2160, thumbnailBytes = 50_000_000
    /// support.google.com/youtube/answer/57407: the limits of the title and the description, in characters.
    static let title = 100, description = 5000
    /// Which characters are "invalid" that page does not say; developers.google.com/youtube/v3/docs/videos names these two.
    static let invalid: Set<Character> = ["<", ">"]
    /// support.google.com/youtube/answer/9884579: the first at 00:00, three or more, ten seconds or more in each.
    static let chapters = 3, chapterSeconds = 10.0
}

enum KitRules {
    /// Not YouTube's: about where a phone's list cuts a title off.
    static let titleSeen = 50

    static func titles(_ titles: [KitPlan.Title]) -> [KitFinding] {
        var out: [KitFinding] = []
        if titles.isEmpty { out.append(.problem("The film has no title.")) }
        for t in titles {
            let n = t.text.count
            if t.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.problem("The title “\(t.id)” is empty.")) }
            if n > YouTubeRules.title { out.append(.problem("The title “\(t.text)” has \(n) characters. YouTube takes \(YouTubeRules.title).")) }
            else if n > titleSeen { out.append(.note("The title “\(t.text)” has \(n) characters. A phone’s list may cut it off.")) }
            if t.text.contains(where: YouTubeRules.invalid.contains) { out.append(.problem("The title “\(t.text)” has a < or a >, which YouTube refuses.")) }
        }
        return out + repeats(titles.map(\.id), "title id") + repeats(titles.map(\.text), "title")
    }

    static func description(_ text: String) -> [KitFinding] {
        var out: [KitFinding] = []
        if text.count > YouTubeRules.description {
            out.append(.problem("The description has \(text.count) characters. YouTube takes \(YouTubeRules.description)."))
        }
        if text.contains(where: YouTubeRules.invalid.contains) { out.append(.problem("The description has a < or a >, which YouTube refuses.")) }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.problem("The description is empty.")) }
        return out
    }

    static func test(_ options: [KitPlan.Option], thumbnails: [String], titles: [String]) -> [KitFinding] {
        var out: [KitFinding] = []
        if options.count < 2 { out.append(.problem("A test needs at least two options, and the kit names \(options.count).")) }
        if options.count > YouTubeRules.options {
            out.append(.problem("The kit names \(options.count) options to test. YouTube takes \(YouTubeRules.options)."))
        }
        for o in options where !thumbnails.contains(o.thumbnail) { out.append(.problem("The test names a thumbnail “\(o.thumbnail)” that the kit does not have.")) }
        for t in options.compactMap(\.title) where !titles.contains(t) { out.append(.problem("The test names a title “\(t)” that the kit does not have.")) }
        let paired = options.compactMap(\.title)
        if !paired.isEmpty && paired.count < options.count { out.append(.problem("Some of the test’s options have a title and some have none.")) }
        return out + repeats(options.map(\.thumbnail), "thumbnail in the test")
    }

    static func chapters(_ chapters: [KitPlan.Chapter], seconds: Double?) -> [KitFinding] {
        guard !chapters.isEmpty else { return [] }
        var out: [KitFinding] = []
        // A chapter is written in whole seconds, so the rules are held to what is written.
        let at = chapters.map { $0.at.rounded(.down) }
        if at[0] != 0 { out.append(.problem("The first chapter starts at \(clock(at[0])). YouTube wants it at 0:00.")) }
        if chapters.count < YouTubeRules.chapters { out.append(.problem("There are \(chapters.count) chapters. YouTube wants \(YouTubeRules.chapters) or more.")) }
        let ends = Array(at.dropFirst()) + (seconds.map { [$0] } ?? [])
        for (i, end) in ends.enumerated() {
            if end <= at[i] { out.append(.problem("The chapter “\(chapters[i].title)” is not before the one after it.")) }
            else if end - at[i] < YouTubeRules.chapterSeconds {
                out.append(.problem("The chapter “\(chapters[i].title)” is \(String(format: "%.1f", end - at[i])) s long. YouTube wants ten seconds or more."))
            }
        }
        return out
    }

    /// A finished picture's size and weight.
    static func thumbnail(_ id: String, width: Int, height: Int, bytes: Int) -> [KitFinding] {
        var out: [KitFinding] = []
        if width < YouTubeRules.testWidth || height < YouTubeRules.testHeight {
            out.append(.problem("The thumbnail “\(id)” is \(width) × \(height). Under 1280 × 720, YouTube shrinks every picture in the test to 480p."))
        } else if width < YouTubeRules.bestWidth || height < YouTubeRules.bestHeight {
            out.append(.note("The thumbnail “\(id)” is \(width) × \(height). That is enough for the test. YouTube recommends 3840 × 2160."))
        }
        if abs(Double(width) / Double(height) - 16.0 / 9) > 0.01 { out.append(.problem("The thumbnail “\(id)” is \(width) × \(height), which is not 16:9.")) }
        if bytes > YouTubeRules.thumbnailBytes { out.append(.problem("The thumbnail “\(id)” is \(bytes / 1_000_000) MB. YouTube takes 50 MB.")) }
        return out
    }

    /// The film's own shape and length: is it one that can be tested, and does it have its sound?
    /// `silent` is a render whose score is still to be added.
    static func film(width: Int, height: Int, seconds: Double, sound: Bool, silent: Bool = false, planned: Double?) -> [KitFinding] {
        var out: [KitFinding] = []
        if height >= width && seconds <= YouTubeRules.shortSeconds {
            out.append(.problem("The film is \(width) × \(height) and under three minutes, so YouTube makes it a Short, and a Short cannot be tested."))
        }
        if !sound {
            out.append(silent ? .note("This is the film without its score. The one to publish is the scored one.") : .problem("The film file has no sound."))
        }
        if let planned, abs(planned - seconds) > 0.1 {
            out.append(.problem(String(format: "The film is %.2f s long, and the kit was written for %.2f s.", seconds, planned)))
        }
        return out
    }

    private static func repeats(_ list: [String], _ what: String) -> [KitFinding] {
        var seen = Set<String>(), told = Set<String>()
        return list.filter { !seen.insert($0).inserted && told.insert($0).inserted }.map { .problem("The \(what) “\($0)” is there twice.") }
    }

    /// 0:07, 1:05, 1:02:03: as a chapter is written.
    static func clock(_ t: Double) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - The facts, filled in

enum KitText {
    /// `text` with every `{name}` replaced, and the names nothing is known about.
    static func fill(_ text: String, _ facts: [String: String]) -> (text: String, missing: [String]) {
        var out = "", missing: [String] = [], rest = Substring(text)
        while let m = rest.firstMatch(of: #/\{([A-Za-z][A-Za-z0-9_]*)\}/#) {
            out += rest[..<m.range.lowerBound]
            if let v = facts[String(m.1)] { out += v } else { missing.append(String(m.1)); out += m.0 }
            rest = rest[m.range.upperBound...]
        }
        return (out + rest, missing)
    }
}

// MARK: - Captions

/// A caption: what is said, sung or heard from one moment to another.
struct Cue: Codable, Equatable {
    var from: Double
    var to: Double
    var text: String
    /// The same in fewer words, for when there is no time to read the whole.
    var short: String? = nil
}

enum KitCaptions {
    /// Subtitles for adults allow 20 characters a second. No caption is up for less than a second.
    static let speed = 20.0, least = 1.0
    /// Two captions never touch: a player shows the one after a moment later.
    static let gap = 0.02
    /// Two lines of about 42 characters. Longer covers the picture.
    static let twoLines = 84

    /// How long a caption has to be up.
    static func needed(_ text: String, speed: Double) -> Double { max(least, Double(text.count) / speed) }
    private static func reads(_ c: Cue, _ speed: Double) -> Bool { c.to - c.from >= needed(c.text, speed: speed) - 0.005 }

    /// Gives every caption the time it takes to read. One that is too brief stays up into the silence after it; if that is
    /// not enough it says its `short` words; and if there are none, it is joined to the one after it, when the two can be
    /// read in the time they have together. Says what it did. What still cannot be read is left for `check` to find.
    static func settle(_ cues: [Cue], seconds: Double?, speed: Double) -> (cues: [Cue], notes: [String]) {
        var list = cues, notes: [String] = [], i = 0
        while i < list.count {
            defer { i += 1 }
            let room = i + 1 < list.count ? list[i + 1].from - gap : (seconds ?? list[i].to)
            func stay() { list[i].to = max(list[i].to, min(room, list[i].from + needed(list[i].text, speed: speed))) }
            if reads(list[i], speed) { continue }
            stay()
            if reads(list[i], speed) { continue }
            let at = KitRules.clock(list[i].from)
            if let short = list[i].short {
                list[i].text = short
                stay()
                notes.append("There is no time to read the whole line at \(at), so the caption says: \(short)")
                if reads(list[i], speed) { continue }
            }
            guard i + 1 < list.count else { continue }
            var both = list[i]
            both.text += " " + list[i + 1].text; both.to = list[i + 1].to; both.short = nil
            let after = i + 2 < list.count ? list[i + 2].from - gap : (seconds ?? both.to)
            both.to = max(both.to, min(after, both.from + needed(both.text, speed: speed)))
            if reads(both, speed) {
                notes.append("At \(at), “\(list[i].text)” is too brief alone, so it is joined to the caption after it.")
                list[i] = both; list.remove(at: i + 1)
            }
        }
        return (list, notes)
    }

    static func check(_ cues: [Cue], seconds: Double?, speed: Double) -> [KitFinding] {
        var out: [KitFinding] = []
        for (i, c) in cues.enumerated() {
            let at = KitRules.clock(c.from), said = c.text.count > 40 ? c.text.prefix(38) + "…" : Substring(c.text)
            if c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.problem("The caption at \(at) is empty.")); continue }
            if c.to <= c.from { out.append(.problem("The caption “\(said)” ends before it starts.")); continue }
            if c.from < 0 { out.append(.problem("The caption “\(said)” starts before the film.")) }
            if i > 0 && c.from < cues[i - 1].to { out.append(.problem("The caption “\(said)” at \(at) starts before the one ahead of it has left.")) }
            if let seconds, c.to > seconds + 0.001 {
                out.append(.problem(String(format: "The caption “%@” ends at %.2f s, after the film does (%.2f s).", String(said), c.to, seconds)))
            }
            if !reads(c, speed) {
                out.append(.problem(String(format: "The caption “%@” at %@ is up for %.1f s and takes %.1f s to read.", String(said), at, c.to - c.from,
                                           needed(c.text, speed: speed))))
            }
            if c.text.contains("\n\n") || c.text.contains("-->") { out.append(.problem("The caption “\(said)” has an empty line or an arrow in it, which ends it early.")) }
            if c.text.count > twoLines { out.append(.note("The caption at \(at) has \(c.text.count) characters, more than two lines. It covers more of the picture.")) }
        }
        return out
    }

    // The three plain-text formats YouTube's page (support.google.com/youtube/answer/2734698) gives: SubRip and SubViewer,
    // which it calls basic, and WebVTT, which it calls "in initial implementation".
    static func srt(_ cues: [Cue]) -> String {
        cues.enumerated().map { "\($0 + 1)\n\(stamp($1.from, ",")) --> \(stamp($1.to, ","))\n\($1.text)\n" }.joined(separator: "\n")
    }
    static func vtt(_ cues: [Cue]) -> String {
        "WEBVTT\n\n" + cues.enumerated().map { i, c in
            let text = c.text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            return "\(i + 1)\n\(stamp(c.from, ".")) --> \(stamp(c.to, "."))\n\(text)\n"
        }.joined(separator: "\n")
    }
    static func sbv(_ cues: [Cue]) -> String {
        cues.map { "\(stamp($0.from, ".").dropFirst()),\(stamp($0.to, ".").dropFirst())\n\($0.text)\n" }.joined(separator: "\n")
    }
    private static func stamp(_ t: Double, _ point: String) -> String {
        let ms = Int((t * 1000).rounded())
        return String(format: "%02d:%02d:%02d%@%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, point, ms % 1000)
    }

    /// Reads a WebVTT or SubRip file: its times and its text. Notes, styles and positions are left out.
    static func read(_ file: String) throws -> [Cue] {
        let blocks = file.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{FEFF}", with: "")
            .split(separator: #/\n[ \t]*\n+/#).map { $0.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) }
        return try blocks.compactMap { lines in
            if let head = lines.first, head.hasPrefix("NOTE") || head.hasPrefix("STYLE") || head.hasPrefix("REGION") { return nil }
            guard let k = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let ends = lines[k].components(separatedBy: "-->")
            guard ends.count == 2, let a = seconds(ends[0]), let b = seconds(ends[1]) else {
                throw KitError("the captions file has a time that cannot be read: \(lines[k])")
            }
            let text = lines[(k + 1)...].joined(separator: "\n").replacing(#/<[^>]*>/#, with: "")
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
            return Cue(from: a, to: b, text: text)
        }
    }
    private static func seconds(_ s: String) -> Double? {
        guard let first = s.split(separator: " ").first else { return nil }
        let parts = first.replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard parts.count == 2 || parts.count == 3, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }
}

struct KitError: LocalizedError {
    let errorDescription: String?
    init(_ s: String) { errorDescription = s }
}

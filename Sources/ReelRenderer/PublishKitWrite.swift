// PublishKitWrite.swift — the publishing kit's folder: everything a person needs to put a film on YouTube and to run an A/B
// test there, written from the film's own data (README, The publishing kit). `kit`, `render --kit` and `kittest`.
import AppKit
import Foundation

/// A kit read from its file, its facts filled in and its captions timed: everything but the pictures and the film.
struct PublishKit {
    let plan: KitPlan
    let base: URL
    let titles: [KitPlan.Title]
    let description: String
    let comment: String
    let cues: [Cue]
    let findings: [KitFinding]
    /// The film's length as the kit goes by it.
    let seconds: Double?

    /// The options of the test, the first one what everybody sees if nothing wins.
    var options: [(letter: String, thumbnail: KitPlan.Thumbnail, title: String)] {
        plan.test.enumerated().compactMap { i, o in
            guard let t = plan.thumbnails.first(where: { $0.id == o.thumbnail }), i < 26 else { return nil }
            return (String(UnicodeScalar(UInt8(65 + i))), t, titles.first { $0.id == o.title }?.text ?? title)
        }
    }
    /// The title the film goes up with.
    var title: String { titles.first { $0.id == plan.test.first?.title }?.text ?? titles.first?.text ?? plan.name }
    var testsTitles: Bool { plan.test.contains { $0.title != nil } }

    /// `seconds` is the finished film's length; without a film the plan's own is used.
    init(_ url: URL, seconds film: Double? = nil) throws {
        base = url.deletingLastPathComponent()
        do { plan = try JSONDecoder().decode(KitPlan.self, from: try Data(contentsOf: url)) } catch let e as DecodingError {
            throw KitError("\(url.lastPathComponent) cannot be read: \(PublishKit.say(e))")
        }
        guard !plan.name.isEmpty, !plan.name.contains("/") else { throw KitError("the kit's name goes into its files' names: no slash, and not empty") }
        seconds = film ?? plan.seconds
        var facts: [String: String] = [:], out: [KitFinding] = []
        switch plan.facts {
        case .file(let f): facts = try JSONDecoder().decode([String: Fact].self, from: try Data(contentsOf: PublishKit.url(f, base))).mapValues(\.text)
        case .values(let v): facts = v.mapValues(\.text)
        case nil: break
        }
        let chapters = plan.chapters ?? []
        // Two facts are the kit's own.
        if !chapters.isEmpty { facts["chapters"] = chapters.map { "\(KitRules.clock($0.at)) \($0.title)" }.joined(separator: "\n") }
        if let seconds { facts["length"] = KitRules.clock(seconds) }
        func fill(_ s: String, _ place: String) -> String {
            let (text, missing) = KitText.fill(s, facts)
            out += missing.map { .problem("\(place) asks for {\($0)}, and no fact has that name.") }
            return text
        }
        /// Lines filled in; one that held nothing but facts, and they are empty, goes.
        func lines(_ l: [String], _ place: String) -> String {
            l.map { ($0, fill($0, place)) }.filter { !($0.1.isEmpty && !$0.0.isEmpty) }.map(\.1).joined(separator: "\n")
        }
        titles = plan.titles.map { KitPlan.Title(id: $0.id, text: fill($0.text, "A title")) }
        description = lines(plan.description, "The description")
        comment = lines(plan.comment ?? [], "The pinned comment")
        out += KitRules.titles(titles) + KitRules.description(description)
        out += KitRules.test(plan.test, thumbnails: plan.thumbnails.map(\.id), titles: titles.map(\.id))
        out += KitRules.chapters(chapters, seconds: seconds)
        if !chapters.isEmpty, !plan.description.contains(where: { $0.contains("{chapters}") }) {
            out.append(.problem("The film has chapters, but the description has no {chapters}, and YouTube reads them only there."))
        }
        let read: [Cue]
        switch plan.captions {
        case .file(let f): read = try KitCaptions.read(try String(contentsOf: PublishKit.url(f, base), encoding: .utf8))
        case .lines(let l): read = l.map { Cue(from: $0.from, to: $0.to, text: fill($0.text, "A caption"), short: $0.short.map { fill($0, "A caption") }) }
        case nil: read = []; out.append(.problem("The film has no captions."))
        }
        let speed = plan.readingSpeed ?? KitCaptions.speed, settled = KitCaptions.settle(read, seconds: seconds, speed: speed)
        cues = settled.cues
        out += KitCaptions.check(cues, seconds: seconds, speed: speed) + settled.notes.map { .note($0 + ".") }
        findings = out
    }

    static func url(_ path: String, _ base: URL) -> URL {
        let p = (path as NSString).expandingTildeInPath
        return p.hasPrefix("/") ? URL(fileURLWithPath: p) : base.appendingPathComponent(p)
    }

    private static func say(_ e: DecodingError) -> String {
        func at(_ c: DecodingError.Context) -> String { c.codingPath.isEmpty ? "" : " in " + c.codingPath.map { $0.intValue.map { "number \($0 + 1)" } ?? $0.stringValue }.joined(separator: ", ") }
        switch e {
        case .keyNotFound(let k, let c): return "there is no “\(k.stringValue)”\(at(c))"
        case .typeMismatch(_, let c), .valueNotFound(_, let c): return "the wrong kind of value\(at(c))"
        case .dataCorrupted(let c): return ((c.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String ?? c.debugDescription) + at(c)
        @unknown default: return e.localizedDescription
        }
    }

    // MARK: Writing it

    /// What a kit's folder holds that is made anew each time. `results.txt` is not among them: a person writes in it.
    private static let made = ["start-here.html", "film", "thumbnails", "captions", "titles.txt", "description.txt", "pinned-comment.txt", "checks.txt"]

    /// Writes the folder and returns everything the checks found. It is made beside itself and moved into place whole, so
    /// a kit that fails half way leaves the one before it as it was. `scene` draws a moment of the renderer's own cut.
    func write(to out: URL, film: URL?, small: URL?, silent: Bool = false, scene: (Double) throws -> CGImage) throws -> [KitFinding] {
        let fm = FileManager.default, there = (try? fm.contentsOfDirectory(atPath: out.path))?.filter { $0 != ".DS_Store" } ?? []
        if !there.isEmpty && !there.contains("checks.txt") { throw KitError("\(out.path) has other things in it: a kit wants a folder of its own") }
        func source(_ u: URL) throws -> URL {
            if u.resolvingSymlinksInPath().path.hasPrefix(out.resolvingSymlinksInPath().path + "/") { throw KitError("\(u.path) is inside the kit's folder, which is made anew") }
            return u
        }
        let part = out.deletingLastPathComponent().appendingPathComponent("." + out.lastPathComponent + ".part", isDirectory: true)
        try? fm.removeItem(at: part)
        defer { try? fm.removeItem(at: part) }
        for d in ["film", "thumbnails", "captions"] { try fm.createDirectory(at: part.appendingPathComponent(d), withIntermediateDirectories: true) }
        func put(_ s: String, _ name: String) throws { try (s.hasSuffix("\n") ? s : s + "\n").write(to: part.appendingPathComponent(name), atomically: false, encoding: .utf8) }
        var found = findings, files: [String] = []

        // The film and its small copy. On APFS a copy shares the film's blocks until one of them changes.
        var hdr: String?
        if let film {
            let f = try KitDraw.film(try source(film)); hdr = f.hdr
            found += f.findings + KitRules.film(width: f.width, height: f.height, seconds: f.seconds, sound: f.sound, silent: silent, planned: plan.seconds)
            files.append("film/\(plan.name).\(film.pathExtension.lowercased())")
            try fm.copyItem(at: film, to: part.appendingPathComponent(files[0]))
            let copy = "film/\(plan.name)-small.mp4"
            if let small { try fm.copyItem(at: try source(small), to: part.appendingPathComponent(copy)); files.append(copy) }
            else if case .make(let height, let megabits) = plan.small {
                if f.hdr != nil { found.append(.note("The film is HDR, so no small copy was made from it.")) }
                else { try KitDraw.small(film, height: height, megabits: megabits, to: part.appendingPathComponent(copy)); files.append(copy) }
            } else { found.append(.note("There is no small copy of the film.")) }
        } else {
            found.insert(.problem("The film is not in the kit yet."), at: 0)
            try put("The film goes here when it is rendered: \(plan.name).mp4, and \(plan.name)-small.mp4 to look at on a phone.", "film/not-rendered-yet.txt")
        }

        // The thumbnails: the test's own by their letters, then the spare ones.
        let letters = Dictionary(options.map { ($0.thumbnail.id, $0.letter) }, uniquingKeysWith: { a, _ in a })
        var pictures: [String: (file: String, image: CGImage)] = [:], same: [Data: String] = [:]
        for t in plan.thumbnails {
            let words = try (t.words ?? []).map { w -> KitPlan.Words in
                let (text, missing) = KitText.fill(w.text, factsForWords)
                if let m = missing.first { throw KitError("the thumbnail “\(t.id)” asks for {\(m)}, and no fact has that name") }
                return KitPlan.Words(text: text, size: w.size, x: w.x, y: w.y, align: w.align, weight: w.weight, color: w.color)
            }
            let name = "thumbnails/\(letters[t.id] ?? "spare")-\(t.id).jpg", url = part.appendingPathComponent(name)
            let from: CGImage, plain = words.isEmpty && t.shade == nil
            switch (t.picture, t.scene, t.frame) {
            case (let p?, nil, nil):
                let u = try source(PublishKit.url(p, base))
                from = try KitDraw.load(u)
                // A finished JPEG goes in as it is: compressing it again would only cost it.
                if plain && ["jpg", "jpeg"].contains(u.pathExtension.lowercased()) { try fm.copyItem(at: u, to: url) }
            case (nil, let at?, nil): from = try scene(at)
            case (nil, nil, let at?):
                guard let film else { found.append(.problem("The thumbnail “\(t.id)” is a frame of the film, which is not there yet.")); continue }
                from = try KitDraw.frame(film, at: at)
            default: throw KitError("the thumbnail “\(t.id)” wants one of picture, scene and frame")
            }
            let done = plain ? from : try KitDraw.thumbnail(from, shade: t.shade, words: words)
            if !fm.fileExists(atPath: url.path) { try KitDraw.jpeg(done, to: url) }
            let data = try Data(contentsOf: url)
            found += KitRules.thumbnail(t.id, width: done.width, height: done.height, bytes: data.count) + (try KitDraw.check(t.id, words))
            if let twin = same[data] { found.append(.problem("The thumbnails “\(twin)” and “\(t.id)” are the same picture.")) }
            same[data] = t.id; pictures[t.id] = (name, done)
        }
        let shown = options.compactMap { o in pictures[o.thumbnail.id].map { (picture: $0.image, title: o.title) } }
        if !shown.isEmpty { try KitDraw.sheet(shown, length: seconds.map(KitRules.clock) ?? "0:00", to: part.appendingPathComponent("thumbnails/as-a-phone-shows-them.png")) }

        // The words.
        let tested = plan.test.compactMap(\.title), rest = titles.filter { !tested.contains($0.id) }
        var list = testsTitles ? options.map { "\($0.letter)  \($0.title)  (\($0.title.count) characters)" } : []
        if !rest.isEmpty { list += (testsTitles ? ["", "Not in the test:"] : []) + rest.map { "\($0.text)  (\($0.text.count) characters)" } }
        try put(list.joined(separator: "\n"), "titles.txt")
        try put(description, "description.txt")
        if !comment.isEmpty { try put(comment, "pinned-comment.txt") }
        if !cues.isEmpty {
            try put(KitCaptions.srt(cues), "captions/\(plan.name).srt")
            try put(KitCaptions.vtt(cues), "captions/\(plan.name).vtt")
            try put(KitCaptions.sbv(cues), "captions/\(plan.name).sbv")
        }
        let problems = found.filter { $0.kind == .problem }, notes = found.filter { $0.kind == .note }
        try put((problems.isEmpty ? ["Nothing to mend."] : ["TO MEND"] + problems.map { "- " + $0.text }).joined(separator: "\n")
                + (notes.isEmpty ? "" : "\n\nGOOD TO KNOW\n" + notes.map { "- " + $0.text }.joined(separator: "\n")), "checks.txt")
        try put(KitPage(kit: self, film: files.first, small: files.dropFirst().first, hdr: hdr, pictures: pictures.mapValues(\.file), problems: problems, notes: notes).html, "start-here.html")

        // Into place.
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        for name in PublishKit.made {
            let new = part.appendingPathComponent(name), old = out.appendingPathComponent(name)
            if fm.fileExists(atPath: old.path) { try fm.removeItem(at: old) }
            if fm.fileExists(atPath: new.path) { try fm.moveItem(at: new, to: old) }
        }
        let results = out.appendingPathComponent("results.txt")
        if !fm.fileExists(atPath: results.path) { try KitPage.results(self).write(to: results, atomically: true, encoding: .utf8) }
        return found
    }

    /// The facts, for the words on the thumbnails.
    private var factsForWords: [String: String] {
        switch plan.facts {
        case .file(let f): return ((try? JSONDecoder().decode([String: Fact].self, from: Data(contentsOf: PublishKit.url(f, base)))) ?? [:]).mapValues(\.text)
        case .values(let v): return v.mapValues(\.text)
        case nil: return [:]
        }
    }
}

// MARK: - The page that says what to do

/// `start-here.html`: the checks, the upload step by step, both ways to test, and what to do afterwards. What it says about
/// YouTube is from its help pages as they were on 2026-12-26 (`YouTubeRules`).
struct KitPage {
    let kit: PublishKit
    let film: String?, small: String?, hdr: String?
    let pictures: [String: String]
    let problems: [KitFinding], notes: [KitFinding]

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    var html: String {
        let e = KitPage.escape, options = kit.options, language = kit.plan.language ?? "English"
        func copy(_ s: String, _ label: String, rows: Int) -> String {
            "<div class=\"copy\"><textarea readonly rows=\"\(rows)\" aria-label=\"\(e(label))\">\(e(s))</textarea><button>Copy</button></div>"
        }
        func steps(_ s: [String]) -> String { "<ol>" + s.map { "<li>\($0)</li>" }.joined() + "</ol>" }
        func list(_ s: [String]) -> String { "<ul>" + s.map { "<li>\($0)</li>" }.joined() + "</ul>" }
        let titled = kit.testsTitles
        let option = options.map { o in
            """
            <figure><img src="\(e(pictures[o.thumbnail.id] ?? ""))" alt="\(e(o.thumbnail.about ?? o.thumbnail.id))"><figcaption><b>\(o.letter)</b>\(o.letter == "A" ? " (shown to everybody if nothing wins)" : "")<br>\
            \(e(o.thumbnail.about ?? o.thumbnail.id))</figcaption>\(titled ? copy(o.title, "Title \(o.letter)", rows: 2) + "<p class=\"g\">\(o.title.count) characters</p>" : "")</figure>
            """
        }.joined()
        let spare = kit.plan.thumbnails.filter { t in !kit.plan.test.contains { $0.thumbnail == t.id } }.compactMap { t in pictures[t.id].map { "<code>\(e($0))</code>" } }
        let order = options.map { "<code>\(e((pictures[$0.thumbnail.id] ?? $0.thumbnail.id).replacingOccurrences(of: "thumbnails/", with: "")))</code>" }.joined(separator: ", ")

        var upload = [
            film.map { "On a computer, open YouTube Studio and click <b>Create</b>, then <b>Upload videos</b>. Choose <code>\(e($0))</code>.\(hdr == nil ? "" : " It is HDR. YouTube makes the ordinary version itself, so look at that one too.")" }
                ?? "The film isn’t here yet. When it’s rendered, the kit is made again with the film in it.",
            "Title:" + copy(kit.title, "Title", rows: 1),
            "Description:" + copy(kit.description, "Description", rows: 8),
            "Thumbnail: <code>\(e(options.first.flatMap { pictures[$0.thumbnail.id] } ?? ""))</code>.",
            "Audience: choose that it’s not made for kids. YouTube doesn’t test videos made for kids.",
        ]
        if !kit.cues.isEmpty {
            upload.append("Subtitles: add \(e(language)), choose <b>Upload file</b>, then <b>With timing</b>, and choose <code>captions/\(e(kit.plan.name)).srt</code>. The other two files say the same, in case that one is refused.")
        }
        upload.append("Visibility: <b>Unlisted</b> first. Only people with the link can see it. Watch it once through with the captions on, and look at the darkest and the busiest moments, where YouTube’s compression shows most.")
        upload.append("Then make it <b>Public</b>. A Premiere can’t be tested until it’s over.")
        if !kit.comment.isEmpty { upload.append("Post this comment and pin it:" + copy(kit.comment, "Pinned comment", rows: 6)) }

        let open = "In YouTube Studio on a computer, open <b>Content</b> and click the video."
        let start = "Under the thumbnail, click <b>A/B Testing</b>. If it says <b>Experiments</b>, click that and choose A/B testing."
        let pictureOnly = steps([open, start, "Choose <b>Thumbnail only</b>.", "Add \(order), in this order. The first is the one everybody gets if nothing wins.", "Click <b>Done</b>."])
        let both = !titled ? "" : """
            <div class="way"><h3>Or: titles and thumbnails</h3><p>Use this to find the best pair. If one wins, you won’t know whether it was the picture or the title.</p>\
            \(steps([open, start, "Choose <b>Title and thumbnail</b>.", "Add each picture with its title:" + options.map { "<br><b>\($0.letter)</b> <code>\(e((pictures[$0.thumbnail.id] ?? "").replacingOccurrences(of: "thumbnails/", with: "")))</code> with “\(e($0.title))”" }.joined(), "Click <b>Done</b>."]))</div>
            """
        return """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>\(e(kit.title)): publishing kit</title><style>
        :root{color-scheme:light dark;--g:light-dark(#6e6e73,#a1a1a6);--c:light-dark(#f2f2f5,#1b1d24);--l:light-dark(#d9d9de,#33363f)}*{box-sizing:border-box}
        body{margin:0;background:light-dark(#fff,#0b0c10);color:light-dark(#1d1d1f,#f5f5f7);font:17px/1.45 -apple-system,system-ui,sans-serif}main{max-width:820px;margin:0 auto;padding:28px 18px 60px}
        h1{font-size:30px;line-height:1.15;margin:0 0 6px}h2{font-size:23px;margin:44px 0 8px}h3{font-size:18px;margin:0 0 4px}p{margin:8px 0}li{margin:9px 0}.g{color:var(--g);font-size:15px}img{display:block;width:100%;border-radius:10px}
        code{font:14px ui-monospace,monospace;background:var(--c);padding:1px 5px;border-radius:5px;overflow-wrap:anywhere}.card,.way{background:var(--c);border-radius:12px;padding:14px 18px;margin:12px 0}
        .stop{border-left:4px solid #ff9f0a}.options{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:18px}figure{margin:0}figcaption{margin:8px 0}
        .copy{display:flex;gap:8px;align-items:flex-start;margin:6px 0}textarea{flex:1;min-width:0;font:15px/1.4 -apple-system,system-ui;padding:8px 10px;border:1px solid var(--l);border-radius:8px;background:transparent;color:inherit;resize:vertical}
        button{font:600 14px -apple-system,system-ui;padding:8px 12px;border:0;border-radius:8px;background:#0a64d8;color:#fff}
        </style></head><body><main>
        <h1>\(e(kit.title))</h1><p class="g">Everything for putting this video on YouTube and testing its picture\(titled ? " and title" : "").</p>
        \(problems.isEmpty ? "" : "<div class=\"card stop\"><h3>Mend these first</h3>\(list(problems.map { e($0.text) }))</div>")
        <h2>The options</h2><div class="options">\(option)</div>
        \(spare.isEmpty ? "" : "<p class=\"g\">Not in the test: \(spare.joined(separator: ", ")).</p>")
        <h2>As a phone shows them</h2><img src="thumbnails/as-a-phone-shows-them.png" alt="Each option in a phone’s feed and list, on dark and on light">
        <h2>1. Upload it</h2>\(steps(upload))
        <h2>2. Start the test</h2><p>\(titled ? "Pick one of these two. A video runs one test at a time." : "One test, up to three pictures.")</p>
        <div class="way"><h3>Thumbnails only</h3><p>Use this to find the best picture. The title stays the same for everybody.</p>\(pictureOnly)</div>\(both)
        <p>Leave the title and the thumbnail alone while it runs. Changing either one stops the test.</p>
        <p class="g">Experiments has a second choice, Dynamic thumbnails. That one never picks a winner: it goes on showing different people different pictures until you stop it. Choose A/B testing if you want an answer.</p>
        <h2>3. Wait</h2><p>It takes a few days, up to two weeks. YouTube shows the options to different people at the same time and compares how much watch time each one brings, not how many clicks. To look in, open the video’s <b>Analytics</b>, then <b>Reach</b>, then <b>Manage test</b>.</p>
        <h2>4. When it ends</h2>\(list([
            "<b>Winner:</b> one clearly brought more watch time. YouTube shows it to everybody from then on.",
            "<b>Performed same:</b> they did about equally well. YouTube shows option A. Pick the one you like.",
            "<b>Inconclusive:</b> no clear difference, often because too few people saw it. YouTube shows option A. You can change it by hand.",
        ]))<p>Write it down in <code>results.txt</code>, so the next video starts from it.</p>
        <h2>If the test can’t be started</h2>\(list([
            "<b>There’s no A/B Testing button.</b> It’s only on a computer, and the channel needs advanced features: Settings, Channel, Feature eligibility.",
            "<b>The video is private, made for kids or age-restricted,</b> or it’s a Short or a Premiere that isn’t over. None of those can be tested.",
            "<b>It says the daily thumbnail limit is reached.</b> Try again in 24 hours.",
            "<b>The test stopped by itself.</b> The title or the thumbnail was changed. Start it again.",
            "<b>Still nothing?</b> Leave option A up. Don’t swap pictures by hand every few days to compare them: different days bring different viewers.",
        ]))
        \(notes.isEmpty ? "" : "<h2>Good to know</h2>\(list(notes.map { e($0.text) }))")
        <h2>Where this comes from</h2><p class="g">YouTube’s help pages, read on December 26, 2026. If Studio looks different, go by Studio.</p>\(list([
            ("A/B testing", 16391400), ("Thumbnails", 72431), ("Uploading, titles and descriptions", 57407), ("Caption files", 2734698), ("Chapters", 9884579), ("Public, unlisted and private", 157177), ("HDR", 7126552), ("Advanced features", 9890437),
        ].map { "<a href=\"https://support.google.com/youtube/answer/\($0.1)\">\($0.0)</a>" }))
        </main><script>document.querySelectorAll('.copy button').forEach(b=>b.onclick=()=>{const t=b.previousElementSibling;t.select();document.execCommand('copy');b.textContent='Copied';setTimeout(()=>b.textContent='Copy',1500)})</script></body></html>
        """
    }

    /// The sheet to write on when the test is over.
    static func results(_ kit: PublishKit) -> String {
        """
        \(kit.title)
        What the test said. This file is yours: making the kit again leaves it alone.

        The video's address:
        Made public on:
        Test started on:
        What was tested (thumbnails only, or titles and thumbnails):
        Test ended on:
        Result (winner, performed same, or inconclusive):

        Watch time share of each option:
        \(kit.options.map { "\($0.letter)  \($0.thumbnail.id)\(kit.testsTitles ? ", “\($0.title)”" : ""):" }.joined(separator: "\n"))

        Impressions while it ran:
        What is up now:
        What to do differently next time:

        """
    }
}

// MARK: - The commands

@MainActor
enum PublishKitCommand {
    /// Draws a moment of the cut this renderer has selected (`REEL`), without compression; it reads the cut's inputs only
    /// when a kit asks for a scene.
    static func scenes() -> (Double) throws -> CGImage {
        var drawn: (Compositor, Env)?
        return { t in
            guard t >= 0, t < Stage.duration else { throw KitError("the film has no moment \(t) s") }
            let (comp, env) = try drawn ?? { let c = Compositor(); return (c, try makeEnv(c)) }()
            drawn = (comp, env)
            let f = min(Stage.frames - 1, Int((t * Double(Stage.fps)).rounded()))
            return comp.still(try layers(frame: f, env: env), frame: f)
        }
    }

    /// kit <kit.json> <folder> [--film f.mp4] [--small f.mp4], or kit --check <kit.json>: only what it says, nothing written.
    static func run(args: [String]) throws {
        if args.first == "--check", args.count == 2 { return try check(URL(fileURLWithPath: args[1])) }
        var rest = args
        func option(_ name: String) throws -> URL? {
            guard let i = rest.firstIndex(of: name) else { return nil }
            guard i + 1 < rest.count else { throw KitError("\(name) wants a file") }
            defer { rest.removeSubrange(i...(i + 1)) }
            return URL(fileURLWithPath: rest[i + 1])
        }
        let film = try option("--film"), small = try option("--small")
        guard rest.count == 2 else { throw KitError("kit <kit.json> <folder> [--film f.mp4] [--small f.mp4]") }
        try make(URL(fileURLWithPath: rest[0]), to: URL(fileURLWithPath: rest[1], isDirectory: true), film: film, small: small, scene: scenes())
    }

    /// Reads a kit's file and stops at the first thing in its words that has to be mended.
    static func check(_ file: URL, seconds: Double? = nil) throws {
        let kit = try PublishKit(file, seconds: seconds)
        for f in kit.findings where f.kind == .problem { throw KitError("the kit: \(f.text)") }
        print("the kit reads: \(kit.options.count) options, \(kit.titles.count) titles, \(kit.cues.count) captions")
    }

    /// Makes the kit, prints what its checks found, and fails if something has to be mended. The folder is there either way.
    static func make(_ file: URL, to out: URL, film given: URL?, small givenSmall: URL?, silent: Bool = false, scene: (Double) throws -> CGImage) throws {
        let plan = try PublishKit(file), film = given ?? plan.plan.film.map { PublishKit.url($0, plan.base) }
        var small = givenSmall
        if small == nil, case .file(let f) = plan.plan.small { small = PublishKit.url(f, plan.base) }
        let kit = film == nil ? plan : try PublishKit(file, seconds: try KitDraw.film(film!).seconds)
        let found = try kit.write(to: out, film: film, small: small, silent: silent, scene: scene), problems = found.filter { $0.kind == .problem }
        for f in problems { print("  to mend: \(f.text)") }
        for f in found where f.kind == .note { print("  note: \(f.text)") }
        print("kit: \(kit.options.count) options, \(kit.titles.count) titles, \(kit.description.count) characters of description, \(kit.cues.count) captions → \(out.path)")
        if !problems.isEmpty { throw KitError("the kit has \(problems.count) thing\(problems.count == 1 ? "" : "s") to mend (\(out.path)/checks.txt)") }
    }
}

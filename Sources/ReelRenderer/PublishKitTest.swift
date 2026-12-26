// PublishKitTest.swift — `kittest`: the publishing kit's own check. A whole kit made from a description that is right has
// nothing to mend and reads back as it was written; and each rule, given the one thing it is for, says so.
import AppKit
import Foundation

@MainActor
enum KitTest {
    static func run(args: [String]) throws {
        let dir = args.first.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("kittest-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { if args.isEmpty { try? FileManager.default.removeItem(at: dir) } }
        var passed = 0, failed: [String] = []
        func expect(_ what: String, _ ok: Bool) { if ok { passed += 1 } else { failed.append(what); print("  FAILED: \(what)") } }
        /// One thing wrong: the rule says so, as a problem or a note, in words that name it.
        func finds(_ what: String, _ found: [KitFinding], _ kind: KitFinding.Kind, _ words: String) {
            expect("\(what): “\(words)” in \(found.map(\.text))", found.contains { $0.kind == kind && $0.text.contains(words) })
        }

        // The rules, on what is right and on what is wrong.
        let fine = [KitPlan.Title(id: "a", text: "One"), KitPlan.Title(id: "b", text: "Two")]
        expect("titles that are right", KitRules.titles(fine).isEmpty)
        expect("a title of 100 characters is no problem", !KitRules.titles([.init(id: "a", text: String(repeating: "é", count: 100))]).contains { $0.kind == .problem })
        finds("a title of 101", KitRules.titles([.init(id: "a", text: String(repeating: "x", count: 101))]), .problem, "101 characters")
        finds("a title of 60", KitRules.titles([.init(id: "a", text: String(repeating: "x", count: 60))]), .note, "cut it off")
        finds("a title with <", KitRules.titles([.init(id: "a", text: "1 < 2")]), .problem, "refuses")
        finds("a title twice", KitRules.titles([.init(id: "a", text: "One"), .init(id: "b", text: "One")]), .problem, "twice")
        finds("no title", KitRules.titles([]), .problem, "no title")
        finds("an empty title", KitRules.titles([.init(id: "a", text: " ")]), .problem, "empty")
        expect("a description of 5000", KitRules.description(String(repeating: "x", count: 5000)).isEmpty)
        finds("a description of 5001", KitRules.description(String(repeating: "x", count: 5001)), .problem, "5001 characters")
        finds("an empty description", KitRules.description("\n"), .problem, "empty")
        finds("a description with >", KitRules.description("a > b"), .problem, "refuses")
        func test(_ o: [(String, String?)]) -> [KitFinding] { KitRules.test(o.map { .init(thumbnail: $0.0, title: $0.1) }, thumbnails: ["1", "2", "3", "4"], titles: ["a", "b"]) }
        expect("a test of pictures", test([("1", nil), ("2", nil), ("3", nil)]).isEmpty)
        expect("a test of pairs", test([("1", "a"), ("2", "b")]).isEmpty)
        finds("one option", test([("1", nil)]), .problem, "at least two")
        finds("four options", test([("1", nil), ("2", nil), ("3", nil), ("4", nil)]), .problem, "YouTube takes 3")
        finds("a thumbnail that is not there", test([("1", nil), ("9", nil)]), .problem, "“9”")
        finds("a title that is not there", test([("1", "a"), ("2", "z")]), .problem, "“z”")
        finds("a pair without its title", test([("1", "a"), ("2", nil)]), .problem, "some have none")
        finds("a thumbnail twice", test([("1", nil), ("1", nil)]), .problem, "twice")
        func chapters(_ at: [Double], _ seconds: Double?) -> [KitFinding] { KitRules.chapters(at.map { .init(at: $0, title: "at \($0)") }, seconds: seconds) }
        expect("chapters that are right", chapters([0, 10, 25.9], 40).isEmpty && chapters([], 40).isEmpty)
        finds("chapters that start late", chapters([1, 12, 30], 60), .problem, "at 0:00")
        finds("two chapters", chapters([0, 12], 60), .problem, "3 or more")
        finds("a chapter of nine seconds", chapters([0, 9, 30], 60), .problem, "9.0 s long")
        finds("chapters out of order", chapters([0, 30, 20], 60), .problem, "not before")
        finds("a last chapter that is brief", chapters([0, 20, 55], 60), .problem, "5.0 s long")
        expect("a thumbnail at 4K", KitRules.thumbnail("a", width: 3840, height: 2160, bytes: 5_000_000).isEmpty)
        finds("a thumbnail at 720p", KitRules.thumbnail("a", width: 1280, height: 720, bytes: 100), .note, "enough for the test")
        finds("a small thumbnail", KitRules.thumbnail("a", width: 1279, height: 720, bytes: 100), .problem, "480p")
        finds("a square thumbnail", KitRules.thumbnail("a", width: 2160, height: 2160, bytes: 100), .problem, "not 16:9")
        finds("a heavy thumbnail", KitRules.thumbnail("a", width: 3840, height: 2160, bytes: 50_000_001), .problem, "50 MB")
        expect("a film that is right", KitRules.film(width: 3840, height: 2160, seconds: 93, sound: true, planned: 93.05).isEmpty)
        finds("a square minute", KitRules.film(width: 1080, height: 1080, seconds: 60, sound: true, planned: nil), .problem, "Short")
        expect("a square four minutes is no Short", KitRules.film(width: 1080, height: 1080, seconds: 240, sound: true, planned: nil).isEmpty)
        finds("a film without sound", KitRules.film(width: 1920, height: 1080, seconds: 60, sound: false, planned: nil), .problem, "no sound")
        finds("a render before its score", KitRules.film(width: 1920, height: 1080, seconds: 60, sound: false, silent: true, planned: nil), .note, "without its score")
        finds("a film of another length", KitRules.film(width: 1920, height: 1080, seconds: 60, sound: true, planned: 61), .problem, "written for 61.00")
        let filled = KitText.fill("{a} and {b}, {not here} {", ["a": "one"])
        expect("facts filled in, and the one missing named", filled.text == "one and {b}, {not here} {" && filled.missing == ["b"])
        expect("a number as it is read", (try? JSONDecoder().decode([Fact].self, from: Data("[5649, \"4.9\", 1.5]".utf8)).map(\.text)) == ["5,649", "4.9", "1.5"])

        // The captions: given their time where there is some, and told of where there is none.
        func check(_ c: [Cue], _ seconds: Double? = 60) -> [KitFinding] { KitCaptions.check(c, seconds: seconds, speed: 20) }
        let words = String(repeating: "word ", count: 8).trimmingCharacters(in: .whitespaces)            // 39 characters: 1.95 s
        expect("captions that are right", check([Cue(from: 0, to: 2, text: words), Cue(from: 2, to: 4, text: words)]).isEmpty)
        finds("a caption that is too brief", check([Cue(from: 0, to: 1.9, text: words)]), .problem, "takes 1.9 s to read")
        finds("a word that flashes by", check([Cue(from: 0, to: 0.9, text: "Hi")]), .problem, "takes 1.0 s")
        finds("captions that overlap", check([Cue(from: 0, to: 3, text: words), Cue(from: 2.9, to: 6, text: words)]), .problem, "before the one ahead")
        finds("a caption after the end", check([Cue(from: 58, to: 61, text: words)]), .problem, "after the film")
        finds("a caption that ends first", check([Cue(from: 5, to: 4, text: words)]), .problem, "ends before it starts")
        finds("an empty caption", check([Cue(from: 0, to: 4, text: " ")]), .problem, "empty")
        finds("a caption with an empty line", check([Cue(from: 0, to: 4, text: "a\n\nb")]), .problem, "empty line")
        finds("a long caption", check([Cue(from: 0, to: 9, text: words + words + words)]), .note, "two lines")
        func settle(_ c: [Cue]) -> [Cue] { KitCaptions.settle(c, seconds: 10, speed: 20).cues }
        let still = [Cue(from: 0, to: 5, text: words), Cue(from: 6, to: 9, text: words)]
        expect("a caption that can be read is left alone", settle(still) == still)
        expect("one that is too brief stays, only as long as it needs", abs(settle([Cue(from: 0, to: 1, text: words), Cue(from: 6, to: 9, text: words)])[0].to - 1.95) < 0.001)
        expect("the last one may stay to the film's end", abs(settle([Cue(from: 9, to: 9.2, text: "Hi there")])[0].to - 10) < 0.001)
        let short = settle([Cue(from: 0, to: 1, text: words, short: "Eight words"), Cue(from: 1.1, to: 4, text: words)])
        expect("with no room it says its short words", short[0].text == "Eight words" && short[0].to < 1.1 && check(short).isEmpty)
        let joined = settle([Cue(from: 0, to: 0.5, text: "[a cork pops]"), Cue(from: 0.55, to: 4, text: words)])
        expect("with no short words it joins the next", joined == [Cue(from: 0, to: 4, text: "[a cork pops] " + words)])
        let stuck = [Cue(from: 0, to: 0.5, text: words), Cue(from: 0.55, to: 2.5, text: words), Cue(from: 2.6, to: 9, text: words)]
        expect("what cannot be helped is left to be found", settle(stuck).count == 3 && !check(settle(stuck)).isEmpty)
        let hard = [Cue(from: 0, to: 2.0005, text: "a < b & c\nsecond line"), Cue(from: 3661.25, to: 3663, text: "“ü” [a note]")]
        expect("a .vtt reads back", (try? KitCaptions.read(KitCaptions.vtt(hard)).map(\.text)) == hard.map(\.text))
        expect("an .srt reads back", (try? KitCaptions.read(KitCaptions.srt([hard[1]]))) == [hard[1]])
        expect("an .sbv is as YouTube writes it", KitCaptions.sbv([hard[1]]) == "1:01:01.250,1:01:03.000\n“ü” [a note]\n")
        expect("a file with notes in it", (try? KitCaptions.read("WEBVTT\n\nNOTE made --> by hand\n\n1\n00:01.000 --> 00:02.000 align:start\n<b>Hi</b>\n"))
            == [Cue(from: 1, to: 2, text: "Hi")])

        // A whole kit, from pictures drawn here: a jpeg that goes in as it is, and two with words over them.
        for (k, name) in ["a.png", "b.png", "c.png"].enumerated() {
            let c = try KitDraw.canvas(1280, 720)
            c.setFillColor(.hex([0x23406B, 0x6B2F23, 0x2F6B23][k])); c.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
            c.setFillColor(.hex(0xFFC48A)); c.fillEllipse(in: CGRect(x: 200 + 300 * k, y: 260, width: 320, height: 320))
            writePNG(c.makeImage()!, to: dir.appendingPathComponent(name))
        }
        try KitDraw.jpeg(try KitDraw.load(dir.appendingPathComponent("a.png")), to: dir.appendingPathComponent("a.jpg"))
        let json = """
        {"name": "A-film", "seconds": 40, "facts": {"count": 1234, "nothing": ""},
         "thumbnails": [{"id": "one", "about": "a picture", "picture": "a.jpg"},
                        {"id": "two", "picture": "b.png", "shade": [650, 900], "words": [{"text": "{count} of you.", "size": 200, "x": 80, "y": 940}]},
                        {"id": "three", "picture": "c.png", "words": [{"text": "Thanks", "size": 200, "x": 960, "y": 400, "align": "center", "color": "#FFCC80"}]}],
         "titles": [{"id": "plain", "text": "A film"}, {"id": "count", "text": "{count} thanks"}, {"id": "other", "text": "Another"}],
         "test": [{"thumbnail": "two", "title": "count"}, {"thumbnail": "one", "title": "plain"}],
         "description": ["{count} & more", "{nothing}", "", "{chapters}", "{length}"],
         "chapters": [{"at": 0, "title": "One"}, {"at": 12.7, "title": "Two"}, {"at": 25, "title": "Three"}],
         "captions": [{"from": 0, "to": 2, "text": "{count} words"}, {"from": 2.1, "to": 2.4, "text": "[a bell]"}, {"from": 5, "to": 40, "text": "The end."}],
         "comment": ["Thank you."]}
        """
        let file = dir.appendingPathComponent("kit.json"), out = dir.appendingPathComponent("kit", isDirectory: true)
        try json.write(to: file, atomically: true, encoding: .utf8)
        let none: (Double) throws -> CGImage = { _ in throw KitError("no scene") }
        let found = try PublishKit(file).write(to: out, film: nil, small: nil, scene: none).filter { $0.kind == .problem }
        expect("a kit that is right has only its film to wait for: \(found.map(\.text))", found == [.problem("The film is not in the kit yet.")])
        func text(_ name: String) -> String { (try? String(contentsOf: out.appendingPathComponent(name), encoding: .utf8)) ?? "" }
        expect("the description, with its facts and chapters", text("description.txt") == "1,234 & more\n\n0:00 One\n0:12 Two\n0:25 Three\n0:40\n")
        expect("the titles", text("titles.txt") == "A  1,234 thanks  (12 characters)\nB  A film  (6 characters)\n\nNot in the test:\nAnother  (7 characters)\n")
        expect("the captions", (try? KitCaptions.read(text("captions/A-film.srt"))) == [Cue(from: 0, to: 2, text: "1,234 words"), Cue(from: 2.1, to: 3.1, text: "[a bell]"), Cue(from: 5, to: 40, text: "The end.")])
        let same = (try? Data(contentsOf: out.appendingPathComponent("thumbnails/B-one.jpg"))) == (try? Data(contentsOf: dir.appendingPathComponent("a.jpg")))
        expect("a finished jpeg goes in as it is", same)
        expect("a thumbnail outside the test is a spare", FileManager.default.fileExists(atPath: out.appendingPathComponent("thumbnails/spare-three.jpg").path))
        let drawn = try KitDraw.load(out.appendingPathComponent("thumbnails/A-two.jpg")), p = try pixel(drawn, 160, 600), q = try pixel(drawn, 1270, 700)
        expect("the words are drawn, white on the shade: \(p) \(q)", drawn.width == 1280 && lit(drawn, CGRect(x: 53, y: 533, width: 600, height: 95)) && q.allSatisfy { $0 < 40 })
        expect("the page names both ways to test", text("start-here.html").contains("Thumbnail only") && text("start-here.html").contains("Title and thumbnail") && text("start-here.html").contains("1,234 &amp; more"))
        // Made again: what a person wrote stays, and nothing of the kit before is left over.
        try "mine".write(to: out.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
        try json.replacingOccurrences(of: "\"comment\": [\"Thank you.\"]", with: "\"comment\": []").write(to: file, atomically: true, encoding: .utf8)
        _ = try PublishKit(file).write(to: out, film: nil, small: nil, scene: none)
        expect("made again, the results stay and the comment is gone", text("results.txt") == "mine" && text("pinned-comment.txt") == "")
        // What stops a kit from being made at all.
        func refuses(_ what: String, _ from: String, _ to: String, _ words: String) {
            do {
                try json.replacingOccurrences(of: from, with: to).write(to: file, atomically: true, encoding: .utf8)
                let k = try PublishKit(file), f = k.findings + (try k.write(to: out, film: nil, small: nil, scene: none))
                finds(what, f, .problem, words)
            } catch { expect("\(what): \(error.localizedDescription)", error.localizedDescription.contains(words)) }
        }
        refuses("a fact nobody knows", "{count} & more", "{cuont} & more", "{cuont}")
        refuses("chapters the description leaves out", "\"{chapters}\", ", "", "no {chapters}")
        refuses("a picture that is not there", "b.png", "z.png", "no picture")
        refuses("the same picture twice", "\"id\": \"three\", \"picture\": \"c.png\", \"words\": [{\"text\": \"Thanks\", \"size\": 200, \"x\": 960, \"y\": 400, \"align\": \"center\", \"color\": \"#FFCC80\"}]", "\"id\": \"three\", \"picture\": \"a.jpg\"", "same picture")
        refuses("words off the edge", "\"x\": 80", "\"x\": 1500", "too near the edge")
        refuses("words under the length", "\"x\": 80, \"y\": 940", "\"x\": 1000, \"y\": 1040", "bottom right corner")
        finds("words the length covers in a list", try KitDraw.check("a", [.init(text: "Any Mac window.", size: 190, x: 84, y: 960, align: nil, weight: nil, color: nil)]), .note, "in a phone’s list")
        finds("words too small for a list", try KitDraw.check("a", [.init(text: "Small", size: 84, x: 84, y: 400, align: nil, weight: nil, color: nil)]), .note, "too small to read")
        expect("words that are right", try KitDraw.check("a", [.init(text: "Thanks", size: 190, x: 84, y: 780, align: nil, weight: nil, color: nil)]).isEmpty)
        refuses("a slip in the file", "\"id\": \"plain\", ", "", "no “id”")
        refuses("two sources for one picture", "\"picture\": \"b.png\"", "\"picture\": \"b.png\", \"scene\": 1", "one of picture")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("mine"), withIntermediateDirectories: true)
        try "x".write(to: dir.appendingPathComponent("mine/letter.txt"), atomically: true, encoding: .utf8)
        try json.write(to: file, atomically: true, encoding: .utf8)
        do { _ = try PublishKit(file).write(to: dir.appendingPathComponent("mine"), film: nil, small: nil, scene: none); expect("a folder with other things in it is refused", false) }
        catch { expect("a folder with other things in it is refused", error.localizedDescription.contains("other things")) }

        print("kittest: \(passed) of \(passed + failed.count) passed")
        if !failed.isEmpty { throw KitError("kittest: \(failed.count) failed") }
    }

    private static func pixel(_ img: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let c = try KitDraw.canvas(1, 1)
        c.draw(img, in: CGRect(x: -x, y: y + 1 - img.height, width: img.width, height: img.height))
        return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: 3))
    }
    /// Is there white ink inside `r` (y down)?
    private static func lit(_ img: CGImage, _ r: CGRect) -> Bool {
        stride(from: r.minX, to: r.maxX, by: 6).contains { x in stride(from: r.minY, to: r.maxY, by: 6).contains { y in ((try? pixel(img, Int(x), Int(y))) ?? []).allSatisfy { $0 > 230 } } }
    }
}

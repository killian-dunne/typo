import AppKit
import Carbon.HIToolbox

/// The test editor's text box, read from inside its own process.
struct InsideElement: Element {
    let object: NSObject
    let window: NSWindow

    private func outward(_ value: Any?) -> CFTypeRef? {
        if let range = value as? NSValue, String(cString: range.objCType).hasPrefix("{_NSRange") {
            var plain = CFRange(location: range.rangeValue.location, length: range.rangeValue.length)
            return AXValueCreate(.cfRange, &plain)
        }
        return value as CFTypeRef?
    }
    private func inward(_ value: CFTypeRef) -> Any {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return value }
        var range = CFRange()
        AXValueGetValue(value as! AXValue, .cfRange, &range)
        return NSValue(range: NSRange(location: range.location, length: range.length))
    }
    var names: [String] { inside_names(object) as? [String] ?? [] }
    func get(_ name: String) -> CFTypeRef? { outward(inside_get(object, name)) }
    func ask(_ name: String, _ value: CFTypeRef) -> CFTypeRef? { outward(inside_ask(object, name, inward(value))) }
    func set(_ name: String, _ value: CFTypeRef) -> Bool {
        if ProcessInfo.processInfo.environment["TYPING_TRACE"] != nil {
            print("set", name, inward(value), (inside_get(object, kAXValueAttribute) as? String).debugDescription, inside_get(object, kAXSelectedTextRangeAttribute) ?? "-")
            fflush(stdout)
        }
        return inside_set(object, name, inward(value))
    }
    func canSet(_ name: String) -> Bool { inside_can_set(object, name) }
    func press(_ event: CGEvent) { inside_key(window, event) }
    func same(as other: Element) -> Bool { (other as? InsideElement)?.object === object }
    var everything: AXTextMarkerRange? { ask("AXTextMarkerRangeForUIElement", object).flatMap(RemoteElement.markers) }

    static func find(in object: NSObject, window: NSWindow, depth: Int = 0) -> InsideElement? {
        if inside_get(object, "AXRole") as? String == "AXTextArea" { return InsideElement(object: object, window: window) }
        guard depth < 40 else { return nil }
        for child in inside_get(object, "AXChildren") as? [NSObject] ?? [] {
            if let found = find(in: child, window: window, depth: depth + 1) { return found }
        }
        return nil
    }
}

/// Stands in for the keyboard hold and records how long keys wait.
@MainActor
final class TestKeys: @preconcurrency KeyGuard {
    var isHolding = false, isAvailable = true, isClear = true
    let rest = Duration.seconds(1)
    var queue: [() -> Void] = []
    var armed = false
    var waits: [Double] = []
    private var began = ContinuousClock.now
    func begin(limit: Double) -> Bool { isHolding = true; began = .now; return true }
    func end() {
        guard isHolding else { return }
        isHolding = false
        let t = began.duration(to: .now).components
        waits.append(Double(t.seconds) * 1000 + Double(t.attoseconds) / 1e15)
        let keys = queue
        queue = []
        keys.forEach { $0() }
    }
    func armReturn(_ armed: Bool) { self.armed = armed }
}

@_cdecl("inside_begin") public func insideBegin() {
    MainActor.assumeIsolated { Task { @MainActor in await InsideTests().run() } }
}

@MainActor
final class InsideTests {
    let keys = TestKeys()
    var element: InsideElement!
    var engine: Engine!
    var last = ""
    var sent = ""
    var failed = 0

    func say(_ text: String) { print(text); fflush(stdout) }
    func field() throws -> Field { try Field.open(element, pid: getpid(), surface: .ordinary) }
    var value: String { element.text(kAXValueAttribute) ?? "?" }
    func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    func stroke(_ code: Int, _ text: String = "", shift: Bool = false) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)!
            event.flags = shift ? .maskShift : []
            if var unit = text.utf16.first { event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit) }
            inside_key(element.window, event)
        }
    }
    func press(_ c: Character) {
        let action = { [self] in
            if c == "\n" { stroke(kVK_Return, shift: true) }
            else if c == "\r" { sent = value; stroke(kVK_Return) }
            else if c == "\u{8}" { stroke(kVK_Delete); engine.erased(); return }
            else { stroke(0, String(c)) }
            engine.typed(c == "\r" ? "\n" : String(c))
        }
        if c == "\r", keys.armed, !keys.isHolding {
            keys.armed = false
            _ = keys.begin(limit: 0.4)
            keys.queue.append(action)
            engine.returnPressed()
        } else if keys.isHolding { keys.queue.append(action) } else { action() }
    }
    /// Uneven typing, like a person. `speed` is the average gap in ms.
    /// `rest` adds a stop between some words, for typing in bursts.
    func type(_ text: String, speed: Int = 95, rest: Int = 0) async {
        var seed = 7
        for c in text {
            press(c)
            seed = (seed * 1103515245 + 12345) & 0x7fffffff
            await pause(speed / 2 + seed % max(1, speed) + (rest > 0 && seed % 9 == 0 || c == " " && seed % 3 == 0 ? rest : 0))
        }
    }
    func move(_ code: Int, _ times: Int = 1) async {
        for _ in 0..<times { stroke(code); await pause(25) }
        await pause(60)
    }
    func clear() async {
        engine.reset()
        await move(kVK_DownArrow, 6)
        await move(kVK_End, 1)
        for _ in 0..<400 where !value.trimmingCharacters(in: .newlines).isEmpty { stroke(kVK_Delete); if value.count % 8 == 0 { await pause(2) } }
        for _ in 0..<6 { stroke(kVK_Delete) }
        await pause(120)
        keys.waits = []
    }
    func expect(_ text: String, caret: Int? = nil, _ label: String) {
        let page = try? field().page()
        let place = caret ?? text.utf16.count
        let ok = value == text && (page?.caret == place)
        if !ok { failed += 1 }
        let longest = keys.waits.max().map { ", longest key hold \(Int($0)) ms" } ?? ""
        say((ok ? "PASS " : "FAILED ") + label + longest)
        if !ok { say("   expected \(text.debugDescription) cursor \(place)\n   got      \(value.debugDescription) cursor \(page?.caret ?? -1)  status \(last)") }
        keys.waits = []
    }

    func run() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let window = inside_window() else { say("No window"); exit(2) }
        for _ in 0..<20 {
            element = InsideElement.find(in: window, window: window)
            if element != nil { break }
            await pause(150)
        }
        guard element != nil else { say("No editor"); exit(2) }
        engine = Engine(focus: { [unowned self] in try self.field() }, keys: keys) { [unowned self] in self.last = $0 }
        do { try await Gemma.shared.load() } catch { say("No model"); exit(2) }
        if let path = ProcessInfo.processInfo.environment["TYPING_SAMPLES"] {
            if ProcessInfo.processInfo.environment["TYPING_SPEEDS"] != nil { await speeds(path) } else { await samples(path) }
            say("DONE"); exit(failed == 0 ? 0 : 1) }

        if ProcessInfo.processInfo.environment["TYPING_ONLY"] == "again" { await again(); say("DONE"); exit(failed == 0 ? 0 : 1) }

        await type("I wnat ot build a desktop app that fixes my tpyos while I tyep it all ")
        await pause(1500)
        expect("I want to build a desktop app that fixes my typos while I type it all ", "Typing without a pause")

        await clear()
        await type("this is teh first part\nand teh second line has a typo form the start\nlast wrod")
        await pause(1600)
        expect("this is the first part\nand the second line has a typo from the start\nlast word", "Three lines with line breaks")

        await clear()
        await type("teh start of a long sentence that keeps going for a while so the mistake is far back ")
        await pause(1500)
        let long = "the start of a long sentence that keeps going for a while so the mistake is far back "
        expect(long, "A typo at the very start")
        engine.undoLast()
        await pause(500)
        expect("teh" + long.dropFirst(3), "Undo far back")
        await type("ok then ")
        await pause(1500)
        expect("teh" + long.dropFirst(3) + "ok then ", "An undone word stays as typed")

        await clear()
        await type("we shuold ship it")
        await type("\r", speed: 1)
        await pause(700)
        say(value == "" || value == "\n" ? "PASS Return sent the message, hold \(Int(keys.waits.max() ?? 0)) ms" : "FAILED Return left \(value.debugDescription)")

        await clear()
        stroke(kVK_F7)
        await type("teh first paragraph ends wrnog\rand this one is oging fine")
        await pause(1600)
        expect("the first paragraph ends wrong\nand this one is going fine", "Separate paragraphs")
        await type("\r\rthis si after a blank line\r")
        await pause(1600)
        expect("the first paragraph ends wrong\nand this one is going fine\nthis is after a blank line\n", "A blank line, then an empty last line")
        await type("ok ")
        engine.undoLast()
        await pause(400)
        expect("the first paragraph ends wrong\nand this one is going fine\nthis si after a blank line\nok ", "Undo in an earlier paragraph")
        stroke(kVK_F7)

        await clear()
        await type("look at ")
        stroke(kVK_F8)
        await pause(60)
        await type("and tell me waht you think about teh layotu of the page ")
        await pause(1500)
        expect("look at shot.png and tell me what you think about the layout of the page ", "After an image chip")

        await clear()
        await type("one word is fine and the end is good")
        await move(kVK_LeftArrow, 15)
        await type("vrey nice ")
        await pause(1700)
        expect("one word is fine and very nice the end is good", caret: 31, "Typing in the middle")

        await clear()
        await type("i like it. ")
        stroke(kVK_F5)
        await pause(200)
        await type("but tihs is mine ")
        await pause(1500)
        expect("i like it. He siad teh recieved copy stays exactly as pasted here. but this is mine ", "Pasted text stays as pasted")

        await clear()
        stroke(kVK_F6)
        await pause(200)
        let checked = await withCheckedContinuation { done in engine.checkSentence { done.resume(returning: $0) } }
        await pause(100)
        expect("an old draft with typos. it was written yesterday and never checked. ", "Option+S on an old draft (\(checked))")
        engine.undoLast()
        await pause(600)
        expect("an old draft wiht typos. it was wrtiten yesterday adn never checked. ", "Undo restores all of Option+S")

        await clear()
        stroke(kVK_F6)
        await pause(100)
        await move(kVK_Home)
        await move(kVK_UpArrow, 2)
        await type("so ")
        await pause(1600)
        expect("so an old draft with typos. it was written yesterday and never checked. ", caret: 3, "Typing before older mistakes")

        await clear()
        stroke(kVK_F7)
        await type("see teh chart\rand tell me")
        await move(kVK_UpArrow)
        await move(kVK_End)
        await type(" tihs week")
        await pause(1600)
        expect("see the chart this week\nand tell me", caret: 23, "Cursor at the end of a paragraph above another")
        stroke(kVK_F7)

        await clear()
        stroke(kVK_F7)
        await type("The plan:\r* Buy flowers for the balcony\rGarden paht should be. Clck link example.com/gorwth-chart ")
        await pause(1600)
        expect("The plan:\n• Buy flowers for the balcony\n• Garden path should be. Click link example.com/growth-chart \n", caret: 101, "Typos in a bullet list")
        await clear()
        stroke(kVK_F7)

        await clear()
        await type("Garden paht shuol\u{8}\u{8}\u{8}ould be. Clkc\u{8}\u{8}ck link and teh ofrm is\u{8}\u{8}was (mostyl fine) ")
        await pause(1600)
        expect("Garden path should be. Click link and the form was (mostly fine) ", "Backspaces between typos")

        await clear()
        for round in 1...3 {
            await type("he wnats to play wiht teh dog", speed: 60)
            await pause(1400)
            expect("he wants to play with the dog", "The same typos in message \(round)")
            await type("\r", speed: 1)
            await pause(150)
        }
        await type("teh dog ")
        await pause(700)
        await type("\u{8}\u{8}\u{8}\u{8}\u{8}\u{8}\u{8}\u{8}teh dog ")
        await pause(1500)
        expect("teh dog ", "A word typed back after a correction stays")

        await clear()
        await type("we met Kaelin about the launch. I was talkinga bout it with Kaelni and it feelsl ike a nbad idea ")
        await pause(1600)
        expect("we met Kaelin about the launch. I was talking about it with Kaelin and it feels like a bad idea ", "Moved spaces and a name from the sentence above")

        await clear()
        await type("so **teh plan** is the **importnat** part of it ")
        await pause(1600)
        let shown = value.replacingOccurrences(of: "*", with: "")
        if shown != "so the plan is the important part of it " { failed += 1 }
        say((shown == "so the plan is the important part of it " ? "PASS " : "FAILED ") + "Typos in bold text: \(value.debugDescription)")

        await clear()
        await type("te mando el docuemnto mañana. no peudo ir hoy pero tabmien quiero ver a la niña y la reunion es el lunes ")
        await pause(1600)
        expect("te mando el documento mañana. no puedo ir hoy pero también quiero ver a la niña y la reunión es el lunes ", "Spanish with accents")

        await clear()
        await type("no se que decir. el publico el articulo anoche y para mi esta muy bien ")
        await pause(1600)
        expect("no sé qué decir. él publicó el artículo anoche y para mí está muy bien ", "The sentence decides the accents")
        await clear()
        await type("para mi")
        await pause(1600)
        await type(" hermano es facil ")
        await pause(1600)
        expect("para mi hermano es fácil ", "No accent before the rest of the sentence")

        await clear()
        await type("hola, yo no peudo")
        press(" ")
        engine.typed("") // an accent key, waiting for its letter
        await pause(500)
        let waited = value.contains("peudo")
        await type("él también viene ")
        await pause(1700)
        if !waited { failed += 1 }
        say(waited ? "PASS No edit between an accent key and its letter" : "FAILED An edit came between an accent key and its letter")
        expect("hola, yo no puedo él también viene ", "The edit comes after the letter")

        await clear()
        await type("we need teh wrnog\u{8}\u{8}\u{8}\u{8}\u{8}rihgt words fsat")
        await type("\u{8}\u{8}\u{8}\u{8}fast ")
        await pause(1600)
        expect("we need the right words fast ", "Whole words erased and typed again")

        await clear()
        await again()
        say(failed == 0 ? "ALL PASSED" : "\(failed) FAILED")
        exit(failed == 0 ? 0 : 1)
    }

    /// The person empties the box with Backspace and types the same line.
    func again() async {
        for (typed, want) in [("perdon por la tradanza, estba en el tren. manana te mando el docuemnto ", "perdón por la tardanza, estaba en el tren. mañana te mando el documento "),
                              ("teh shop is clsoed today so we shoudl go tomorow ", "the shop is closed today so we should go tomorrow ")] {
            for (round, rest) in [(1, 0), (2, 60), (3, 500), (4, 0)] {
                await type(typed, speed: 75)
                await pause(1600)
                expect(want, "The same line, time \(round)")
                for _ in value { press("\u{8}"); await pause(12) }
                await pause(rest)
            }
            // Select all and Delete.
            await type(typed, speed: 75)
            await pause(1600)
            for _ in value { stroke(kVK_Delete) }
            await type(typed, speed: 75)
            await pause(1600)
            expect(want, "The same line after one big delete")
            await clear()
        }
    }

    /// The same sentences, typed slowly, fast, in bursts, and sent at once.
    func speeds(_ path: String) async {
        struct Row: Decodable { let typed: String; let want: String }
        guard let data = FileManager.default.contents(atPath: path),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { say("No samples"); return }
        func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
        func missing(_ a: String, _ b: String) -> Int { words(a).difference(from: words(b)).insertions.count }
        let only = ProcessInfo.processInfo.environment["TYPING_SPEEDS"]!.split(separator: ",").map(String.init)
        for (name, speed, rest) in [("slow", 300, 0), ("medium", 180, 0), ("fast", 100, 0), ("very fast", 60, 0), ("fastest", 30, 0), ("bursts", 45, 420)]
            where only.contains(name) || only == ["all"] {
            var right = 0, all = 0, during = 0, after = 0, atSend = 0, late = 0, waits: [Double] = []
            for row in rows {
                func fixed(_ got: String) -> Int { missing(row.want, row.typed) - min(missing(row.want, row.typed), missing(row.want, got)) }
                await clear()
                await type(row.typed, speed: speed, rest: rest)
                during += fixed(value)
                await pause(1500)
                let got = value.trimmingCharacters(in: .newlines)
                all += missing(row.want, row.typed); after += fixed(got); waits += keys.waits
                if got == row.want { right += 1 } else { say("  \(name): \(row.typed.debugDescription)\n    got \(got.debugDescription)") }
                await clear()
                await type(row.typed, speed: speed, rest: rest)
                await type("\r", speed: 1)
                await pause(900)
                atSend += fixed(sent.trimmingCharacters(in: .newlines))
                if (keys.waits.last ?? 0) > 400 { late += 1 }
                waits += keys.waits
                if sent.trimmingCharacters(in: .newlines) != row.want { say("  \(name), sent at once: \(sent.debugDescription)") }
            }
            waits.sort()
            say("\(name), \(speed) ms a key: \(right) of \(rows.count) sentences right. Of \(all) typos: \(during) fixed while typing, \(after) after a pause, \(atSend) when sent at once. "
                + "Key hold median \(Int(waits.isEmpty ? 0 : waits[waits.count / 2])) ms, longest \(Int(waits.last ?? 0)) ms, \(late) sends over 400 ms")
        }
    }

    /// Types every sentence from a private file on this Mac and counts words.
    func samples(_ path: String) async {
        struct Row: Decodable { let typed: String; let want: String }
        guard let data = FileManager.default.contents(atPath: path),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { say("No samples"); return }
        func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
        func missing(_ a: String, _ b: String) -> Int { words(a).difference(from: words(b)).insertions.count }
        var right = 0, broken = 0, left = 0, waits: [Double] = []
        for row in rows {
            await clear()
            await type(row.typed, speed: 50)
            await pause(1400)
            // Lists keep an empty last line and draw their own bullets.
            let got = value.trimmingCharacters(in: .newlines).replacingOccurrences(of: "• ", with: "* ")
            waits += keys.waits
            broken += missing(row.want, row.typed)
            left += min(missing(row.want, row.typed), missing(row.want, got))
            if got == row.want { right += 1 } else { say("typed \(row.typed.debugDescription)\n  want \(row.want.debugDescription)\n  got  \(got.debugDescription)") }
        }
        waits.sort()
        say("\(right) of \(rows.count) sentences exactly right, \(broken - left) of \(broken) mistyped words fixed. "
            + "\(waits.count) edits, key hold median \(Int(waits.isEmpty ? 0 : waits[waits.count / 2])) ms, longest \(Int(waits.last ?? 0)) ms")
    }
}

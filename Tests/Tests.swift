import AppKit
import Carbon.HIToolbox

nonisolated(unsafe) var failed = false
func check(_ condition: @autoclosure () throws -> Bool, _ label: String) rethrows {
    if try condition() { print("PASS", label) } else { print("FAILED \(label)"); failed = true }
}

@main
struct Tests {
    @MainActor static func main() async {
        let _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        do {
            if CommandLine.arguments.contains("--field") { try await fieldTests() }
            else { pages(); timing(); names(); settling(); try await vision(); try await sentences(); try await phrases(); try await odd(); try await spanish(); try await languages() }
        } catch { print("FAILED", error); exit(1) }
        exit(failed ? 1 : 0)
    }

    /// Browsers number characters without the breaks between paragraphs.
    @MainActor static func pages() {
        let page = Page(value: "one teh two\nthree", content: "one teh twothree", address: 16, afterBreak: false)!
        check(page.caret == 17 && page.position(12) == 11 && page.position(4) == 4, "Positions after a paragraph break")
        check(Page(value: "one\ntwo", content: "onetwo", address: 3, afterBreak: false)?.caret == 3 &&
              Page(value: "one\ntwo", content: "onetwo", address: 3, afterBreak: true)?.caret == 4,
              "The end of a paragraph and the start of the next stay apart")
        check(Page(value: "one\n", content: "one\n", address: 3, afterBreak: true)?.caret == 4, "Cursor on an empty line")
        check(Page(value: "one\ntwo\n", content: "one\ntwo\n", address: 8, afterBreak: true)?.caret == 8, "Line breaks count")
        check(Page(value: "one two", content: "one three", address: 2, afterBreak: false) == nil, "Reject text that differs")

        let old = "I wnat teh dog. now we go", fix = Fix(start: 7, typed: "teh", replacement: "the", in: old)
        var pause = UndoPause()
        let now = ContinuousClock.now
        pause.record(fix, now: now)
        check(pause.blocks(fix, now: now + .milliseconds(4999)), "Undo protects the exact fix for five seconds")
        check(!pause.blocks(Fix(start: 2, typed: "wnat", replacement: "want", in: old), now: now), "Another correction stays available")
        check(!pause.blocks(Fix(start: 7, typed: "teh", replacement: "ten", in: old), now: now), "A different replacement stays available")
        check(!pause.blocks(Fix(start: 11, typed: "teh", replacement: "the", in: "I wnat teh teh"), now: now), "The same typo elsewhere stays available")
        pause.changed(at: 0, removed: 0, inserted: 4)
        let moved = Fix(start: 11, typed: "teh", replacement: "the", in: "Hi. " + old)
        check(pause.blocks(moved, now: now), "Undo follows text inserted earlier")
        check(!pause.blocks(moved, now: now + .seconds(5)), "Undo expires at five seconds")
        pause.record(fix, now: now + .seconds(6))
        pause.changed(at: 7, removed: 3, inserted: 3)
        check(!pause.blocks(fix, now: now + .seconds(7)), "Replacing the word clears the pause")
        check(fix.locate(in: Page(text: old, caret: 0)) == 7, "Find a word in place")
        check(fix.locate(in: Page(text: "Hi. " + old + " today", caret: 0)) == 11, "Find a word after new typing")
        check(fix.locate(in: Page(text: "I wnat tehran", caret: 0)) == nil, "A longer word is a different word")
        check(fix.locate(in: Page(text: "I want teh dog", caret: 0)) == nil, "Different words before it")
        check(Patch(start: 5, old: "goin", new: "going").trimmed(keeping: 1) == Patch(start: 8, old: "n", new: "ng"),
              "Keep one letter to select")
        check(Patch(start: 5, old: "recieved", new: "received").trimmed() == Patch(start: 8, old: "ie", new: "ei"),
              "Change only the wrong letters")

        func pieces(_ text: String, _ caret: Int, settle: Bool = false, above: Int = 6) -> [String] {
            Piece.around(Page(text: text, caret: caret), above: above, settle: settle, surface: .ordinary).map(\.text)
        }
        check(pieces("First one. second? Last lin", 27) == ["First one. ", "second? ", "Last "], "Leave out an unfinished word")
        check(pieces("First one. Last lin", 19, settle: true) == ["First one. ", "Last lin"], "Include the last word after a pause")
        check(pieces("line one here\nline two", 22, settle: true) == ["line two", "line one here"], "Nearest line first")
        check(pieces("open notes.v2.md now ", 21) == ["open notes.v2.md now "], "A period in a file name ends nothing")
        check(pieces("git checkout release. please fix teh speling ", 44).isEmpty, "A period cannot hide a command")
        func above(_ text: String) -> [String] {
            Piece.around(Page(text: text, caret: text.utf16.count), above: 6, settle: true, surface: .ordinary).map(\.before)
        }
        check(above("First one. second? Last") == ["", "First one.", "First one. second?"], "Earlier sentences give the meaning")
        check(above("Ask Kaelin today\ngit push --force\nthen reply") == ["Ask Kaelin today", ""], "Earlier lines count, commands do not")
        let much = String(repeating: "Some words here. ", count: 80) + "End"
        check(above(much).allSatisfy { $0.count <= 600 && ($0.isEmpty || $0.hasPrefix("Some words")) }, "The paragraph has a limit and starts with a sentence")
        let long = String(repeating: "word ", count: 200)
        check(pieces(long, 1000).allSatisfy { $0.count <= 280 }, "Long text stays in short pieces")
    }

    static func timing() {
        check(CorrectionTiming.standard.pause == 1.5 && CorrectionTiming.longer.pause == 3, "Longer pauses")
        check(CorrectionTiming.manual.pause == nil, "Shortcut-only mode has no automatic checks")
        var run = InputRun()
        run.record("one two")
        check(run.matches("one two") && !run.matches("one ten"), "Recent keys match the same text only")
        run.backspace()
        check(run.matches("one tw"), "Backspace removes a key")
        run.reset(to: "one the ")
        check(run.matches("one the "), "A correction updates the recent keys")
    }

    static func names() {
        let page = ["priyaka": 3, "teh": 4, "the": 9]
        check(PageContext.isName("priyaka", insteadOf: "priyanka", in: page), "A name that repeats on the page stays")
        check(!PageContext.isName("teh", insteadOf: "the", in: page), "A repeated typo is no name")
        let frame = CGRect(x: 55, y: 120, width: 1200, height: 900), editor = CGRect(x: 90, y: 750, width: 800, height: 110)
        let region = PageContext.region(window: frame, editor: editor)!
        check(region.width <= 960 && region.height <= 360 && region.maxY < editor.minY - frame.minY,
              "Screen reading stays outside the text box")
        check(PageContext.region(window: frame, editor: frame) == nil, "No reading if the window holds only the text box")
    }

    /// How soon a correction goes in while the person types on.
    @MainActor static func settling() {
        func settled(_ text: String, _ typed: String, _ replacement: String, _ gain: Float) -> Bool {
            let range = (text as NSString).range(of: typed)
            return Sentence(text).isSettled(.init(range: range, typed: typed, replacement: replacement, gain: gain))
        }
        check(settled("I like teh ", "teh", "the", 5), "A clear typo changes at once")
        check(!settled("sort it outf ", "outf", "out", 9) && settled("sort it outf now ", "outf", "out", 9),
              "A spare last letter waits for the next word")
        check(!settled("we use workse ", "workse", "works", 2) && !settled("workse and ", "workse", "works", 2), "A doubtful fix waits")
        check(!settled("fill the from ", "from", "form", 9), "A real word waits for more context")
        check(!settled("the people w'ere ", "w'ere", "were", 9) && settled("the people w'ere asking for ", "w'ere", "we're", 9), "The next words choose between were and we're")
        check(settled("we are talkinga bout ", "talkinga bout", "talking about", 13), "A moved space changes at once")
    }

    // Draw a page in memory. No screen permission is needed.
    @MainActor static func vision() async throws {
        let size = NSSize(width: 940, height: 190)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 940, pixelsHigh: 190, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        for (y, text) in [(110, "Ask Kaelin about the launch"), (30, "Kaelin said Friday works")] {
            (text as NSString).draw(at: CGPoint(x: 25, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
        }
        NSGraphicsContext.restoreGraphicsState()
        let words = try await PageContext.recognize(bitmap.cgImage!)
        check(words["kaelin"] == 2 && words["friday"] == 1, "Read names from an image")
    }

    @MainActor static func fix(_ text: String, before: String = "") async throws -> String {
        guard !Code.line(text, on: .ordinary) else { return text }
        let result = NSMutableString(string: text)
        for edit in try await Gemma.shared.correct(Sentence(text, before: before)).reversed() {
            result.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return result as String
    }

    @MainActor static func sentences() async throws {
        try await Gemma.shared.load()
        for (text, expected) in [
            ("hello can you tell me what we need ot =do to get it lla ready",
             "hello can you tell me what we need to do to get it all ready"),
            ("is the printer working nnoow", "is the printer working now"),
            ("wwhat is the ccolour of tthis", "what is the colour of this"),
            ("they left without paying and wihtout me noticing for ages",
             "they left without paying and without me noticing for ages"),
            ("ok why aren't you reading the letters tho to see the ocntnext of the story?",
             "ok why aren't you reading the letters tho to see the context of the story?"),
            ("I need a screesnhxot of the map", "I need a screenshot of the map"),
            ("please check the seplilng in my essay", "please check the spelling in my essay"),
            ("i think ti only affects a small group of plants", "i think it only affects a small group of plants"),
            ("biving it a wash now?", "giving it a wash now?"),
            ("the engine seems to run workse and worse as the wniter goes on", "the engine seems to run worse and worse as the winter goes on"),
            ("it should b emore colourful, inthe end", "it should be more colourful, in the end"),
            ("has a small local shop taht fixees my bike while I wait.",
             "has a small local shop that fixes my bike while I wait."),
            ("I wnat ot build a wooden shed", "I want to build a wooden shed"),
            ("this costs $5 - but teh other one is free", "this costs $5 - but the other one is free"),
            ("Clck link example.com/gorwth-chart", "Click link example.com/growth-chart"),
            ("garden ideas/bteter soil (teh paln) and \"waht now\"", "garden ideas/better soil (the plan) and \"what now\""),
            ("we need a well-wrtiten letter", "we need a well-written letter"),
            // The Mac dictionary calls these real words.
            ("this only works if we choose the songs w'ere playing really well", "this only works if we choose the songs we're playing really well"),
            ("who w'ere you with last night", "who were you with last night"), ("i think w'ell be fine", "i think we'll be fine"),
            ("your'e right, h'es not here and w'eve got time", "you're right, he's not here and we've got time"),
            ("he said w’ere late", "he said we’re late"), ("thats' the plan", "that's the plan"),
            // The key next to the apostrophe.
            ("it;s fine, i didn;t see it", "it's fine, i didn't see it"), ("don\"t send it", "don't send it"), ("i can''t go", "i can't go"),
        ] { let output = try await fix(text); check(output == expected, "\(text) → \(output)") }
        for text in ["I want to build a wooden shed", "press o to open", "I left it on", "I met Jon", "test test",
            "tbh idk if thats gonna work lol", "abt to head out, wanna grab food w me", "yo no hablo mucho español",
            "myVar https://site.test/owrk user@foff.com", "git checkout -b feat/owrk", "git switch nnoow",
            "=SUM(A1:A5) and teh variable", "const teh = 'wnat'", "./program --option=do nnoow", "/foo/owrk", "owrk.ts",
            "https://example.test/ocntnext", "https://example.test/tempaltes", "i pushed fix/pyament-flow for you",
            "open src/utlis/hepler.ts for me", "the dogs' bowls are empty", "it's five o'clock, y'all", "she said 'we were' twice", "pick a;b or c;d",
            "call him; he's late", "she said \"don't\" twice", "I met O'Brien there", "email jonh@gorwth.com or @teh", "use --dry-rnu here", "we use shadcn/tailwind here", "ocntnext@example.com my_ocntnext /tmp/ocntnext"] {
            let output = try await fix(text)
            check(output == text, "Leave alone: \(text)")
        }
        for (text, surface) in [("git checkout wnat", Surface.terminal), ("sudo rm teh", .terminal), ("let wnat = true", .editor),
            ("func owrk()", .editor), ("wnat", .editor)] { check(Code.line(text, on: surface), "Skip code: \(text)") }
        check(!Code.line("// please fix teh speling", on: .editor), "Prose in a code comment")
    }

    /// Spanish, and both languages in one message.
    @MainActor static func spanish() async throws {
        for (text, before, usual, want) in [("hola que tal", "", nil, Language.spanish), ("teh dog is here", "", nil, .english),
            ("no me digas", "", nil, .spanish), ("si", "", Language.spanish, .spanish), ("ok", "", nil, .english), ("no", "", nil, .english),
            ("vale, nos vemos", "We talked about the plan today.", nil, .spanish), ("no", "Te espero en la oficina.", nil, .spanish),
            ("I will send it today", "Te espero en la oficina.", Language.spanish, .english)] {
            let found = Language.of(text, before: before, usual: usual).language
            check(found == want, "\(text) is \(want)")
        }
        for (text, expected) in [
            ("te mando el docuemnto mañana y nos veoms el lunes", "te mando el documento mañana y nos vemos el lunes"),
            ("no peudo ir hoy, tengo muhco trabajo", "no puedo ir hoy, tengo mucho trabajo"),
            ("tambien quiero ver a la señora manana por la tarde", "también quiero ver a la señora mañana por la tarde"),
            ("mi hermana esta en la oficina desde el año pasado", "mi hermana está en la oficina desde el año pasado"),
            ("dimelo cuando llegues, l oveo despues", "dímelo cuando llegues, lo veo después"),
            ("¿Dónde esta el archvio?", "¿Dónde está el archivo?"),
            ("le dije que n opodia venir", "le dije que no podía venir"),
            ("el cleinte quiere ver el deploy hoy", "el cliente quiere ver el deploy hoy"),
            // The whole sentence decides between two real words.
            ("no se que hacer con esto", "no sé qué hacer con esto"), ("dice que viene mañana", "dice que viene mañana"),
            ("el me dijo que no podia", "él me dijo que no podía"), ("creo que el tiene razon", "creo que él tiene razón"),
            ("para mi es lo mismo", "para mí es lo mismo"), ("no lo se todavia", "no lo sé todavía"),
            ("ayer hablo con el cliente y no le gusto nada", "ayer habló con el cliente y no le gustó nada"),
            ("el publico el articulo anoche", "él publicó el artículo anoche"),
            ("che, queres venir a comer a casa?", "che, querés venir a comer a casa?"), ("tu tenes que hablar con ella", "tú tienes que hablar con ella"),
            ("Tomasa me recomendo esta pelicula", "Tomasa me recomendó esta película"), ("vivo en Espana desde hace dos años", "vivo en España desde hace dos años"),
        ] { let output = try await fix(text); check(output == expected, "\(text) → \(output)") }
        for text in ["jajaja no manches wey", "xq no vienes? tmb viene Marina", "ponete las medias y sentate acá", "vos sabés que te quiero, tenés razón", "el feature del dashboard ya está en producción",
            "esta casa es bonita y estas flores son para ti", "hablo con él mañana", "ella dijo que él habló primero", "te paso el link del meeting en un segundo",
            "I told my abuela que no puedo ir hoy", "we had tacos al pastor and elote", "la neta está bien chido, q risa",
            "el coche de Marta es rojo", "mi hermano llega tarde", "si puedes me llamas luego", "se fue sin decir nada", "cuando llegue te aviso",
            "yo publico dos veces por semana", "Tomasa vive en el centro", "hoy ceno con Ramon Garcia", "solo quiero dormir",
            "Mira cómo hago desaparecer esto.", "como él no sabía qué decir, se quedó callado", "como no contestas, me voy"] {
            let output = try await fix(text)
            check(output == text, "Leave alone: \(text) → \(output)")
        }
        for (text, ours, want) in [("Cuándo se supo que la pintura había desaparecido, la gente se volvió loca.", "cuándo", "Cuando"),
                                   ("para mí hermano es muy fácil", "mí", "mi")] {
            let back = try await Gemma.shared.correct(Sentence(text, ours: [ours]))
            check(back.map(\.replacement) == [want], "The app takes back its own accent: \(ours) → \(back.map(\.replacement))")
            let left = try await Gemma.shared.correct(Sentence(text))
            check(left.isEmpty, "An accent the person typed stays: \(ours)")
        }
        let kept = try await Gemma.shared.correct(Sentence("no se que hacer con esto", refused: ["que>qué"]))
        check(kept.map(\.replacement) == ["sé"], "An accent the person undid stays away")
        // English keeps its own instructions, whatever came before.
        func english() async throws -> [Gemma.Edit] {
            var all: [Gemma.Edit] = []
            for text in ["wwhat is it", "it should be workgin now"] { all += try await Gemma.shared.correct(Sentence(text)) }
            return all
        }
        let first = try await english()
        let long = String(repeating: "Hablamos del plan de la semana y de quién hace cada cosa. ", count: 10)
        for text in ["no peudo ir hoy porque tengo trabajo", "I wnat to go now", "nos veoms el lunes en la oficina"] { _ = try await fix(text, before: long) }
        let second = try await english()
        check(first.map(\.replacement) == ["what", "working"] && second.map(\.replacement) == ["what", "working"] &&
              zip(first, second).allSatisfy { abs($0.gain - $1.gain) < 0.1 }, "Spanish changes nothing for the next English sentences")
    }

    /// Whole phrases, bold text and the paragraph above.
    @MainActor static func phrases() async throws {
        for (text, expected) in [
            ("I was talkinga bout the new garden with him yesterday", "I was talking about the new garden with him yesterday"),
            ("just feelsl ike there's a few surprises", "just feels like there's a few surprises"),
            ("Fine, no need to print a new ticket if it' sunchanged", "Fine, no need to print a new ticket if it's unchanged"),
            ("Why hasn't the soup beens tarted yet?", "Why hasn't the soup been started yet?"),
            ("The class may still meet in the sam eclassroom.", "The class may still meet in the same classroom."),
            ("Do we have to bring a fre eticket here", "Do we have to bring a free ticket here"),
            ("This is a nbad recipe", "This is a bad recipe"),
            ("also she found no broken chairs oin this room", "also she found no broken chairs in this room"),
            ("this is **teh plan** for tomorrow", "this is **the plan** for tomorrow"),
            ("we shoudl do the **importnat** part first", "we should do the **important** part first"),
        ] { let output = try await fix(text); check(output == expected, "\(text) → \(output)") }
        let paragraph = "Kaelin runs the design team in Dublin. Kaelin wants the new logo by Friday."
        let named = try await fix("can you ask Kaelni about the logo", before: paragraph)
        check(named == "can you ask Kaelin about the logo", "A name from the paragraph above → \(named)")
        for text in ["marina said the zorbalix model is better", "a nice one time thing", "Ok sg next step", "is it a big deal or not"] {
            let output = try await fix(text)
            check(output == text, "Leave alone: \(text)")
        }
        // A long paragraph once pushed Gemma's instructions out of the cache,
        // and every later sentence got worse.
        func answers() async throws -> [Gemma.Edit] {
            var all: [Gemma.Edit] = []
            for text in ["wwhat is it", "it should be workgin now"] { all += try await Gemma.shared.correct(Sentence(text)) }
            return all
        }
        let first = try await answers()
        let long = String(repeating: "We talked about the plan for the week and who does what. ", count: 10)
        for text in ["I wnat to go", "we ened a nbad thing", "I wnat to go now"] { _ = try await fix(text, before: long) }
        let second = try await answers()
        check(first.map(\.replacement) == ["what", "working"] && second.map(\.replacement) == ["what", "working"] &&
              zip(first, second).allSatisfy { abs($0.gain - $1.gain) < 0.1 }, "A long paragraph changes nothing for the next sentences")
    }

    /// Real words in the wrong place.
    @MainActor static func odd() async throws {
        for (text, expected) in [
            ("please dot his before the shop closes", "please do this before the shop closes"),
            ("your bread is better thant his one", "your bread is better than this one"),
            ("I ent to the market this morning", "I went to the market this morning"),
            ("it was a quite moment for everyone", "it was a quiet moment for everyone"),
            ("can yo umail the parcel tomorrow", "can you mail the parcel tomorrow"),
        ] { let output = try await fix(text); check(output == expected, "\(text) → \(output)") }
        for text in ["we form a line at the door", "the trail goes past the lake", "he is on the bus to town", "her tour starts at noon", "an ant sat on my hat",
            "it is quite late and very quiet", "their dog is over there", "we ate the pie then left"] {
            let output = try await fix(text)
            check(output == text, "Leave alone: \(text) → \(output)")
        }
    }

    /// One typo sentence and one clean sentence in each language.
    @MainActor static func languages() async throws {
        for (code, typed, want, clean) in [
            ("fr", "je serai en reatrd ce soir, commence sans moi", "je serai en retard ce soir, commence sans moi", "on se retrouve devant la gare à midi"),
            ("de", "ich komme heute etwas spätre nach Hause", "ich komme heute etwas später nach Hause", "wir treffen uns morgen vor dem Bahnhof"),
            ("pt", "vou chegar atrsado para o jantar hoje", "vou chegar atrasado para o jantar hoje", "a gente se encontra na praça ao meio-dia"),
            ("it", "stasera arrivo in ritadro, iniziate senza di me", "stasera arrivo in ritardo, iniziate senza di me", "ci vediamo davanti alla stazione a mezzogiorno"),
            ("nl", "ik ben vanavond een beetje laat, bgein maar zonder mij", "ik ben vanavond een beetje laat, begin maar zonder mij", "we zien elkaar morgen voor het station"),
            ("pl", "spotkamy się jutro przed dowrcem", "spotkamy się jutro przed dworcem", "dzisiaj wrócę trochę później do domu"),
            ("sv", "vi ses imorgon utanför staitonen", "vi ses imorgon utanför stationen", "jag kommer hem lite senare idag"),
            ("ru", "сегодня я приду домой немного пзоже", "сегодня я приду домой немного позже", "встретимся завтра возле вокзала"),
            ("uk", "зустрінемось завтра біля воказлу", "зустрінемось завтра біля вокзалу", "сьогодні я прийду додому трохи пізніше"),
            ("tr", "yarın istasyonun önünde bulşualım", "yarın istasyonun önünde buluşalım", "bugün eve biraz geç geleceğim"),
            ("cs", "dnes přijdu domů trochu podzěji", "dnes přijdu domů trochu později", "sejdeme se zítra před nádražím"),
            ("fi", "nähdään huomenna asmean edessä", "nähdään huomenna aseman edessä", "tulen tänään vähän myöhemmin kotiin"),
            ("el", "θα τα πούμε αύριο μπροστά στον σατθμό", "θα τα πούμε αύριο μπροστά στον σταθμό", "σήμερα θα γυρίσω λίγο αργότερα στο σπίτι"),
        ] {
            let found = Language.of(typed, before: "", usual: nil).language
            check(found == Language(code: code), "\(code) is found from the sentence")
            let output = try await fix(typed), left = try await fix(clean)
            check(output == want, "\(typed) → \(output)")
            check(left == clean, "Leave alone: \(clean) → \(left)")
        }
        let after = try await fix("I wnat to go back to English now")
        check(after == "I want to go back to English now", "English after other languages")
    }
}

import Foundation

/// One local model on a serial executor. Typing never waits for the GPU.
actor Gemma {
    static let shared = Gemma()
    enum Failure: Error { case unavailable, checking(Int32) }
    private var model: OpaquePointer?
    private var taught: Language? // the language in the third place

    struct Edit: Hashable, Sendable {
        let range: NSRange // UTF-16, inside the sentence
        let typed: String
        let replacement: String
        let gain: Float
    }

    func load() throws {
        guard model == nil else { return }
        // Test programs name their own copy.
        let url = ProcessInfo.processInfo.environment["TYPING_MODEL"].map { URL(fileURLWithPath: $0) } ?? ModelFile.gemma.place
        let texts: [String] = [Self.english, Self.spanish, "Ok sounds good.", "Vale, me parece bien."]
        let rows = texts.map { UnsafePointer(strdup($0)) }
        defer { rows.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        guard let loaded = typo_model_open(url.path, Array(rows[..<2]), Array(rows[2...])) else { throw Failure.unavailable }
        model = loaded
        taught = nil
        // Compile the GPU pipelines before the first typed sentence.
        _ = try? run("warm teh engine up", before: "", language: .english, bias: 1) { _, _, _, _ in true }
    }

    func correct(_ sentence: Sentence, bias: Float = 1) async throws -> [Edit] {
        try Task.checkCancellation()
        try load()
        return try await Slip.$language.withValue(sentence.language) { try await corrected(sentence, bias: bias) }
    }

    /// Languages besides English and Spanish take turns. The first sentence
    /// after a switch takes a moment longer.
    private func teach(_ language: Language) throws {
        guard language.isOther, language != taught else { return }
        taught = nil
        guard typo_model_teach(model, Self.other(language), language.traits?.examples[1].1 ?? "Ok.") == 0 else { throw Failure.unavailable }
        taught = language
    }

    private func corrected(_ sentence: Sentence, bias: Float) async throws -> [Edit] {
        try teach(sentence.language)
        var quick = try run(sentence.text, before: sentence.before, language: sentence.language, bias: bias) { typed, replacement, whole, gain in
            if let whole, !sentence.mayChange(typed, inside: whole, to: replacement, gain: gain) { return false }
            guard let replacement else { return sentence.mayChange(typed) }
            let core = Self.core(typed, replacement)
            if Self.trace { print("      asks", typed, replacement, gain, sentence.accepts(core.typed, core.replacement, gain: gain)) }
            return sentence.accepts(core.typed, core.replacement, gain: gain)
        }
        quick = quick.map { edit in
            let core = Self.core(edit.typed, edit.replacement)
            return Edit(range: NSRange(location: edit.range.location + core.skipped, length: core.typed.utf16.count), typed: core.typed, replacement: core.replacement, gain: edit.gain)
        }
        if sentence.language.isOther, !sentence.blind {
            // A small model can invent words in a language it knows less well.
            var real: [Edit] = []
            for edit in quick {
                var known = true
                for word in Sentence.words(edit.replacement) where await !Dictionary.knows(word, sentence.language) { known = false }
                if known || edit.gain >= Self.invented { real.append(edit) }
            }
            quick = real
        }
        var edits = try await weigh(quick, in: sentence).filter { edit in !sentence.slipped.contains { NSIntersectionRange($0.range, edit.range).length > 0 } }
        // Keep a curly apostrophe curly.
        edits = edits.map { $0.typed.contains("’") ? Edit(range: $0.range, typed: $0.typed, replacement: $0.replacement.replacingOccurrences(of: "'", with: "’"), gain: $0.gain) : $0 }
        return (edits + sentence.slipped).sorted { $0.range.location < $1.range.location }
    }

    /// "otherr lcients" to "other lcients" only changes the first word.
    private static func core(_ typed: String, _ replacement: String) -> (typed: String, replacement: String, skipped: Int) {
        var old = typed.split(separator: " ", omittingEmptySubsequences: false), new = replacement.split(separator: " ", omittingEmptySubsequences: false), skipped = 0
        while old.count > 1, new.count > 1, old.last == new.last { old.removeLast(); new.removeLast() }
        while old.count > 1, new.count > 1, old[0] == new[0] { skipped += old[0].utf16.count + 1; old.removeFirst(); new.removeFirst() }
        return (old.joined(separator: " "), new.joined(separator: " "), skipped)
    }

    /// The quick pass decides one word at a time. Where a word is broken and
    /// the answer is not clear, compare whole readings and keep the likeliest.
    private func weigh(_ quick: [Edit], in sentence: Sentence) async throws -> [Edit] {
        var edits = quick
        let text = sentence.text as NSString
        for doubt in await sentence.doubts(after: quick) {
            let touching = edits.filter { NSIntersectionRange($0.range, doubt.range).length > 0 }
            var whole = doubt.range
            for edit in touching { whole = NSUnionRange(whole, edit.range) }
            var real = true
            for edit in touching {
                for word in Sentence.words(edit.replacement) where await !Dictionary.knows(word, sentence.language) { real = false }
            }
            // Swapped letters are the most common slip: "sno" is "son" before "no".
            func swapped(_ typed: String, _ meant: String) -> Bool {
                sentence.language.bare(typed).lowercased().sorted() == sentence.language.bare(meant).lowercased().sorted()
            }
            let missed = sentence.language != .english && touching.contains { edit in
                !swapped(edit.typed, edit.replacement) && doubt.readings.contains { $0.parts.contains { $0.range == edit.range && swapped(edit.typed, $0.text) } }
            }
            // "queres" is "querés" or "quieres". Always compare the two.
            func vos(_ typed: String, _ meant: String) -> Bool {
                typed != meant && Language.bare(meant).lowercased() == typed.lowercased() && !sentence.unaccented.contains(Sentence.normal(typed))
            }
            let choice = sentence.language == .spanish && doubt.readings.contains { $0.parts.contains { vos(text.substring(with: $0.range), $0.text) } }
            // "givee" is rarely "give a".
            let split = touching.contains { $0.replacement.contains(" ") && !$0.typed.contains(" ") && $0.replacement.filter { $0 != " " }.lowercased() != $0.typed.lowercased() }
            let clear = !touching.isEmpty && !doubt.moved && real && !missed && !choice && !split && !touching.contains { Contraction.either($0.typed) } && touching.allSatisfy { $0.gain >= Self.clear }
            if clear { continue }
            func written(_ range: NSRange, _ parts: [(NSRange, String)]) -> String {
                let result = NSMutableString(string: text.substring(with: range))
                for (r, new) in parts.sorted(by: { $0.0.location > $1.0.location }) {
                    result.replaceCharacters(in: NSRange(location: r.location - range.location, length: r.length), with: new)
                }
                return result as String
            }
            var options = doubt.readings.map { reading in
                (parts: reading.parts.map { ($0.range, $0.text) }, cost: reading.cost, quick: false)
            }
            let mine = touching.map { ($0.range, $0.replacement) }
            if !mine.isEmpty {
                let line = written(whole, mine)
                options.removeAll { !$0.parts.isEmpty && written(whole, $0.parts) == line }
                options.insert((parts: mine, cost: 0, quick: true), at: 1)
            }
            options = Array(options.prefix(16))
            // The words after the doubt show whether a reading fits.
            var stop = NSMaxRange(whole), words = 0
            while stop < text.length, words < 4 {
                stop += 1
                if stop == text.length || text.character(at: stop) == 32 { words += 1 }
            }
            let later = edits.filter { $0.range.location >= NSMaxRange(whole) && NSMaxRange($0.range) <= stop }.map { ($0.range, $0.replacement) }
            let earlier = edits.filter { NSMaxRange($0.range) <= whole.location }.map { ($0.range, $0.replacement) }
            let start = written(NSRange(location: 0, length: whole.location), earlier)
            let tail = written(NSRange(location: NSMaxRange(whole), length: stop - NSMaxRange(whole)), later)
            let ends = stop == text.length
            let shown = options.map { written(whole, $0.parts) + (ends ? tail.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) : tail) }
            let typed = written(whole, options[0].parts)
            // Without a comparison, the quick answer stands.
            guard let copy = try compare(sentence, start: start, options: shown, ends: ends) else { continue }
            let slips = options.map { option in
                option.parts.isEmpty ? Slip.lean : Slip.score(typed: typed, meant: written(whole, option.parts))
                    + (choice && option.parts.contains { vos(text.substring(with: $0.0), $0.1) } ? sentence.vos : 0)
            }
            var value = options.indices.map { Slip.copy * max(-25, copy[$0]) + slips[$0] }
            if let dump = Self.dump {
                let plain = try compare(sentence, start: start, options: shown, ends: false, plain: true) ?? []
                dump(sentence, start, options.map { written(whole, $0.parts) }, options.map(\.cost), copy, plain, options.firstIndex { $0.quick } ?? -1, tail)
            }
            // A clear winner needs no second opinion.
            let ranked = value.sorted(by: >)
            if ranked.count > 1, ranked[0] - ranked[1] < Self.sure || value[0] == ranked[0] {
                guard let plain = try compare(sentence, start: start, options: shown, ends: false, plain: true) else { continue }
                for i in value.indices { value[i] += Slip.plain * max(-60, plain[i] - plain[0]) }
            }
            if Self.trace { for i in options.indices { print("      ", written(whole, options[i].parts), copy[i], slips[i], value[i], options[i].quick ? "quick" : "") } }
            let best = value.indices.max { value[$0] < value[$1] }!
            if options[best].quick { continue }
            edits.removeAll { NSIntersectionRange($0.range, whole).length > 0 }
            edits += options[best].parts.map { Edit(range: $0.0, typed: text.substring(with: $0.0), replacement: $0.1, gain: (value[best] - value[0]) * 2) }
            edits.sort { $0.range.location < $1.range.location }
        }
        // A split never leaves a stray letter: "e worktree".
        let letters = sentence.language.letters
        func strays(_ phrase: String) -> Int { phrase.split(separator: " ").filter { $0.count == 1 && !letters.contains($0.lowercased()) }.count }
        return try await twins(odd(joined(edits.filter { $0.typed == "/" || strays($0.replacement) <= strays($0.typed) }, in: text, sentence.language), in: sentence), in: sentence)
    }

    /// Real words in the wrong place: "I ant you to do it". The plain sentence
    /// shows which words surprise the model while a word one slip away would
    /// not. Only then compare the two in the whole sentence.
    private func odd(_ edits: [Edit], in sentence: Sentence) async throws -> [Edit] {
        guard !sentence.blind else { return edits }
        let text = sentence.text as NSString
        var line = "", places: [(range: NSRange, start: Int32, end: Int32)] = [], at = 0
        let free = sentence.settled.filter { range in !edits.contains { NSIntersectionRange($0.range, range).length > 0 } }
        for (range, new) in (edits.map { ($0.range, Optional($0.replacement)) } + free.map { ($0, nil) }).sorted(by: { $0.0.location < $1.0.location }) {
            guard range.location >= at else { continue }
            line += text.substring(with: NSRange(location: at, length: range.location - at))
            let start = line.utf8.count
            line += new ?? text.substring(with: range)
            if new == nil { places.append((range, Int32(start), Int32(line.utf8.count))) }
            at = NSMaxRange(range)
        }
        line += text.substring(from: at)
        // While typing, look at each word once, when two more words follow. A
        // pause looks at the whole sentence.
        let bytes = Array(line.utf8), above = "\(sentence.language.code)\(sentence.before.hashValue)"
        var keys: [String] = []
        places = places.filter { place in
            var end = Int(place.end), words = 0
            while end < bytes.count, words < 3 { end += 1; if end == bytes.count || bytes[end] == 32 { words += 1 } }
            let after = bytes[Int(place.end)..<end].split(separator: 32).count
            if !sentence.settle, after < 2 { return false }
            let key = above + (sentence.settle ? "!" + line : String(decoding: bytes[..<end], as: UTF8.self)) + "\u{1}\(place.start)"
            guard !looked.contains(key) else { return false }
            keys.append(key)
            return true
        }
        guard !places.isEmpty else { return edits }
        try Task.checkCancellation()
        let found = Found()
        var scores = [Float](repeating: 0, count: places.count)
        let problem = typo_model_odd(model, Int32(sentence.language.place), sentence.before, line, places.map(\.start), places.map(\.end), Int32(places.count),
                                     Self.oddMargin, Self.oddFloor, { context, place, word, chance in
            guard let context, let word else { return }
            Unmanaged<Found>.fromOpaque(context).takeUnretainedValue().words.append((Int(place), String(cString: word), chance))
        }, Unmanaged.passUnretained(found).toOpaque(), &scores)
        if Self.trace { print("      odd", problem, zip(places, scores).map { "\(text.substring(with: $0.range)) \($1)" }, found.words.map { "\($0.0) \($0.1) \($0.2)" }) }
        guard problem == 0 else { return edits }
        var result = edits, seen: [(range: NSRange, words: [String], margin: Float)] = []
        for (i, place) in places.enumerated() {
            let typed = text.substring(with: place.range)
            var words: [String] = [], margin: Float = 0
            for (_, word, chance) in found.words.filter({ $0.0 == i }).sorted(by: { $0.2 > $1.2 }) where words.count < 5 {
                guard sentence.mayBecome(typed, word), await Dictionary.contains(word, sentence.language) else { continue }
                if words.isEmpty { margin = chance - scores[i] }
                words.append(word)
            }
            if !words.isEmpty { seen.append((place.range, words, margin)) }
            // "dot hat" is "do that": two real words, both out of place.
            guard i + 1 < places.count, places[i + 1].range.location - NSMaxRange(place.range) == 1, scores[i] < -7, scores[i + 1] < -7 else { continue }
            let next = text.substring(with: places[i + 1].range), whole = NSUnionRange(place.range, places[i + 1].range)
            var pairs: [String] = []
            for (a, b) in [(typed + next.prefix(1), String(next.dropFirst())), (String(typed.dropLast()), String(typed.suffix(1)) + next)] where a.count > 1 && b.count > 1 {
                if await Dictionary.contains(a, sentence.language), await Dictionary.contains(b, sentence.language),
                   !sentence.refused.contains(typed + " " + next + ">" + a + " " + b) { pairs.append(a + " " + b) }
            }
            if !pairs.isEmpty { seen.append((whole, pairs, -scores[i] - scores[i + 1])) }
        }
        for (range, words, _) in seen.sorted(by: { $0.margin > $1.margin }).prefix(3) {
            let typed = text.substring(with: range)
            guard !result.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else { continue }
            func written(_ range: NSRange) -> String {
                let new = NSMutableString(string: text.substring(with: range))
                for edit in result.reversed() where edit.range.location >= range.location && NSMaxRange(edit.range) <= NSMaxRange(range) {
                    new.replaceCharacters(in: NSRange(location: edit.range.location - range.location, length: edit.range.length), with: edit.replacement)
                }
                return new as String
            }
            var stop = NSMaxRange(range), later = 0
            while stop < text.length, later < 5 {
                stop += 1
                if stop == text.length || text.character(at: stop) == 32 { later += 1 }
            }
            let ends = stop == text.length
            var tail = written(NSRange(location: NSMaxRange(range), length: stop - NSMaxRange(range)))
            if ends { tail = tail.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }
            let start = written(NSRange(location: 0, length: range.location)), shown = ([typed] + words).map { $0 + tail }
            guard let plain = try compare(sentence, start: start, options: shown, ends: false, plain: true) else { continue }
            // Most doubts end here, before the slower comparison.
            guard Self.oddNote != nil || zip(words, plain.dropFirst()).contains(where: { $1 - plain[0] >= Self.oddLeast }),
                  let copy = try compare(sentence, start: start, options: shown, ends: ends) else { continue }
            let value = words.indices.map { k in
                plain[k + 1] - plain[0] + Self.oddCopy * (max(-25, copy[k + 1]) - max(-25, copy[0])) + Slip.score(typed: typed, meant: words[k])
            }
            for (k, word) in words.enumerated() { Self.oddNote?(sentence, result, range, word, [plain[k + 1] - plain[0], copy[k + 1] - copy[0], Slip.score(typed: typed, meant: word), value[k]]) }
            let best = value.indices.max { value[$0] < value[$1] }!
            guard value[best] >= Self.oddLeast else { continue }
            result.append(Edit(range: range, typed: typed, replacement: words[best], gain: value[best]))
            result.sort { $0.range.location < $1.range.location }
        }
        if result == edits {
            if looked.count > 5_000 { looked = [] }
            looked.formUnion(keys)
        }
        return result
    }
    private var looked: Set<String> = [] // words that fit where they are
    private final class Found { var words: [(Int, String, Float)] = [] }
    nonisolated(unsafe) static var oddMargin: Float = 2, oddFloor: Float = -9, oddCopy: Float = 1.5, oddLeast: Float = 6
    nonisolated(unsafe) static var oddNote: ((Sentence, [Edit], NSRange, String, [Float]) -> Void)?

    /// "que" and "qué" are both words, so only the sentence can tell. Compare
    /// every way to write them, with the words that follow. Neighbors decide
    /// together: "el estudio" and "él estudió".
    private func twins(_ edits: [Edit], in sentence: Sentence) async throws -> [Edit] {
        guard sentence.language != .english, !sentence.blind else { return edits }
        let language = sentence.language
        var edits = edits
        let text = sentence.text as NSString
        // A broken word can become one of a pair: "quwe" is "que" or "qué".
        var pairs = sentence.twins
        for edit in edits where !sentence.isKnown(edit.typed) && !edit.replacement.contains(" ") {
            let word = Sentence.normal(language.bare(edit.replacement))
            if await Dictionary.contains(word, language) { pairs[word] = await Sentence.twins(word, language) }
        }
        /// The plain word first, then the word with an accent.
        func ways(_ place: NSRange) -> [String] {
            let typed = text.substring(with: place)
            var plain = typed
            if let edit = edits.first(where: { NSIntersectionRange($0.range, place).length > 0 }) {
                guard edit.range == place, !edit.replacement.contains(" ") else { return [] }
                if language.bare(edit.replacement) != language.bare(typed) { plain = language.bare(edit.replacement) }
            }
            // The next words can show that an accent from the app was wrong.
            if sentence.ours.contains(Sentence.normal(typed)) { plain = language.bare(typed) }
            func refused(_ word: String) -> Bool { sentence.refused.contains(Sentence.normal(typed) + ">" + word) }
            let others = (pairs[Sentence.normal(plain)] ?? []).filter { !refused($0) }
            return others.isEmpty || refused(Sentence.normal(plain)) ? [] : [plain] + others.map { plain.first!.isUppercase ? $0.prefix(1).uppercased() + $0.dropFirst() : $0 }
        }
        var group: [(range: NSRange, words: [String])] = []
        func decide() throws {
            guard let first = group.first, let last = group.last else { return }
            defer { group = [] }
            let whole = NSUnionRange(first.range, last.range)
            var options: [[String]] = [[]]
            for place in group { options = options.flatMap { row in place.words.map { row + [$0] } } }
            let changed = options.map { row in zip(row, group).filter { $0 != $1.words[0] }.count }
            func written(_ range: NSRange) -> String {
                let result = NSMutableString(string: text.substring(with: range))
                for edit in edits.reversed() where edit.range.location >= range.location && NSMaxRange(edit.range) <= NSMaxRange(range) {
                    result.replaceCharacters(in: NSRange(location: edit.range.location - range.location, length: edit.range.length), with: edit.replacement)
                }
                return result as String
            }
            var stop = NSMaxRange(whole), words = 0
            while stop < text.length, words < 4 {
                stop += 1
                if stop == text.length || text.character(at: stop) == 32 { words += 1 }
            }
            let ends = stop == text.length
            // More words are coming.
            let open = ends && sentence.text.last == " " && !".?!…".contains(sentence.text.last { $0 != " " } ?? "a")
            var tail = written(NSRange(location: NSMaxRange(whole), length: stop - NSMaxRange(whole)))
            if ends { tail = tail.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }
            let start = written(NSRange(location: 0, length: whole.location))
            let shown = options.map { $0.joined(separator: " ") + tail }
            let now = group.map { sentence.ours.contains(Sentence.normal(text.substring(with: $0.range))) ? text.substring(with: $0.range) : $0.words[0] }
            let signs = options.map { row in
                zip(row, group).reduce(Float(0)) { $0 + ($1.0 == $1.1.words[0] ? 0 : sentence.sign(for: $1.0, at: $1.1.range)) }
                    // "el publicó" is always "él publicó".
                    - (zip(row, row.dropFirst()).contains { Sentence.normal($0) == "el" && $1.count > 3 && $1.last == "ó" } ? 4 : 0)
            }
            let question = sentence.before + "\u{1}\(signs)\(now)\(sentence.careful)" + start + "\u{1}" + shown.joined(separator: "\u{1}") + (open ? "\u{2}" : ends ? "\u{3}" : "")
            let best: Int
            if open, words < 3, !sentence.settle || words < 2 && group.contains(where: { text.substring(with: $0.range) != $0.words[0] }) {
                // The accent can wait for the next words, the letters not.
                best = options.firstIndex(of: now) ?? 0
            } else if let known = decided[question] { best = known } else {
                guard let copy = try compare(sentence, typed: sentence.plainer, start: start, options: shown, ends: ends),
                      let plain = try compare(sentence, start: start, options: shown, ends: false, plain: true) else { return }
                // Someone who types accents rarely leaves one out.
                let each = Self.start + (sentence.careful ? Self.careful : 0) + (open ? Self.short * Float(max(0, 5 - words)) : 0)
                let value = options.indices.map { i in
                    max(-25, copy[i]) - copy[0] + Self.reads * min(Self.most, plain[i] - plain[0]) - each * Float(changed[i])
                        + signs[i] + 1.5 * Float(zip(options[i], zip(now, group)).filter { $0 == $1.0 && $0 != $1.1.words[0] }.count)
                }
                Self.pair?(sentence, group.map(\.range), options, copy, plain)
                best = value.indices.max { value[$0] < value[$1] }!
                if decided.count > 2_000 { decided = [:] }
                decided[question] = best
            }
            for (place, word) in zip(group, options[best]) {
                let old = edits.firstIndex { $0.range == place.range }
                let typed = text.substring(with: place.range)
                if word == typed { if let old { edits.remove(at: old) }; continue }
                let edit = Edit(range: place.range, typed: typed, replacement: word, gain: old.map { edits[$0].gain } ?? 3)
                if let old { edits[old] = edit } else { edits.append(edit) }
            }
            edits.sort { $0.range.location < $1.range.location }
        }
        // The second look reads the later words with their corrections.
        for _ in 0..<2 {
            let old = edits
            for place in sentence.changeable {
                let words = ways(place)
                guard !words.isEmpty else { try decide(); continue }
                if let last = group.last, place.location - NSMaxRange(last.range) != 1 || text.character(at: NSMaxRange(last.range)) != 32
                    || group.reduce(words.count, { $0 * $1.words.count }) > 12 { try decide() }
                group.append((place, words))
            }
            try decide()
            if edits == old { break }
        }
        return edits
    }
    private var decided: [String: Int] = [:]
    nonisolated(unsafe) static var reads: Float = 0.7, most: Float = 12, start: Float = -0.4, short: Float = 0.5, careful: Float = 3
    nonisolated(unsafe) static var pair: ((Sentence, [NSRange], [[String]], [Float], [Float]) -> Void)?

    /// "n orequest" to "no request" is one correction. Two halves could go in
    /// at different times and leave "n request" behind.
    private func joined(_ edits: [Edit], in text: NSString, _ language: Language) -> [Edit] {
        var result: [Edit] = []
        for edit in edits {
            if let last = result.last, edit.range.location - NSMaxRange(last.range) == 1,
               text.character(at: NSMaxRange(last.range)) == 32,
               language.bare(last.typed + edit.typed).lowercased() == language.bare(last.replacement + edit.replacement).lowercased(),
               last.typed.count != last.replacement.count {
                let range = NSUnionRange(last.range, edit.range)
                result[result.count - 1] = Edit(range: range, typed: text.substring(with: range),
                                                replacement: last.replacement + " " + edit.replacement, gain: max(last.gain, edit.gain))
            } else { result.append(edit) }
        }
        return result
    }
    nonisolated(unsafe) static var clear: Float = 5, sure: Float = 3, trace = false, invented: Float = 6
    nonisolated(unsafe) static var dump: ((Sentence, String, [String], [Float], [Float], [Float], Int, String) -> Void)?

    private func compare(_ sentence: Sentence, typed: String? = nil, start: String, options: [String], ends: Bool, plain: Bool = false) throws -> [Float]? {
        try Task.checkCancellation()
        var scores = [Float](repeating: 0, count: options.count)
        let copies = options.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        let problem = typo_model_compare(model, Int32(sentence.language.place), sentence.before, typed ?? sentence.text, plain ? nil : Self.suffix, start,
                                         copies.map { UnsafePointer($0) }, Int32(options.count), ends, &scores)
        return problem == 0 ? scores : nil
    }

    private final class Rule {
        let decide: (String, String?, String?, Float) -> Bool
        init(_ decide: @escaping (String, String?, String?, Float) -> Bool) { self.decide = decide }
    }

    private func run(_ text: String, before: String, language: Language, bias: Float, decide: @escaping (String, String?, String?, Float) -> Bool) throws -> [Edit] {
        let rule = Rule(decide)
        var output = [CChar](repeating: 0, count: text.utf8.count * 2 + 256)
        var edits = [TypoEdit](repeating: TypoEdit(), count: 48)
        let count = withExtendedLifetime(rule) {
            typo_model_correct(model, Int32(language.place), before, text, Self.suffix, bias, { context, typed, replacement, whole, gain in
                guard let context, let typed else { return false }
                return Unmanaged<Rule>.fromOpaque(context).takeUnretainedValue()
                    .decide(String(cString: typed), replacement.map { String(cString: $0) }, whole.map { String(cString: $0) }, gain)
            }, Unmanaged.passUnretained(rule).toOpaque(), &output, Int32(output.count), &edits, Int32(edits.count))
        }
        guard count >= 0 else { throw Failure.checking(count) }
        let source = Array(text.utf8), result = output.map { UInt8(bitPattern: $0) }
        return edits.prefix(Int(count)).map { edit in
            let before = String(decoding: source[..<Int(edit.start)], as: UTF8.self).utf16.count
            let typed = String(decoding: source[Int(edit.start)..<Int(edit.end)], as: UTF8.self)
            return Edit(range: NSRange(location: before, length: typed.utf16.count), typed: typed,
                        replacement: String(decoding: result[Int(edit.from)..<Int(edit.to)], as: UTF8.self), gain: edit.gain)
        }
    }

    private static let suffix = "<turn|>\n<|turn>model\n"
    private static func prompt(_ rules: String, _ examples: [(String, String)]) -> String {
        "<|turn>system\n\(rules)<turn|>\n" + examples.map {
            "<|turn>user\n\($0)<turn|>\n<|turn>model\n\($1)<turn|>\n"
        }.joined() + "<|turn>user\n"
    }
    private static func other(_ language: Language) -> String {
        let name = language.traits?.name, kind = name.map { "casual \($0) messages" } ?? "casual messages. A message can be in any language"
        let rules = """
            You fix typing mistakes in \(kind). Copy the message exactly and change only words that were mistyped: swapped, missing, repeated or extra letters, a wrong neighboring key, a space in the wrong place, or a missing accent or special letter.
            Keep everything else identical: capital and lowercase letters, slang, short forms, regional words, grammar, word endings, word choice, English words, names, brands, file names, commands and punctuation. Never translate. Never add, remove or rephrase words. Never answer the message. If nothing is mistyped, copy the message unchanged.
            """
        return prompt(rules, language.traits?.examples ?? Traits.mixed)
    }
    private static let english: String = {
        let rules = """
            You fix typing mistakes in casual messages. Copy the message exactly and change only words that were mistyped: swapped, missing, repeated or extra letters, a wrong neighboring key, a space in the wrong place, or a wrong small word that is clearly a slip of the fingers.
            Keep everything else identical: capital and lowercase letters, slang, short forms (tho, bc, wanna, gonna, ppl, etc), grammar, word choice, names, brands, file names, commands and punctuation. Never add, remove or rephrase words. Never answer the message. If nothing is mistyped, copy the message unchanged.
            """
        let examples = [
            ("can yuo snd me teh invocie form last mnoth", "can you send me the invoice from last month"),
            ("I think thats fine tho, lets just ship it", "I think thats fine tho, lets just ship it"),
            ("Wher eis the figma fiel for hte landign page?", "Where is the figma file for the landing page?"),
            ("me and him was gonna ask acme bc they has 3 seats left", "me and him was gonna ask acme bc they has 3 seats left"),
            ("It shuold wrok ni Safari to obut idk", "It should work in Safari too but idk"),
            ("Run git checkout -b fix/pyament and tell Priyanka", "Run git checkout -b fix/pyament and tell Priyanka"),
            ("we ened a bteter wya to d othis, its' reallly sllow wehn I ahve lots of tbas", "we need a better way to do this, it's really slow when I have lots of tabs"),
            ("Add notion and hubspot to the integrations page", "Add notion and hubspot to the integrations page"),
        ]
        return prompt(rules, examples)
    }()
    private static let spanish: String = {
        let rules = """
            You fix typing mistakes in casual Spanish messages. Copy the message exactly and change only words that were mistyped: swapped, missing, repeated or extra letters, a wrong neighboring key, a space in the wrong place, or a missing accent or ñ.
            Keep everything else identical: capital and lowercase letters, slang, short forms (q, xq, tmb, porfa, finde, jaja, etc), regional words, grammar, verb forms, word choice, English words, names, brands, file names, commands and punctuation. Never add ¿ or ¡. Never translate. Never add, remove or rephrase words. Never answer the message. If nothing is mistyped, copy the message unchanged.
            """
        let examples = [
            ("peudes mandrame la factuar dle mes pasado", "puedes mandarme la factura del mes pasado"),
            ("jajaja ntp wey, tmb ando bien cansado", "jajaja ntp wey, tmb ando bien cansado"),
            ("Dond eesta el archvio del logo nuevo?", "Dónde está el archivo del logo nuevo?"),
            ("vos sabés q ellas le dijo a Iñaki que no, xq no tenia ganas", "vos sabés q ellas le dijo a Iñaki que no, xq no tenía ganas"),
            ("Deberia funcoinar en Safari tmabien pero nose", "Debería funcionar en Safari también pero no sé"),
            ("Haz git checkout -b fix/pyament y dile a Priyanka", "Haz git checkout -b fix/pyament y dile a Priyanka"),
            ("necesitamso una mejro manera de ahcer esto, vam uy lento cuadno tnego muchas pestañas abiertas", "necesitamos una mejor manera de hacer esto, va muy lento cuando tengo muchas pestañas abiertas"),
            ("Agrega notion y hubspot al roadmap de este año", "Agrega notion y hubspot al roadmap de este año"),
        ]
        return prompt(rules, examples)
    }()
}

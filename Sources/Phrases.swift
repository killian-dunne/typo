import AppKit

/// A stretch of broken words with every believable way to read it. Gemma
/// compares whole readings, so "talkinga bout" is weighed as "talking about",
/// never one word at a time.
struct Doubt: Hashable, Sendable {
    struct Part: Hashable, Sendable { let range: NSRange; let text: String } // range inside the sentence
    struct Reading: Hashable, Sendable {
        let parts: [Part] // only what changes
        let cost: Float   // for choosing which readings to compare
    }
    let range: NSRange
    let readings: [Reading] // the first one is the typed text
    let moved: Bool         // a space may be in the wrong place
}

/// How likely fingers are to turn one phrase into another. The numbers come
/// from a fit on 460 sentences with typical slips and 70 without. Other
/// sentences confirmed them.
enum Slip {
    static let copy: Float = 0.3   // weight of what the model would write as a correction
    static let plain: Float = 0.2  // weight of how natural the phrase reads
    static let lean: Float = 0.3   // in favor of the typed words
    nonisolated(unsafe) static var accent: Float = 0.8 // for a missing accent

    static func score(typed: String, meant: String) -> Float {
        let a = Array(Sentence.normal(typed).filter { $0 != " " }), b = Array(Sentence.normal(meant).filter { $0 != " " })
        let spaces = meant.filter { $0 == " " }.count - typed.filter { $0 == " " }.count
        var total: Float = -0.4 + letters(a, b)
        if spaces > 0 { total -= Float(spaces) }
        if spaces <= 0, a == b { total += 2.6 } // only a space moved, or one too many
        return total
    }

    private static let rows = ["qwertyuiop", "asdfghjklñ", "zxcvbnm"].map(Array.init)
    /// The language of the sentence, for its keyboard and its accents.
    @TaskLocal static var language: Language = .english
    static func near(_ x: Character, _ y: Character) -> Bool {
        func close(_ rows: [[Character]]) -> Bool {
            func place(_ c: Character) -> (Int, Double)? {
                for (row, keys) in rows.enumerated() {
                    if let column = keys.firstIndex(of: c) { return (row, Double(column) + Double(row) * 0.4) }
                }
                return nil
            }
            guard let p = place(x), let q = place(y) else { return false }
            return abs(p.0 - q.0) <= 1 && abs(p.1 - q.1) <= 1.1
        }
        return close(rows) || language.traits.map { close($0.keys) } == true
    }

    /// The fewest slips from `b` to `a`, and their score.
    private static func letters(_ a: [Character], _ b: [Character]) -> Float {
        typealias Cell = (steps: Float, score: Float)
        var table = [[Cell]](repeating: [Cell](repeating: (.infinity, 0), count: b.count + 1), count: a.count + 1)
        table[0][0] = (0, 0)
        let plain = (a: a.map { language.bare(String($0)).first! }, b: b.map { language.bare(String($0)).first! })
        for i in 0...a.count {
            for j in 0...b.count where i + j > 0 {
                var best: Cell = (.infinity, 0)
                func from(_ cell: Cell, _ steps: Float, _ score: Float) {
                    if cell.steps + steps < best.steps { best = (cell.steps + steps, cell.score + score) }
                }
                if i > 0, j > 0, a[i - 1] == b[j - 1] { from(table[i - 1][j - 1], 0, 0) }
                // A missing accent is no slip. Few people add a wrong one.
                if i > 0, j > 0, a[i - 1] != b[j - 1], plain.a[i - 1] == plain.b[j - 1] {
                    from(table[i - 1][j - 1], 0.3, a[i - 1] == plain.a[i - 1] ? Self.accent : -1.5)
                }
                if i > 1, j > 1, a[i - 1] != a[i - 2], plain.a[i - 1] == plain.b[j - 2], plain.a[i - 2] == plain.b[j - 1] { from(table[i - 2][j - 2], 1, 1.6) }
                if i > 0 {
                    let sides = [i > 1 ? a[i - 2] : nil, i < a.count ? a[i] : nil].compactMap { $0 }
                    if sides.contains(a[i - 1]) { from(table[i - 1][j], 1, 0.7) }
                    else if sides.contains(where: { near($0, a[i - 1]) }) { from(table[i - 1][j], 1.1, -0.5) }
                    else { from(table[i - 1][j], 1.5, -1.7) }
                }
                if j > 0 { from(table[i][j - 1], 1.2, -1.3) }
                if i > 0, j > 0, a[i - 1] != b[j - 1] {
                    if near(a[i - 1], b[j - 1]) { from(table[i - 1][j - 1], 1.2, -0.5) } else { from(table[i - 1][j - 1], 1.6, -2.4) }
                }
                table[i][j] = best
            }
        }
        return table[a.count][b.count].score
    }
}

extension Sentence {
    /// One run without spaces and the plain word inside it.
    private struct Chunk {
        let range: NSRange      // the word
        let word: String
        let open: Bool, closed: Bool // nothing between the word and the space before or after
        let whole: String
    }

    private static func chunks(_ text: String) -> [Chunk?] {
        let string = text as NSString
        var result: [Chunk?] = [], from = 0
        func letter(_ s: String) -> Bool { s.first.map { $0.isLetter || $0 == "'" || $0 == "’" } ?? false }
        while from < string.length {
            var end = from
            while end < string.length, !(string.substring(with: string.rangeOfComposedCharacterSequence(at: end)).first?.isWhitespace ?? false) {
                end = NSMaxRange(string.rangeOfComposedCharacterSequence(at: end))
            }
            if end == from { from += 1; continue }
            let whole = string.substring(with: NSRange(location: from, length: end - from))
            var a = from, b = end
            while a < b, "([{<\"“‘'*_~=¿¡«".contains(string.substring(with: string.rangeOfComposedCharacterSequence(at: a))) { a += 1 }
            while b > a, ")]}>\"”*_~.,;:!?…»".contains(string.substring(with: string.rangeOfComposedCharacterSequence(at: b - 1))) { b -= 1 }
            let word = string.substring(with: NSRange(location: a, length: b - a))
            if !word.isEmpty, word.allSatisfy({ letter(String($0)) }) {
                result.append(Chunk(range: NSRange(location: a, length: b - a), word: word, open: a == from, closed: b == end, whole: whole))
            } else { result.append(nil) }
            from = end
        }
        return result
    }

    /// Every plain word that may change, in order.
    /// Real words in lowercase, and names such as "handel".
    var settled: [NSRange] {
        Self.chunks(text).compactMap { chunk in
            guard let chunk, chunk.word.count > 1, chunk.word.allSatisfy(\.isLowercase), !keep.contains(chunk.word),
                  chunk.whole.trimmingCharacters(in: .punctuationCharacters) == chunk.word else { return nil }
            return names.contains(chunk.word) || isKnown(chunk.word) && mayChange(chunk.word) ? chunk.range : nil
        }
    }
    /// Whether a real word can be a slip for another real word.
    func mayBecome(_ typed: String, _ word: String) -> Bool {
        word.allSatisfy(\.isLowercase) && word != typed && (names.contains(typed) ? !refused.contains(typed + ">" + word) : accepts(typed, word, gain: 99))
    }
    var changeable: [NSRange] { Self.chunks(text).compactMap { $0.flatMap { mayChange($0.word) ? $0.range : nil } } }

    /// "an bad" and "a egg" are never what the person meant.
    private static func agrees(_ phrase: String, _ language: Language) -> Bool {
        guard language == .english else { return true }
        let words = phrase.lowercased().split(separator: " ")
        guard words.count == 2, let next = words[1].first else { return true }
        if words[0] == "an" { return "aeiouh".contains(next) }
        return words[0] != "a" || !"aio".contains(next) || words[1].hasPrefix("one")
    }

    /// The quick pass can correct half of a moved space: "sam eworktree" to
    /// "sam worktree", "beens tarted" to "beens started". The other half may
    /// look fine alone. Add the reading that explains both words.
    @MainActor func doubts(after quick: [Gemma.Edit]) -> [Doubt] {
        let row = Self.chunks(text)
        func real(_ word: String) -> Bool { word.count == 1 ? language.letters.contains(Self.normal(word)) : Dictionary.knows(Self.normal(word), language) }
        var result = doubts
        for edit in quick where !edit.typed.contains(" ") {
            guard let i = row.firstIndex(where: { $0?.range == edit.range }), let word = row[i] else { continue }
            let old = word.word
            var new = edit.replacement
            // "e worktree" names the letter that belongs to the word before.
            let halves = new.split(separator: " ").map(String.init)
            if halves.count == 2, halves.joined() == old {
                if halves[0].count < 3 { new = halves[1] } else if halves[1].count < 3 { new = halves[0] }
            }
            guard !new.contains(" ") else { continue }
            let plain = language.bare(new)
            func add(_ first: Chunk, _ second: Chunk, _ phrase: String) {
                guard first.closed, second.open, second.range.location - NSMaxRange(first.range) == 1, Self.agrees(phrase, language),
                      [first, second].allSatisfy({ mayChange($0.word) || $0.word.count == 1 }),
                      !refused.contains(Self.normal(first.word + " " + second.word) + ">" + Self.normal(phrase)) else { return }
                let range = NSUnionRange(first.range, second.range)
                let reading = Doubt.Reading(parts: [.init(range: range, text: phrase)], cost: 0)
                if let at = result.firstIndex(where: { NSIntersectionRange($0.range, range).length > 0 }) {
                    let known = result[at].readings.contains { $0.parts.contains { $0.range == range && $0.text == phrase } }
                    guard !known else { return }
                    result[at] = Doubt(range: NSUnionRange(result[at].range, range),
                                       readings: [result[at].readings[0], reading] + result[at].readings.dropFirst(), moved: true)
                } else { result.append(Doubt(range: range, readings: [.init(parts: [], cost: 0), reading], moved: true)) }
            }
            for k in 1...2 {
                if i > 0, let left = row[i - 1] {
                    if old.count > k, plain == String(old.dropFirst(k)), real(left.word + old.prefix(k)) {
                        add(left, word, left.word + old.prefix(k) + " " + new)
                    }
                    if left.word.count > k, plain == left.word.suffix(k) + old, real(String(left.word.dropLast(k))) {
                        add(left, word, left.word.dropLast(k) + " " + new)
                    }
                }
                if i + 1 < row.count, let right = row[i + 1] {
                    if old.count > k, plain == String(old.dropLast(k)), real(old.suffix(k) + right.word) {
                        add(word, right, new + " " + old.suffix(k) + right.word)
                    }
                    if right.word.count > k, plain == old + right.word.prefix(k), real(String(right.word.dropFirst(k))) {
                        add(word, right, new + " " + right.word.dropFirst(k))
                    }
                }
            }
        }
        return result.sorted { $0.range.location < $1.range.location }
    }

    @MainActor static func doubts(in text: String, before: String, language: Language, unaccented: Set<String>, known: (String) -> Bool,
                                  mayChange: (String) -> Bool, refused: Set<String>) -> [Doubt] {
        let row = chunks(text)
        // Names and terms used earlier in the paragraph.
        let terms = Set(before.split { !$0.isLetter }.map(String.init).filter { $0.count > 4 && !Dictionary.contains(normal($0)) && !Dictionary.contains(normal($0), language) })
        func word(_ i: Int) -> String { row[i]!.word }
        func real(_ w: String) -> Bool {
            let n = normal(w)
            if n.count == 1 { return language.letters.contains(n) }
            return Dictionary.knows(n, language)
        }
        // The word itself, or in Spanish the word with its accent: "podia".
        func full(_ w: String) -> String? {
            if real(w) { return w }
            return w.count > 2 ? Dictionary.accented(w, language).first : nil
        }
        func term(_ typed: String) -> String? {
            let old = normal(typed)
            guard old.count > 4, !terms.contains(where: { normal($0) == old }) else { return nil }
            return terms.sorted().first { distance(old, normal($0)) == 1 && ($0.first!.isUppercase || typed.first!.isLowercase) }
        }
        func broken(_ i: Int) -> Bool { row[i] != nil && !known(word(i)) && (mayChange(word(i)) || term(word(i)) != nil) }
        let single = language.letters.union(["u", "x"]).union(language == .spanish ? ["q", "k", "d"] : language.isOther ? ["q", "k", "d", "x", "t", "c", "n", "m"] : [])
        func stray(_ i: Int) -> Bool { row[i].map { $0.word.count == 1 && !single.contains($0.word.lowercased()) && $0.word.first!.isLetter } ?? false }
        // A space typed one or two keys early or late, or in the middle of a word.
        func pairs(_ i: Int) -> [(String, Float)] {
            guard i + 1 < row.count, let left = row[i], let right = row[i + 1], left.closed, right.open,
                  right.range.location - NSMaxRange(left.range) == 1, mayChange(left.word) || left.word.count == 1, mayChange(right.word) || right.word.count == 1,
                  broken(i) || broken(i + 1) || stray(i) || stray(i + 1) else { return [] }
            let a = left.word, b = right.word
            var found: [(String, Float)] = []
            for k in 1...2 {
                if b.count > k {
                    if let x = full(a + b.prefix(k)), let y = full(String(b.dropFirst(k))) { found.append((x + " " + y, Float(k - 1))) }
                }
                if a.count > k {
                    if let x = full(String(a.dropLast(k))), let y = full(String(a.suffix(k)) + b) { found.append((x + " " + y, Float(k - 1))) }
                }
            }
            if let whole = full(a + b) { found.append((whole, 0.5)) }
            return found.filter { agrees($0.0, language) && !refused.contains(normal(a + " " + b) + ">" + normal($0.0)) }
        }
        var asked: [Int: [(String, Float)]] = [:]
        func singles(_ i: Int) -> [(String, Float)] {
            if let known = asked[i] { return known }
            let found = search(i)
            asked[i] = found
            return found
        }
        func search(_ i: Int) -> [(String, Float)] {
            guard broken(i) else { return [] }
            let typed = word(i), old = normal(typed)
            var found: [(String, Float)] = []
            func add(_ new: String, _ cost: Float) {
                guard !found.contains(where: { $0.0 == new }), !refused.contains(old + ">" + normal(new)) else { return }
                found.append((new, cost))
            }
            if let term = term(typed) { add(term, 0) }
            guard mayChange(typed) else { return found }
            for guess in Dictionary.guesses(typed, language) where !guess.contains("-") {
                let distance = language != .english ? distance(language.bare(old), language.bare(normal(guess))) : distance(old, normal(guess))
                if unaccented.contains(old), old.sorted() != language.bare(normal(guess)).sorted() { continue }
                guard distance <= 2, normal(guess) != old, old.count > 2 || distance < 2 && slip(old, normal(guess)) else { continue }
                add(guess, Float(distance) - (old.sorted() == normal(guess).sorted() ? 0.5 : 0))
            }
            if old.count > 3, !unaccented.contains(old) {
                for k in 1..<old.count {
                    let left = String(typed.prefix(typed.count - (old.count - k))), right = String(typed.suffix(old.count - k))
                    if real(left) || real(right), let x = full(left), let y = full(right) { add(x + " " + y, 0.5) }
                }
            }
            return Array(found.sorted { $0.1 < $1.1 }.prefix(7))
        }
        var result: [Doubt] = [], i = 0
        while i < row.count {
            guard row[i] != nil else { i += 1; continue }
            var end = i, links: [Int: [(String, Float)]] = [:]
            // Gather neighbors that depend on each other.
            while end < row.count, end - i < 4, row[end] != nil {
                let next = pairs(end)
                if !next.isEmpty, end + 1 - i < 4 { links[end] = next; end += 1; continue }
                break
            }
            let some = (i...end).contains { broken($0) }
            guard !links.isEmpty || some else { i += 1; continue }
            var readings: [Doubt.Reading] = []
            func walk(_ at: Int, _ parts: [Doubt.Part], _ cost: Float) {
                guard at <= end else { readings.append(.init(parts: parts, cost: cost)); return }
                walk(at + 1, parts, cost)
                for (text, more) in singles(at) { walk(at + 1, parts + [.init(range: row[at]!.range, text: text)], cost + more) }
                if at < end {
                    for (text, more) in links[at] ?? [] {
                        walk(at + 2, parts + [.init(range: NSUnionRange(row[at]!.range, row[at + 1]!.range), text: text)], cost + more)
                    }
                }
            }
            walk(i, [], 0)
            if readings.count > 1 {
                let best = readings.dropFirst().sorted { $0.cost < $1.cost }.prefix(13)
                result.append(Doubt(range: NSUnionRange(row[i]!.range, row[end]!.range), readings: [readings[0]] + best, moved: !links.isEmpty))
            }
            i = end + 1
        }
        return result
    }
}

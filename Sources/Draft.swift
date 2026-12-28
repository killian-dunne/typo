import Foundation

/// The text of one field with the caret, and how to address it.
///
/// `text` always includes line breaks. Chromium addresses characters without
/// counting the breaks between paragraphs, so `position` converts.
struct Page: Equatable {
    let text: String
    let caret: Int
    let offset: Int             // where `text` begins inside a long document
    let partial: Bool           // only the cursor's own paragraph
    private let addresses: [Int]?

    /// Text and addresses are the same.
    init(text: String, caret: Int, offset: Int = 0, partial: Bool = false) {
        self.init(text: text, caret: caret, offset: offset, partial: partial, addresses: nil)
    }

    /// `content` is what the app addresses, `value` is what the person sees.
    init?(value: String, content: String, address: Int, afterBreak: Bool) {
        let shown = Array(value.utf16), raw = Array(content.utf16)
        var map: [Int] = []
        map.reserveCapacity(shown.count + 1)
        var j = 0
        for unit in shown {
            map.append(j)
            if j < raw.count, raw[j] == unit || (Self.space(raw[j]) && Self.space(unit)) { j += 1 }
            else if unit != 10 && unit != 13 { return nil }
        }
        map.append(j)
        guard j == raw.count, address <= j else { return nil }
        // The end of one paragraph and the start of the next share an address.
        let matches = map.indices.filter { map[$0] == address }
        guard let first = matches.first, let last = matches.last else { return nil }
        text = value
        // On an empty line the cursor sits before the line's own break.
        let empty = afterBreak && first < shown.count && shown[first] == 10
        caret = empty ? first + 1 : afterBreak ? last : first
        offset = 0
        partial = false
        addresses = map
    }

    /// The same text with the cursor somewhere else.
    func at(_ caret: Int) -> Page { Page(text: text, caret: caret, offset: offset, partial: partial, addresses: addresses) }
    private init(text: String, caret: Int, offset: Int, partial: Bool, addresses: [Int]?) {
        self.partial = partial
        self.text = text
        self.caret = caret
        self.offset = offset
        self.addresses = addresses
    }

    private static func space(_ unit: UInt16) -> Bool { unit == 32 || unit == 160 }

    func position(_ index: Int) -> Int { addresses.map { $0[index] } ?? index + offset }
    /// The occurrence of `part` closest to an expected place.
    func find(_ part: String, near start: Int) -> Int? {
        let length = part.utf16.count
        if start >= 0, start + length <= self.length,
           string.substring(with: NSRange(location: start, length: length)) == part { return start }
        var best: Int?, from = 0
        while from + length <= self.length {
            let range = string.range(of: part, range: NSRange(location: from, length: self.length - from))
            guard range.location != NSNotFound else { break }
            if best == nil || abs(range.location - start) < abs(best! - start) { best = range.location }
            from = range.location + 1
        }
        return best
    }
    var string: NSString { text as NSString }
    var length: Int { text.utf16.count }
    var tail: String { string.substring(from: caret) }
}

/// A correction and the words before it. The surrounding text has to match
/// again before the correction is applied, so new typing elsewhere is fine.
struct Fix: Equatable {
    let start: Int
    let typed: String
    let replacement: String
    let context: String

    init(start: Int, typed: String, replacement: String, in text: String) {
        self.start = start
        self.typed = typed
        self.replacement = replacement
        let from = max(0, start - 40)
        let before = (text as NSString).substring(with: NSRange(location: from, length: start - from))
        context = String(before.split(separator: "\n", omittingEmptySubsequences: false).last ?? "")
    }

    var length: Int { typed.utf16.count }
    var pair: String { Self.pair(typed, replacement) }
    static func pair(_ typed: String, _ replacement: String) -> String {
        Sentence.normal(typed) + ">" + Sentence.normal(replacement)
    }

    func locate(in page: Page) -> Int? {
        let text = page.string, lead = context.utf16.count, whole = context + typed
        func fits(_ at: Int) -> Bool {
            guard at >= lead, at + length <= text.length,
                  text.substring(with: NSRange(location: at - lead, length: lead + length)) == whole else { return false }
            // The word must still end where it ended.
            guard at + length < text.length else { return true }
            let next = text.substring(with: NSRange(location: at + length, length: 1))
            return typed == "/" || next.first?.isLetter != true && next != "'" && next != "’"
        }
        if fits(start) { return start }
        var found: Int?, from = 0
        while from < text.length {
            let range = text.range(of: whole, range: NSRange(location: from, length: text.length - from))
            guard range.location != NSNotFound else { break }
            let at = range.location + lead
            if fits(at) {
                if found != nil { return nil }
                found = at
            }
            from = range.location + 1
        }
        return found
    }
}

/// Each field keeps its own short-lived list of verified restorations.
struct UndoPause {
    private struct Entry {
        var start: Int
        let typed: String
        let replacement: String
        let until: ContinuousClock.Instant
    }
    private var entries: [Entry] = []

    mutating func record(_ fix: Fix, now: ContinuousClock.Instant = .now) {
        entries.removeAll { $0.until <= now }
        entries.append(Entry(start: fix.start, typed: fix.typed, replacement: fix.replacement,
                             until: now.advanced(by: .seconds(5))))
    }

    mutating func blocks(_ fix: Fix, now: ContinuousClock.Instant = .now) -> Bool {
        entries.removeAll { $0.until <= now }
        return entries.contains {
            $0.start == fix.start && $0.typed == fix.typed && $0.replacement == fix.replacement
        }
    }

    // Follow edits before the restored word. Replacing the word ends the pause.
    mutating func changed(at start: Int, removed: Int, inserted: Int) {
        entries = entries.compactMap { entry in
            var moved = entry
            if start + removed <= entry.start { moved.start += inserted - removed }
            else if start < entry.start + entry.typed.utf16.count { return nil }
            return moved
        }
    }
}

/// A sentence at its place on the page. `typing` is the word at the cursor.
struct Piece {
    let start: Int
    let text: String
    let before: String // the text above the sentence, for its meaning
    let typing: NSRange?
    let line: String
    let current: Bool // on the cursor's line

    /// Sentences on the caret's line and on `above` earlier lines with text.
    /// `everything` returns all of the page, nearest the caret first.
    static func around(_ page: Page, above: Int, everything: Bool = false, settle: Bool, surface: Surface) -> [Piece] {
        let text = page.string
        var lines: [NSRange] = [], from = 0
        while from <= text.length {
            let rest = NSRange(location: from, length: text.length - from)
            let mark = text.rangeOfCharacter(from: .newlines, range: rest)
            let end = mark.location == NSNotFound ? text.length : mark.location
            lines.append(NSRange(location: from, length: end - from))
            if mark.location == NSNotFound { break }
            from = NSMaxRange(mark)
        }
        guard let current = lines.firstIndex(where: { page.caret >= $0.location && page.caret <= NSMaxRange($0) }) else { return [] }
        var chosen = [current]
        if everything {
            chosen = lines.indices.sorted { abs($0 - current) < abs($1 - current) }
        } else {
            var left = above, i = current - 1
            while left > 0, i >= 0 {
                if lines[i].length > 0 { chosen.append(i); left -= 1 }
                i -= 1
            }
        }
        return chosen.flatMap { index -> [Piece] in
            let range = lines[index], line = text.substring(with: range)
            guard !Code.line(line, on: surface) else { return [] }
            return sentences(line).compactMap { part in
                piece(line, part, at: range.location, caret: index == current ? page.caret : nil, settle: settle) {
                    context(text, before: $0, lines: lines[...index], surface: surface)
                }
            }
        }
    }

    /// Up to 600 letters above a place, from the start of a sentence. Code and
    /// commands say nothing about the meaning.
    private static func context(_ text: NSString, before end: Int, lines: ArraySlice<NSRange>, surface: Surface) -> String {
        let most = 600
        var parts: [String] = [], left = most
        for line in lines.reversed() where left > 0 {
            let stop = min(NSMaxRange(line), end)
            guard stop > line.location else { continue }
            let whole = text.substring(with: NSRange(location: line.location, length: stop - line.location))
            if Code.line(whole, on: surface) { continue }
            if whole.utf16.count <= left { parts.append(whole); left -= whole.utf16.count + 1; continue }
            // Whole sentences only. They stay the same while the person types.
            var kept = ""
            for part in sentences(whole).reversed() {
                guard part.length <= left else { break }
                kept = (whole as NSString).substring(with: part) + kept
                left -= part.length
            }
            parts.append(kept)
            break
        }
        return parts.reversed().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func piece(_ line: String, _ part: NSRange, at base: Int, caret: Int?, settle: Bool,
                              context: (Int) -> String) -> Piece? {
        let string = line as NSString
        var text = string.substring(with: part)
        var typing: NSRange?
        if let caret = caret.map({ $0 - base - part.location }), caret > 0, caret <= part.length {
            let units = text as NSString
            func letter(_ i: Int) -> Bool {
                i >= 0 && i < units.length && !(units.substring(with: units.rangeOfComposedCharacterSequence(at: i)).first?.isWhitespace ?? true)
            }
            if letter(caret - 1) {
                var a = caret - 1, b = caret
                while letter(a - 1) { a -= 1 }
                while letter(b) { b += 1 }
                // An unfinished word misleads the model. Leave the word out
                // until a pause or Return.
                if !settle, b == units.length { text = units.substring(to: a) }
                else { typing = NSRange(location: base + part.location + a, length: b - a) }
            }
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains(where: \.isLetter) else { return nil }
        let lead = (text as NSString).range(of: trimmed).location
        // Keep the final space. It tells the settling rule a word is finished.
        let kept = (text as NSString).substring(from: lead)
        let start = base + part.location + lead
        return Piece(start: start, text: kept, before: context(start), typing: typing, line: line, current: caret != nil)
    }

    /// Chat sentences often start lowercase. Split only between words, never at
    /// a period inside an address, file name or number.
    static func sentences(_ line: String) -> [NSRange] {
        var result: [NSRange] = [], first = 0, position = 0
        var ended = false, space = false, words = 0
        for c in line {
            let width = String(c).utf16.count
            if c.isWhitespace { space = true; position += width; continue }
            if space {
                words += 1
                if ended || (words >= 55) {
                    result.append(NSRange(location: first, length: position - first))
                    first = position
                    words = 0
                }
            }
            if space || !"\"'’”)]}".contains(c) { ended = ".?!…".contains(c) }
            space = false
            position += width
        }
        if position > first { result.append(NSRange(location: first, length: position - first)) }
        return result
    }
}

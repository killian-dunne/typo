import AppKit

enum Surface { case ordinary, editor, terminal }

/// One sentence, ready for Gemma. `known` records which typed words are in the
/// Mac dictionary. The dictionary never picks a correction. A word in the
/// dictionary only needs stronger evidence before it changes.
struct Sentence: Hashable, Sendable {
    let text: String
    let before: String       // the rest of the paragraph, for its meaning
    let known: [String: Bool]
    let keep: Set<String>    // words that never change
    let refused: Set<String> // "typed>replacement" pairs the person undid
    let names: Set<String>   // typed in lowercase
    let language: Language
    let sure: Bool           // about the language
    let unaccented: Set<String> // Spanish words that lack only an accent
    let accents: Set<String>    // the same words with their accents
    let twins: [String: [String]] // real words that are also words with an accent: "que", "qué"
    let ours: Set<String>       // accents the app added: "para mí" before "casa"
    let proper: Set<String>     // names the dictionary has: "Tomasa"
    let places: Set<String>     // names that lack only an accent: "Espana"
    let settle: Bool            // the person paused, so the last words count too
    let careful: Bool           // the person types accents too
    let plainer: String         // the text without the accents from the app
    let orders: Set<String>     // "mirá", which only people who say "vos" use
    let blind: Bool             // no dictionary for this language
    let vos: Float              // how well "querés" fits here, against "quieres"
    let slipped: [Gemma.Edit] // "didn;t", which needs no model
    private(set) var doubts: [Doubt] = []

    @MainActor init(_ text: String, before: String = "", keep: Set<String> = [], refused: Set<String> = [], ours: Set<String> = [], usual: Language? = nil, settle: Bool = true) {
        self.text = text
        self.settle = settle
        self.before = before
        let (language, sure) = Language.of(text, before: before, usual: usual)
        self.language = language
        self.sure = sure
        slipped = language == .english ? Contraction.slips(in: text, refused: refused) : []
        let typed = Set(Self.words(text))
        self.keep = keep.intersection(typed)
        self.ours = ours.intersection(typed)
        careful = language != .english && Self.careful(text, before: before, ours: ours, language)
        plainer = self.ours.isEmpty ? text : Self.plainer(text, ours: self.ours, language)
        self.refused = refused.filter { pair in typed.contains { pair.hasPrefix($0 + ">") } }
        var known: [String: Bool] = [:]
        let words = Self.words(text), other = language.isOther
        // Without a dictionary, every word needs strong evidence to change.
        blind = !language.hasDictionary
        for word in words where known[word] == nil { known[word] = other ? blind || Dictionary.knows(word, language) : Dictionary.contains(word, language) }
        // A stray space can split one word: "some thing", "issue s".
        for (left, right) in zip(words, words.dropFirst()) where known[left + right] == nil {
            known[left + right] = other ? !blind && Dictionary.knows(left + right, language) : Dictionary.contains(left + right, language)
        }
        // Both languages in one sentence: "el deploy", "my abuela que". One
        // Spanish word alone in English can be a typo, such as "posible".
        for (i, word) in words.enumerated() where known[word] == false {
            if other {
                // "das Meeting", "le feedback".
                known[word] = word.count > 2 && Dictionary.english(word) && Dictionary.accented(word, language).isEmpty
            } else if language == .spanish {
                // "reunion" in Spanish lacks an accent, whatever English says.
                known[word] = word.count > 2 && Dictionary.contains(word, .english) &&
                    !Language.accented(word).contains { Dictionary.contains($0, .spanish) }
            }
            else if word.count > 1, Dictionary.contains(word, .spanish) {
                known[word] = [i - 1, i + 1].contains { words.indices.contains($0) && words[$0].count > 1 && words[$0] != word &&
                    Dictionary.contains(words[$0], .spanish) && !Dictionary.contains(words[$0], .english) }
            }
        }
        self.known = known
        names = other ? [] : typed.filter { word in
            word.count > 4 && known[word] == false && Dictionary.contains(word.capitalized, language) &&
                (language == .english || !Language.accented(word).contains { Dictionary.contains($0, language) })
        }
        var unaccented: Set<String> = [], accents: Set<String> = []
        for word in typed where language != .english && known[word] == false {
            let bare = language.bare(word), real = [bare].filter { Dictionary.knows($0, language) } + Dictionary.accented(bare, language)
            accents.formUnion(real)
            if bare == word, real.contains(where: { !Dictionary.voseo($0) }) { unaccented.insert(word) }
        }
        self.unaccented = unaccented
        self.accents = accents
        var twins: [String: [String]] = [:], proper: Set<String> = [], places: Set<String> = []
        if language == .spanish {
            // A broken word can become one of a pair: "quwe" is "que" or "qué".
            for word in typed where known[word] == true && word.count > 1 { twins[word] = Self.twins(word) }
            for word in self.ours.map(Language.bare) where Dictionary.contains(word, .spanish) { twins[word] = Self.twins(word) }
            for word in text.split(whereSeparator: { !$0.isLetter }).map(String.init) where word.first!.isUppercase && known[Self.normal(word)] == false {
                if Dictionary.contains(word, .spanish) || Dictionary.contains(word, .english) { proper.insert(word) }
                else if Language.accented(word).contains(where: { Dictionary.contains($0, .spanish) }) { places.insert(word) }
            }
        }
        if other, !blind {
            for word in typed where known[word] == true && word.count < 12 { twins[word] = Self.twins(word, language) }
            for word in self.ours.map(language.bare) where Dictionary.knows(word, language) { twins[word] = Self.twins(word, language) }
            if !language.nouns {
                for word in text.split(whereSeparator: { !$0.isLetter }).map(String.init) where word.first!.isUppercase && Dictionary.contains(word, language) && !Dictionary.contains(Self.normal(word), language) { proper.insert(word) }
            }
        }
        orders = Set(twins.values.joined().filter { Dictionary.order($0) })
        self.proper = proper
        self.places = places
        vos = language == .spanish ? Self.vos(words, before: before, known: known) : 0
        self.twins = twins
        doubts = blind ? [] : Slip.$language.withValue(language) {
            Self.doubts(in: text, before: before, language: language, unaccented: unaccented, known: { known[Self.normal($0)] ?? true },
                        mayChange: { mayChange($0) }, refused: self.refused)
        }
    }

    @MainActor static func twins(_ word: String) -> [String] {
        Language.accented(word).filter { !Language.dated.contains($0) && Dictionary.contains($0, .spanish) }
    }

    /// The same for every other language: "a" and "à", "schon" and "schön".
    @MainActor static func twins(_ word: String, _ language: Language) -> [String] {
        guard language.isOther else { return twins(word) }
        guard language.code != "vi" else { return [] }
        let found = Dictionary.accented(word, language)
        return found.count <= 3 ? found : []
    }

    /// "queres" lacks an accent in Buenos Aires and an "i" in Madrid. The
    /// words around it show which. Few people drop the "i" by accident.
    @MainActor private static func vos(_ words: [String], before: String, known: [String: Bool]) -> Float {
        let all = words + Self.words(before)
        if all.contains(where: { ["vos", "sos", "che"].contains($0) || $0.count > 3 && $0.last == "s" && !$0.allSatisfy(\.isASCII) && Dictionary.voseo($0) }) { return 3 }
        // "tu tenes", but not "tu casa".
        if zip(words, words.dropFirst()).contains(where: { $0 == "tu" && known[$1] == false }) { return 0 }
        return all.contains { ["tú", "ti", "contigo", "eres", "tienes", "quieres", "puedes", "vosotros"].contains($0) } ? 0 : 1.7
    }

    /// Plain signs that a Spanish word needs its accent. A question starts
    /// with "cómo", and "ayer" goes with "habló".
    func sign(for word: String, at place: NSRange) -> Float {
        guard !language.isOther else { return 0 }
        let string = text as NSString, word = Self.normal(word)
        let before = string.substring(to: place.location), after = string.substring(from: NSMaxRange(place))
        if orders.contains(word) { return vos < 3 ? -4 : 0 }
        if Self.asking.contains(word) {
            // "como siempre", "donde siempre".
            if after.hasPrefix(" siempre"), word != "qué" { return -5 }
            let end = after.trimmingCharacters(in: CharacterSet(charactersIn: " ?!"))
            // "como no contestas, me voy" gives a reason.
            if before.isEmpty, end.contains(","), !text.contains(where: { "?¿!¡".contains($0) }), ["cómo", "cuándo", "quién", "dónde"].contains(word) { return -5 }
            // A question mark may still come.
            if before.isEmpty, text.last == " ", !text.contains(where: { "?¿!¡.".contains($0) }) { return -3 }
            guard after.dropFirst(end.count).contains("?"), !text.contains("¿"), !end.contains(where: { ",?.!".contains($0) }) else { return 0 }
            return before.isEmpty || [",", "y", "pero", "entonces", "che", "oye"].contains(before.split(separator: " ").last.map { $0.hasSuffix(",") ? "," : $0.lowercased() } ?? "") ? 6 : 0
        }
        guard let last = word.last, "óé".contains(last), word.count > 3 else { return 0 }
        func near(_ words: ArraySlice<Substring>) -> Bool {
            words.prefix { !["que", "y", "pero", "si", "porque"].contains($0.lowercased()) }.contains { ["ayer", "anoche", "anteayer", "antier"].contains(Self.words(String($0)).first ?? "") }
        }
        return near(before.split(separator: " ").reversed().prefix(3)[...]) || near(after.split(separator: " ").prefix(4)) ? 6 : 0
    }
    private static let asking: Set<String> = ["qué", "cómo", "cuándo", "dónde", "quién", "quiénes", "cuál", "cuáles", "cuánto", "cuánta", "cuántos", "cuántas", "adónde"]

    /// Whether the person types accents too. The app's own do not count.
    static func careful(_ text: String, before: String, ours: Set<String>, _ language: Language) -> Bool {
        (words(text) + words(before)).contains { word in !ours.contains(word) && (language.isOther ? language.bare(word) != word : word.contains { "áéíóú".contains($0) }) }
    }
    private static func plainer(_ text: String, ours: Set<String>, _ language: Language) -> String {
        var result = "", word = ""
        func end() { result += ours.contains(normal(word)) ? language.bare(word) : word; word = "" }
        for c in text { if c.isLetter { word.append(c) } else { end(); result.append(c) } }
        end()
        return result
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).map { Self.normal(String($0)) }
    }
    static func normal(_ word: String) -> String { word.lowercased().replacingOccurrences(of: "’", with: "'") }

    func isKnown(_ word: String) -> Bool { known[Self.normal(word)] ?? true }
    var hasUnknownWord: Bool { known.contains { !$0.value && !keep.contains($0.key) } }

    /// While typing, a word needs enough of the sentence after it to settle.
    /// A broken word can change as soon as the word is finished. A real word
    /// ("form", "ti") waits for more context. A pause settles everything.
    func isSettled(_ edit: Gemma.Edit) -> Bool {
        let tail = (text as NSString).substring(from: NSMaxRange(edit.range))
        let following = tail.split(whereSeparator: \.isWhitespace).filter { $0.contains(where: \.isLetter) }.count
        let ended = tail.contains(where: { ".?!".contains($0) })
        if ended { return true }
        // The first words can fit both languages. Wait for the third.
        guard sure else { return false }
        if edit.typed == "/" { return following >= 2 }
        if blind { return following >= 2 }
        if slipped.contains(edit) { return true }
        // "dot hat" for "do that": real words need more words after them.
        let parts = edit.typed.split(separator: " ")
        if parts.count > 1, !edit.typed.contains(where: { !$0.isLetter && $0 != " " }), parts.allSatisfy({ isKnown(String($0)) && $0.count > 1 }) { return following >= 2 }
        if parts.count > 1 { return following >= 1 || edit.gain >= 6 }
        // "w'ere" is "we're" or "were". The next words show which.
        guard !isKnown(edit.typed), !Contraction.either(edit.typed) else { return following >= 2 }
        let old = Self.normal(edit.typed), new = Self.normal(edit.replacement)
        // A distant or doubtful guess can still change with the next words.
        if edit.gain < 3 || Self.distance(old, new) > 2 { return following >= 2 }
        // The first or last letter can belong to a neighbor: "outf or".
        let spare = old.dropLast() == new[...] || (old.dropFirst() == new[...] && old.first != new.first)
        return following >= (spare || edit.gain < 4 ? 1 : 0)
    }

    // MARK: Which changes count as a slip of the fingers

    /// Whether a typed word may change at all.
    func mayChange(_ typed: String) -> Bool {
        let word = typed.first == "=" ? String(typed.dropFirst()) : typed
        guard !word.isEmpty, word.count <= 26, word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }) else { return false }
        if keep.contains(Self.normal(word)) { return false }
        let capitals = word.filter(\.isUppercase).count
        // Acronyms, identifiers and initials.
        if capitals > 1 || (capitals == 1 && (word.first?.isUppercase != true || word.count == 1)) { return false }
        // A name typed in lowercase, such as "marina".
        if capitals == 0, names.contains(Self.normal(word)) { return false }
        // A capital inside a sentence usually starts a name.
        if capitals == 1, !isKnown(word), !startsSentence(word), !places.contains(word), !language.nouns { return false }
        if proper.contains(word) { return false }
        // Chat Spanish shortens words to one letter: "q", "k", "x", "d".
        if word.count == 1, language.isOther { return !language.accented(word).allSatisfy { !language.letters.contains($0) } } // "a" and "à"
        return language != .english ? word.count > 1 : word != "a" && word != "i"
    }

    /// Words joined by punctuation: "(maybe", "ideas/feed", "well-known".
    /// Only a broken word changes. File names, commands and handles stay.
    func mayChange(_ word: String, inside whole: String, to replacement: String?, gain: Float) -> Bool {
        guard language != .english || !isKnown(word) else { return false }
        // Brackets, quotes and bold around a word say nothing about it.
        var core = whole.drop { "([\"“‘*¿¡«".contains($0) }
        while let last = core.last, ")]\"”*.,;:!?…»".contains(last) { core.removeLast() }
        if let number = core.range(of: #"^\d+[.)]"#, options: .regularExpression) { core = core[number.upperBound...] }
        if core == word { return true }
        guard !isKnown(word) else { return false }
        if let slash = Self.address(String(core)) {
            // In a typed web address only a plain letter swap is safe.
            guard slash.contains(word), word.count >= 5 else { return false }
            guard let replacement else { return true }
            return gain >= 2 && Self.distance(word, replacement) == 1 && word != replacement && word.sorted() == replacement.sorted()
        }
        let joined = core.replacingOccurrences(of: #"\.{2,}"#, with: "…", options: .regularExpression)
        let parts = joined.split(omittingEmptySubsequences: false, whereSeparator: { "/-–—…,;:!?()\"&+".contains($0) }).map(String.init)
        guard word.count >= 3, parts.contains(word),
              parts.allSatisfy({ $0.isEmpty || $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" } }),
              parts.first?.isEmpty == false, !Self.folders.contains(parts[0].lowercased()),
              joined.filter({ $0 == "/" }).count < 3, !joined.contains("//") else { return false }
        return replacement == nil || gain >= 3
    }
    private static let folders: Set<String> = ["feat","feature","fix","hotfix","bugfix","chore","refactor","release",
        "origin","src","lib","app","apps","bin","docs","test","tests","tmp","usr","var","etc","packages","node","dist","build"]

    /// The part after the site name of an address such as "site.com/page".
    static func address(_ text: String) -> Substring? {
        guard let site = text.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[a-z]{2,}/"#, options: .regularExpression) else { return nil }
        return text[site.upperBound...]
    }
    /// Whether an edit changes a web address.
    func isAddress(_ edit: Gemma.Edit) -> Bool {
        let string = text as NSString
        var a = edit.range.location, b = NSMaxRange(edit.range)
        func blank(_ i: Int) -> Bool { [32, 9, 10, 160].contains(string.character(at: i)) }
        while a > 0, !blank(a - 1) { a -= 1 }
        while b < string.length, !blank(b) { b += 1 }
        return Self.address(string.substring(with: NSRange(location: a, length: b - a))) != nil
    }

    private func startsSentence(_ word: String) -> Bool {
        text.drop(while: { !$0.isLetter }).hasPrefix(word)
    }

    func accepts(_ typed: String, _ replacement: String, gain: Float) -> Bool {
        if typed == "/" { return replacement == "?" && gain >= -7 }
        let old = Self.normal(typed), new = Self.normal(replacement)
        guard old != new, !new.isEmpty, !refused.contains(old + ">" + new),
              new.allSatisfy({ $0.isLetter || $0 == "'" || $0 == " " || $0 == "-" }) else { return false }
        // At the start of a sentence the model may begin with a space.
        guard replacement.first?.isWhitespace != true else { return false }
        // Preserve the typed capitalization.
        guard typed.first(where: \.isLetter)?.isUppercase == replacement.first(where: \.isLetter)?.isUppercase
        else { return false }
        if old.first == "=" { return String(old.dropFirst()) == new }
        // "waht's" must not lose its apostrophe on the way to "what's".
        if old.dropLast().contains("'"), !new.contains("'") { return false }
        if language == .spanish {
            // A name inside a sentence only gets its accent.
            if places.contains(typed), Language.bare(old) != Language.bare(new) { return false }
            return acceptsSpanish(old, new, gain: gain)
        }
        if language.isOther { return acceptsOther(old, new, gain: gain) }
        let parts = old.split(separator: " ").map(String.init)
        let joined = old.filter { $0 != " " }, target = new.filter { $0 != " " }
        let distance = Self.distance(joined, target)
        if parts.count > 1 || new.contains(" ") {
            // A space in the wrong place. At least one typed piece has to be
            // broken, so "every day" and "a way" stay as typed.
            let broken = parts.contains { !isKnown($0) || ($0.count == 1 && $0 != "a" && $0 != "i") }
            guard broken, new.contains("'") == old.contains("'") else { return false }
            if distance == 0 { return new.contains(" ") || known[joined] == true }
            return distance == 1 && target.count > 4 && new.contains(" ")
        }
        let length = max(joined.count, target.count)
        // Finishing an abbreviation is a rewrite: "avg", "notif".
        if target.hasPrefix(joined), target.count - joined.count > 1 { return false }
        // So is putting the vowels back: "abt", "pls", "ppl".
        if distance > 1, joined == target.prefix(1) + target.dropFirst().filter({ !"aeiou".contains($0) }) { return false }
        if !isKnown(old) {
            // "sg" is short for something. "ot" and "si" are slips.
            if min(joined.count, target.count) <= 2 { return distance == 1 && gain >= 3 && Self.slip(joined, target) }
            if joined.sorted() == target.sorted() { return true }
            let limit = length <= 3 ? 1 : length <= 6 ? 2 : length <= 7 || gain < 3 ? 3 : 4
            return distance <= limit && distance * 2 <= length + 1
        }
        if joined.count == 1 { return distance <= 1 }
        if old.hasSuffix("'") { return distance == 1 && new.hasPrefix(old) }
        guard distance == 1, gain >= (Self.slip(joined, target) ? 2 : 6) else { return false }
        // Grammar and apostrophes in real words are the writer's own style.
        if joined.filter({ $0 != "'" }) == target.filter({ $0 != "'" }) { return false }
        let (short, long) = joined.count < target.count ? (joined, target) : (target, joined)
        if long.hasPrefix(short), ["s", "d", "r", "n", "y", "e"].contains(String(long.dropFirst(short.count))) { return false }
        return true
    }

    /// The same rules, with accents, and without English endings.
    private func acceptsSpanish(_ typed: String, _ meant: String, gain: Float) -> Bool {
        let old = Language.bare(typed), new = Language.bare(meant)
        // Only an accent is missing: "tambien", "esta" for "está". An accent
        // the person did type is rarely a slip.
        if old == new {
            if Language.dated.contains(meant) { return false }
            if !isKnown(typed) { return accents.contains(meant) || gain >= 7 }
            return gain >= (old == typed ? 2.5 : 6)
        }
        // "cometio" is "cometió", never "cometí". Swapped letters can still
        // be the better answer: "pios" for "piso".
        let parts = typed.split(separator: " ").map(String.init)
        if parts.contains(where: unaccented.contains), old.sorted() != new.sorted() { return false }
        let joined = old.filter { $0 != " " }, target = new.filter { $0 != " " }
        let distance = Self.distance(joined, target)
        if parts.count > 1 || new.contains(" ") {
            let broken = parts.contains { !isKnown($0) || ($0.count == 1 && !language.letters.contains($0)) }
            guard broken else { return false }
            if distance == 0 { return new.contains(" ") || known[typed.filter { $0 != " " }] == true || parts.count > 1 && !isKnown(typed.filter { $0 != " " }) }
            return distance == 1 && target.count > 4 && new.contains(" ")
        }
        let length = max(joined.count, target.count)
        // Short forms stay: "tmb", "bn", "dnd", "fin". Two words typed as one
        // never lose a word: "quemencionas".
        if target.hasPrefix(joined), target.count - joined.count > 1 { return false }
        if joined.hasPrefix(target) || joined.hasSuffix(target), joined.count - target.count > 1 { return false }
        if distance > 1, joined == target.prefix(1) + target.dropFirst().filter({ !"aeiou".contains($0) }) { return false }
        if !isKnown(typed) {
            if min(joined.count, target.count) <= 2 { return distance == 1 && gain >= 3 && Self.slip(joined, target) }
            if joined.sorted() == target.sorted() { return true }
            let limit = length <= 3 ? 1 : length <= 6 ? 2 : length <= 7 || gain < 3 ? 3 : 4
            return distance <= limit && distance * 2 <= length + 1
        }
        guard distance == 1, gain >= (Self.slip(joined, target) ? 3 : 6) else { return false }
        // The last letter is grammar: "hablo" and "habla", "bonito" and "bonita".
        let (short, long) = joined.count < target.count ? (joined, target) : (target, joined)
        return !(short.count == long.count ? joined.dropLast() == target.dropLast() : long.hasPrefix(short))
    }

    /// The rules for every other language. Word endings carry the grammar in
    /// most of them, so a real word never changes there.
    private func acceptsOther(_ typed: String, _ meant: String, gain: Float) -> Bool {
        let old = language.bare(typed), new = language.bare(meant)
        if old == new {
            // Russians write "е" for "ё".
            if blind { return typed == old && gain >= 3 }
            if !isKnown(typed) { return accents.contains(meant) || gain >= 5 }
            return gain >= (old == typed ? 2.5 : 6)
        }
        if typed.replacingOccurrences(of: "е", with: "ё") == meant.replacingOccurrences(of: "е", with: "ё") { return false }
        // "fuer" and "strasse" are how people type German abroad.
        if language.nouns {
            func wide(_ word: String) -> String {
                [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")].reduce(word) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            }
            if wide(typed) == wide(meant) { return false }
        }
        let parts = typed.split(separator: " ").map(String.init)
        if !blind, parts.contains(where: unaccented.contains), old.sorted() != new.sorted() { return false }
        let joined = old.filter { $0 != " " }, target = new.filter { $0 != " " }
        let distance = Self.distance(joined, target)
        if parts.count > 1 || new.contains(" ") {
            let broken = parts.contains { !isKnown($0) || ($0.count == 1 && !language.letters.contains($0)) }
            guard broken || blind && gain >= 4 else { return false }
            if distance == 0 { return new.contains(" ") || known[typed.filter { $0 != " " }] == true }
            return distance == 1 && target.count > 4 && new.contains(" ")
        }
        let length = max(joined.count, target.count)
        if target.hasPrefix(joined), target.count - joined.count > 1 { return false }
        if joined.hasPrefix(target) || joined.hasSuffix(target), joined.count - target.count > 1 { return false }
        if distance > 1, joined == target.prefix(1) + target.dropFirst().filter({ !"aeiou".contains($0) }) { return false }
        if !isKnown(typed) {
            if min(joined.count, target.count) <= 2 { return distance == 1 && gain >= 3 && Self.slip(joined, target) }
            if joined.sorted() == target.sorted() { return true }
            let limit = length <= 3 ? 1 : length <= 6 || gain < 3 ? 2 : 3
            return distance <= limit && distance * 2 <= length + 1
        }
        let swapped = joined.sorted() == target.sorted()
        if blind {
            // No dictionary knows the word, so the slip has to look like one.
            let extra = joined.count == target.count + 1, near = joined.count == target.count && Self.slip(joined, target)
            return distance == 1 && length > 2 && gain >= (swapped ? 1 : extra || near ? 2.5 : 4) && (swapped || extra || joined.suffix(1) == target.suffix(1))
        }
        guard distance == 1, gain >= (Self.slip(joined, target) ? 3 : 6), length > 2 else { return false }
        return swapped || joined.suffix(2) == target.suffix(2)
    }

    /// A swap, a missing letter, an extra letter or a neighboring key. Real
    /// words that differ in any other way are different words, not slips.
    static func slip(_ a: String, _ b: String) -> Bool {
        guard a.count == b.count else { return true }
        let changed = zip(a, b).filter { $0 != $1 }
        guard changed.count == 1, let (x, y) = changed.first else { return true }
        return Slip.near(x, y)
    }

    /// Edit distance where swapping two neighboring letters counts once.
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty || y.isEmpty { return max(x.count, y.count) }
        var older: [Int] = [], previous = Array(0...y.count)
        for i in 1...x.count {
            var row = [i]
            for j in 1...y.count {
                var cost = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { cost = min(cost, older[j - 2] + 1) }
                row.append(cost)
            }
            older = previous
            previous = row
        }
        return previous[y.count]
    }
}

/// Lines that are code or commands. Single identifiers, paths, addresses and
/// numbers inside a normal sentence are protected word by word instead.
enum Code {
    private static let commands: Set<String> = ["git","sudo","npm","npx","cd","rm","mv","cp","mkdir","ssh","curl",
        "brew","cargo","pnpm","yarn","bun","python","python3","pip","deno","docker","kubectl","gh","zsh","bash","ls",
        "cat","grep","node","wrangler","supabase"]
    private static let prose: Set<String> = ["is","isn't","was","has","had","and","or","for","to","the","in","on","with",
        "seems","doesn't","can","can't","will","should","keeps","says","needs","looks","but","as","at","about","just",
        "es","está","esta","no","ya","se","y","o","para","por","con","en","de","que","me","tiene","funciona","pero","ni","va"]
    private static let declarations: Set<String> = ["func","const","let","var","def","class","import","from","struct",
        "enum","select","insert","update","delete","package","async","public","private","fn","interface","typealias","return"]
    private static let executables: Set<String> = {
        var names: Set<String> = ["alias","export","source","echo","exec","eval","printf","read","set","unset","type",
            "pushd","popd","history","function","return","builtin","command","go","claude","codex","open","env"]
        for directory in ["/bin","/usr/bin","/usr/sbin","/sbin","/opt/homebrew/bin","/usr/local/bin",
                          NSHomeDirectory() + "/.local/bin"] {
            names.formUnion((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? [])
        }
        return names
    }()

    static func line(_ line: String, on surface: Surface) -> Bool {
        let body = line.trimmingCharacters(in: .whitespaces)
        let pieces = body.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = pieces.first else { return true }
        if commands.contains(first), pieces.count < 2 || !prose.contains(pieces[1]) { return true }
        if surface == .ordinary {
            if body.hasPrefix("=") || body.hasPrefix("$ ") || body.hasSuffix(";") || body.hasSuffix("{") || body.hasSuffix("}") { return true }
            if body.range(of: #"^(\w+ )?[\w.\[\]]+ ?=[^=]"#, options: .regularExpression) != nil { return true }
            if declarations.contains(first.lowercased()), body.contains(where: { "=(){};*".contains($0) }) { return true }
            return first.hasPrefix("./") || first.hasPrefix("/") && pieces.count == 1 ||
                ["&&", "::", "();", " => ", "</", "!=", "=="].filter(body.contains).count > 1
        }
        if ["// ", "# ", "/* "].contains(where: body.hasPrefix), surface == .editor { return false }
        if surface == .editor && pieces.count < 2 { return true }
        if body.contains(where: { "\u{0000}\r\n\t`{}$|\\<>=;()[]_".contains($0) }) || body.contains("&&") ||
            body.contains("::") || body.contains(" -") || "/.~@!-".contains(first.first!) ||
            declarations.contains(first.lowercased()) { return true }
        return surface == .terminal && (pieces.count < 3 || executables.contains(first) ||
            body.contains(where: { "/:@#*%".contains($0) }))
    }
}

/// Short forms such as "we're". The Mac dictionary splits words at the
/// apostrophe, so it calls "w'ere" and "your'e" real words.
enum Contraction {
    private static let all: Set<String> = {
        var words = Set("i'm let's y'all ain't o'clock ma'am".split(separator: " ").map(String.init))
        for (ends, starts) in [("'ve 'll 'd", "i you we they"), ("'re", "you we they what who"), ("'s 'll 'd", "he she it that there what who"),
                               ("'s", "here where when why how one someone everyone something everything nobody"),
                               ("n't", "is are was were do does did ca could wo would should have has had must need might"),
                               ("'ve", "could would should might must who")] {
            for start in starts.split(separator: " ") { for end in ends.split(separator: " ") { words.insert(String(start + end)) } }
        }
        return words
    }()
    private static let letters = [String: String](all.map { ($0.filter { $0 != "'" }, $0) }, uniquingKeysWith: { a, _ in a })

    private static let words: Set<String> = ["were", "well", "ill", "id", "hell", "shell", "shed", "wed", "its", "lets", "cant", "wont", "whys", "ones"]

    /// "we're" for "w'ere". Nothing for a word in quotes, such as 'were'.
    static func meant(_ typed: String) -> String? {
        let word = Sentence.normal(typed)
        guard word.contains("'"), !all.contains(word), let meant = letters[word.filter { $0 != "'" }] else { return nil }
        return word.first == "'" || word.last == "'" && words.contains(word.filter { $0 != "'" }) ? nil : meant
    }

    /// Whether the letters alone are a word too: "were", "well".
    static func either(_ typed: String) -> Bool { meant(typed) != nil && words.contains(Sentence.normal(typed).filter { $0 != "'" }) }

    /// The key next to the apostrophe, or Shift held too long: "didn;t", "didn\"t".
    static func slips(in text: String, refused: Set<String>) -> [Gemma.Edit] {
        let string = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: string.length)).compactMap { match in
            let typed = string.substring(with: match.range(at: 1)), start = string.substring(with: match.range(at: 2)), end = string.substring(with: match.range(at: 3))
            let meant = start + (text.contains("’") ? "’" : "'") + end
            guard all.contains(Sentence.normal(meant)), !refused.contains(Sentence.normal(typed) + ">" + Sentence.normal(meant)) else { return nil }
            return .init(range: match.range(at: 1), typed: typed, replacement: meant, gain: 9)
        }
    }
    private static let pattern = try! NSRegularExpression(pattern: #"(?<![^\s(\["“*])(([A-Za-z]+)(?:[;"“”]|['’]{2})([A-Za-z]{1,2}))(?=[.,!?)\]*…]*(?:\s|$))"#)
}

@MainActor enum Dictionary {
    private struct Entry: Hashable { let word: String; let language: Language }
    private static var cache: [Entry: Bool] = [:]
    static func contains(_ word: String, _ language: Language = .english) -> Bool {
        let entry = Entry(word: word, language: language)
        if let known = cache[entry] { return known }
        let known = language.isOther && loose(language) ? listed(word, language)
            : language.dictionaries.contains { NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: $0, wrap: false,
            inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound } && (language != .english || Contraction.meant(word) == nil)
            || language == .spanish && voseo(word)
        if cache.count > 40_000 { cache = [:] }
        cache[entry] = known
        return known
    }
    /// Some Mac dictionaries, such as Finnish and Ukrainian, call every word
    /// right, but suggest real words only. A word is real when it comes back
    /// for the same word with its last letter doubled.
    private static func listed(_ word: String, _ language: Language) -> Bool {
        guard word.count > 2, let last = word.last else { return true }
        let small = word.lowercased()
        return suggested(word + String(last), language).contains { $0.lowercased() == small }
    }
    private static func suggested(_ word: String, _ language: Language) -> [String] {
        language.dictionaries.prefix(1).flatMap {
            NSSpellChecker.shared.guesses(forWordRange: NSRange(location: 0, length: word.utf16.count), in: word, language: $0, inSpellDocumentWithTag: 0) ?? []
        }
    }
    /// Real words one swap, one extra letter or one neighboring key away. The
    /// suggestions of the Mac leave many of these out: "aue" for "que".
    static func slips(_ word: String, _ language: Language) -> [String] {
        let entry = Entry(word: word, language: language)
        if let known = slipped[entry] { return known }
        let letters = Array(word)
        var all: [String] = []
        for i in letters.indices.dropLast() where letters[i] != letters[i + 1] { var next = letters; next.swapAt(i, i + 1); all.append(String(next)) }
        for i in letters.indices where letters.count > 2 && (i == 0 || letters[i] != letters[i - 1]) { var next = letters; next.remove(at: i); all.append(String(next)) }
        if !loose(language), letters.count < 8 {
            let rows = language.traits?.keys ?? []
            for i in letters.indices { for row in rows { for key in row where key != letters[i] && Slip.near(key, letters[i]) { var next = letters; next[i] = key; all.append(String(next)) } } }
        }
        let found = all.filter { $0.count > 1 && contains($0, language) }
        if slipped.count > 2_000 { slipped = [:] }
        slipped[entry] = found
        return found
    }
    private static var slipped: [Entry: [String]] = [:]
    private static var looseness: [Language: Bool] = [:]
    private static func loose(_ language: Language) -> Bool {
        if let known = looseness[language] { return known }
        let nonsense = ["ru": "щждфгъ", "uk": "щждфгъ", "bg": "щждфгъ", "el": "ξψζφχθ", "ar": "قضصثغق", "ars": "قضصثغق", "he": "קרשטגכ",
                        "hi": "क्षठझघ", "ko": "ㅁㄴㅇㄹ", "pa": "ਖਝਠਘ", "te": "ఖఝఠఘ"][language.code] ?? "qxzkwv"
        let loose = language.dictionaries.contains { NSSpellChecker.shared.checkSpelling(of: nonsense, startingAt: 0, language: $0, wrap: false,
            inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound }
        looseness[language] = loose
        return loose
    }
    /// The Mac dictionary lacks the verbs of the River Plate: "tenés", "querés",
    /// "mirá", "ponete". Each one is an infinitive with another ending.
    static func voseo(_ word: String) -> Bool {
        for ending in ["te", "me", "lo", "la", "le", "nos", "los", "las", "les"] where word.count > ending.count + 2 && word.hasSuffix(ending) {
            let stem = word.dropLast(ending.count)
            // "callate" has a common twin, "cállate". Gemma decides there.
            if let last = stem.last, "aei".contains(last), contains(stem + "r", .spanish),
               !Language.accented(word).contains(where: { contains($0, .spanish) }) { return true }
        }
        let stem = word.last == "s" ? word.dropLast() : word[...]
        guard word.count > 3, let last = stem.last, let vowel = ["á": "a", "é": "e", "í": "i"][last] else { return false }
        return contains(stem.dropLast() + vowel + "r", .spanish)
    }
    /// "mirá" and "andá", but not "salí" or "está".
    static func order(_ word: String) -> Bool {
        guard let last = word.last, "áéí".contains(last), voseo(word) else { return false }
        return NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: "es", wrap: false,
            inSpellDocumentWithTag: 0, wordCount: nil).location != NSNotFound
    }
    /// The English dictionary accepts every word of another alphabet.
    static func english(_ word: String) -> Bool { word.allSatisfy(\.isASCII) && contains(word, .english) }

    /// Also true for names typed in lowercase, such as "tuesday".
    static func knows(_ word: String, _ language: Language = .english) -> Bool {
        contains(word, language) || contains(word.capitalized, language)
    }

    /// The real words that `word` can be with accents. Each lookup asks another
    /// program, so two accents count only when one accent gives nothing.
    static func accented(_ word: String, _ language: Language) -> [String] {
        guard language != .english else { return [] }
        let entry = Entry(word: word, language: language)
        if let known = marked[entry] { return known }
        let check: (String) -> Bool = language == .spanish || language.nouns ? { knows($0, language) } : { contains($0, language) }
        var found: [String] = []
        if language.isOther, loose(language) {
            let marks = language.accented(word)
            if !marks.isEmpty { found = suggested(word, language).map { $0.lowercased() }.filter { $0 != word && language.bare($0) == language.bare(word) } }
            var seen: Set<String> = []
            found = found.filter { seen.insert($0).inserted }
        } else { found = language.accented(word).filter(check) }
        if found.isEmpty, language.isOther, !loose(language) { found = language.accented(word, twice: true).filter(check) }
        if marked.count > 10_000 { marked = [:] }
        marked[entry] = found
        return found
    }
    private static var marked: [Entry: [String]] = [:]

    private static var suggestions: [Entry: [String]] = [:]
    static func guesses(_ word: String, _ language: Language = .english) -> [String] {
        let entry = Entry(word: word, language: language)
        if let known = suggestions[entry] { return known }
        var found = suggested(word, language)
        if language == .english, let meant = Contraction.meant(word) {
            found = [word.first?.isUppercase == true ? meant.prefix(1).uppercased() + meant.dropFirst() : meant]
            // "w'ere" can also be "were" with a stray key.
            if Contraction.either(word) { found.append(word.filter { $0 != "'" && $0 != "’" }) }
        }
        if language.isOther, word.count < 16 { found += slips(word.lowercased(), language).filter { !found.contains($0) } }
        // The list often lacks the plain answer: "dimelo" to "dímelo".
        if language != .english { found = accented(word, language) + found }
        // Keep the typed capitalization: "uesday" becomes "tuesday".
        let small = word.first?.isLowercase == true
        let result = found.map { small ? $0.lowercased() : $0 }
        if suggestions.count > 2_000 { suggestions = [:] }
        suggestions[entry] = result
        return result
    }
}

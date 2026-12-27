import AppKit
import NaturalLanguage

/// The language of one sentence. English and Spanish have their own
/// instructions for Gemma and their own idea of what a slip looks like. Every
/// other language shares one set of rules and brings its own `Traits`.
struct Language: Hashable, Sendable {
    let code: String
    static let english = Language(code: "en"), spanish = Language(code: "es")

    /// The place of the instructions in the model. Other languages take turns.
    var place: Int { self == .english ? 0 : self == .spanish ? 1 : 2 }
    var isOther: Bool { place == 2 }
    var traits: Traits? { Traits.of(code) }

    /// `sure` is false for a short text that fits both languages, such as "no".
    @MainActor static func of(_ text: String, before: String = "", usual: Language? = nil) -> (language: Language, sure: Bool) {
        let words = Sentence.words(text)
        if let other = other(text, words, before: before, usual: usual) { likely.insert(other.0.code); return other }
        // "je tenvoie" is no English yet. Wait for the third word.
        if words.count < 3, !likely.isEmpty, words.contains(where: { !Dictionary.contains($0, .english) && !Dictionary.contains($0, .spanish) }) {
            return (usual == .spanish ? .spanish : .english, false)
        }
        let usual = usual?.isOther == true ? nil : usual
        let chance = spanish(text)
        if words.count > 2, chance < 0.2 || chance > 0.8 { return (chance > 0.5 ? .spanish : .english, true) }
        // The text above the sentence, or else the last message, decides.
        let lead = String(before.suffix(200)), above = Sentence.words(lead).count > 2
        let hint: Language = (above ? spanish(lead) > 0.5 : usual == .spanish) ? .spanish : .english
        if hint == .spanish, chance > 0.5 { return (.spanish, true) }
        // "praece" looks a little English. The first words of a new message
        // need clear signs before they change.
        if hint == .english, chance < 0.5 { return (.english, words.count > 2 || chance < (above || usual != nil ? 0.3 : 0.08)) }
        // A clear switch: "hola mi amor" below an English paragraph.
        let only = words.reduce(0) { $0 + (Dictionary.contains($1, .spanish) ? 1 : 0) - (Dictionary.contains($1, .english) ? 1 : 0) }
        if hint == .english { return only > 0 && chance > 0.8 ? (.spanish, true) : (words.count > 2 && chance > 0.5 ? .spanish : .english, false) }
        return only < 0 && chance < 0.2 ? (.english, true) : (words.count > 2 && chance < 0.5 ? .english : .spanish, false)
    }

    /// Other languages of this person: from the Mac's settings, or typed since
    /// the app started.
    @MainActor private static var likely = Set(Locale.preferredLanguages.map { plain($0) }).subtracting(["en", "es"])

    @MainActor private static let recognizer = NLLanguageRecognizer()
    @MainActor private static func spanish(_ text: String) -> Double {
        recognizer.reset()
        recognizer.languageConstraints = [.english, .spanish]
        recognizer.processString(text)
        return recognizer.languageHypotheses(withMaximum: 2)[.spanish] ?? 0
    }

    /// Any language besides English and Spanish. The recognizer alone would
    /// call short or misspelled English Dutch or Danish, so each language also
    /// scores by the words its dictionary has, and English and Spanish start
    /// ahead. On 5,600 English and Spanish messages 3 went to another
    /// language; of 6,000 messages in 21 other languages 2% did.
    @MainActor private static func other(_ text: String, _ words: [String], before: String, usual: Language?) -> (Language, Bool)? {
        guard !words.isEmpty else { return nil }
        let lead = String(before.suffix(200)), usual = usual?.isOther == true ? usual : nil
        // The mail above, or the last message, was in another language.
        let hint = Sentence.words(lead).count > 3 ? other(lead, Sentence.words(lead), before: "", usual: nil)?.0 ?? usual : usual
        let letters = text.filter(\.isLetter), latin = letters.filter { $0.unicodeScalars.first!.value < 0x250 || (0x1E00..<0x1F00).contains($0.unicodeScalars.first!.value) }
        guard words.count > 2 || hint != nil || latin.count * 2 < letters.count else { return nil }
        recognizer.reset()
        recognizer.languageConstraints = []
        recognizer.processString(text)
        var chances = ["en": 0.0, "es": 0.0]
        if let hint { chances[hint.code] = 0 }
        for (key, chance) in recognizer.languageHypotheses(withMaximum: 5) where chance > 0.01 { chances[plain(key.rawValue), default: 0] += chance }
        let long = words.filter { $0.count > 1 }
        // These dictionaries accept every word of another alphabet.
        func has(_ word: String, _ language: Language) -> Bool {
            if language == .english { return Dictionary.english(word) }
            if language == .spanish { return word.unicodeScalars.allSatisfy { $0.value < 0x250 } && Dictionary.contains(word, .spanish) }
            return Dictionary.knows(word, language)
        }
        // "Tom no queria": a missing accent hardly counts against a language.
        func weight(_ word: String, _ language: Language) -> Double {
            has(word, language) ? 1 : word.allSatisfy(\.isASCII) && !Dictionary.accented(word, language).isEmpty ? 0.8 : 0
        }
        let main = long.filter { has($0, .english) || has($0, .spanish) }.count
        let scores = chances.map { code, chance -> (Language, Double) in
            let language = Language(code: code)
            // Without a dictionary, words that nobody knows count.
            let known = !language.hasDictionary ? 0.9 * Double(long.count - main) + 0.8 * Double(main)
                : long.reduce(0) { $0 + weight($1, language) }
            return (language, log(max(chance, 0.003)) + known / 2 + (language == hint ? 5 : language.isOther ? 0 : words.count < 5 ? 6 : 5))
        }.sorted { $0.1 > $1.1 }
        guard scores[0].0.isOther else { return nil }
        return (scores[0].0, scores[0].1 - scores[1].1 > 0.5)
    }

    private static func plain(_ code: String) -> String {
        let short = String(code.prefix { $0 != "-" })
        return ["no": "nb", "nn": "nb"][short] ?? short
    }

    /// The dictionaries of the Mac for this language.
    @MainActor var dictionaries: [String] {
        if self == .english { return ["en_US"] }
        if self == .spanish { return ["es"] }
        if let known = Self.found[code] { return known }
        let all = NSSpellChecker.shared.availableLanguages
        let mine = (traits?.dictionaries ?? [code]).filter { all.contains($0) || all.contains { $0.hasPrefix(code + "_") } }
        Self.found[code] = mine
        return mine
    }
    @MainActor private static var found: [String: [String]] = [:]
    @MainActor var hasDictionary: Bool { !dictionaries.isEmpty }

    /// German writes every noun with a capital, so a capital is no name.
    var nouns: Bool { code == "de" }

    /// Words of one letter.
    var letters: Set<String> {
        if self == .spanish { return ["a", "y", "o", "e", "u"] }
        return self == .english ? ["a", "i"] : Set((traits?.letters ?? "").map { String($0) })
    }

    /// Accents that Spanish dropped in 2010. "solo" is right.
    static let dated: Set<String> = ["sólo", "éste", "ésta", "éstos", "éstas", "ése", "ésa", "ésos", "ésas",
        "aquél", "aquélla", "aquéllos", "aquéllas", "guión", "truhán"]

    /// Letters without accents: "mañana" and "manana" are the same keys.
    static func bare(_ word: String) -> String {
        word.allSatisfy(\.isASCII) ? word : String(word.map { accents[$0] ?? $0 })
    }
    /// The same for this language: "façade" and "facade", "für" and "fur".
    func bare(_ word: String) -> String {
        guard isOther else { return Self.bare(word) }
        guard !word.allSatisfy(\.isASCII), let marks = traits?.marks, !marks.isEmpty else { return word }
        return String(word.map { c in
            let small = Character(c.lowercased())
            if code == "vi" { return c.isASCII ? c : String(c).folding(options: .diacriticInsensitive, locale: nil).first.map { $0 == "đ" ? "d" : $0 == "Đ" ? "D" : $0 } ?? c }
            guard let plain = marks.first(where: { $0.value.contains(small) })?.key else { return c }
            return c.isUppercase ? Character(plain.uppercased()) : plain
        })
    }

    /// Every way to add one accent. With `twice`, every way to add two: "eleve" is "élève".
    func accented(_ word: String, twice: Bool = false) -> [String] {
        guard isOther else { return self == .spanish ? Self.accented(word) : [] }
        guard let marks = traits?.marks, !marks.isEmpty, word.count < 20 else { return [] }
        let letters = Array(word)
        var found: [[Character]] = []
        for i in letters.indices { for mark in marks[letters[i]] ?? "" {
            var one = letters; one[i] = mark
            guard twice else { found.append(one); continue }
            for j in letters.indices where j > i { for other in marks[letters[j]] ?? "" { var two = one; two[j] = other; found.append(two) } }
        } }
        return found.count <= 160 ? found.map { String($0) } : []
    }
    private static let accents: [Character: Character] = ["á": "a", "é": "e", "í": "i", "ó": "o", "ú": "u", "ü": "u", "ñ": "n",
        "Á": "A", "É": "E", "Í": "I", "Ó": "O", "Ú": "U", "Ü": "U", "Ñ": "N"]

    /// Every way to add one accent, a tilde or both: "manana", "dimelo".
    static func accented(_ word: String) -> [String] {
        let marks: [Character: Character] = ["a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú"]
        let letters = Array(word)
        guard letters.allSatisfy(\.isASCII) else { return [] }
        var stems = [letters]
        for i in letters.indices where letters[i] == "n" { var other = letters; other[i] = "ñ"; stems.append(other) }
        return stems.flatMap { stem in
            [stem] + stem.indices.compactMap { i in marks[stem[i]].map { var other = stem; other[i] = $0; return other } }
        }.dropFirst().map { String($0) }
    }
}

import AppKit

/// Counts right answers on Tests/samples.tsv, next to the Mac's autocorrect.
@main
struct SampleTests {
    @MainActor static func main() async throws {
        let _ = NSApplication.shared
        let rows = try String(contentsOfFile: "Tests/samples.tsv", encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
        try await Gemma.shared.load()
        func app(_ text: String) async throws -> String {
            let result = NSMutableString(string: text)
            for edit in try await Gemma.shared.correct(Sentence(text)).reversed() { result.replaceCharacters(in: edit.range, with: edit.replacement) }
            return result as String
        }
        /// macOS's own correction for each word it calls misspelled.
        func mac(_ text: String) async throws -> String {
            let checker = NSSpellChecker.shared, result = NSMutableString(string: text)
            var found: [(NSRange, String)] = [], at = 0
            while at < result.length {
                let word = checker.checkSpelling(of: text, startingAt: at, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
                guard word.length > 0 else { break }
                at = NSMaxRange(word)
                if let better = checker.correction(forWordRange: word, in: text, language: "en", inSpellDocumentWithTag: 0) { found.append((word, better)) }
            }
            for (range, word) in found.reversed() { result.replaceCharacters(in: range, with: word) }
            return result as String
        }
        for (name, fix) in [("This app", app), ("The Mac's own correction", mac)] as [(String, (String) async throws -> String)] {
            var right = 0, changed = 0, time: [Double] = []
            for row in rows {
                let start = ContinuousClock.now, got = try await fix(row[0])
                time.append(start.duration(to: .now) / .milliseconds(1))
                if got == row[1] { right += 1 } else if CommandLine.arguments.contains("-v") { print("  \(row[0])\n    \(got)") }
                let clean = try await fix(row[1])
                if clean != row[1] { changed += 1; if CommandLine.arguments.contains("-v") { print("  changed: \(row[1])\n    \(clean)") } }
            }
            print("\(name): \(right) of \(rows.count) sentences with typos came out exactly right. \(changed) of \(rows.count) clean sentences changed. Median \(Int(time.sorted()[time.count / 2])) ms.")
        }
    }
}

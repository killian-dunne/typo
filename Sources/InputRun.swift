import Foundation

/// Event contents are discarded immediately. A bounded sequence of Swift's
/// per-process hashes verifies that the field echoed the recent keystrokes.
struct InputRun {
    private struct Stamp: Equatable {
        let fingerprint: Int
        let width: Int
        let space: Bool
        init(_ c: Character) {
            switch c {
            case "’", "‘": fingerprint = Character("'").hashValue
            case "“", "”": fingerprint = Character("\"").hashValue
            case "\u{a0}": fingerprint = Character(" ").hashValue
            default: fingerprint = c.hashValue
            }
            width = c.utf16.count
            space = c.isWhitespace
        }
    }
    private var keys: [Stamp] = []
    private(set) var length = 0
    private(set) var checked = 0
    private var undoThrough = 0
    var pending: Int { length - checked }
    var finished: Bool { keys.last?.space == true }
    var wordBoundary: Bool { pending > 0 && finished }

    // Terminal edits stay inside verified keystrokes, including after undo.
    var reconsiderFrom: Int { undoThrough }

    mutating func record(_ text: String, limit: Int = 180) {
        if checked == length, !finished, text.first?.isLetter == true {
            for key in keys.reversed() {
                if key.space { break }
                checked -= key.width
            }
        }
        for c in text {
            let item = Stamp(c)
            keys.append(item)
            length += item.width
        }
        // Keep the start on a word boundary. Reset on a single oversized token.
        while length > limit {
            let count = keys.firstIndex(where: { $0.space }).map { $0 + 1 } ?? keys.count
            let removed = keys.prefix(count).reduce(0) { $0 + $1.width }
            keys.removeFirst(count)
            length -= removed
            checked = max(0, checked - removed)
            undoThrough = max(0, undoThrough - removed)
        }
    }

    mutating func backspace() {
        guard let last = keys.popLast() else { return }
        length -= last.width
        checked = min(checked, length)
        undoThrough = min(undoThrough, length)
        if !last.space {
            var offset = length
            for key in keys.reversed() {
                if key.space { break }
                offset -= key.width
            }
            checked = min(checked, offset)
        }
    }

    mutating func markChecked(through offset: Int? = nil) { checked = offset ?? length }
    mutating func markUndone() { checked = length; undoThrough = length }

    func matches(_ text: String) -> Bool { keys == text.map(Stamp.init) }

    /// After a correction the terminal shows different text.
    mutating func reset(to text: String) {
        self = InputRun()
        record(text, limit: Int.max)
    }
}

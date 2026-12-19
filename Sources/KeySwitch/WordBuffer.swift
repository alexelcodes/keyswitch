/// One keystroke: the physical key and its case.
/// The key code doesn't depend on the layout: `g` and `п` share the same code (5).
struct Key: Sendable, Equatable {
    let code: UInt16
    var shift = false
    var capsLock = false

    static let space = Key(code: KeyCode.space)
}

enum KeyCode {
    static let space: UInt16 = 49
    static let delete: UInt16 = 51
    static let leftOption: UInt16 = 58
}

/// The last typed word (and the spaces right after it) as key codes.
/// Lives only in memory and is reset whenever the user leaves the word.
struct WordBuffer: Sendable {
    private(set) var word: [Key] = []
    private(set) var trailingSpaces = 0

    /// Everything that can be retyped: the word and the spaces after it.
    var keys: [Key] { word + Array(repeating: .space, count: trailingSpaces) }
    var isEmpty: Bool { word.isEmpty }

    /// A word character was typed (letter, digit, symbol).
    mutating func type(_ key: Key) {
        if trailingSpaces > 0 { reset() } // a new word started after a space
        word.append(key)
    }

    /// A space was typed.
    mutating func space() {
        guard !word.isEmpty else { return }
        trailingSpaces += 1
    }

    /// Delete was pressed.
    mutating func backspace() {
        if trailingSpaces > 0 {
            trailingSpaces -= 1
        } else if !word.isEmpty {
            word.removeLast()
        }
    }

    mutating func reset() {
        word.removeAll()
        trailingSpaces = 0
    }
}

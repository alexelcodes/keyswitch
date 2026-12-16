/// Одно нажатие клавиши: физическая клавиша и регистр.
/// Код клавиши не зависит от раскладки: у `g` и `п` он один и тот же (5).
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

/// Последнее набранное слово (и пробелы сразу после него) в виде кодов клавиш.
/// Живёт только в памяти и сбрасывается при любом «уходе» из слова.
struct WordBuffer: Sendable {
    private(set) var word: [Key] = []
    private(set) var trailingSpaces = 0

    /// Всё, что можно перепечатать: слово и пробелы после него.
    var keys: [Key] { word + Array(repeating: .space, count: trailingSpaces) }
    var isEmpty: Bool { word.isEmpty }

    /// Напечатан символ слова (буква, цифра, знак).
    mutating func type(_ key: Key) {
        if trailingSpaces > 0 { reset() } // после пробела началось новое слово
        word.append(key)
    }

    /// Напечатан пробел.
    mutating func space() {
        guard !word.isEmpty else { return }
        trailingSpaces += 1
    }

    /// Нажат Delete.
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

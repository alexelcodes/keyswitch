/// Язык раскладки.
enum Language: Sendable {
    case english, russian

    /// Код языка для проверки орфографии macOS.
    var code: String { self == .english ? "en" : "ru" }

    init(_ layout: Layout) { self = layout.isRussian ? .russian : .english }
}

/// Словарь: есть ли такое слово и бывают ли слова с таким началом.
@MainActor
protocol Lexicon {
    func isWord(_ word: String, in language: Language) -> Bool
    func hasWords(startingWith prefix: String, in language: Language) -> Bool
}

/// Решает, набрано ли слово не в той раскладке. Только логика, без клавиатуры и экрана,
/// поэтому всё проверяется тестами.
@MainActor
struct LayoutDetector {
    enum Decision: Equatable {
        /// Оставить как есть.
        case keep
        /// Пока непонятно — ждать следующих букв.
        case wait
        /// Слово набрано не в той раскладке — исправить.
        case switchLayout
        /// Короткое слово, неизвестное в обеих раскладках: решит следующее слово.
        case undecidedShort
    }

    struct Verdict: Equatable {
        let decision: Decision
        /// Причина — для режима отладки.
        let reason: String
    }

    /// Во время набора решаем не раньше этой длины.
    static let minMidWordLength = 3

    let lexicon: any Lexicon

    /// Решение во время набора: `typed` — набранное начало слова в текущей раскладке,
    /// `other` — те же клавиши в другой раскладке.
    func midWord(typed: String, in typedLanguage: Language, other: String, in otherLanguage: Language,
                 ignored: Set<String> = []) -> Verdict {
        let typed = typed.lowercased(), other = other.lowercased()
        guard typed.count >= Self.minMidWordLength else { return Verdict(decision: .wait, reason: "мало букв") }
        if typed.hasDigits || other.hasDigits { return Verdict(decision: .keep, reason: "есть цифры") }
        // Отменённое слово (или его начало): «ghb» отменили — «ghbd…» тоже не трогаем.
        if ignored.contains(where: { typed.hasPrefix($0) || $0.hasPrefix(typed) }) {
            return Verdict(decision: .keep, reason: "похоже на слово из исключений")
        }
        if canStart(typed, typedLanguage) {
            return Verdict(decision: .wait, reason: "«\(typed)» бывает началом слова (\(typedLanguage.code))")
        }
        if canStart(other, otherLanguage) {
            return Verdict(decision: .switchLayout, reason: "«\(typed)» не бывает началом слова, «\(other)» бывает (\(otherLanguage.code))")
        }
        return Verdict(decision: .wait, reason: "ни «\(typed)», ни «\(other)» не похожи на начало слова")
    }

    /// Решение в конце слова (после пробела).
    func wordEnd(typed: String, in typedLanguage: Language, other: String, in otherLanguage: Language,
                 ignored: Set<String> = []) -> Verdict {
        let typed = typed.lowercased(), other = other.lowercased()
        if typed.isEmpty { return Verdict(decision: .keep, reason: "пусто") }
        if typed.hasDigits || other.hasDigits { return Verdict(decision: .keep, reason: "есть цифры") }

        // Короткие слова — по спискам: словарь для 1–2 букв ненадёжен.
        if typed.count <= ShortWords.maxLength {
            if ShortWords.contains(typed, typedLanguage) {
                return Verdict(decision: .keep, reason: "«\(typed)» — короткое слово (\(typedLanguage.code))")
            }
            if ShortWords.contains(other, otherLanguage) {
                return Verdict(decision: .switchLayout, reason: "«\(other)» — короткое слово (\(otherLanguage.code))")
            }
            return Verdict(decision: .undecidedShort, reason: "короткое «\(typed)» неизвестно — решит следующее слово")
        }

        if ignored.contains(where: { typed.hasPrefix($0) }) {
            return Verdict(decision: .keep, reason: "в исключениях")
        }
        if isWord(typed, typedLanguage) {
            return Verdict(decision: .keep, reason: "«\(typed)» — слово (\(typedLanguage.code))")
        }
        if isWord(other, otherLanguage) {
            return Verdict(decision: .switchLayout, reason: "«\(typed)» — не слово, «\(other)» — слово (\(otherLanguage.code))")
        }
        return Verdict(decision: .keep, reason: "ни «\(typed)», ни «\(other)» не слова")
    }

    /// Известное слово: короткое из списка или слово из словаря.
    func isKnown(_ text: String, in language: Language) -> Bool {
        let text = text.lowercased()
        return text.count <= ShortWords.maxLength ? ShortWords.contains(text, language) : isWord(text, language)
    }

    /// Подходит ли короткое слово в этом языке (для исправления вместе со следующим словом).
    func isShortWord(_ text: String, in language: Language) -> Bool {
        ShortWords.contains(text.lowercased(), language)
    }

    private func isWord(_ text: String, _ language: Language) -> Bool {
        text.isWordLike && lexicon.isWord(text, in: language)
    }

    private func canStart(_ text: String, _ language: Language) -> Bool {
        text.isWordLike && (lexicon.isWord(text, in: language) || lexicon.hasWords(startingWith: text, in: language))
    }
}

/// Частые короткие слова (1–2 буквы). Ни одно не превращается в слово из другого списка
/// при смене раскладки, поэтому списки не спорят друг с другом.
enum ShortWords {
    static let maxLength = 2

    static let russian: Set<String> = [
        "а", "в", "и", "к", "о", "с", "у", "я",
        "из", "на", "по", "за", "до", "от", "не", "но", "то", "же", "ни", "ну",
        "мы", "вы", "он", "да", "ли", "бы", "во", "ко", "со", "об", "уж", "ой",
        "ах", "ты", "их", "им", "ей", "те", "та", "ок",
    ]

    static let english: Set<String> = [
        "a", "i",
        "in", "on", "to", "of", "is", "it", "at", "be", "we", "he", "my", "go",
        "do", "no", "so", "up", "us", "an", "or", "if", "by", "me", "am", "as",
        "ok", "hi", "oh",
    ]

    static func contains(_ word: String, _ language: Language) -> Bool {
        (language == .russian ? russian : english).contains(word)
    }
}

extension String {
    var hasDigits: Bool { contains { $0.isNumber } }

    /// Похоже на слово: только буквы, апостроф и дефис (без «;», «[», «,» и т. п.).
    var isWordLike: Bool {
        !isEmpty && allSatisfy { $0.isLetter || $0 == "'" || $0 == "-" }
    }
}

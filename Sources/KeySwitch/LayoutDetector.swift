/// Layout language.
enum Language: Sendable {
    case english, russian

    /// Language code for macOS spell checking.
    var code: String { self == .english ? "en" : "ru" }

    init(_ layout: Layout) { self = layout.isRussian ? .russian : .english }
}

/// Dictionary: whether a word exists and whether words start with a given prefix.
@MainActor
protocol Lexicon {
    func isWord(_ word: String, in language: Language) -> Bool
    func hasWords(startingWith prefix: String, in language: Language) -> Bool
}

/// Decides whether a word was typed in the wrong layout. Pure logic, no keyboard or screen,
/// so everything is covered by tests.
@MainActor
struct LayoutDetector {
    enum Decision: Equatable {
        /// Leave as is.
        case keep
        /// Not clear yet — wait for more letters.
        case wait
        /// The word was typed in the wrong layout — fix it.
        case switchLayout
        /// A short word unknown in both layouts: the next word decides.
        case undecidedShort
    }

    struct Verdict: Equatable {
        let decision: Decision
        /// Reason — for debug mode.
        let reason: String
    }

    /// While typing, decide no earlier than this length.
    static let minMidWordLength = 3

    let lexicon: any Lexicon

    /// Decision while typing: `typed` is the typed start of the word in the current layout,
    /// `other` is the same keys in the other layout.
    func midWord(typed: String, in typedLanguage: Language, other: String, in otherLanguage: Language,
                 ignored: Set<String> = []) -> Verdict {
        let typed = typed.lowercased(), other = other.lowercased()
        guard typed.count >= Self.minMidWordLength else { return Verdict(decision: .wait, reason: "too few letters") }
        if typed.hasDigits || other.hasDigits { return Verdict(decision: .keep, reason: "has digits") }
        // An undone word (or its start): "ghb" was undone — "ghbd…" is left alone too.
        if ignored.contains(where: { typed.hasPrefix($0) || $0.hasPrefix(typed) }) {
            return Verdict(decision: .keep, reason: "looks like an ignored word")
        }
        if canStart(typed, typedLanguage) {
            return Verdict(decision: .wait, reason: "\"\(typed)\" can start a word (\(typedLanguage.code))")
        }
        if canStart(other, otherLanguage) {
            return Verdict(decision: .switchLayout, reason: "\"\(typed)\" can't start a word, \"\(other)\" can (\(otherLanguage.code))")
        }
        return Verdict(decision: .wait, reason: "neither \"\(typed)\" nor \"\(other)\" looks like the start of a word")
    }

    /// Decision at the end of a word (after a space).
    func wordEnd(typed: String, in typedLanguage: Language, other: String, in otherLanguage: Language,
                 ignored: Set<String> = []) -> Verdict {
        let typed = typed.lowercased(), other = other.lowercased()
        if typed.isEmpty { return Verdict(decision: .keep, reason: "empty") }
        if typed.hasDigits || other.hasDigits { return Verdict(decision: .keep, reason: "has digits") }

        // Short words — by lists: the dictionary is unreliable for 1–2 letters.
        if typed.count <= ShortWords.maxLength {
            if ShortWords.contains(typed, typedLanguage) {
                return Verdict(decision: .keep, reason: "\"\(typed)\" is a short word (\(typedLanguage.code))")
            }
            if ShortWords.contains(other, otherLanguage) {
                return Verdict(decision: .switchLayout, reason: "\"\(other)\" is a short word (\(otherLanguage.code))")
            }
            return Verdict(decision: .undecidedShort, reason: "short \"\(typed)\" is unknown — the next word decides")
        }

        if ignored.contains(where: { typed.hasPrefix($0) }) {
            return Verdict(decision: .keep, reason: "ignored")
        }
        if isWord(typed, typedLanguage) {
            return Verdict(decision: .keep, reason: "\"\(typed)\" is a word (\(typedLanguage.code))")
        }
        if isWord(other, otherLanguage) {
            return Verdict(decision: .switchLayout, reason: "\"\(typed)\" is not a word, \"\(other)\" is (\(otherLanguage.code))")
        }
        return Verdict(decision: .keep, reason: "neither \"\(typed)\" nor \"\(other)\" is a word")
    }

    /// A known word: a short one from the list or a dictionary word.
    func isKnown(_ text: String, in language: Language) -> Bool {
        let text = text.lowercased()
        return text.count <= ShortWords.maxLength ? ShortWords.contains(text, language) : isWord(text, language)
    }

    /// Whether a short word fits this language (for correcting together with the next word).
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

/// Common short words (1–2 letters). None of them turns into a word from the other list
/// when the layout is switched, so the lists never conflict.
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

    /// Looks like a word: only letters, apostrophe and hyphen (no ";", "[", ",", etc.).
    var isWordLike: Bool {
        !isEmpty && allSatisfy { $0.isLetter || $0 == "'" || $0 == "-" }
    }
}

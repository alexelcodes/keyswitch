import Testing
@testable import KeySwitch

/// Маленький словарь для тестов: результат не зависит от словарей системы.
@MainActor
private struct FakeLexicon: Lexicon {
    let words: [Language: Set<String>] = [
        .russian: ["привет", "при", "руда", "обычно", "доме", "теперь", "муж"],
        .english: ["hello", "help", "git", "kubernetes"],
    ]

    func isWord(_ word: String, in language: Language) -> Bool {
        words[language, default: []].contains(word)
    }

    func hasWords(startingWith prefix: String, in language: Language) -> Bool {
        words[language, default: []].contains { $0.hasPrefix(prefix) }
    }
}

@MainActor
private let detector = LayoutDetector(lexicon: FakeLexicon())

// MARK: - Во время набора

@Test @MainActor func midWordSwitchesWhenOnlyOtherLayoutFits() {
    let verdict = detector.midWord(typed: "ghb", in: .english, other: "при", in: .russian)
    #expect(verdict.decision == .switchLayout)
}

@Test @MainActor func midWordWaitsWhenBothFit() {
    // «руд…» и «hel…» — оба бывают началом слова.
    let verdict = detector.midWord(typed: "руд", in: .russian, other: "hel", in: .english)
    #expect(verdict.decision == .wait)
}

@Test @MainActor func midWordWaitsOnTwoLetters() {
    #expect(detector.midWord(typed: "gh", in: .english, other: "пр", in: .russian).decision == .wait)
}

@Test @MainActor func midWordTreatsPunctuationAsNotAWord() {
    // «обычно» в английской раскладке: «j,s» — со знаком препинания внутри.
    let verdict = detector.midWord(typed: "j,s", in: .english, other: "обы", in: .russian)
    #expect(verdict.decision == .switchLayout)
}

@Test @MainActor func continuationOfUndoneWordIsIgnored() {
    // Отменили исправление на «ghb» — продолжение «ghbd…» тоже не трогаем.
    #expect(detector.midWord(typed: "ghbd", in: .english, other: "прив", in: .russian, ignored: ["ghb"]).decision == .keep)
    #expect(detector.wordEnd(typed: "ghbdtn", in: .english, other: "привет", in: .russian, ignored: ["ghb"]).decision == .keep)
}

@Test @MainActor func midWordRespectsIgnored() {
    let verdict = detector.midWord(typed: "ghb", in: .english, other: "при", in: .russian, ignored: ["ghbxyz"])
    #expect(verdict.decision == .keep)
}

// MARK: - Конец слова

@Test @MainActor func wordEndSwitchesToOtherLanguageWord() {
    let verdict = detector.wordEnd(typed: "руддщ", in: .russian, other: "hello", in: .english)
    #expect(verdict.decision == .switchLayout)
}

@Test @MainActor func wordEndKeepsRealWord() {
    #expect(detector.wordEnd(typed: "hello", in: .english, other: "руддщ", in: .russian).decision == .keep)
}

@Test @MainActor func wordEndKeepsWhenNeitherIsWord() {
    #expect(detector.wordEnd(typed: "asdf", in: .english, other: "фыва", in: .russian).decision == .keep)
}

@Test @MainActor func wordEndKeepsDigits() {
    #expect(detector.wordEnd(typed: "ghbdtn1", in: .english, other: "привет1", in: .russian).decision == .keep)
}

@Test @MainActor func wordEndRespectsIgnored() {
    let verdict = detector.wordEnd(typed: "пше", in: .russian, other: "git", in: .english, ignored: ["пше"])
    #expect(verdict.decision == .keep)
}

@Test @MainActor func capitalLettersDoNotMatter() {
    #expect(detector.wordEnd(typed: "Ghbdtn", in: .english, other: "Привет", in: .russian).decision == .switchLayout)
}

// MARK: - Короткие слова

@Test @MainActor func shortPrepositionIsSwitched() {
    #expect(detector.wordEnd(typed: "d", in: .english, other: "в", in: .russian).decision == .switchLayout)
    #expect(detector.wordEnd(typed: "pb", in: .english, other: "из", in: .russian).decision == .switchLayout)
    #expect(detector.wordEnd(typed: "шт", in: .russian, other: "in", in: .english).decision == .switchLayout)
}

@Test @MainActor func shortWordInCurrentLanguageIsKept() {
    #expect(detector.wordEnd(typed: "a", in: .english, other: "ф", in: .russian).decision == .keep)
    #expect(detector.wordEnd(typed: "в", in: .russian, other: "d", in: .english).decision == .keep)
}

@Test @MainActor func unknownShortWordWaitsForNextWord() {
    #expect(detector.wordEnd(typed: "x", in: .english, other: "ч", in: .russian).decision == .undecidedShort)
}

@Test @MainActor func shortWordListsDoNotOverlapAfterLayoutSwitch() throws {
    // Если бы русское короткое слово, набранное в английской раскладке, тоже было
    // английским коротким словом, программа не смогла бы решить, что имелось в виду.
    let russian = try #require(Keyboard.layouts().first { $0.isRussian })
    let latin = try #require(Keyboard.layouts().first { !$0.isRussian })

    // Таблица «символ → клавиша» для каждой раскладки.
    func keyMap(_ layout: Layout) throws -> [Character: Key] {
        var map: [Character: Key] = [:]
        for code in UInt16(0)..<UInt16(51) {
            let key = Key(code: code)
            if let char = try Keyboard.text(for: [key], in: layout).first, map[char] == nil { map[char] = key }
        }
        return map
    }
    let russianKeys = try keyMap(russian), latinKeys = try keyMap(latin)

    for word in ShortWords.russian {
        let keys = try #require(word.map { russianKeys[$0] } as [Key?]).compactMap { $0 }
        let typedInLatin = try Keyboard.text(for: keys, in: latin)
        #expect(!ShortWords.english.contains(typedInLatin), "«\(word)» в ABC даёт английское «\(typedInLatin)»")
    }
    for word in ShortWords.english {
        let keys = word.compactMap { latinKeys[$0] }
        let typedInRussian = try Keyboard.text(for: keys, in: russian)
        #expect(!ShortWords.russian.contains(typedInRussian), "«\(word)» в русской даёт «\(typedInRussian)»")
    }
}

// MARK: - Знаки в конце слова

@Test @MainActor func knownWordsIncludeShortAndDictionary() {
    #expect(detector.isKnown("муж", in: .russian))      // «ve;» в ABC — это «муж»
    #expect(!detector.isKnown("приветб", in: .russian)) // «ghbdtn,» — запятая, а не «б»
    #expect(detector.isKnown("в", in: .russian))
    #expect(!detector.isKnown("ve;", in: .english))
}

// MARK: - Настоящий словарь macOS

@Test @MainActor func realDictionaryDetectsWrongLayout() {
    let real = LayoutDetector(lexicon: SpellLexicon())
    #expect(real.midWord(typed: "ghb", in: .english, other: "при", in: .russian).decision == .switchLayout)
    #expect(real.wordEnd(typed: "ghbdtn", in: .english, other: "привет", in: .russian).decision == .switchLayout)
    #expect(real.wordEnd(typed: "hello", in: .english, other: "руддщ", in: .russian).decision == .keep)
    #expect(real.wordEnd(typed: "привет", in: .russian, other: "ghbdtn", in: .english).decision == .keep)
}

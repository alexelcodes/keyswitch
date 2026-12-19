import Testing
@testable import KeySwitch

/// Keys of the word ghbdtn / привет (codes from `KeySwitch watch`).
private let privet: [Key] = [5, 4, 11, 2, 17, 45].map { Key(code: $0) }

private func layout(_ russian: Bool) throws -> Layout {
    try #require(Keyboard.layouts().first { $0.isRussian == russian })
}

@Test @MainActor func translatesToRussian() throws {
    #expect(try Keyboard.text(for: privet, in: layout(true)) == "привет")
}

@Test @MainActor func translatesToLatin() throws {
    #expect(try Keyboard.text(for: privet, in: layout(false)) == "ghbdtn")
}

@Test @MainActor func translatesShiftAndPunctuation() throws {
    // Shift+g, h, then ";" and "[" — in the Russian layout that is "Пр" + "жх".
    let keys = [Key(code: 5, shift: true), Key(code: 4), Key(code: 41), Key(code: 33)]
    #expect(try Keyboard.text(for: keys, in: layout(true)) == "Пржх")
}

@Test func bufferKeepsWordAndTrailingSpaces() {
    var buffer = WordBuffer()
    privet.forEach { buffer.type($0) }
    buffer.space()
    #expect(buffer.word == privet)
    #expect(buffer.keys.count == 7)

    // A new letter after a space starts a new word.
    buffer.type(Key(code: 5))
    #expect(buffer.keys == [Key(code: 5)])
}

@Test func bufferBackspace() {
    var buffer = WordBuffer()
    buffer.type(Key(code: 5))
    buffer.type(Key(code: 4))
    buffer.space()
    buffer.backspace() // erases the space
    buffer.backspace() // erases "h"
    #expect(buffer.keys == [Key(code: 5)])
}

@Test func spaceWithoutWordIsIgnored() {
    var buffer = WordBuffer()
    buffer.space()
    #expect(buffer.isEmpty)
    #expect(buffer.keys.isEmpty)
}

@Test func caseChangedByAppIsCarriedOver() {
    // Notes turned "привет" into "Привет": the new word is capitalized too.
    #expect(TextReplacer.matchCase("ghbdtn", screen: "Привет", typed: "привет") == "Ghbdtn")
    #expect(TextReplacer.matchCase("ghbdtn ", screen: "Привет ", typed: "привет ") == "Ghbdtn ")
    #expect(TextReplacer.matchCase("hello", screen: "руддщ", typed: "руддщ") == "hello")
}

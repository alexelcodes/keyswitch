import AppKit

/// Словарь на основе встроенной проверки орфографии macOS (русский и английский).
/// Работает без сети. Ответы кэшируются, чтобы не спрашивать одно и то же на каждом нажатии.
@MainActor
final class SpellLexicon: Lexicon {
    private let checker = NSSpellChecker.shared
    private var cache: [String: Bool] = [:]

    func isWord(_ word: String, in language: Language) -> Bool {
        guard !word.isEmpty else { return false }
        return cached("w|\(language.code)|\(word)") {
            checker.checkSpelling(
                of: word, startingAt: 0, language: language.code, wrap: false,
                inSpellDocumentWithTag: 0, wordCount: nil
            ).location == NSNotFound
        }
    }

    func hasWords(startingWith prefix: String, in language: Language) -> Bool {
        guard !prefix.isEmpty else { return false }
        return cached("p|\(language.code)|\(prefix)") {
            let range = NSRange(location: 0, length: (prefix as NSString).length)
            let completions = checker.completions(
                forPartialWordRange: range, in: prefix, language: language.code, inSpellDocumentWithTag: 0
            )
            return !(completions ?? []).isEmpty
        }
    }

    private func cached(_ key: String, _ compute: () -> Bool) -> Bool {
        if let value = cache[key] { return value }
        if cache.count > 5_000 { cache.removeAll() } // не даём кэшу расти бесконечно
        let value = compute()
        cache[key] = value
        return value
    }
}

import AppKit
import ApplicationServices

/// Замена текста через Accessibility (AX): берёт активное текстовое поле,
/// выделяет последние N символов перед курсором и заменяет их новым текстом.
/// Нажатий клавиш не нужно — работает с полем напрямую.
enum TextReplacer {
    enum Failure: Error, CustomStringConvertible {
        case ax(String, AXError)
        case noCaret
        case textMismatch
        case selectionIgnored
        case notApplied
        case selectionStuck

        var description: String {
            switch self {
            case .ax(let step, let error): "AX: \(step) — ошибка \(error.rawValue) (\(error.name))"
            case .noCaret: "AX: не удалось определить позицию курсора"
            case .textMismatch: "AX: текст перед курсором не совпадает с набранным — ничего не меняю"
            case .selectionIgnored: "AX: приложение не выделило слово — ничего не меняю"
            case .notApplied: "AX: приложение сообщило об успехе, но текст не изменился"
            case .selectionStuck: "AX: не удалось снять выделение — ничего не меняю, чтобы не стереть лишнее"
            }
        }
    }

    /// Отладка (`run --debug`): печатать в Терминал подробности, включая текст перед курсором.
    nonisolated(unsafe) static var debug = false

    private static func log(_ message: @autoclosure () -> String) {
        if debug { print("  [debug] \(message())") }
    }

    /// Доверяет ли macOS программе работу через Accessibility.
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Приложения на веб-технологиях (Electron, Chromium) включают поддержку AX только по просьбе.
    /// Для обычных приложений macOS эти атрибуты ни на что не влияют.
    static func enableAccessibility(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    /// Заменить `count` символов перед курсором на `text`.
    /// `expected` — то, что сейчас должно стоять перед курсором (набранное пользователем).
    static func replaceBeforeCaret(count: Int, expected: String, with newText: String) throws {
        var text = newText
        // Спрашиваем активное поле у приложения на переднем плане:
        // общесистемный запрос часто отвечает «нет значения».
        guard let front = NSWorkspace.shared.frontmostApplication else { throw Failure.noCaret }
        let appName = front.localizedName ?? "?"
        let app = AXUIElementCreateApplication(front.processIdentifier)

        var focused: CFTypeRef?
        var error = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
        if error != .success {
            // Поддержка AX могла быть только что включена — приложению нужно время. Ждём до ~0,3 с.
            enableAccessibility(pid: front.processIdentifier)
            for _ in 0..<6 where error != .success {
                usleep(50_000)
                error = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
            }
        }
        try check(error, "активное поле в «\(appName)»")
        guard let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { throw Failure.noCaret }
        let field = focused as! AXUIElement
        log("приложение «\(appName)», поле: \(attribute(of: field, kAXRoleAttribute) ?? "?"), длина текста: \(attribute(of: field, kAXNumberOfCharactersAttribute) ?? "?")")

        // Где сейчас курсор (диапазон выделения нулевой длины).
        var rangeValue: CFTypeRef?
        try check(AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &rangeValue), "позиция курсора")
        var caret = CFRange()
        guard let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID(),
              AXValueGetValue(rangeValue as! AXValue, .cfRange, &caret),
              caret.location >= count
        else { throw Failure.noCaret }
        log("курсор: позиция \(caret.location), выделено \(caret.length); нужно символов: \(count)")

        // 1. Перед курсором должно стоять именно то, что набрал пользователь. Иначе ничего не трогаем.
        let wordRange = CFRange(location: caret.location - count, length: count)
        let before = string(of: field, in: wordRange)
        log("перед курсором: «\(before ?? "не удалось прочитать")», ожидал: «\(expected)»")
        if let before, before != expected {
            // Приложение могло само поменять регистр (Заметки делают первую букву заглавной).
            // Это то же слово: переносим регистр из поля на новый текст. Другие буквы — не трогаем.
            guard before.lowercased() == expected.lowercased() else { throw Failure.textMismatch }
            text = matchCase(text, screen: before, typed: expected)
            log("регистр в поле изменён приложением — новый текст: «\(text)»")
        }

        // 2. Выделяем слово и ждём, пока приложение действительно его выделит.
        try check(AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, axRange(wordRange)), "выделение слова")
        var selected = waitForSelection(of: field, wordRange)
        if selected != wordRange {
            // Некоторые поля (например, в Заметках) понимают только «список выделенных диапазонов».
            AXUIElementSetAttributeValue(field, "AXSelectedTextRanges" as CFString, [axRange(wordRange)] as CFArray)
            selected = waitForSelection(of: field, wordRange)
            log("через список диапазонов: \(selected.map { "\($0.location)+\($0.length)" } ?? "не удалось прочитать")")
        }
        log("выделение после запроса: \(selected.map { "\($0.location)+\($0.length)" } ?? "не удалось прочитать"), нужно: \(wordRange.location)+\(wordRange.length)")
        guard selected == wordRange else {
            // Вернём курсор на место и не будем ничего вставлять — иначе слово допишется к старому.
            try restoreCaret(field, caret)
            throw Failure.selectionIgnored
        }

        // 3. Заменяем выделенное и проверяем, что в поле действительно новый текст.
        let setError = AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString)
        let newRange = CFRange(location: wordRange.location, length: text.utf16.count)
        let after = setError == .success ? string(of: field, in: newRange) : nil
        log("после замены: «\(after ?? "не удалось прочитать")», нужно: «\(text)»")
        if setError != .success || (after != nil && after != text) {
            // Замена не прошла, а слово всё ещё выделено. Снимаем выделение: иначе запасной путь
            // (Delete) сотрёт выделенное слово первым нажатием, а остальными — текст перед ним.
            try restoreCaret(field, caret)
            if setError != .success { throw Failure.ax("замена текста", setError) }
            throw Failure.notApplied
        }
    }

    /// Перенести на `text` изменения регистра, которые приложение сделало в набранном:
    /// если в поле буква стала заглавной («привет» → «Привет»), делаем заглавной и букву на её месте.
    static func matchCase(_ text: String, screen: String, typed: String) -> String {
        let screen = Array(screen), typed = Array(typed), chars = Array(text)
        guard screen.count == typed.count, chars.count == typed.count else { return text }
        return String(chars.indices.map { i -> String in
            if screen[i].isUppercase, !typed[i].isUppercase { return chars[i].uppercased() }
            if screen[i].isLowercase, typed[i].isUppercase { return chars[i].lowercased() }
            return String(chars[i])
        }.joined())
    }

    /// Вернуть курсор на исходное место без выделения. Если не вышло — ошибка:
    /// с оставшимся выделением запасной путь нажатиями испортил бы текст.
    private static func restoreCaret(_ field: AXUIElement, _ caret: CFRange) throws {
        AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, axRange(caret))
        var selected = waitForSelection(of: field, caret)
        if selected != caret {
            AXUIElementSetAttributeValue(field, "AXSelectedTextRanges" as CFString, [axRange(caret)] as CFArray)
            selected = waitForSelection(of: field, caret)
        }
        log("курсор возвращён: \(selected.map { "\($0.location)+\($0.length)" } ?? "не удалось прочитать"), нужно: \(caret.location)+\(caret.length)")
        guard selected == caret else { throw Failure.selectionStuck }
    }

    // MARK: - Внутреннее

    /// Подождать до ~0,1 с, пока выделение станет нужным.
    private static func waitForSelection(of field: AXUIElement, _ range: CFRange) -> CFRange? {
        var selected = selectedRange(of: field)
        for _ in 0..<5 where selected != range {
            usleep(20_000)
            selected = selectedRange(of: field)
        }
        return selected
    }

    /// Текст длиной `length` перед курсором в активном поле приложения на переднем плане.
    /// nil — если прочитать не удалось.
    static func textBeforeCaret(length: Int) -> String? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let field = focused as! AXUIElement
        guard let caret = selectedRange(of: field), caret.location >= length else { return nil }
        return string(of: field, in: CFRange(location: caret.location - length, length: length))
    }

    private static func attribute(of element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value else { return nil }
        return "\(value)"
    }

    private static func axRange(_ range: CFRange) -> AXValue {
        var range = range
        return AXValueCreate(.cfRange, &range)!
    }

    private static func selectedRange(of field: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        var range = CFRange()
        guard AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &range)
        else { return nil }
        return range
    }

    /// Текст поля в диапазоне (в единицах UTF-16). nil — если приложение не умеет его отдать.
    private static func string(of field: AXUIElement, in range: CFRange) -> String? {
        var result: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(
            field, kAXStringForRangeParameterizedAttribute as CFString, axRange(range), &result
        ) == .success, let string = result as? String {
            return string
        }
        // Запасной путь: всё значение поля и вырезаем нужный кусок.
        guard AXUIElementCopyAttributeValue(field, kAXValueAttribute as CFString, &result) == .success,
              let whole = result as? String
        else { return nil }
        let units = Array(whole.utf16)
        guard range.location >= 0, range.location + range.length <= units.count else { return nil }
        return String(utf16CodeUnits: Array(units[range.location ..< range.location + range.length]), count: range.length)
    }

    private static func check(_ error: AXError, _ step: String) throws {
        guard error == .success else { throw Failure.ax(step, error) }
    }
}

extension TextReplacer.Failure {
    /// После этих ошибок запасной путь нажатиями опасен: Delete сотрёт не то.
    var isUnsafeForKeystrokes: Bool {
        switch self {
        case .textMismatch, .selectionStuck: true
        default: false
        }
    }
}

extension AXError {
    /// Понятное имя частых кодов ошибок AX.
    var name: String {
        switch self {
        case .apiDisabled: "нет доступа"
        case .noValue: "нет значения"
        case .attributeUnsupported: "поле не поддерживает"
        case .cannotComplete: "приложение не ответило"
        case .notImplemented: "не реализовано"
        case .illegalArgument: "неверный аргумент"
        case .failure: "общая ошибка"
        default: "другая"
        }
    }
}

extension CFRange: @retroactive Equatable {
    public static func == (lhs: CFRange, rhs: CFRange) -> Bool {
        lhs.location == rhs.location && lhs.length == rhs.length
    }
}

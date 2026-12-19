import AppKit
import ApplicationServices

/// Text replacement via Accessibility (AX): takes the focused text field,
/// selects the last N characters before the caret and replaces them with new text.
/// No keystrokes needed — works with the field directly.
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
            case .ax(let step, let error): "AX: \(step) — error \(error.rawValue) (\(error.name))"
            case .noCaret: "AX: couldn't find the caret position"
            case .textMismatch: "AX: the text before the caret doesn't match what was typed — changing nothing"
            case .selectionIgnored: "AX: the app didn't select the word — changing nothing"
            case .notApplied: "AX: the app reported success, but the text didn't change"
            case .selectionStuck: "AX: couldn't clear the selection — changing nothing so as not to erase too much"
            }
        }
    }

    /// Debugging (`run --debug`): print details to Terminal, including the text before the caret.
    nonisolated(unsafe) static var debug = false

    private static func log(_ message: @autoclosure () -> String) {
        if debug { print("  [debug] \(message())") }
    }

    /// Whether macOS trusts the app to use Accessibility.
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Web-based apps (Electron, Chromium) enable AX support only when asked.
    /// For regular macOS apps these attributes have no effect.
    static func enableAccessibility(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    /// Replace `count` characters before the caret with `text`.
    /// `expected` is what should be before the caret right now (what the user typed).
    static func replaceBeforeCaret(count: Int, expected: String, with newText: String) throws {
        var text = newText
        // Ask the frontmost app for its focused field:
        // the system-wide query often answers "no value".
        guard let front = NSWorkspace.shared.frontmostApplication else { throw Failure.noCaret }
        let appName = front.localizedName ?? "?"
        let app = AXUIElementCreateApplication(front.processIdentifier)

        var focused: CFTypeRef?
        var error = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
        if error != .success {
            // AX support may have just been enabled — the app needs time. Wait up to ~0.3 s.
            enableAccessibility(pid: front.processIdentifier)
            for _ in 0..<6 where error != .success {
                usleep(50_000)
                error = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
            }
        }
        try check(error, "focused field in \"\(appName)\"")
        guard let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { throw Failure.noCaret }
        let field = focused as! AXUIElement
        log("app \"\(appName)\", field: \(attribute(of: field, kAXRoleAttribute) ?? "?"), text length: \(attribute(of: field, kAXNumberOfCharactersAttribute) ?? "?")")

        // Where the caret is now (a zero-length selection range).
        var rangeValue: CFTypeRef?
        try check(AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &rangeValue), "caret position")
        var caret = CFRange()
        guard let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID(),
              AXValueGetValue(rangeValue as! AXValue, .cfRange, &caret),
              caret.location >= count
        else { throw Failure.noCaret }
        log("caret: position \(caret.location), selected \(caret.length); characters needed: \(count)")

        // 1. The text before the caret must be exactly what the user typed. Otherwise touch nothing.
        let wordRange = CFRange(location: caret.location - count, length: count)
        let before = string(of: field, in: wordRange)
        log("before caret: \"\(before ?? "couldn't read")\", expected: \"\(expected)\"")
        if let before, before != expected {
            // The app may have changed the case itself (Notes capitalizes the first letter).
            // It's the same word: carry the field's case over to the new text. Other letters are left alone.
            guard before.lowercased() == expected.lowercased() else { throw Failure.textMismatch }
            text = matchCase(text, screen: before, typed: expected)
            log("case changed by the app — new text: \"\(text)\"")
        }

        // 2. Select the word and wait until the app actually selects it.
        try check(AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, axRange(wordRange)), "selecting the word")
        var selected = waitForSelection(of: field, wordRange)
        if selected != wordRange {
            // Some fields (e.g. in Notes) only understand the "list of selected ranges".
            AXUIElementSetAttributeValue(field, "AXSelectedTextRanges" as CFString, [axRange(wordRange)] as CFArray)
            selected = waitForSelection(of: field, wordRange)
            log("via the range list: \(selected.map { "\($0.location)+\($0.length)" } ?? "couldn't read")")
        }
        log("selection after the request: \(selected.map { "\($0.location)+\($0.length)" } ?? "couldn't read"), needed: \(wordRange.location)+\(wordRange.length)")
        guard selected == wordRange else {
            // Put the caret back and insert nothing — otherwise the word would be appended to the old one.
            try restoreCaret(field, caret)
            throw Failure.selectionIgnored
        }

        // 3. Replace the selection and check that the field really has the new text.
        let setError = AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString)
        let newRange = CFRange(location: wordRange.location, length: text.utf16.count)
        let after = setError == .success ? string(of: field, in: newRange) : nil
        log("after replacement: \"\(after ?? "couldn't read")\", needed: \"\(text)\"")
        if setError != .success || (after != nil && after != text) {
            // The replacement failed and the word is still selected. Clear the selection: otherwise the fallback
            // (Delete) would erase the selected word with the first keystroke and the text before it with the rest.
            try restoreCaret(field, caret)
            if setError != .success { throw Failure.ax("replacing text", setError) }
            throw Failure.notApplied
        }
    }

    /// Carry over to `text` the case changes the app made to what was typed:
    /// if a letter in the field became uppercase ("привет" → "Привет"), uppercase the letter in its place.
    static func matchCase(_ text: String, screen: String, typed: String) -> String {
        let screen = Array(screen), typed = Array(typed), chars = Array(text)
        guard screen.count == typed.count, chars.count == typed.count else { return text }
        return String(chars.indices.map { i -> String in
            if screen[i].isUppercase, !typed[i].isUppercase { return chars[i].uppercased() }
            if screen[i].isLowercase, typed[i].isUppercase { return chars[i].lowercased() }
            return String(chars[i])
        }.joined())
    }

    /// Put the caret back in its original place with no selection. If that fails — an error:
    /// with a selection left, the keystroke fallback would ruin the text.
    private static func restoreCaret(_ field: AXUIElement, _ caret: CFRange) throws {
        AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, axRange(caret))
        var selected = waitForSelection(of: field, caret)
        if selected != caret {
            AXUIElementSetAttributeValue(field, "AXSelectedTextRanges" as CFString, [axRange(caret)] as CFArray)
            selected = waitForSelection(of: field, caret)
        }
        log("caret restored: \(selected.map { "\($0.location)+\($0.length)" } ?? "couldn't read"), needed: \(caret.location)+\(caret.length)")
        guard selected == caret else { throw Failure.selectionStuck }
    }

    // MARK: - Internals

    /// Wait up to ~0.1 s for the selection to become the one we need.
    private static func waitForSelection(of field: AXUIElement, _ range: CFRange) -> CFRange? {
        var selected = selectedRange(of: field)
        for _ in 0..<5 where selected != range {
            usleep(20_000)
            selected = selectedRange(of: field)
        }
        return selected
    }

    /// Text of length `length` before the caret in the frontmost app's focused field.
    /// nil if it couldn't be read.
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

    /// Field text in a range (in UTF-16 units). nil if the app can't provide it.
    private static func string(of field: AXUIElement, in range: CFRange) -> String? {
        var result: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(
            field, kAXStringForRangeParameterizedAttribute as CFString, axRange(range), &result
        ) == .success, let string = result as? String {
            return string
        }
        // Fallback: take the whole field value and cut out the needed piece.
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
    /// After these errors the keystroke fallback is dangerous: Delete would erase the wrong text.
    var isUnsafeForKeystrokes: Bool {
        switch self {
        case .textMismatch, .selectionStuck: true
        default: false
        }
    }
}

extension AXError {
    /// Readable names of common AX error codes.
    var name: String {
        switch self {
        case .apiDisabled: "no access"
        case .noValue: "no value"
        case .attributeUnsupported: "not supported by the field"
        case .cannotComplete: "the app didn't respond"
        case .notImplemented: "not implemented"
        case .illegalArgument: "illegal argument"
        case .failure: "general failure"
        default: "other"
        }
    }
}

extension CFRange: @retroactive Equatable {
    public static func == (lhs: CFRange, rhs: CFRange) -> Bool {
        lhs.location == rhs.location && lhs.length == rhs.length
    }
}

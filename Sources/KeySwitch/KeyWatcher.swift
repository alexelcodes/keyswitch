import CoreGraphics

/// Debug mode: prints every keystroke to Terminal. Saves nothing.
enum KeyWatcher {
    @MainActor
    static func run() throws -> Never {
        try EventTap.requirePermissions(post: false)
        print("Watching keystrokes. Type in any app. Stop: Ctrl+C.")
        try EventTap.run(types: [.keyDown, .flagsChanged]) { type, event in
            print(describe(type, event))
        }
    }

    private static func describe(_ type: CGEventType, _ event: CGEvent) -> String {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let mods = modifierSymbols(event.flags)

        if type == .flagsChanged {
            let name = KeyNames.modifiers[code] ?? "modifier"
            return "modifier code \(pad(code))  \(name)  → held: \(mods.isEmpty ? "nothing" : mods)"
        }

        let text = event.typedText
        let key = KeyNames.special[code] ?? (text.isPrintable ? "\"\(text)\"" : "no character")
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        return "key      code \(pad(code))  \(key)\(mods.isEmpty ? "" : "  with \(mods)")\(isRepeat ? "  (repeat)" : "")"
    }

    private static func modifierSymbols(_ flags: CGEventFlags) -> String {
        var result = ""
        if flags.contains(.maskControl) { result += "⌃" }
        if flags.contains(.maskAlternate) { result += "⌥" }
        if flags.contains(.maskShift) { result += "⇧" }
        if flags.contains(.maskCommand) { result += "⌘" }
        if flags.contains(.maskAlphaShift) { result += "⇪" }
        return result
    }

    private static func pad(_ code: Int64) -> String {
        let text = String(code)
        return String(repeating: " ", count: max(0, 3 - text.count)) + text
    }
}

/// Names of keys that have no printable character.
enum KeyNames {
    static let special: [Int64: String] = [
        36: "Return ⏎", 48: "Tab ⇥", 49: "Space ␣", 51: "Delete ⌫", 53: "Esc ⎋",
        117: "Fn-Delete ⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
        179: "🌐 Globe",
    ]

    static let modifiers: [Int64: String] = [
        56: "Left Shift", 60: "Right Shift",
        55: "Left ⌘", 54: "Right ⌘",
        58: "Left ⌥", 61: "Right ⌥",
        59: "Left ⌃", 62: "Right ⌃",
        57: "Caps Lock", 63: "Fn",
    ]
}

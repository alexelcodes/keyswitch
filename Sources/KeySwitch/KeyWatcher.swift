import CoreGraphics

/// Отладочный режим: печатает в Терминал каждое нажатие. Ничего не сохраняет.
enum KeyWatcher {
    @MainActor
    static func run() throws -> Never {
        try EventTap.requirePermissions(post: false)
        print("Слежу за нажатиями. Печатайте в любом приложении. Остановить: Ctrl+C.")
        try EventTap.run(types: [.keyDown, .flagsChanged]) { type, event in
            print(describe(type, event))
        }
    }

    private static func describe(_ type: CGEventType, _ event: CGEvent) -> String {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let mods = modifierSymbols(event.flags)

        if type == .flagsChanged {
            let name = KeyNames.modifiers[code] ?? "модификатор"
            return "модиф.   код \(pad(code))  \(name)  → зажаты: \(mods.isEmpty ? "ничего" : mods)"
        }

        let text = event.typedText
        let key = KeyNames.special[code] ?? (text.isPrintable ? "«\(text)»" : "без символа")
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        return "клавиша  код \(pad(code))  \(key)\(mods.isEmpty ? "" : "  с \(mods)")\(isRepeat ? "  (повтор)" : "")"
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

/// Названия клавиш, у которых нет печатного символа.
enum KeyNames {
    static let special: [Int64: String] = [
        36: "Return ⏎", 48: "Tab ⇥", 49: "Пробел ␣", 51: "Delete ⌫", 53: "Esc ⎋",
        117: "Fn-Delete ⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
        179: "🌐 Globe",
    ]

    static let modifiers: [Int64: String] = [
        56: "левый Shift", 60: "правый Shift",
        55: "левый ⌘", 54: "правый ⌘",
        58: "левый ⌥", 61: "правый ⌥",
        59: "левый ⌃", 62: "правый ⌃",
        57: "Caps Lock", 63: "Fn",
    ]
}

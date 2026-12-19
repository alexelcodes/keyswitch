import Carbon

/// A keyboard layout in a convenient form.
struct Layout: Sendable, Equatable {
    /// System identifier, e.g. "com.apple.keylayout.ABC".
    let id: String
    /// Name as in the input menu, e.g. "ABC" or "Russian".
    let name: String
    /// Layout languages, e.g. ["ru"].
    let languages: [String]

    var isRussian: Bool { languages.contains("ru") }
}

enum KeyboardError: Error, CustomStringConvertible {
    case layoutNotFound(String)
    case selectFailed(String, OSStatus)

    var description: String {
        switch self {
        case .layoutNotFound(let what): "Layout not found: \(what)"
        case .selectFailed(let id, let status): "Couldn't switch to \(id) (code \(status))"
        }
    }
}

/// Working with layouts via Text Input Sources (Carbon).
enum Keyboard {
    /// The current keyboard layout.
    static func current() -> Layout {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        return layout(from: source)
    }

    /// All enabled layouts that can be switched to.
    static func layouts() -> [Layout] {
        sources().map(layout(from:))
    }

    /// Switch to the layout with the given ID.
    static func select(id: String) throws {
        guard let source = sources().first(where: { string(of: $0, kTISPropertyInputSourceID) == id }) else {
            throw KeyboardError.layoutNotFound(id)
        }
        let status = TISSelectInputSource(source)
        guard status == noErr else { throw KeyboardError.selectFailed(id, status) }
    }

    /// The layout to switch to: from Russian to Latin and back.
    static func opposite(of layout: Layout) throws -> Layout {
        let all = layouts()
        let target = layout.isRussian
            ? all.first { !$0.isRussian }
            : all.first { $0.isRussian }
        guard let target else {
            throw KeyboardError.layoutNotFound(layout.isRussian ? "Latin" : "Russian")
        }
        return target
    }

    /// Toggle ABC ⇄ Russian. Returns the new layout.
    @discardableResult
    static func toggle() throws -> Layout {
        let target = try opposite(of: current())
        try select(id: target.id)
        return target
    }

    /// The text these keys type in the given layout.
    /// For example, the keys `ghbdtn` in the Russian layout give "привет".
    static func text(for keys: [Key], in layout: Layout) throws -> String {
        guard let source = cachedSource(id: layout.id),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else {
            throw KeyboardError.layoutNotFound(layout.id)
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { throw KeyboardError.layoutNotFound(layout.id) }

        return bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { keyboardLayout in
            var result = ""
            for key in keys {
                var modifiers = 0
                if key.shift { modifiers |= shiftKey }
                if key.capsLock { modifiers |= alphaLock }

                var deadKeyState: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    keyboardLayout,
                    key.code,
                    UInt16(kUCKeyActionDown),
                    UInt32((modifiers >> 8) & 0xFF),
                    UInt32(LMGetKbdType()),
                    OptionBits(1 << kUCKeyTranslateNoDeadKeysBit),
                    &deadKeyState,
                    chars.count,
                    &length,
                    &chars
                )
                if status == noErr {
                    result += String(utf16CodeUnits: chars, count: length)
                }
            }
            return result
        }
    }

    // MARK: - Internals

    /// Enabled keyboard layouts that can be selected.
    /// Layouts are looked up once: key translation runs on every keystroke.
    nonisolated(unsafe) private static var sourceCache: [String: TISInputSource] = [:]

    private static func cachedSource(id: String) -> TISInputSource? {
        if let source = sourceCache[id] { return source }
        let source = sources().first { string(of: $0, kTISPropertyInputSourceID) == id }
        sourceCache[id] = source
        return source
    }

    private static func sources() -> [TISInputSource] {
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource as Any,
            kTISPropertyInputSourceIsSelectCapable: true,
        ]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() else {
            return []
        }
        return (list as NSArray).map { $0 as! TISInputSource }
    }

    private static func layout(from source: TISInputSource) -> Layout {
        Layout(
            id: string(of: source, kTISPropertyInputSourceID) ?? "?",
            name: string(of: source, kTISPropertyLocalizedName) ?? "?",
            languages: (property(of: source, kTISPropertyInputSourceLanguages) as? [String]) ?? []
        )
    }

    private static func string(of source: TISInputSource, _ key: CFString) -> String? {
        property(of: source, key) as? String
    }

    private static func property(of source: TISInputSource, _ key: CFString) -> AnyObject? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue()
    }
}

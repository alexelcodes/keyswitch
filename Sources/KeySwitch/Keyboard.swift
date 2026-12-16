import Carbon

/// Раскладка клавиатуры в удобном для нас виде.
struct Layout: Sendable, Equatable {
    /// Системный идентификатор, например "com.apple.keylayout.ABC".
    let id: String
    /// Название, как в меню ввода, например "ABC" или "Русская".
    let name: String
    /// Языки раскладки, например ["ru"].
    let languages: [String]

    var isRussian: Bool { languages.contains("ru") }
}

enum KeyboardError: Error, CustomStringConvertible {
    case layoutNotFound(String)
    case selectFailed(String, OSStatus)

    var description: String {
        switch self {
        case .layoutNotFound(let what): "Раскладка не найдена: \(what)"
        case .selectFailed(let id, let status): "Не удалось включить \(id) (код \(status))"
        }
    }
}

/// Работа с раскладками через Text Input Sources (Carbon).
enum Keyboard {
    /// Текущая раскладка клавиатуры.
    static func current() -> Layout {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        return layout(from: source)
    }

    /// Все включённые раскладки, на которые можно переключиться.
    static func layouts() -> [Layout] {
        sources().map(layout(from:))
    }

    /// Переключиться на раскладку с указанным ID.
    static func select(id: String) throws {
        guard let source = sources().first(where: { string(of: $0, kTISPropertyInputSourceID) == id }) else {
            throw KeyboardError.layoutNotFound(id)
        }
        let status = TISSelectInputSource(source)
        guard status == noErr else { throw KeyboardError.selectFailed(id, status) }
    }

    /// Раскладка, на которую надо переключиться: с русской на латинскую и наоборот.
    static func opposite(of layout: Layout) throws -> Layout {
        let all = layouts()
        let target = layout.isRussian
            ? all.first { !$0.isRussian }
            : all.first { $0.isRussian }
        guard let target else {
            throw KeyboardError.layoutNotFound(layout.isRussian ? "латинская" : "русская")
        }
        return target
    }

    /// Переключить ABC ⇄ Русская. Возвращает новую раскладку.
    @discardableResult
    static func toggle() throws -> Layout {
        let target = try opposite(of: current())
        try select(id: target.id)
        return target
    }

    /// Текст, который напечатают эти клавиши в указанной раскладке.
    /// Например, клавиши `ghbdtn` в русской раскладке дадут «привет».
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

    // MARK: - Внутреннее

    /// Включённые раскладки клавиатуры, которые можно выбрать.
    /// Раскладки ищем один раз: перевод клавиш вызывается на каждом нажатии.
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

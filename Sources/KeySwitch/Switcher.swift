import AppKit
import CoreGraphics

/// Рабочий режим: запоминает текущее слово и по одиночному нажатию левого ⌥
/// перепечатывает его в другой раскладке и переключает раскладку.
/// Повторное нажатие ⌥ возвращает слово обратно. Если слова нет — ⌥ просто
/// переключает раскладку (удобно, чтобы набрать символ из другой раскладки).
@MainActor
final class Switcher {
    /// Сколько можно держать ⌥, чтобы это считалось нажатием, а не удержанием.
    private static let tapLimit: TimeInterval = 0.5

    private var buffer = WordBuffer()
    private var optionDown = false
    private var optionCancelled = false
    private var optionDownAt: TimeInterval = 0

    func run() throws -> Never {
        try EventTap.requirePermissions(post: true)

        // Переключились в другое приложение — слово больше не актуально.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Заранее включаем приложению поддержку AX, чтобы первая замена сработала сразу.
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let pid = app?.processIdentifier { TextReplacer.enableAccessibility(pid: pid) }
            MainActor.assumeIsolated { self?.buffer.reset() }
        }
        // То же для приложения, которое активно в момент запуска.
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            TextReplacer.enableAccessibility(pid: pid)
        }

        print("Доступ AX (управление приложениями): \(TextReplacer.isTrusted ? "есть" : "нет")")
        print("KeySwitch работает. Левый ⌥ — перепечатать слово в другой раскладке. Остановить: Ctrl+C.")
        try EventTap.run(types: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [self] type, event in
            handle(type, event)
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .keyDown: keyDown(event)
        case .flagsChanged: flagsChanged(event)
        default:
            // Щелчок мыши: курсор мог переместиться, слово больше не актуально.
            optionCancelled = true
            buffer.reset()
        }
    }

    private func keyDown(_ event: CGEvent) {
        if optionDown { optionCancelled = true } // ⌥ используется в сочетании

        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
            buffer.reset() // сочетания клавиш: ⌘C, ⌥←, ⌃A и т. п.
            return
        }

        switch code {
        case KeyCode.delete:
            buffer.backspace()
        case KeyCode.space:
            buffer.space()
        default:
            if event.typedText.isPrintable {
                buffer.type(Key(code: code, shift: flags.contains(.maskShift), capsLock: flags.contains(.maskAlphaShift)))
            } else {
                buffer.reset() // Return, Tab, Esc, стрелки и т. п.
            }
        }
    }

    private func flagsChanged(_ event: CGEvent) {
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        guard code == KeyCode.leftOption else {
            if optionDown { optionCancelled = true } // вместе с ⌥ нажат другой модификатор
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if event.flags.contains(.maskAlternate) {
            // Левый ⌥ нажат. Если уже зажаты ⌘, ⌃ или ⇧ — это сочетание, а не наша клавиша.
            optionDown = true
            optionDownAt = now
            optionCancelled = !event.flags.intersection([.maskCommand, .maskControl, .maskShift]).isEmpty
        } else {
            // Левый ⌥ отпущен.
            if optionDown, !optionCancelled, now - optionDownAt < Self.tapLimit {
                // Даём событию отпускания ⌥ дойти до приложения, потом печатаем.
                DispatchQueue.main.async { self.convert() }
            }
            optionDown = false
        }
    }

    private func convert() {
        do {
            let current = Keyboard.current()
            let target = try Keyboard.opposite(of: current)
            guard !buffer.isEmpty else {
                try Keyboard.select(id: target.id)
                print("Раскладка → \(target.name)")
                return
            }
            let keys = buffer.keys
            let typed = try Keyboard.text(for: keys, in: current)
            let text = try Keyboard.text(for: keys, in: target)
            // Сам текст не выводим: никаких логов набранного.
            do {
                try TextReplacer.replaceBeforeCaret(count: keys.count, expected: typed, with: text)
                print("Заменил слово через AX (\(buffer.word.count) симв.) → \(target.name)")
            } catch let failure as TextReplacer.Failure where failure.isUnsafeForKeystrokes {
                // Перед курсором не то слово или осталось выделение — нажатия Delete стёрли бы лишнее.
                print(failure)
                return
            } catch {
                // Запасной путь: нажатия, адресованные приложению на переднем плане.
                print("\(error) — пробую нажатиями в приложение")
                let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
                KeyPoster.backspace(times: keys.count, to: pid)
                KeyPoster.type(text, to: pid)
                usleep(100_000) // даём приложению обработать нажатия
                if let after = TextReplacer.textBeforeCaret(length: text.utf16.count), after != text {
                    print("Нажатия не дошли до приложения — слово не изменено.")
                    return
                }
                print("Перепечатал слово нажатиями (\(buffer.word.count) симв.) → \(target.name)")
            }
            try Keyboard.select(id: target.id)
        } catch {
            print("Ошибка: \(error)")
        }
    }
}

extension CGEvent {
    /// Символ, который напечатает это нажатие в текущей раскладке.
    var typedText: String {
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length, unicodeString: &chars)
        return String(utf16CodeUnits: chars, count: length)
    }
}

extension String {
    /// Есть ли видимый символ (не пустая строка и не управляющий символ вроде Return).
    var isPrintable: Bool {
        !isEmpty && !unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}

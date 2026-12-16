import CoreGraphics
import Foundation

/// Нажимает клавиши от имени программы: стирает и печатает текст.
/// Все свои события помечает, чтобы перехватчик не принял их за ввод пользователя.
enum KeyPoster {
    /// Метка в событиях KeySwitch ("KS").
    static let marker: Int64 = 0x4B53

    static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    /// Нажать Delete нужное число раз.
    /// `pid` — отправить нажатия конкретному приложению (в macOS 27 это разрешается
    /// для приложений из списка «Обход защиты системы и приложений»), nil — всей системе.
    static func backspace(times: Int, to pid: pid_t? = nil) {
        for _ in 0..<times {
            press(code: KeyCode.delete, to: pid)
        }
    }

    /// Напечатать текст посимвольно, независимо от текущей раскладки.
    static func type(_ text: String, to pid: pid_t? = nil) {
        for character in text {
            let units = Array(String(character).utf16)
            press(code: 0, text: units, to: pid)
        }
    }

    private static func press(code: UInt16, text: [UniChar]? = nil, to pid: pid_t? = nil) {
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown) else { continue }
            event.flags = []
            if let text {
                event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text)
            }
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            if let pid {
                event.postToPid(pid)
            } else {
                event.post(tap: .cghidEventTap)
            }
        }
        // Небольшая пауза: некоторые приложения теряют слишком быстрые нажатия.
        usleep(2_000)
    }
}

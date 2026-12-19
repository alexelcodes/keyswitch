import CoreGraphics
import Foundation

/// Presses keys on behalf of the app: erases and types text.
/// Marks all its events so the tap doesn't mistake them for user input.
enum KeyPoster {
    /// Marker in KeySwitch events ("KS").
    static let marker: Int64 = 0x4B53

    static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    /// Press Delete the given number of times.
    /// `pid` — send the keystrokes to a specific app (in macOS 27 this is allowed
    /// for apps listed under System & App Protection Override), nil — to the whole system.
    static func backspace(times: Int, to pid: pid_t? = nil) {
        for _ in 0..<times {
            press(code: KeyCode.delete, to: pid)
        }
    }

    /// Type text character by character, regardless of the current layout.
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
        // A short pause: some apps drop keystrokes that come too fast.
        usleep(2_000)
    }
}

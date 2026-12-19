import CoreGraphics
import Foundation

enum EventTapError: Error, CustomStringConvertible {
    case noListenPermission
    case noPostPermission
    case tapFailed

    var description: String {
        switch self {
        case .noListenPermission:
            """
            No Input Monitoring permission.
            System Settings → Privacy & Security → Input Monitoring:
            turn on the app you run KeySwitch from,
            then fully restart that app and run the command again.
            """
        case .noPostPermission:
            """
            No permission to press keys (needed to erase and type the word).
            System Settings → Privacy & Security →
            System & App Protection Override (before macOS 27 — Accessibility):
            turn on the app you run KeySwitch from,
            then fully quit it (⌘Q), open it again and run the command once more.
            """
        case .tapFailed:
            "Couldn't subscribe to keystrokes."
        }
    }
}

/// Subscription to keyboard and mouse events via a listen-only CGEventTap:
/// events are visible but pass through unchanged. Our own (marked) events are skipped.
enum EventTap {
    nonisolated(unsafe) fileprivate static var tap: CFMachPort?
    nonisolated(unsafe) fileprivate static var handler: (@MainActor (CGEventType, CGEvent) -> Void)?

    /// Check permissions; if missing, show the system prompt and throw an error.
    static func requirePermissions(post: Bool) throws {
        if !CGPreflightListenEventAccess() {
            CGRequestListenEventAccess()
            throw EventTapError.noListenPermission
        }
        if post, !CGPreflightPostEventAccess() {
            // In macOS 27 the permission is granted per app, and the global check
            // may answer "no" even though everything works in the allowed apps.
            // So don't stop: correction works in the apps listed under
            // System & App Protection Override → (the app KeySwitch runs from).
            print("""
            Correction works only in apps allowed in
            System Settings → Privacy & Security → System & App Protection Override
            → (the app KeySwitch runs from) → ⓘ → list of apps.

            """)
        }
    }

    /// Listen to events of the given types. Doesn't return until the program is stopped (Ctrl+C).
    @MainActor
    static func run(types: [CGEventType], handler: @escaping @MainActor (CGEventType, CGEvent) -> Void) throws -> Never {
        try start(types: types, handler: handler)
        CFRunLoopRun()
        exit(0)
    }

    /// Subscribe to events; they are handled while the main loop runs (CFRunLoop or NSApplication).
    @MainActor
    static func start(types: [CGEventType], handler: @escaping @MainActor (CGEventType, CGEvent) -> Void) throws {
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: tapCallback,
            userInfo: nil
        ) else {
            throw EventTapError.tapFailed
        }
        self.tap = tap
        self.handler = handler

        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}

/// System callback. Called on the main thread because the source is added to its run loop.
private func tapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        // The system sometimes disables the tap — turn it back on.
        if let tap = EventTap.tap { CGEvent.tapEnable(tap: tap, enable: true) }
    default:
        if !KeyPoster.isOurs(event) {
            // The event is used synchronously, right here on the main thread — no race.
            nonisolated(unsafe) let event = event
            MainActor.assumeIsolated { EventTap.handler?(type, event) }
        }
    }
    return Unmanaged.passUnretained(event)
}

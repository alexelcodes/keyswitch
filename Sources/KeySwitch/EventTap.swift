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
            Нет разрешения «Мониторинг ввода».
            Системные настройки → Конфиденциальность и безопасность → Мониторинг ввода:
            включите приложение, из которого запускаете программу,
            затем полностью перезапустите это приложение и запустите команду снова.
            """
        case .noPostPermission:
            """
            Нет разрешения нажимать клавиши (нужно, чтобы стирать и печатать слово).
            Системные настройки → Конфиденциальность и безопасность →
            «Обход защиты системы и приложений» (в macOS до 27 — «Универсальный доступ»):
            включите приложение, из которого запускаете программу,
            затем полностью закройте его (⌘Q), откройте снова и запустите команду ещё раз.
            """
        case .tapFailed:
            "Не удалось подписаться на нажатия клавиш."
        }
    }
}

/// Подписка на события клавиатуры и мыши через CGEventTap в режиме «только слушать»:
/// события видны, но идут дальше без изменений. Свои (помеченные) события пропускаются.
enum EventTap {
    nonisolated(unsafe) fileprivate static var tap: CFMachPort?
    nonisolated(unsafe) fileprivate static var handler: (@MainActor (CGEventType, CGEvent) -> Void)?

    /// Проверить разрешения; при отсутствии — показать системный запрос и выбросить ошибку.
    static func requirePermissions(post: Bool) throws {
        if !CGPreflightListenEventAccess() {
            CGRequestListenEventAccess()
            throw EventTapError.noListenPermission
        }
        if post, !CGPreflightPostEventAccess() {
            // В macOS 27 разрешение выдаётся для отдельных приложений, и общая проверка
            // может отвечать «нет», хотя в разрешённых приложениях всё работает.
            // Поэтому не останавливаемся: исправление работает в приложениях из списка
            // «Обход защиты системы и приложений» → (приложение, из которого запущена программа).
            print("""
            Исправление работает только в приложениях, которые разрешены в
            Системные настройки → Конфиденциальность и безопасность → «Обход защиты системы и приложений»
            → (приложение, из которого запущен KeySwitch) → ⓘ → список приложений.

            """)
        }
    }

    /// Слушать события указанных типов. Не возвращается, пока программу не остановят (Ctrl+C).
    @MainActor
    static func run(types: [CGEventType], handler: @escaping @MainActor (CGEventType, CGEvent) -> Void) throws -> Never {
        try start(types: types, handler: handler)
        CFRunLoopRun()
        exit(0)
    }

    /// Подписаться на события; обрабатываются, пока работает главный цикл (CFRunLoop или NSApplication).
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

/// Колбэк системы. Вызывается на главном потоке, потому что источник добавлен в его run loop.
private func tapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        // Система иногда отключает перехватчик — включаем обратно.
        if let tap = EventTap.tap { CGEvent.tapEnable(tap: tap, enable: true) }
    default:
        if !KeyPoster.isOurs(event) {
            // Событие используется синхронно, здесь же, на главном потоке, — гонки нет.
            nonisolated(unsafe) let event = event
            MainActor.assumeIsolated { EventTap.handler?(type, event) }
        }
    }
    return Unmanaged.passUnretained(event)
}

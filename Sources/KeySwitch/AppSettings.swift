import AppKit
import Observation
import ServiceManagement

/// Настройки приложения и состояние разрешений. Окно настроек и меню читают их отсюда.
@MainActor @Observable
final class AppSettings {
    private static let autoCorrectKey = "autoCorrectEnabled"

    /// Вызывается при включении/выключении автоисправления (подключает Switcher).
    @ObservationIgnored var onAutoCorrectChange: ((Bool) -> Void)?

    var autoCorrect: Bool {
        didSet {
            UserDefaults.standard.set(autoCorrect, forKey: Self.autoCorrectKey)
            onAutoCorrectChange?(autoCorrect)
        }
    }

    private(set) var openAtLogin = false
    private(set) var loginNeedsApproval = false
    private(set) var inputMonitoringGranted = false
    private(set) var controlGranted = false

    init() {
        autoCorrect = UserDefaults.standard.object(forKey: Self.autoCorrectKey) as? Bool ?? true
        refresh()
    }

    /// Перечитать состояние: пользователь мог поменять его в Системных настройках.
    func refresh() {
        inputMonitoringGranted = CGPreflightListenEventAccess()
        controlGranted = AXIsProcessTrusted()
        let status = SMAppService.mainApp.status
        openAtLogin = status == .enabled || status == .requiresApproval
        loginNeedsApproval = status == .requiresApproval
    }

    /// Автозапуск при входе в систему (системный список «Объекты входа»).
    func setOpenAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSSound.beep()
        }
        refresh()
    }

    // MARK: - Системные настройки

    func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    func openProtectionSettings() {
        // У нового раздела macOS 27 нет известной прямой ссылки — открываем «Конфиденциальность и безопасность».
        open("x-apple.systempreferences:com.apple.preference.security?Privacy")
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// macOS применяет новые разрешения только после перезапуска приложения.
    func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}

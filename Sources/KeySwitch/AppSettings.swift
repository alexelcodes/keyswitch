import AppKit
import Observation
import ServiceManagement
import UniformTypeIdentifiers

/// Настройки приложения и состояние разрешений. Окно настроек и меню читают их отсюда.
@MainActor @Observable
final class AppSettings {
    private static let autoCorrectKey = "autoCorrectEnabled"
    private static let excludedAppsKey = "excludedApps"

    /// Приложение из списка исключений, для показа в настройках.
    struct ExcludedApp: Identifiable {
        let id: String // bundle ID
        let name: String
        let icon: NSImage
    }

    /// Вызывается при включении/выключении автоисправления (подключает Switcher).
    @ObservationIgnored var onAutoCorrectChange: ((Bool) -> Void)?
    /// Вызывается при изменении списка исключений.
    @ObservationIgnored var onExcludedAppsChange: ((Set<String>) -> Void)?

    /// Bundle ID приложений без автоисправления.
    var excludedApps: [String] {
        didSet {
            UserDefaults.standard.set(excludedApps, forKey: Self.excludedAppsKey)
            onExcludedAppsChange?(Set(excludedApps))
        }
    }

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
        excludedApps = UserDefaults.standard.stringArray(forKey: Self.excludedAppsKey) ?? AppExclusions.defaultExcluded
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

    // MARK: - Исключения

    /// Исключения, которые установлены на этом Mac (остальные из списка по умолчанию не показываем).
    var installedExcludedApps: [ExcludedApp] {
        excludedApps.compactMap { id -> ExcludedApp? in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            let name = FileManager.default.displayName(atPath: url.path)
            return ExcludedApp(
                id: id,
                name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name,
                icon: NSWorkspace.shared.icon(forFile: url.path)
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Выбрать приложение в «Программах» и добавить в исключения.
    func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !excludedApps.contains(id) {
                excludedApps.append(id)
            }
        }
    }

    func removeExcludedApp(_ id: String) {
        excludedApps.removeAll { $0 == id }
    }

    // MARK: - Системные настройки

    func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    func openProtectionSettings() {
        // В macOS 27 под этим именем открывается «Обход защиты системы и приложений».
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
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

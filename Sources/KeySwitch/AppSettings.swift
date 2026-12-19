import AppKit
import Observation
import ServiceManagement
import UniformTypeIdentifiers

/// App settings and permission state. The settings window and the menu read them from here.
@MainActor @Observable
final class AppSettings {
    private static let autoCorrectKey = "autoCorrectEnabled"
    private static let excludedAppsKey = "excludedApps"

    /// An app from the exclusion list, for display in settings.
    struct ExcludedApp: Identifiable {
        let id: String // bundle ID
        let name: String
        let icon: NSImage
    }

    /// Called when auto-correction is turned on/off (wired to Switcher).
    @ObservationIgnored var onAutoCorrectChange: ((Bool) -> Void)?
    /// Called when the exclusion list changes.
    @ObservationIgnored var onExcludedAppsChange: ((Set<String>) -> Void)?

    /// Bundle IDs of apps without auto-correction.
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

    /// The keystroke tap is running (it won't start without Input Monitoring).
    var isRunning = false
    private(set) var openAtLogin = false
    private(set) var loginNeedsApproval = false
    private(set) var inputMonitoringGranted = false
    private(set) var controlGranted = false

    init() {
        autoCorrect = UserDefaults.standard.object(forKey: Self.autoCorrectKey) as? Bool ?? true
        excludedApps = UserDefaults.standard.stringArray(forKey: Self.excludedAppsKey) ?? []
        refresh()
    }

    /// Re-read the state: the user may have changed it in System Settings.
    func refresh() {
        inputMonitoringGranted = CGPreflightListenEventAccess()
        controlGranted = AXIsProcessTrusted()
        let status = SMAppService.mainApp.status
        openAtLogin = status == .enabled || status == .requiresApproval
        loginNeedsApproval = status == .requiresApproval
    }

    /// Launch at login (the system Login Items list).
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

    // MARK: - Exclusions

    /// Excluded apps installed on this Mac (uninstalled apps aren't shown).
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

    /// Pick an app in Applications and add it to the exclusions.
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

    // MARK: - System Settings

    func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    func openProtectionSettings() {
        // In macOS 27 this anchor opens System & App Protection Override.
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// macOS applies new permissions only after the app restarts.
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

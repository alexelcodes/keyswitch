import AppKit
import SwiftUI

/// KeySwitch as a menu bar app (no Dock icon — LSUIElement in Info.plist).
/// The icon is a MenuBarExtra, the settings window is a Settings scene: the standard Apple way.
struct KeySwitchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("KeySwitch", systemImage: "keyboard") {
            MenuContent(settings: appDelegate.settings)
        }
        Settings {
            SettingsView(settings: appDelegate.settings)
        }
    }
}

/// Creates the settings and starts layout correction when the app launches.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = AppSettings()
    private let switcher = Switcher()

    func applicationDidFinishLaunching(_ notification: Notification) {
        switcher.autoCorrectEnabled = settings.autoCorrect
        switcher.excludedApps = Set(settings.excludedApps)
        settings.onAutoCorrectChange = { [weak self] in self?.switcher.autoCorrectEnabled = $0 }
        settings.onExcludedAppsChange = { [weak self] in self?.switcher.excludedApps = $0 }

        // Permissions can be changed in System Settings at any time — the menu item must notice.
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.settings.refresh() }
        }

        do {
            try switcher.start()
            settings.isRunning = true
        } catch {
            // No Input Monitoring permission: macOS has already shown its prompt,
            // and the menu will show "Permissions Needed…".
        }
    }
}

/// Contents of the menu bar menu.
private struct MenuContent: View {
    @Bindable var settings: AppSettings
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if !settings.isRunning || !settings.inputMonitoringGranted || !settings.controlGranted {
            Button("Permissions Needed…", action: showSettings)
            Divider()
        }
        Toggle("Auto-Correct", isOn: $settings.autoCorrect)
        Divider()
        Button("Settings…", action: showSettings)
            .keyboardShortcut(",")
        Divider()
        Button("Quit KeySwitch") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func showSettings() {
        settings.refresh()
        openSettings()
        // The window may already exist (just hidden behind others): bring it forward once it's shown.
        SettingsWindow.bringToFront()
    }
}

/// Makes the settings window key and active, without a Dock icon.
///
/// In macOS, windows are stacked per app: an inactive app's windows stay below the active app's.
/// An app without a Dock icon is never active by itself, and the modern `activate()` is only
/// a polite request that macOS may ignore while the menu is closing. So we:
/// 1. put the window on top even though the app is inactive (`orderFrontRegardless`);
/// 2. activate the app forcefully, ignoring other apps (the older API, which still does it);
/// 3. repeat for a short while until the window really is key.
@MainActor
enum SettingsWindow {
    fileprivate(set) static weak var window: NSWindow?

    /// How many times to try and how long to wait between tries (~0.5 s in total).
    private static let attempts = 10
    private static let interval = 0.05

    static func bringToFront() {
        // Next run loop tick: SwiftUI shows the window asynchronously.
        DispatchQueue.main.async { activate(attempt: 1) }
    }

    private static func activate(attempt: Int) {
        guard let window else { return }
        window.orderFrontRegardless()
        (NSApp as LegacyActivation).activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if NSApp.isActive && window.isKeyWindow { return }
        guard attempt < attempts else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            activate(attempt: attempt + 1)
        }
    }
}

/// `activate(ignoringOtherApps:)` is deprecated since macOS 14 in favor of cooperative activation,
/// but it is still the only way for a menu bar app to take focus reliably.
/// Calling it through a protocol keeps the build free of deprecation warnings.
@MainActor
private protocol LegacyActivation {
    func activate(ignoringOtherApps flag: Bool)
}
extension NSApplication: LegacyActivation {}

/// Finds the NSWindow that hosts the settings view (the first time the window is created).
struct SettingsWindowReader: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { WindowReaderView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class WindowReaderView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            SettingsWindow.window = window
            SettingsWindow.bringToFront()
        }
    }
}

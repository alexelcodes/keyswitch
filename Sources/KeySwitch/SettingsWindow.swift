import AppKit
import SwiftUI

/// Окно настроек: одно на всё приложение, открывается из меню.
@MainActor
final class SettingsWindow {
    private let settings: AppSettings
    private var window: NSWindow?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings)))
            window.title = "KeySwitch Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        settings.refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Correct layout automatically", isOn: $settings.autoCorrect)
                Toggle("Open at login", isOn: Binding(
                    get: { settings.openAtLogin },
                    set: { settings.setOpenAtLogin($0) }
                ))
                if settings.loginNeedsApproval {
                    HStack {
                        Text("Allow KeySwitch in Login Items.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items…") { settings.openLoginItemsSettings() }
                    }
                }
            } footer: {
                Text("Press Left Option to fix the last word or undo a correction.")
                    .foregroundStyle(.secondary)
            }

            Section {
                PermissionRow(
                    title: "Input Monitoring",
                    detail: "Lets KeySwitch see what you type.",
                    granted: settings.inputMonitoringGranted,
                    open: settings.openInputMonitoringSettings
                )
                PermissionRow(
                    title: "System & App Protection Override",
                    detail: "Lets KeySwitch fix text in the apps you allow.",
                    granted: settings.controlGranted,
                    open: settings.openProtectionSettings
                )
            } header: {
                Text("Permissions")
            } footer: {
                HStack {
                    Text("macOS applies new permissions after a restart.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Restart KeySwitch") { settings.relaunch() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            settings.refresh()
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings…", action: open)
        }
    }
}

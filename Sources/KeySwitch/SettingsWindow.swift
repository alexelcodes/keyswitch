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
            let controller = NSHostingController(rootView: SettingsView(settings: settings))
            controller.sizingOptions = .preferredContentSize // окно меняет высоту вместе со списком
            let window = NSWindow(contentViewController: controller)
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
                ForEach(settings.installedExcludedApps) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: app.icon)
                            .resizable()
                            .frame(width: 20, height: 20)
                        Text(app.name)
                        Spacer()
                        Button {
                            settings.removeExcludedApp(app.id)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Remove \(app.name)")
                    }
                }
                Button("Add App…") { settings.addExcludedApp() }
            } header: {
                Text("Excluded Apps")
            } footer: {
                Text("No automatic correction in these apps. Left Option still works. Password fields and password managers are never touched.")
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

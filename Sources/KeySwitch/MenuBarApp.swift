import AppKit

/// KeySwitch как приложение в строке меню: без окна и без значка в Dock.
@MainActor
final class MenuBarApp: NSObject, NSMenuDelegate {
    private let switcher = Switcher()
    private let settings = AppSettings()
    private lazy var settingsWindow = SettingsWindow(settings: settings)
    private var statusItem: NSStatusItem?
    private var running = false

    private let warningItem = NSMenuItem(title: "Permissions Needed…", action: #selector(openSettings), keyEquivalent: "")
    private let warningSeparator = NSMenuItem.separator()
    private let autoItem = NSMenuItem(title: "Auto-Correct", action: #selector(toggleAutoCorrect), keyEquivalent: "")

    /// Запустить приложение. Не возвращается.
    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory) // без значка в Dock
        let menuBar = MenuBarApp()
        menuBar.setUp()
        withExtendedLifetime(menuBar) { app.run() }
        exit(0)
    }

    private func setUp() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "KeySwitch")
        image?.isTemplate = true
        item.button?.image = image
        item.menu = makeMenu()
        statusItem = item

        switcher.autoCorrectEnabled = settings.autoCorrect
        switcher.excludedApps = Set(settings.excludedApps)
        settings.onExcludedAppsChange = { [weak self] apps in
            self?.switcher.excludedApps = apps
        }
        settings.onAutoCorrectChange = { [weak self] enabled in
            self?.switcher.autoCorrectEnabled = enabled
            self?.updateIcon()
        }
        updateIcon()

        do {
            try switcher.start()
            running = true
        } catch {
            // Нет разрешения «Мониторинг ввода»: сразу показываем, что нужно сделать.
            settingsWindow.show()
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        warningItem.target = self
        menu.addItem(warningItem)
        menu.addItem(warningSeparator)

        autoItem.target = self
        menu.addItem(autoItem)
        menu.addItem(.separator())
        menu.addItem(menuItem("Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(menuItem("Quit KeySwitch", #selector(quit), key: "q"))
        return menu
    }

    private func menuItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    /// Выключенное автоисправление — значок бледнее, как у системных значков.
    private func updateIcon() {
        statusItem?.button?.appearsDisabled = !settings.autoCorrect
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        settings.refresh()
        let problem = !running || !settings.controlGranted
        warningItem.isHidden = !problem
        warningSeparator.isHidden = !problem
        autoItem.state = settings.autoCorrect ? .on : .off
    }

    // MARK: - Действия меню

    @objc private func toggleAutoCorrect() {
        settings.autoCorrect.toggle()
    }

    @objc private func openSettings() {
        settingsWindow.show()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

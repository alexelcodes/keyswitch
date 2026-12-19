/// Где KeySwitch не исправляет раскладку.
enum AppExclusions {
    /// Менеджеры паролей: KeySwitch здесь не делает вообще ничего, даже по левому ⌥.
    static let passwordManagers: Set<String> = [
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.lastpass.LastPass",
        "com.dashlane.dashlanephonefinal",
    ]

    /// Исключения по умолчанию: терминалы и редакторы кода. Здесь нет автоисправления,
    /// но левый ⌥ работает. Пользователь может менять этот список в настройках.
    static let defaultExcluded: [String] = [
        // Терминалы
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        // Редакторы кода
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "dev.zed.Zed",
        "com.sublimetext.4",
        "com.panic.Nova",
        "com.google.android.studio",
        "com.jetbrains.intellij",
        "com.jetbrains.intellij.ce",
        "com.jetbrains.pycharm",
        "com.jetbrains.pycharm.ce",
        "com.jetbrains.WebStorm",
        "com.jetbrains.goland",
        "com.jetbrains.CLion",
        "com.jetbrains.rider",
        "com.jetbrains.fleet",
    ]
}

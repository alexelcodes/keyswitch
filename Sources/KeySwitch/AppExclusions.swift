/// Where KeySwitch does not correct the layout.
enum AppExclusions {
    /// Password managers: KeySwitch does nothing at all here, not even on Left Option.
    static let passwordManagers: Set<String> = [
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.lastpass.LastPass",
        "com.dashlane.dashlanephonefinal",
    ]
}

<p align="center">
  <img src="docs/icon.png" width="128" alt="KeySwitch icon">
</p>

<h1 align="center">KeySwitch</h1>

<p align="center">Automatic keyboard layout switcher for macOS. ABC ⇄ Russian.</p>

---

Typed `ghbdtn` instead of `привет`? KeySwitch notices and fixes the word in place.

## Features

- **Auto-correction.** Words typed in the wrong layout are fixed as you type, and the layout switches.
- **Left Option.** Tap to fix the last word or undo a correction. With nothing typed, it switches the layout.
- **Excluded apps.** Turn off auto-correction in the apps you choose.
- **Private.** No network, no logs of typed text. Password fields and password managers are never touched.
- **Menu bar app.** No Dock icon, opens at login if you want.

## Requirements

- macOS 14 or later, Apple Silicon

## Install

1. Download `KeySwitch.zip` from [Releases](https://github.com/alexelcodes/keyswitch/releases/latest).
2. Unzip it and move `KeySwitch.app` to **Applications**.
3. Open it. macOS will block it the first time, because the app isn't signed by Apple:
   go to **System Settings → Privacy & Security** and click **Open Anyway**.

### Build from source

Needs Swift 6.4 or later (`xcode-select --install`).

```bash
git clone https://github.com/alexelcodes/keyswitch.git
cd keyswitch
./scripts/build-app.sh --install
```

## Permissions

Open **Settings…** from the menu bar icon and grant:

- **Input Monitoring** — to see which keys you press.
- **System & App Protection Override** — to replace the mistyped word.

Then click **Restart KeySwitch**. The app is signed ad-hoc, so after a rebuild macOS may ask for permissions again.

## Command line

```bash
swift run KeySwitch run --debug   # run in Terminal with replacement details
swift run KeySwitch help          # all commands
```

## Development

```bash
swift build
swift test
swift scripts/make-icon.swift Resources/AppIcon.icns   # regenerate the icon
./scripts/build-app.sh --zip                           # pack build/KeySwitch.zip for a release
```

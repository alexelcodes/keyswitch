import Foundation

@main
struct KeySwitch {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments.dropFirst()

        // Run as an app: double-clicking KeySwitch.app or the `app` command.
        if arguments.first == "app" || (arguments.isEmpty && Bundle.main.bundlePath.hasSuffix(".app")) {
            KeySwitchApp.main()
            exit(0)
        }

        let command = arguments.first ?? "show"

        do {
            switch command {
            case "show":
                let layout = Keyboard.current()
                print("Current layout: \(layout.name)  (\(layout.id))")

            case "list":
                let current = Keyboard.current()
                for layout in Keyboard.layouts() {
                    let mark = layout.id == current.id ? "→" : " "
                    print("\(mark) \(layout.name)  (\(layout.id), language: \(layout.languages.first ?? "?"))")
                }

            case "toggle":
                let before = Keyboard.current()
                let after = try Keyboard.toggle()
                print("\(before.name) → \(after.name)")

            case "watch":
                try KeyWatcher.run()

            case "run":
                TextReplacer.debug = CommandLine.arguments.contains("--debug")
                try Switcher().run()

            default:
                print("""
                Usage: KeySwitch [command]
                  show    — show the current layout (default)
                  list    — list enabled layouts
                  toggle  — toggle ABC ⇄ Russian
                  watch   — show keystrokes (needs Input Monitoring)
                  run     — working mode: auto-correction, Left Option retypes the word in the other layout
                            (needs Input Monitoring and System & App Protection Override)
                  run --debug — the same, with replacement details (shows the text before the caret)
                  app     — run with the menu bar icon (KeySwitch.app runs this way too)
                """)
            }
        } catch {
            FileHandle.standardError.write(Data("Error: \(error)\n".utf8))
            exit(1)
        }
    }
}

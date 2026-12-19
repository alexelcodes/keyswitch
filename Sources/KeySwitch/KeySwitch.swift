import Foundation

@main
struct KeySwitch {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments.dropFirst()

        // Запуск как приложения: двойной щелчок по KeySwitch.app или команда `app`.
        if arguments.first == "app" || (arguments.isEmpty && Bundle.main.bundlePath.hasSuffix(".app")) {
            MenuBarApp.run()
        }

        let command = arguments.first ?? "show"

        do {
            switch command {
            case "show":
                let layout = Keyboard.current()
                print("Текущая раскладка: \(layout.name)  (\(layout.id))")

            case "list":
                let current = Keyboard.current()
                for layout in Keyboard.layouts() {
                    let mark = layout.id == current.id ? "→" : " "
                    print("\(mark) \(layout.name)  (\(layout.id), язык: \(layout.languages.first ?? "?"))")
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
                Использование: KeySwitch [команда]
                  show    — показать текущую раскладку (по умолчанию)
                  list    — список включённых раскладок
                  toggle  — переключить ABC ⇄ Русская
                  watch   — показывать нажатия клавиш (нужен «Мониторинг ввода»)
                  run     — рабочий режим: левый ⌥ перепечатывает слово в другой раскладке
                            (нужны «Мониторинг ввода» и «Обход защиты системы и приложений»)
                  run --debug — то же, но с подробностями замены (показывает текст перед курсором)
                  app     — запустить со значком в строке меню (так же запускается KeySwitch.app)
                """)
            }
        } catch {
            FileHandle.standardError.write(Data("Ошибка: \(error)\n".utf8))
            exit(1)
        }
    }
}

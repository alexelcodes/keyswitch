import Foundation

@main
struct KeySwitch {
    static func main() {
        let command = CommandLine.arguments.dropFirst().first ?? "show"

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

            default:
                print("""
                Использование: KeySwitch [команда]
                  show    — показать текущую раскладку (по умолчанию)
                  list    — список включённых раскладок
                  toggle  — переключить ABC ⇄ Русская
                """)
            }
        } catch {
            FileHandle.standardError.write(Data("Ошибка: \(error)\n".utf8))
            exit(1)
        }
    }
}

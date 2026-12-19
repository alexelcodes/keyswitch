import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Рабочий режим.
///
/// Автоматически: следит за набираемым словом и, если оно набрано не в той раскладке,
/// исправляет его и переключает раскладку — во время набора (с 3-й буквы) или после пробела.
///
/// Вручную, левым ⌥:
/// - после автоисправления — отменить его; это слово больше не трогается;
/// - иначе — перепечатать текущее слово в другой раскладке;
/// - если слова нет — просто переключить раскладку (и не трогать следующее слово).
///
/// Если пользователь сам переключил раскладку (🌐, ⌃Пробел), следующее слово не исправляется.
@MainActor
final class Switcher {
    /// Сколько можно держать ⌥, чтобы это считалось нажатием, а не удержанием.
    private static let tapLimit: TimeInterval = 0.5
    /// Пауза перед автоисправлением, чтобы приложение успело принять нажатие.
    private static let autoDelay: TimeInterval = 0.03
    /// Смена раскладки в течение этого времени после нашей считается нашей.
    private static let ownSwitchWindow: TimeInterval = 0.5

    /// Последнее изменение слова — чтобы следующий ⌥ точно вернул предыдущий вариант.
    private struct Change {
        let before: String
        let after: String
        let from: Layout
        /// Клавиши слова в момент изменения: если пользователь печатал дальше, запись устарела.
        let keys: [Key]
        /// Изменение сделано автоматически (его отмену запоминаем).
        let isAuto: Bool
    }

    private var buffer = WordBuffer()
    private let detector = LayoutDetector(lexicon: SpellLexicon())

    private var optionDown = false
    private var optionCancelled = false
    private var optionDownAt: TimeInterval = 0

    /// Пользователь сам переключил раскладку — не трогать слово до ближайшего пробела.
    private var manualOverride = false
    /// С этим словом всё решено (исправлено или отменено) — больше его не трогать.
    private var wordLocked = false
    /// Это слово было исправлено автоматически (для запоминания отмен).
    private var autoCorrectedWord = false
    private var lastChange: Change?
    /// Короткое нераспознанное слово прямо перед текущим (через один пробел).
    private var previousShort: [Key]?
    /// Слова, исправление которых пользователь отменил, — до конца работы программы.
    private var ignored: Set<String> = []
    private var ownSwitchUntil: TimeInterval = 0
    /// Приложения, где замена через AX не срабатывает (например, Claude), — там сразу нажатиями.
    private var keystrokeApps: Set<String> = []
    /// Приложения, о запрете которых уже сообщили.
    private var deniedApps: Set<String> = []

    private enum ReplaceResult {
        /// Заменено и проверено через AX.
        case done
        /// Отправлены нажатия; результат проверим позже (приложение может обновлять AX с задержкой).
        case sent
        case failed
    }

    /// Автоисправление включено (выключается из меню). Левый ⌥ работает в любом случае.
    var autoCorrectEnabled = true

    /// Приложения без автоисправления (терминалы, редакторы кода). Левый ⌥ в них работает.
    var excludedApps: Set<String> = Set(AppExclusions.defaultExcluded)

    /// Запуск из Терминала: работает, пока не нажмут Ctrl+C.
    func run() throws -> Never {
        try start()
        print("Доступ AX (управление приложениями): \(TextReplacer.isTrusted ? "есть" : "нет")")
        print("KeySwitch работает. Автоисправление включено, левый ⌥ — исправить или отменить. Остановить: Ctrl+C.")
        CFRunLoopRun()
        exit(0)
    }

    /// Подписаться на нажатия и уведомления. Работает, пока крутится главный цикл приложения.
    func start() throws {
        try EventTap.requirePermissions(post: true)

        // Переключились в другое приложение — слово больше не актуально.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Заранее включаем приложению поддержку AX, чтобы первая замена сработала сразу.
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let pid = app?.processIdentifier { TextReplacer.enableAccessibility(pid: pid) }
            MainActor.assumeIsolated { self?.resetWord() }
        }
        // То же для приложения, которое активно в момент запуска.
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            TextReplacer.enableAccessibility(pid: pid)
        }

        // Раскладку сменили не мы — значит, пользователь сам (🌐, ⌃Пробел, меню).
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleSelectedInputSourcesChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutChanged() }
        }

        try EventTap.start(types: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [self] type, event in
            handle(type, event)
        }
    }

    // MARK: - Исключения

    private var frontAppID: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// Совсем не смотреть на нажатия: ввод пароля, менеджер паролей
    /// или приложение, в котором macOS всё равно не даёт менять текст.
    private func ignoresInput() -> Bool {
        // Защищённый ввод: поле пароля, sudo в Терминале и т. п.
        if IsSecureEventInputEnabled() { return true }
        guard let id = frontAppID else { return false }
        return AppExclusions.passwordManagers.contains(id) || deniedApps.contains(id)
    }

    /// Автоисправление включено и текущее приложение не в исключениях.
    private var autoCorrectsHere: Bool {
        guard autoCorrectEnabled else { return false }
        guard let id = frontAppID else { return true }
        return !excludedApps.contains(id)
    }

    // MARK: - События

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .keyDown || type == .flagsChanged, ignoresInput() {
            optionCancelled = true
            resetWord()
            return
        }
        switch type {
        case .keyDown: keyDown(event)
        case .flagsChanged: flagsChanged(event)
        default:
            // Щелчок мыши: курсор мог переместиться, слово больше не актуально.
            optionCancelled = true
            resetWord()
        }
    }

    private func keyDown(_ event: CGEvent) {
        if optionDown { optionCancelled = true } // ⌥ используется в сочетании

        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
            resetWord() // сочетания клавиш: ⌘C, ⌥←, ⌃A и т. п.
            return
        }

        switch code {
        case KeyCode.delete:
            buffer.backspace()
            lastChange = nil // слово правят руками — точная отмена уже невозможна
            if buffer.isEmpty { resetWord() }
        case KeyCode.space:
            buffer.space()
            if buffer.trailingSpaces == 1 { checkWordEnd() }
        default:
            guard event.typedText.isPrintable else {
                resetWord() // Return, Tab, Esc, стрелки и т. п.
                return
            }
            if buffer.trailingSpaces > 0 { startNewWord() }
            buffer.type(Key(code: code, shift: flags.contains(.maskShift), capsLock: flags.contains(.maskAlphaShift)))
            checkMidWord()
        }
    }

    private func flagsChanged(_ event: CGEvent) {
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        guard code == KeyCode.leftOption else {
            if optionDown { optionCancelled = true } // вместе с ⌥ нажат другой модификатор
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if event.flags.contains(.maskAlternate) {
            // Левый ⌥ нажат. Если уже зажаты ⌘, ⌃ или ⇧ — это сочетание, а не наша клавиша.
            optionDown = true
            optionDownAt = now
            optionCancelled = !event.flags.intersection([.maskCommand, .maskControl, .maskShift]).isEmpty
        } else {
            // Левый ⌥ отпущен.
            if optionDown, !optionCancelled, now - optionDownAt < Self.tapLimit {
                // Даём событию отпускания ⌥ дойти до приложения, потом печатаем.
                DispatchQueue.main.async { self.optionTapped() }
            }
            optionDown = false
        }
    }

    private func layoutChanged() {
        guard ProcessInfo.processInfo.systemUptime > ownSwitchUntil else { return }
        manualOverride = true
        debug("раскладку переключили вручную — следующее слово не трогаю")
    }

    // MARK: - Слово

    private func startNewWord() {
        // Короткое слово помним, только если между ним и новым словом ровно один пробел.
        if buffer.trailingSpaces != 1 { previousShort = nil }
        wordLocked = false
        autoCorrectedWord = false
        lastChange = nil
    }

    private func resetWord() {
        buffer.reset()
        previousShort = nil
        wordLocked = false
        autoCorrectedWord = false
        lastChange = nil
    }

    // MARK: - Автоисправление

    /// Во время набора: исправляем, как только ясно, что слово начато не в той раскладке.
    private func checkMidWord() {
        guard autoCorrectsHere, !manualOverride, !wordLocked,
              let (current, target) = layouts(),
              let parts = split(buffer.word, in: current), parts.tail.isEmpty,
              !hasDigits(buffer.word, current)
        else { return }

        let verdict = detector.midWord(
            typed: text(parts.core, current), in: Language(current),
            other: text(parts.core, target), in: Language(target),
            ignored: ignored
        )
        debug("во время набора: \(verdict.reason)")
        if verdict.decision == .switchLayout {
            autoCorrect(buffer.word, from: current, to: target)
        }
    }

    /// После пробела: окончательное решение по слову.
    private func checkWordEnd() {
        guard autoCorrectsHere, !wordLocked else { return }
        if manualOverride {
            manualOverride = false
            previousShort = nil
            debug("слово после ручного переключения — не трогаю")
            return
        }
        guard let (current, target) = layouts(),
              let parts = split(buffer.word, in: current)
        else { return }
        // Слова с цифрами (abc123, v2, 3D) не трогаем.
        if hasDigits(buffer.word, current) {
            previousShort = nil
            debug("конец слова: есть цифры — не трогаю")
            return
        }

        let verdict = detector.wordEnd(
            typed: text(parts.core, current), in: Language(current),
            other: text(parts.core, target), in: Language(target),
            ignored: ignored
        )
        debug("конец слова: \(verdict.reason)")

        // Знак в конце может оказаться буквой другой раскладки: «ve;» в ABC — это «муж».
        if verdict.decision != .switchLayout, !parts.tail.isEmpty,
           !detector.isKnown(text(parts.core, current), in: Language(current)),
           detector.isKnown(text(buffer.word, target), in: Language(target)) {
            debug("конец слова: вместе со знаком в конце получается слово (\(Language(target).code))")
            autoCorrect(buffer.word, from: current, to: target)
            return
        }

        switch verdict.decision {
        case .switchLayout:
            autoCorrect(buffer.word, from: current, to: target)
        case .undecidedShort:
            previousShort = buffer.word
        case .keep, .wait:
            previousShort = nil
        }
    }

    /// Исправить слово (и пробелы после него) в другую раскладку.
    private func autoCorrect(_ word: [Key], from current: Layout, to target: Layout) {
        let spaces = String(repeating: " ", count: buffer.trailingSpaces)
        var before = text(word, current) + spaces
        var after = converted(word, from: current, to: target) + spaces

        // Короткое слово перед этим (например, «j» перед «ljvt»), если в новой раскладке оно — слово.
        if let previous = previousShort {
            let previousNew = text(previous, target)
            if detector.isShortWord(previousNew, in: Language(target)) {
                before = text(previous, current) + " " + before
                after = previousNew + " " + after
            }
        }
        previousShort = nil

        let snapshot = buffer.keys
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.autoDelay) { [self] in
            // Пользователь успел напечатать что-то ещё — решение устарело.
            guard buffer.keys == snapshot, !wordLocked else { return }
            guard replace(before, with: after) != .failed else { return }
            select(target)
            lastChange = Change(before: before, after: after, from: current, keys: snapshot, isAuto: true)
            autoCorrectedWord = true
            wordLocked = true
            print("Автоисправление → \(target.name)")
            debug("«\(before)» → «\(after)»")
        }
    }

    // MARK: - Левый ⌥

    private func optionTapped() {
        guard let (current, target) = layouts() else { return }

        // Слова нет — просто переключаем раскладку. Это ручное переключение.
        guard !buffer.isEmpty else {
            select(target)
            manualOverride = true
            print("Раскладка → \(target.name)")
            return
        }

        // Сразу после изменения (автоматического или ⌥) — точно вернуть предыдущий вариант.
        if let change = lastChange, change.keys == buffer.keys {
            guard replace(change.after, with: change.before) != .failed else { return }
            select(change.from)
            if change.isAuto { rememberUndo(in: change.from) }
            // Следующий ⌥ снова переключит туда-обратно.
            lastChange = Change(before: change.after, after: change.before, from: current, keys: buffer.keys, isAuto: false)
            wordLocked = true
            print(change.isAuto ? "Отменил автоисправление → \(change.from.name)" : "Вернул слово → \(change.from.name)")
            return
        }

        // Иначе — перепечатать слово в другой раскладке (знаки в конце — как напечатаны).
        let spaces = String(repeating: " ", count: buffer.trailingSpaces)
        let before = text(buffer.word, current) + spaces
        let after = converted(buffer.word, from: current, to: target) + spaces
        guard replace(before, with: after) != .failed else { return }
        select(target)
        if autoCorrectedWord { rememberUndo(in: target) } // по сути, отмена автоисправления
        lastChange = Change(before: before, after: after, from: current, keys: buffer.keys, isAuto: false)
        wordLocked = true
        print("Перепечатал слово → \(target.name)")
    }

    /// Запомнить слово, исправление которого отменили (короткие не запоминаем: «d» ≠ всегда «d»).
    private func rememberUndo(in layout: Layout) {
        guard let parts = split(buffer.word, in: layout) else { return }
        let word = text(parts.core, layout).lowercased()
        guard word.count > ShortWords.maxLength else { return }
        ignored.insert(word)
        debug("запомнил: «\(word)» больше не исправлять")
    }

    // MARK: - Помощники

    /// Заменить текст перед курсором: через AX, а где AX не работает — нажатиями в приложение.
    private func replace(_ before: String, with newText: String) -> ReplaceResult {
        var after = newText
        let app = NSWorkspace.shared.frontmostApplication
        let appID = app?.bundleIdentifier ?? app?.localizedName ?? "?"

        if keystrokeApps.contains(appID) {
            // Прежде чем стирать, убедимся, что перед курсором именно наш текст.
            if let now = TextReplacer.textBeforeCaret(length: before.utf16.count), now != before {
                // Регистр могло поменять само приложение — это то же слово.
                guard now.lowercased() == before.lowercased() else {
                    print(TextReplacer.Failure.textMismatch)
                    return .failed
                }
                after = TextReplacer.matchCase(after, screen: now, typed: before)
            }
        } else {
            do {
                try TextReplacer.replaceBeforeCaret(count: before.utf16.count, expected: before, with: after)
                debug("заменил через AX")
                return .done
            } catch let failure as TextReplacer.Failure where failure.isUnsafeForKeystrokes {
                // Перед курсором не то слово или осталось выделение — нажатия Delete стёрли бы лишнее.
                print(failure)
                return .failed
            } catch TextReplacer.Failure.notApplied {
                keystrokeApps.insert(appID)
                debug("в «\(app?.localizedName ?? appID)» AX не меняет текст — дальше сразу нажатиями")
            } catch TextReplacer.Failure.ax(_, .apiDisabled) {
                // «Нет доступа» — приложение не разрешено. Нажатия туда тоже не дойдут,
                // поэтому ничего не делаем и раскладку не переключаем.
                if deniedApps.insert(appID).inserted { // сообщаем один раз на приложение
                    print("«\(app?.localizedName ?? appID)» не разрешено: добавьте его в «Обход защиты системы и приложений» → (приложение, из которого запущен KeySwitch) → ⓘ.")
                }
                return .failed
            } catch {
                debug("\(error) — пробую нажатиями в приложение")
            }
        }

        let pid = app?.processIdentifier
        KeyPoster.backspace(times: before.count, to: pid)
        KeyPoster.type(after, to: pid)
        debug("отправил нажатия")
        return .sent
    }

    private func select(_ layout: Layout) {
        ownSwitchUntil = ProcessInfo.processInfo.systemUptime + Self.ownSwitchWindow
        do { try Keyboard.select(id: layout.id) } catch { print("Ошибка: \(error)") }
    }

    private func layouts() -> (Layout, Layout)? {
        let current = Keyboard.current()
        guard let target = try? Keyboard.opposite(of: current) else { return nil }
        return (current, target)
    }

    /// Разделить слово на буквы и хвост из знаков препинания в конце (как они напечатаны сейчас).
    private func split(_ keys: [Key], in layout: Layout) -> (core: [Key], tail: [Key])? {
        guard !keys.isEmpty else { return nil }
        var coreEnd = keys.count
        while coreEnd > 0, !(text([keys[coreEnd - 1]], layout).first?.isLetter ?? false) {
            coreEnd -= 1
        }
        return (Array(keys[..<coreEnd]), Array(keys[coreEnd...]))
    }

    /// Слово в другой раскладке: буквы переводим, знаки препинания в конце оставляем как напечатаны —
    /// кроме случая, когда со знаком (он же буква другой раскладки) получается слово: «ve;» → «муж».
    private func converted(_ word: [Key], from current: Layout, to target: Layout) -> String {
        guard let parts = split(word, in: current), !parts.tail.isEmpty else { return text(word, target) }
        let whole = text(word, target)
        if detector.isKnown(whole, in: Language(target)) { return whole }
        return text(parts.core, target) + text(parts.tail, current)
    }

    private func hasDigits(_ keys: [Key], _ layout: Layout) -> Bool {
        text(keys, layout).hasDigits
    }

    private func text(_ keys: [Key], _ layout: Layout) -> String {
        (try? Keyboard.text(for: keys, in: layout)) ?? ""
    }

    private func debug(_ message: @autoclosure () -> String) {
        if TextReplacer.debug { print("  [debug] \(message())") }
    }
}

extension CGEvent {
    /// Символ, который напечатает это нажатие в текущей раскладке.
    var typedText: String {
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length, unicodeString: &chars)
        return String(utf16CodeUnits: chars, count: length)
    }
}

extension String {
    /// Есть ли видимый символ (не пустая строка и не управляющий символ вроде Return).
    var isPrintable: Bool {
        !isEmpty && !unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}

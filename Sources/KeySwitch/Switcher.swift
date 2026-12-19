import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Main working mode.
///
/// Automatic: watches the word being typed and, if it is typed in the wrong layout,
/// fixes it and switches the layout — while typing (from the 3rd letter) or after a space.
///
/// Manual, with Left Option:
/// - right after an auto-correction — undo it; this word is not touched again;
/// - otherwise — retype the current word in the other layout;
/// - if there is no word — just switch the layout (and leave the next word alone).
///
/// If the user switches the layout themselves (🌐, ⌃Space), the next word is not corrected.
@MainActor
final class Switcher {
    /// How long Option can be held and still count as a tap rather than a hold.
    private static let tapLimit: TimeInterval = 0.5
    /// Delay before an auto-correction, so the app has time to accept the keystroke.
    private static let autoDelay: TimeInterval = 0.03
    /// A layout change within this time after ours is treated as ours.
    private static let ownSwitchWindow: TimeInterval = 0.5

    /// The last change to the word — so the next Option tap restores the previous version exactly.
    private struct Change {
        let before: String
        let after: String
        let from: Layout
        /// The word's keys at the moment of the change: if the user kept typing, the record is stale.
        let keys: [Key]
        /// The change was automatic (its undo is remembered).
        let isAuto: Bool
    }

    private var buffer = WordBuffer()
    private let detector = LayoutDetector(lexicon: SpellLexicon())

    private var optionDown = false
    private var optionCancelled = false
    private var optionDownAt: TimeInterval = 0

    /// The user switched the layout themselves — leave the word alone until the next space.
    private var manualOverride = false
    /// This word is settled (corrected or undone) — don't touch it again.
    private var wordLocked = false
    /// This word was auto-corrected (used to remember undos).
    private var autoCorrectedWord = false
    private var lastChange: Change?
    /// A short unrecognized word right before the current one (one space apart).
    private var previousShort: [Key]?
    /// Words whose correction the user undid — kept until the app quits.
    private var ignored: Set<String> = []
    private var ownSwitchUntil: TimeInterval = 0
    /// Apps where AX replacement doesn't work (e.g. Claude) — use keystrokes there right away.
    private var keystrokeApps: Set<String> = []
    /// Apps already reported as not allowed.
    private var deniedApps: Set<String> = []

    private enum ReplaceResult {
        /// Replaced and verified via AX.
        case done
        /// Keystrokes sent; the result can't be verified right away (the app may update AX late).
        case sent
        case failed
    }

    /// Auto-correction is on (can be turned off in the menu). Left Option works either way.
    var autoCorrectEnabled = true

    /// Apps without auto-correction (terminals, code editors). Left Option works there.
    var excludedApps: Set<String> = []

    /// Run from Terminal: works until Ctrl+C.
    func run() throws -> Never {
        try start()
        print("AX access (controlling apps): \(TextReplacer.isTrusted ? "yes" : "no")")
        print("KeySwitch is running. Auto-correction is on, Left Option fixes or undoes. Stop: Ctrl+C.")
        CFRunLoopRun()
        exit(0)
    }

    /// Subscribe to keystrokes and notifications. Works while the app's main loop runs.
    func start() throws {
        try EventTap.requirePermissions(post: true)

        // Switched to another app — the word is no longer relevant.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Enable AX support for the app in advance so the first replacement works right away.
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let pid = app?.processIdentifier { TextReplacer.enableAccessibility(pid: pid) }
            MainActor.assumeIsolated { self?.resetWord() }
        }
        // Same for the app that is active at launch.
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            TextReplacer.enableAccessibility(pid: pid)
        }

        // The layout was changed by someone else — so by the user (🌐, ⌃Space, menu).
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

    // MARK: - Exclusions

    private var frontAppID: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// Ignore keystrokes completely: password input, a password manager,
    /// or an app where macOS doesn't allow changing text anyway.
    private func ignoresInput() -> Bool {
        // Secure input: a password field, sudo in Terminal, etc.
        if IsSecureEventInputEnabled() { return true }
        guard let id = frontAppID else { return false }
        return AppExclusions.passwordManagers.contains(id) || deniedApps.contains(id)
    }

    /// Auto-correction is on and the current app is not excluded.
    private var autoCorrectsHere: Bool {
        guard autoCorrectEnabled else { return false }
        guard let id = frontAppID else { return true }
        return !excludedApps.contains(id)
    }

    // MARK: - Events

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
            // Mouse click: the caret may have moved, the word is no longer relevant.
            optionCancelled = true
            resetWord()
        }
    }

    private func keyDown(_ event: CGEvent) {
        if optionDown { optionCancelled = true } // Option is used in a combination

        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
            resetWord() // shortcuts: ⌘C, ⌥←, ⌃A, etc.
            return
        }

        switch code {
        case KeyCode.delete:
            buffer.backspace()
            lastChange = nil // the word is being edited by hand — an exact undo is no longer possible
            if buffer.isEmpty { resetWord() }
        case KeyCode.space:
            buffer.space()
            if buffer.trailingSpaces == 1 { checkWordEnd() }
        default:
            guard event.typedText.isPrintable else {
                resetWord() // Return, Tab, Esc, arrows, etc.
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
            if optionDown { optionCancelled = true } // another modifier pressed together with Option
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if event.flags.contains(.maskAlternate) {
            // Left Option pressed. If ⌘, ⌃ or ⇧ is already held, it's a shortcut, not our key.
            optionDown = true
            optionDownAt = now
            optionCancelled = !event.flags.intersection([.maskCommand, .maskControl, .maskShift]).isEmpty
        } else {
            // Left Option released.
            if optionDown, !optionCancelled, now - optionDownAt < Self.tapLimit {
                // Let the Option release reach the app first, then type.
                DispatchQueue.main.async { self.optionTapped() }
            }
            optionDown = false
        }
    }

    private func layoutChanged() {
        guard ProcessInfo.processInfo.systemUptime > ownSwitchUntil else { return }
        manualOverride = true
        debug("layout switched manually — leaving the next word alone")
    }

    // MARK: - Word

    private func startNewWord() {
        // Remember a short word only if there is exactly one space between it and the new word.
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

    // MARK: - Auto-correction

    /// While typing: correct as soon as it's clear the word was started in the wrong layout.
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
        debug("mid-word: \(verdict.reason)")
        if verdict.decision == .switchLayout {
            autoCorrect(buffer.word, from: current, to: target)
        }
    }

    /// After a space: the final decision on the word.
    private func checkWordEnd() {
        guard autoCorrectsHere, !wordLocked else { return }
        if manualOverride {
            manualOverride = false
            previousShort = nil
            debug("word after a manual switch — leaving it alone")
            return
        }
        guard let (current, target) = layouts(),
              let parts = split(buffer.word, in: current)
        else { return }
        // Words with digits (abc123, v2, 3D) are left alone.
        if hasDigits(buffer.word, current) {
            previousShort = nil
            debug("word end: has digits — leaving it alone")
            return
        }

        let verdict = detector.wordEnd(
            typed: text(parts.core, current), in: Language(current),
            other: text(parts.core, target), in: Language(target),
            ignored: ignored
        )
        debug("word end: \(verdict.reason)")

        // The trailing symbol may be a letter in the other layout: "ve;" in ABC is "муж".
        if verdict.decision != .switchLayout, !parts.tail.isEmpty,
           !detector.isKnown(text(parts.core, current), in: Language(current)),
           detector.isKnown(text(buffer.word, target), in: Language(target)) {
            debug("word end: with the trailing symbol it's a word (\(Language(target).code))")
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

    /// Convert the word (and the spaces after it) to the other layout.
    private func autoCorrect(_ word: [Key], from current: Layout, to target: Layout) {
        let spaces = String(repeating: " ", count: buffer.trailingSpaces)
        var before = text(word, current) + spaces
        var after = converted(word, from: current, to: target) + spaces

        // A short word before this one (e.g. "j" before "ljvt"), if it is a word in the new layout.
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
            // The user has typed something else since — the decision is stale.
            guard buffer.keys == snapshot, !wordLocked else { return }
            guard replace(before, with: after) != .failed else { return }
            select(target)
            lastChange = Change(before: before, after: after, from: current, keys: snapshot, isAuto: true)
            autoCorrectedWord = true
            wordLocked = true
            print("Auto-corrected → \(target.name)")
            debug("«\(before)» → «\(after)»")
        }
    }

    // MARK: - Left Option

    private func optionTapped() {
        guard let (current, target) = layouts() else { return }

        // No word — just switch the layout. This counts as a manual switch.
        guard !buffer.isEmpty else {
            select(target)
            manualOverride = true
            print("Layout → \(target.name)")
            return
        }

        // Right after a change (automatic or Option) — restore the previous version exactly.
        if let change = lastChange, change.keys == buffer.keys {
            guard replace(change.after, with: change.before) != .failed else { return }
            select(change.from)
            if change.isAuto { rememberUndo(in: change.from) }
            // The next Option tap toggles back and forth again.
            lastChange = Change(before: change.after, after: change.before, from: current, keys: buffer.keys, isAuto: false)
            wordLocked = true
            print(change.isAuto ? "Undid auto-correction → \(change.from.name)" : "Restored word → \(change.from.name)")
            return
        }

        // Otherwise — retype the word in the other layout (trailing symbols stay as typed).
        let spaces = String(repeating: " ", count: buffer.trailingSpaces)
        let before = text(buffer.word, current) + spaces
        let after = converted(buffer.word, from: current, to: target) + spaces
        guard replace(before, with: after) != .failed else { return }
        select(target)
        if autoCorrectedWord { rememberUndo(in: target) } // effectively an undo of the auto-correction
        lastChange = Change(before: before, after: after, from: current, keys: buffer.keys, isAuto: false)
        wordLocked = true
        print("Retyped word → \(target.name)")
    }

    /// Remember a word whose correction was undone (short ones aren't remembered: "d" isn't always "d").
    private func rememberUndo(in layout: Layout) {
        guard let parts = split(buffer.word, in: layout) else { return }
        let word = text(parts.core, layout).lowercased()
        guard word.count > ShortWords.maxLength else { return }
        ignored.insert(word)
        debug("remembered: won't correct \"\(word)\" again")
    }

    // MARK: - Helpers

    /// Replace text before the caret: via AX, or with keystrokes to the app where AX doesn't work.
    private func replace(_ before: String, with newText: String) -> ReplaceResult {
        var after = newText
        let app = NSWorkspace.shared.frontmostApplication
        let appID = app?.bundleIdentifier ?? app?.localizedName ?? "?"

        if keystrokeApps.contains(appID) {
            // Before deleting, make sure the text before the caret is ours.
            if let now = TextReplacer.textBeforeCaret(length: before.utf16.count), now != before {
                // The app may have changed the case itself — it's still the same word.
                guard now.lowercased() == before.lowercased() else {
                    print(TextReplacer.Failure.textMismatch)
                    return .failed
                }
                after = TextReplacer.matchCase(after, screen: now, typed: before)
            }
        } else {
            do {
                try TextReplacer.replaceBeforeCaret(count: before.utf16.count, expected: before, with: after)
                debug("replaced via AX")
                return .done
            } catch let failure as TextReplacer.Failure where failure.isUnsafeForKeystrokes {
                // Wrong word before the caret or a selection is left — Delete keystrokes would erase too much.
                print(failure)
                return .failed
            } catch TextReplacer.Failure.notApplied {
                keystrokeApps.insert(appID)
                debug("AX doesn't change text in \"\(app?.localizedName ?? appID)\" — using keystrokes from now on")
            } catch TextReplacer.Failure.ax(_, .apiDisabled) {
                // "No access" — the app is not allowed. Keystrokes won't get there either,
                // so do nothing and don't switch the layout.
                if deniedApps.insert(appID).inserted { // report once per app
                    print("\"\(app?.localizedName ?? appID)\" is not allowed: add it in System & App Protection Override → (the app KeySwitch runs from) → ⓘ.")
                }
                return .failed
            } catch {
                debug("\(error) — trying keystrokes to the app")
            }
        }

        let pid = app?.processIdentifier
        KeyPoster.backspace(times: before.count, to: pid)
        KeyPoster.type(after, to: pid)
        debug("sent keystrokes")
        return .sent
    }

    private func select(_ layout: Layout) {
        ownSwitchUntil = ProcessInfo.processInfo.systemUptime + Self.ownSwitchWindow
        do { try Keyboard.select(id: layout.id) } catch { print("Error: \(error)") }
    }

    private func layouts() -> (Layout, Layout)? {
        let current = Keyboard.current()
        guard let target = try? Keyboard.opposite(of: current) else { return nil }
        return (current, target)
    }

    /// Split the word into letters and a tail of trailing punctuation (as currently typed).
    private func split(_ keys: [Key], in layout: Layout) -> (core: [Key], tail: [Key])? {
        guard !keys.isEmpty else { return nil }
        var coreEnd = keys.count
        while coreEnd > 0, !(text([keys[coreEnd - 1]], layout).first?.isLetter ?? false) {
            coreEnd -= 1
        }
        return (Array(keys[..<coreEnd]), Array(keys[coreEnd...]))
    }

    /// The word in the other layout: letters are converted, trailing punctuation stays as typed —
    /// unless together with the symbol (a letter in the other layout) it forms a word: "ve;" → "муж".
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
    /// The character this keystroke types in the current layout.
    var typedText: String {
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length, unicodeString: &chars)
        return String(utf16CodeUnits: chars, count: length)
    }
}

extension String {
    /// Has a visible character (not empty and not a control character like Return).
    var isPrintable: Bool {
        !isEmpty && !unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}

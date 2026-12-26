import AppKit

/// Whether a menu is open anywhere in the app.
enum MenuTracking {
    private(set) static var isActive = false

    /// Evaluated once, by the first editor.
    static let observe: Void = {
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in
            isActive = true
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { _ in
            isActive = false
        }
    }()
}

final class EditorTextView: NSTextView {

    weak var pane: EditorPane?
    var theme: Theme = .dark
    var indentUnit: String = "    "
    var lineCommentPrefix: String?
    /// See `Language.colonOpensBlock`.
    var colonOpensBlock = false

    private static let pairs: [Character: Character] = [
        "(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "`": "`"
    ]
    private static let closers: Set<Character> = [")", "]", "}", "\"", "'", "`"]

    // MARK: - Configuration

    func configureForCode() {
        MenuTracking.observe
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFontPanel = false
        usesRuler = false
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        smartInsertDeleteEnabled = false
        isVerticallyResizable = true
        textContainerInset = NSSize(width: 8, height: 10)
    }

    // MARK: - Appearance

    func apply(theme: Theme) {
        self.theme = theme
        backgroundColor = theme.background
        textColor = theme.foreground
        insertionPointColor = theme.caret
        selectedTextAttributes = [.backgroundColor: theme.selection]
        needsDisplay = true
    }

    // MARK: - Cursor

    /// Some menus stay open while what they change is redrawn beneath them.
    /// AppKit then asks for a cursor here, as if the menu were not in between.
    override func cursorUpdate(with event: NSEvent) {
        if MenuTracking.isActive {
            NSCursor.arrow.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    // MARK: - Typing

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        guard !hasMarkedText() else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }

        let raw: String
        if let plain = insertString as? String {
            raw = plain
        } else if let attributed = insertString as? NSAttributedString {
            raw = attributed.string
        } else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }

        if raw.count == 1, let character = raw.first {
            let selection = selectedRange()
            let text = string as NSString

            // Wrap an existing selection in the pair rather than replacing it.
            if selection.length > 0, let closer = Self.pairs[character] {
                let selected = text.substring(with: selection)
                super.insertText("\(character)\(selected)\(closer)", replacementRange: selection)
                setSelectedRange(NSRange(location: selection.location + 1, length: selection.length))
                return
            }

            // Type over an auto-inserted closer instead of doubling it.
            if selection.length == 0, Self.closers.contains(character),
               selection.location < text.length,
               text.character(at: selection.location) == character.utf16.first! {
                setSelectedRange(NSRange(location: selection.location + 1, length: 0))
                return
            }

            if selection.length == 0, let closer = Self.pairs[character],
               shouldAutoClose(after: selection.location, opener: character) {
                super.insertText("\(character)\(closer)", replacementRange: replacementRange)
                setSelectedRange(NSRange(location: selection.location + 1, length: 0))
                return
            }
        }

        super.insertText(normalizedNewlines(raw), replacementRange: replacementRange)
    }

    private func shouldAutoClose(after location: Int, opener: Character) -> Bool {
        let text = string as NSString
        guard location <= text.length else { return false }

        // Never auto-close a quote directly against a word — `don't` should
        // not sprout a second apostrophe.
        if opener == "\"" || opener == "'" || opener == "`" {
            if location > 0 {
                let previous = text.character(at: location - 1)
                if isWordCharacter(previous) { return false }
            }
        }
        guard location < text.length else { return true }
        let next = text.character(at: location)
        if isWordCharacter(next) { return false }
        return true
    }

    private func isWordCharacter(_ unit: unichar) -> Bool {
        (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A)
            || (unit >= 0x30 && unit <= 0x39) || unit == 0x5F || unit >= 0x80
    }

    private func normalizedNewlines(_ value: String) -> String {
        guard value.contains("\r") else { return value }
        return value.replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
    }

    /// Pasted text goes in exactly as it is, line endings aside. Pairing
    /// brackets and typing over closers are for the keyboard.
    override func paste(_ sender: Any?) {
        guard let plain = NSPasteboard.general.string(forType: .string) else {
            super.pasteAsPlainText(sender)
            return
        }
        insertLiterally(plain)
    }

    override func pasteAsPlainText(_ sender: Any?) { paste(sender) }
    override func pasteAsRichText(_ sender: Any?) { paste(sender) }

    /// One undo step, apart from any typing on either side of it.
    func insertLiterally(_ text: String) {
        breakUndoCoalescing()
        super.insertText(normalizedNewlines(text), replacementRange: selectedRange())
        breakUndoCoalescing()
    }

    override func insertNewline(_ sender: Any?) {
        let text = string as NSString
        let selection = selectedRange()
        let lineRange = text.lineRange(for: NSRange(location: selection.location, length: 0))

        var indent = ""
        var index = lineRange.location
        while index < selection.location, index < text.length {
            let unit = text.character(at: index)
            guard unit == 0x20 || unit == 0x09, let scalar = UnicodeScalar(unit) else { break }
            indent.append(Character(scalar))
            index += 1
        }

        var opensBlock = false
        var cursor = selection.location - 1
        while cursor >= lineRange.location, cursor < text.length {
            let unit = text.character(at: cursor)
            if unit == 0x20 || unit == 0x09 { cursor -= 1; continue }
            opensBlock = unit == 0x7B || unit == 0x5B || unit == 0x28
                || (unit == 0x3A && colonOpensBlock)
            break
        }

        // `{|}` becomes a properly indented three-line block.
        var closerFollows = false
        if opensBlock, selection.location < text.length {
            let next = text.character(at: selection.location)
            closerFollows = next == 0x7D || next == 0x5D || next == 0x29
        }

        super.insertNewline(sender)
        let body = indent + (opensBlock ? indentUnit : "")
        if !body.isEmpty {
            super.insertText(body, replacementRange: selectedRange())
        }

        if closerFollows {
            let caret = selectedRange().location
            super.insertText("\n" + indent, replacementRange: selectedRange())
            setSelectedRange(NSRange(location: caret, length: 0))
        }
    }

    override func insertTab(_ sender: Any?) {
        if selectedRange().length > 0 || selectedRanges.count > 1 {
            indentSelection(sender)
            return
        }
        guard indentUnit != "\t" else {
            super.insertText("\t", replacementRange: selectedRange())
            return
        }
        // Spaces land on the next tab stop rather than always inserting a
        // whole unit, so a Tab out of column 3 with a width of 4 costs 1.
        let width = indentUnit.count
        let padding = width - (columnOfCaret() % width)
        super.insertText(String(repeating: " ", count: padding == 0 ? width : padding),
                         replacementRange: selectedRange())
    }

    override func insertBacktab(_ sender: Any?) {
        outdentSelection(sender)
    }

    private func columnOfCaret() -> Int {
        let text = string as NSString
        let caret = min(selectedRange().location, text.length)
        let lineRange = text.lineRange(for: NSRange(location: caret, length: 0))
        return caret - lineRange.location
    }

    // MARK: - Line commands

    private func selectedLineRange() -> NSRange {
        let text = string as NSString
        return text.lineRange(for: selectedRange())
    }

    @objc func indentSelection(_ sender: Any?) {
        let text = string as NSString
        let block = selectedLineRange()
        guard block.length > 0 || text.length == 0 else { return }
        let unit = indentUnit
        var result = ""
        text.enumerateSubstrings(in: block, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            result += unit + text.substring(with: lineRange) + "\n"
        }
        if result.hasSuffix("\n"), !text.substring(with: block).hasSuffix("\n") {
            result.removeLast()
        }
        replace(block, with: result, selecting: NSRange(location: block.location, length: (result as NSString).length))
    }

    @objc func outdentSelection(_ sender: Any?) {
        let text = string as NSString
        let block = selectedLineRange()
        guard block.length > 0 else { return }
        // A tab comes off whole; spaces come off one indent's worth at a time,
        // which for a tab-indented document is whatever a tab is drawn as.
        let width = indentUnit == "\t" ? Settings.shared.tabWidth : indentUnit.count
        var result = ""
        text.enumerateSubstrings(in: block, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            var line = text.substring(with: lineRange)
            if line.hasPrefix("\t") {
                line.removeFirst()
            } else {
                var removed = 0
                while removed < width, line.hasPrefix(" ") {
                    line.removeFirst()
                    removed += 1
                }
            }
            result += line + "\n"
        }
        if result.hasSuffix("\n"), !text.substring(with: block).hasSuffix("\n") {
            result.removeLast()
        }
        replace(block, with: result, selecting: NSRange(location: block.location, length: (result as NSString).length))
    }

    @objc func toggleComment(_ sender: Any?) {
        guard let prefix = lineCommentPrefix else { NSSound.beep(); return }
        let text = string as NSString
        let block = selectedLineRange()
        guard block.length > 0 else { return }

        var lines: [String] = []
        text.enumerateSubstrings(in: block, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            lines.append(text.substring(with: lineRange))
        }
        guard !lines.isEmpty else { return }

        let meaningful = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let allCommented = !meaningful.isEmpty && meaningful.allSatisfy {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix)
        }

        let indentWidth = meaningful.map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0

        let transformed = lines.map { line -> String in
            if allCommented {
                guard let range = line.range(of: prefix) else { return line }
                var stripped = line
                stripped.removeSubrange(range)
                if stripped[range.lowerBound...].hasPrefix(" ") {
                    stripped.remove(at: range.lowerBound)
                }
                return stripped
            } else {
                if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
                let index = line.index(line.startIndex, offsetBy: min(indentWidth, line.count))
                return String(line[..<index]) + prefix + " " + String(line[index...])
            }
        }

        var result = transformed.joined(separator: "\n")
        if text.substring(with: block).hasSuffix("\n") { result += "\n" }
        replace(block, with: result, selecting: NSRange(location: block.location, length: (result as NSString).length))
    }

    @objc func duplicateLine(_ sender: Any?) {
        let text = string as NSString
        let block = selectedLineRange()
        var content = text.substring(with: block)
        if !content.hasSuffix("\n") { content = "\n" + content }
        let insertion = NSRange(location: NSMaxRange(block), length: 0)
        guard shouldChangeText(in: insertion, replacementString: content) else { return }
        textStorage?.replaceCharacters(in: insertion, with: content)
        didChangeText()
        setSelectedRange(NSRange(location: NSMaxRange(block), length: 0))
    }

    @objc func deleteLine(_ sender: Any?) {
        let block = selectedLineRange()
        guard shouldChangeText(in: block, replacementString: "") else { return }
        textStorage?.replaceCharacters(in: block, with: "")
        didChangeText()
        setSelectedRange(NSRange(location: min(block.location, (string as NSString).length), length: 0))
    }

    @objc func moveLineUp(_ sender: Any?) {
        moveLine(by: -1)
    }

    @objc func moveLineDown(_ sender: Any?) {
        moveLine(by: 1)
    }

    private func moveLine(by offset: Int) {
        let text = string as NSString
        let block = selectedLineRange()
        let selection = selectedRange()

        if offset < 0 {
            guard block.location > 0 else { return }
            let previous = text.lineRange(for: NSRange(location: block.location - 1, length: 0))
            let combined = NSRange(location: previous.location, length: block.length + previous.length)
            var moving = text.substring(with: block)
            var above = text.substring(with: previous)
            if !moving.hasSuffix("\n") {
                moving += "\n"
                if above.hasSuffix("\n") { above.removeLast() }
            }
            let replacement = moving + above
            replace(combined, with: replacement,
                    selecting: NSRange(location: selection.location - previous.length, length: selection.length))
        } else {
            guard NSMaxRange(block) < text.length else { return }
            let next = text.lineRange(for: NSRange(location: NSMaxRange(block), length: 0))
            let combined = NSRange(location: block.location, length: block.length + next.length)
            var moving = text.substring(with: block)
            var below = text.substring(with: next)
            if !below.hasSuffix("\n") {
                below += "\n"
                if moving.hasSuffix("\n") { moving.removeLast() }
            }
            let replacement = below + moving
            replace(combined, with: replacement,
                    selecting: NSRange(location: selection.location + next.length, length: selection.length))
        }
    }

    private func replace(_ range: NSRange, with replacement: String, selecting selection: NSRange) {
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
        let length = (string as NSString).length
        let location = min(max(selection.location, 0), length)
        setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
    }

    // MARK: - Direction

    // The system's own paragraph commands, wherever they are invoked from: the
    // menu, the context menu, or Control-Command-arrow.

    override func makeBaseWritingDirectionNatural(_ sender: Any?) {
        pane?.setParagraphDirection(nil)
    }

    override func makeBaseWritingDirectionLeftToRight(_ sender: Any?) {
        pane?.setParagraphDirection(.ltr)
    }

    override func makeBaseWritingDirectionRightToLeft(_ sender: Any?) {
        pane?.setParagraphDirection(.rtl)
    }

    /// Inserts an explicit bidi control character at the caret.
    @objc func insertBidiControl(_ sender: Any?) {
        guard let item = sender as? NSMenuItem,
              let scalar = Unicode.Scalar(UInt32(item.tag)) else { return }
        super.insertText(String(Character(scalar)), replacementRange: selectedRange())
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleComment(_:)) {
            return lineCommentPrefix != nil
        }
        let paragraphCommands: [Selector: TextDirection?] = [
            #selector(makeBaseWritingDirectionNatural(_:)): TextDirection?.none,
            #selector(makeBaseWritingDirectionLeftToRight(_:)): .ltr,
            #selector(makeBaseWritingDirectionRightToLeft(_:)): .rtl
        ]
        if let action = menuItem.action, let direction = paragraphCommands[action], let pane {
            // With one direction forced on the document there is nothing for a
            // paragraph to decide.
            let applies = pane.directionMode == .auto
            menuItem.state = applies && pane.paragraphDirection == direction ? .on : .off
            return applies
        }
        return super.validateMenuItem(menuItem)
    }

    // MARK: - Context menu

    /// Commands identifying the stock submenus a code editor does without.
    /// Spelling, substitutions and data detection are already switched off in
    /// `configureForCode`, so their menus only offered to switch them back on.
    ///
    /// Matched on the commands *inside* each submenu rather than on its title:
    /// titles are localized, and the item identifiers AppKit hands out are
    /// renumbered between releases.
    private static let retiredCommands: Set<Selector> = [
        // Spelling and Grammar
        #selector(NSText.showGuessPanel(_:)),
        #selector(NSText.checkSpelling(_:)),
        #selector(NSTextView.toggleContinuousSpellChecking(_:)),
        #selector(NSTextView.toggleGrammarChecking(_:)),
        #selector(NSTextView.toggleAutomaticSpellingCorrection(_:)),
        // Substitutions
        #selector(NSTextView.orderFrontSubstitutionsPanel(_:)),
        #selector(NSTextView.toggleSmartInsertDelete(_:)),
        #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:)),
        #selector(NSTextView.toggleAutomaticDashSubstitution(_:)),
        #selector(NSTextView.toggleAutomaticLinkDetection(_:)),
        #selector(NSTextView.toggleAutomaticDataDetection(_:)),
        #selector(NSTextView.toggleAutomaticTextReplacement(_:)),
        // Speech
        #selector(NSTextView.startSpeaking(_:)),
        #selector(NSTextView.stopSpeaking(_:)),
        // Layout Orientation — Edt resolves direction per paragraph from the
        // text itself, and offers the overrides in the Text menu.
        #selector(NSTextView.changeLayoutOrientation(_:))
    ]

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        Self.prune(menu)
        return menu
    }

    /// Strips the retired commands out of a context menu and tidies up after
    /// them. Static so the tests can hand it a menu of their own: the items
    /// worth checking are the ones AppKit only offers on a live, focused
    /// window, which no headless test has.
    static func prune(_ menu: NSMenu) {
        for item in menu.items.reversed() where isRetired(item) {
            menu.removeItem(item)
        }
        tidySeparators(in: menu)
    }

    private static func isRetired(_ item: NSMenuItem) -> Bool {
        if let action = item.action, retiredCommands.contains(action) { return true }
        // AutoFill offers to type a password or an address into a source file.
        // It is built from private selectors with no stable identifier, and it
        // arrives as a submenu that AppKit fills in only once it is opened — so
        // neither the command test above nor the submenu test below sees it,
        // and its own name is the one durable handle on it.
        let names = [item.title,
                     item.action.map(NSStringFromSelector) ?? "",
                     item.identifier?.rawValue ?? ""]
        if names.contains(where: { squeezed($0).contains("autofill") }) { return true }
        // A submenu goes when what it exists to offer has gone.
        return item.submenu?.items.contains(where: isRetired) ?? false
    }

    /// Lowercased with the spacing removed, so “AutoFill” and “Auto Fill” are
    /// the same word.
    private static func squeezed(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    /// Drops the separators the removals stranded: any at the very ends, and
    /// the second of any adjacent pair.
    private static func tidySeparators(in menu: NSMenu) {
        var index = 0
        var previousWasSeparator = true
        while index < menu.items.count {
            let isSeparator = menu.items[index].isSeparatorItem
            if isSeparator, previousWasSeparator {
                menu.removeItem(at: index)
                continue
            }
            previousWasSeparator = isSeparator
            index += 1
        }
        while let last = menu.items.last, last.isSeparatorItem {
            menu.removeItem(last)
        }
    }
}

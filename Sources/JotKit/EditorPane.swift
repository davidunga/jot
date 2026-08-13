import AppKit

enum LineEnding: String {
    case lf
    case crlf
    case cr

    var literal: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        case .cr: return "\r"
        }
    }

    var label: String {
        switch self {
        case .lf: return "LF"
        case .crlf: return "CRLF"
        case .cr: return "CR"
        }
    }
}

protocol EditorPaneDelegate: AnyObject {
    func editorPaneDidChangeState(_ pane: EditorPane)
    func editorPaneDidChangeSelection(_ pane: EditorPane)
}

/// One open document: its text stack, its view hierarchy, and everything the
/// tab bar and status bar need to describe it.
final class EditorPane: NSView, NSTextViewDelegate, NSTextStorageDelegate {

    weak var delegate: EditorPaneDelegate?

    let storage = NSTextStorage()
    let layoutManager = EditorLayoutManager()
    let container = NSTextContainer()
    let textView: EditorTextView
    let scrollView = NSScrollView()
    let gutter = GutterView()
    let highlighter: Highlighter

    private(set) var url: URL?
    private(set) var isDirty = false
    private(set) var lineEnding: LineEnding = .lf
    private(set) var encoding: String.Encoding = .utf8
    /// Resolved base direction of the document as a whole. Drives which side
    /// the gutter, scroller and window chrome live on.
    private(set) var documentDirection: TextDirection = .ltr

    var theme: Theme = .dark
    private var font: NSFont = EditorFont.monospaced(size: 13)
    private var ltrStyle = NSParagraphStyle.default
    private var rtlStyle = NSParagraphStyle.default

    private var lastEditedRange = NSRange(location: 0, length: 0)
    private var hasPendingEdit = false

    var language: Language {
        didSet {
            highlighter.language = language
            textView.indentUnit = language.indentUnit == "\t"
                ? "\t"
                : String(repeating: " ", count: Settings.shared.tabWidth)
            textView.lineCommentPrefix = language.commentPrefix
            highlightVisible()
            delegate?.editorPaneDidChangeState(self)
        }
    }

    var directionMode: DirectionMode {
        didSet {
            resolveDirection(rescanDocument: true)
            highlightVisible()
            delegate?.editorPaneDidChangeState(self)
        }
    }

    var title: String {
        url?.lastPathComponent ?? "Untitled"
    }

    var toolTipText: String {
        url?.path ?? "Unsaved document"
    }

    // MARK: - Construction

    init(theme: Theme) {
        self.theme = theme
        self.language = Languages.plain
        self.directionMode = .auto

        container.widthTracksTextView = true
        container.size = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.allowsNonContiguousLayout = true

        textView = EditorTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400),
                                  textContainer: container)
        highlighter = Highlighter(textStorage: storage,
                                  layoutManager: layoutManager,
                                  language: Languages.plain,
                                  theme: theme)

        super.init(frame: .zero)

        textView.pane = self
        textView.configureForCode()
        textView.delegate = self
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                  height: CGFloat.greatestFiniteMagnitude)
        textView.postsFrameChangedNotifications = true

        storage.delegate = self

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        scrollView.contentView.postsBoundsChangedNotifications = true

        gutter.pane = self

        addSubview(scrollView)
        addSubview(gutter)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(viewportChanged),
                           name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        center.addObserver(self, selector: #selector(viewportChanged),
                           name: NSView.frameDidChangeNotification, object: textView)
        center.addObserver(self, selector: #selector(settingsChanged),
                           name: .jotSettingsChanged, object: nil)

        applySettings()
        apply(theme: theme)
        resolveDirection(rescanDocument: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        let gutterWidth = Settings.shared.showsLineNumbers ? gutter.preferredWidth : 0
        gutter.isHidden = gutterWidth == 0
        gutter.isTrailing = documentDirection == .rtl

        if gutter.isTrailing {
            gutter.frame = NSRect(x: bounds.width - gutterWidth, y: 0,
                                  width: gutterWidth, height: bounds.height)
            scrollView.frame = NSRect(x: 0, y: 0,
                                      width: bounds.width - gutterWidth, height: bounds.height)
        } else {
            gutter.frame = NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
            scrollView.frame = NSRect(x: gutterWidth, y: 0,
                                      width: bounds.width - gutterWidth, height: bounds.height)
        }
        updateContainerWidth()
    }

    private func updateContainerWidth() {
        // An RTL document wraps to the window whatever the global preference
        // says: natural right-alignment needs a real right edge, and a
        // horizontally unbounded container has none. Mixed-direction lines
        // inside an LTR document are unaffected — they should stay inline with
        // the surrounding code, not fly off to the far margin.
        let wraps = Settings.shared.wrapsLines || documentDirection == .rtl
        scrollView.hasHorizontalScroller = !wraps
        textView.isHorizontallyResizable = !wraps
        container.widthTracksTextView = wraps
        if wraps {
            // The container sits inside the text view's inset, so its width is
            // the viewport minus that inset on both sides. Handing it the full
            // viewport width would push its trailing edge out past the view —
            // invisible in LTR, but in RTL the text starts at that edge and
            // would slide under the gutter.
            let inset = textView.textContainerInset.width
            container.size = NSSize(width: max(0, scrollView.contentSize.width - inset * 2),
                                    height: CGFloat.greatestFiniteMagnitude)
            textView.frame.size.width = scrollView.contentSize.width
        } else {
            container.size = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                    height: CGFloat.greatestFiniteMagnitude)
        }
    }

    // MARK: - Appearance & settings

    func apply(theme: Theme) {
        self.theme = theme
        textView.apply(theme: theme)
        scrollView.backgroundColor = theme.background
        gutter.theme = theme
        highlighter.theme = theme
        layoutManager.markerColor = theme.bidiMarker
        layoutManager.subtleMarkerColor = theme.muted
        rebuildTextAttributes()
        gutter.needsDisplay = true
        highlightVisible()
    }

    @objc private func settingsChanged() {
        applySettings()
        highlightVisible()
        needsLayout = true
    }

    private func applySettings() {
        let settings = Settings.shared
        font = EditorFont.monospaced(size: settings.fontSize)
        gutter.font = EditorFont.monospaced(size: max(9, settings.fontSize - 2))
        layoutManager.showsInvisibleMarks = settings.showsInvisibleMarks
        textView.indentUnit = language.indentUnit == "\t"
            ? "\t"
            : String(repeating: " ", count: settings.tabWidth)
        rebuildTextAttributes()
        needsLayout = true
        gutter.needsDisplay = true
    }

    /// Rebuilds the font, tab stops and the two paragraph styles, then
    /// re-applies them across the document.
    private func rebuildTextAttributes() {
        let advance = max(("0" as NSString).size(withAttributes: [.font: font]).width, 1)

        func makeStyle(_ direction: NSWritingDirection) -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            // `.natural` resolves against the paragraph's base direction, so
            // an RTL paragraph right-aligns without any extra bookkeeping.
            style.alignment = .natural
            style.baseWritingDirection = direction
            style.lineHeightMultiple = 1.28
            style.defaultTabInterval = advance * CGFloat(Settings.shared.tabWidth)
            style.tabStops = []
            return style
        }

        ltrStyle = makeStyle(.leftToRight)
        rtlStyle = makeStyle(.rightToLeft)

        let full = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.addAttribute(.font, value: font, range: full)
        storage.addAttribute(.foregroundColor, value: theme.foreground, range: full)
        storage.endEditing()

        textView.defaultParagraphStyle = ltrStyle
        textView.typingAttributes = [
            .font: font,
            .foregroundColor: theme.foreground,
            .paragraphStyle: documentDirection == .rtl ? rtlStyle : ltrStyle
        ]
        resolveDirection(rescanDocument: true)
    }

    // MARK: - Direction

    /// Resolves writing direction for the document and, in `.auto`, for each
    /// paragraph individually.
    func resolveDirection(rescanDocument: Bool) {
        let text = storage.string as NSString
        let full = NSRange(location: 0, length: text.length)

        switch directionMode {
        case .forceLTR:
            documentDirection = .ltr
            textView.baseWritingDirection = .leftToRight
            applyUniformStyle(ltrStyle, range: full)

        case .forceRTL:
            documentDirection = .rtl
            textView.baseWritingDirection = .rightToLeft
            applyUniformStyle(rtlStyle, range: full)

        case .auto:
            let detected = BiDi.documentDirection(in: text)
            documentDirection = detected == .rtl ? .rtl : .ltr
            textView.baseWritingDirection = documentDirection == .rtl ? .rightToLeft : .leftToRight
            if rescanDocument {
                // Paragraph-by-paragraph resolution is the interesting case but
                // it is O(document); on very large files fall back to a single
                // base direction rather than stalling the open.
                if text.length > 2_000_000 || !BiDi.containsRTL(in: text, range: full) {
                    applyUniformStyle(documentDirection == .rtl ? rtlStyle : ltrStyle, range: full)
                } else {
                    applyParagraphDirections(in: full)
                }
            }
        }

        // Only the gutter follows the document. The window chrome — tab bar,
        // status bar, scroller — stays left-to-right regardless, so the app
        // does not rearrange itself around whatever file happens to be open.
        gutter.isTrailing = documentDirection == .rtl
        needsLayout = true
        gutter.needsDisplay = true
    }

    private func applyUniformStyle(_ style: NSParagraphStyle, range: NSRange) {
        guard range.length > 0 else { return }
        storage.beginEditing()
        storage.addAttribute(.paragraphStyle, value: style, range: range)
        storage.endEditing()
    }

    /// Rule P2/P3 per paragraph: the first strong character decides. A line of
    /// Swift stays LTR; a Hebrew comment on the next line lays out RTL, with
    /// its punctuation in the right places.
    private func applyParagraphDirections(in range: NSRange) {
        let text = storage.string as NSString
        guard text.length > 0 else { return }
        let block = text.paragraphRange(for: NSRange(location: min(range.location, text.length),
                                                     length: min(range.length, text.length - min(range.location, text.length))))
        guard block.length > 0 else { return }

        let fallback = documentDirection == .rtl ? rtlStyle : ltrStyle
        storage.beginEditing()
        var cursor = block.location
        let end = NSMaxRange(block)
        while cursor < end {
            let paragraph = text.paragraphRange(for: NSRange(location: cursor, length: 0))
            let direction = BiDi.firstStrongDirection(in: text, range: paragraph)
            let style: NSParagraphStyle
            switch direction {
            case .rtl: style = rtlStyle
            case .ltr: style = ltrStyle
            case .neutral: style = fallback
            }
            let existing = storage.attribute(.paragraphStyle, at: paragraph.location,
                                             effectiveRange: nil) as? NSParagraphStyle
            // Identity check: the styles are shared singletons, so this skips
            // a relayout on every keystroke in an unchanged paragraph.
            if existing !== style {
                storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
            }
            cursor = max(NSMaxRange(paragraph), cursor + 1)
        }
        storage.endEditing()
    }

    /// Direction of the paragraph the caret is in, for the status bar.
    var caretParagraphDirection: TextDirection {
        let text = storage.string as NSString
        guard text.length > 0 else { return documentDirection }
        let caret = min(textView.selectedRange().location, text.length)
        let paragraph = text.paragraphRange(for: NSRange(location: caret, length: 0))
        let direction = BiDi.firstStrongDirection(in: text, range: paragraph)
        return direction == .neutral ? documentDirection : direction
    }

    // MARK: - Highlighting

    @objc private func viewportChanged() {
        highlightVisible()
        gutter.needsDisplay = true
    }

    func highlightVisible() {
        guard let container = textView.textContainer else { return }
        let visible = scrollView.contentView.bounds
        guard visible.height > 0 else { return }
        // One screen of margin above and below keeps fast scrolling smooth.
        let padded = visible.insetBy(dx: 0, dy: -visible.height)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: padded, in: container)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        highlighter.highlight(charRange: charRange)
    }

    // MARK: - Document I/O

    func loadDocument(from url: URL) throws {
        var usedEncoding = String.Encoding.utf8
        let contents: String
        do {
            contents = try String(contentsOf: url, usedEncoding: &usedEncoding)
        } catch {
            let data = try Data(contentsOf: url)
            if let decoded = String(data: data, encoding: .utf8) {
                contents = decoded
                usedEncoding = .utf8
            } else if let decoded = String(data: data, encoding: .isoLatin1) {
                contents = decoded
                usedEncoding = .isoLatin1
            } else {
                throw error
            }
        }

        if contents.contains("\r\n") {
            lineEnding = .crlf
        } else if contents.contains("\r") {
            lineEnding = .cr
        } else {
            lineEnding = .lf
        }
        encoding = usedEncoding

        let normalized = lineEnding == .lf
            ? contents
            : contents.replacingOccurrences(of: "\r\n", with: "\n")
                      .replacingOccurrences(of: "\r", with: "\n")

        setContents(normalized)
        self.url = url
        isDirty = false
        language = Languages.detect(url: url, contents: normalized)
        textView.undoManager?.removeAllActions()
        delegate?.editorPaneDidChangeState(self)
    }

    func setContents(_ text: String) {
        let full = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.replaceCharacters(in: full, with: text)
        storage.setAttributes([
            .font: font,
            .foregroundColor: theme.foreground,
            .paragraphStyle: ltrStyle
        ], range: NSRange(location: 0, length: storage.length))
        storage.endEditing()

        highlighter.reloadDocument()
        resolveDirection(rescanDocument: true)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scroll(.zero)
        highlightVisible()
        gutter.needsDisplay = true
    }

    @discardableResult
    func save(to target: URL? = nil) throws -> URL {
        guard let destination = target ?? url else {
            throw CocoaError(.fileNoSuchFile)
        }
        var text = storage.string
        if lineEnding != .lf {
            text = text.replacingOccurrences(of: "\n", with: lineEnding.literal)
        }
        try text.write(to: destination, atomically: true, encoding: encoding)
        url = destination
        isDirty = false
        if language.id == "plain" {
            language = Languages.detect(url: destination, contents: storage.string)
        }
        delegate?.editorPaneDidChangeState(self)
        return destination
    }

    // MARK: - Navigation

    func goToLine(_ line: Int) {
        let index = highlighter.lineIndex
        let clamped = min(max(line - 1, 0), index.lineCount - 1)
        let range = index.contentRange(clamped, totalLength: storage.length)
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
        textView.scrollRangeToVisible(range)
        textView.window?.makeFirstResponder(textView)
    }

    func focus() {
        window?.makeFirstResponder(textView)
    }

    /// 1-based line and column of the caret, plus selection length.
    var caretPosition: (line: Int, column: Int, selection: Int) {
        let index = highlighter.lineIndex
        let selection = textView.selectedRange()
        let location = min(selection.location, storage.length)
        let line = index.lineNumber(at: location)
        let column = location - index.starts[min(line, index.lineCount - 1)]
        return (line + 1, column + 1, selection.length)
    }

    // MARK: - NSTextStorageDelegate

    func textStorage(_ textStorage: NSTextStorage,
                     didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange,
                     changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        highlighter.textDidChange(editedRange: editedRange, delta: delta)
        lastEditedRange = editedRange
        hasPendingEdit = true
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        isDirty = true
        if hasPendingEdit {
            hasPendingEdit = false
            if directionMode == .auto {
                applyParagraphDirections(in: lastEditedRange)
                // A newly typed strong character can flip the whole document's
                // base direction when the file had none before.
                let detected = BiDi.documentDirection(in: storage.string as NSString)
                let resolved: TextDirection = detected == .rtl ? .rtl : .ltr
                if resolved != documentDirection {
                    resolveDirection(rescanDocument: false)
                }
            }
        }
        highlightVisible()
        gutter.needsDisplay = true
        needsLayout = true
        delegate?.editorPaneDidChangeState(self)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        gutter.needsDisplay = true
        delegate?.editorPaneDidChangeSelection(self)
    }
}

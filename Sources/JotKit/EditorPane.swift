import AppKit
import CryptoKit

/// What the user has agreed to when a save would otherwise be refused. Each yes
/// is to what they were shown; if that has changed since, they are asked again.
struct SaveConsent {
    /// Write a file that cannot be reproduced exactly.
    var inexact = false
    /// Change the encoding to UTF-8.
    var utf8 = false
    /// Replace this version of the document's file, or put back an absent one.
    var replacing: DiskState?
    /// Where to save instead, and what is to be replaced there.
    var destination: Destination?
    /// Write to the file that the chosen link leads to.
    var throughLink = false
}

protocol EditorPaneDelegate: AnyObject {
    func editorPaneDidChangeState(_ pane: EditorPane)
    func editorPaneDidChangeSelection(_ pane: EditorPane)
    func editorPane(_ pane: EditorPane, autosaveDidFail error: Error)
    /// The file was changed elsewhere while this tab has edits of its own.
    func editorPaneDidFindConflict(_ pane: EditorPane)
    /// The file has grown past what is opened without asking.
    func editorPaneShouldLoadLargeFile(_ pane: EditorPane) -> Bool
}

/// Whether a document's file is there to be read. Separate from having unsaved
/// edits: a clean document can lose its file, and stays readable.
enum FileState {
    case present, missing, replacedByLink, unreadable, notText, tooLarge

    var note: String? {
        switch self {
        case .present: return nil
        case .missing: return "File is missing"
        case .replacedByLink: return "File was replaced by a link"
        case .unreadable: return "File cannot be read"
        case .notText: return "File is no longer text"
        case .tooLarge: return "File has grown very large"
        }
    }

    init(_ error: Error) {
        switch error {
        case CocoaError.fileReadNoSuchFile, SaveProblem.missing: self = .missing
        case SaveProblem.redirected: self = .replacedByLink
        case is OpenProblem: self = .notText
        default: self = .unreadable
        }
    }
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
    /// Each document's own. A text view otherwise borrows its window's, and
    /// undoing in one tab would then reach into the others.
    private let documentUndoManager = UndoManager()

    /// The file itself, never a link to it.
    private(set) var url: URL?
    private(set) var isDirty = false
    private(set) var endings = LineEndings()
    private(set) var format = TextFormat()

    /// What the file held when it was last read or written here. A save goes
    /// ahead only while it still does.
    private var diskRevision: SHA256.Digest?
    private(set) var fileIdentity: TextFile.Identity?
    private var isExact = true
    private(set) var fileState: FileState = .present {
        didSet { if fileState != oldValue { delegate?.editorPaneDidChangeState(self) } }
    }
    private var fileWatch: DispatchSourceFileSystemObject?
    /// The file was not there a moment ago. Said only if it still is not at the
    /// next look, since some programs save by deleting first.
    private var suspectsMissing = false
    private var pendingDiskCheck: DispatchWorkItem?
    /// The outside revision already asked about, so that it is asked about once.
    private var reportedRevision: SHA256.Digest?
    /// A large file was opened here, or agreed to since.
    private var acceptsLarge = false
    private var hasAskedAboutSize = false
    private var watchedIdentity: TextFile.Identity?
    /// Looks again at a file that cannot be read, less and less often.
    private var retry: DispatchWorkItem?
    private var retryDelay: TimeInterval = 1

    /// Where untitled work is mirrored. Injectable so tests can point a pane at
    /// a scratch directory instead of the user's Application Support folder.
    var draftStore: DraftStore = .shared
    /// Resolved base direction of the document as a whole. Drives which side
    /// the gutter, scroller and window chrome live on.
    private(set) var documentDirection: TextDirection = .ltr

    var theme: Theme = .dark
    private var font: NSFont = EditorFont.monospaced(size: 13)
    private var ltrStyle = NSParagraphStyle.default
    private var rtlStyle = NSParagraphStyle.default
    /// The font and tab width the text is currently set in.
    private var builtFor: (font: NSFont, tabWidth: Int)?

    private var lastEditedRange = NSRange(location: 0, length: 0)
    private var hasPendingEdit = false

    /// Marks a paragraph whose direction was set by hand. It is kept on the
    /// text so that it moves with it, and lasts as long as the tab: plain text
    /// has nowhere to save it.
    private static let paragraphDirectionKey = NSAttributedString.Key("JotParagraphDirection")
    private var hasParagraphDirections = false

    /// The text as it exists wherever the document is stored — the file on disk
    /// for a saved document, the empty string for one that has never been
    /// saved. `isDirty` is this compared against the buffer, so undoing an edit
    /// (or retyping the original by hand) genuinely clears the mark.
    private var savedContents: NSString = ""

    /// Quiet period after the last edit before an autosave runs…
    private static let autosaveDelay: TimeInterval = 2
    /// …and the longest an edit may sit unwritten while the user keeps typing
    /// without ever pausing for that long.
    private static let autosaveMaxDelay: TimeInterval = 15

    private var autosaveTimer: Timer?
    private var autosaveDeadline: Date?
    private var autosaveFailureReported = false

    /// Why the last automatic write failed, until one succeeds.
    private(set) var lastFailure: Error?
    /// Set once the document is closed: nothing is written from then on, so a
    /// late flush cannot bring back what the user has thrown away.
    private(set) var isRetired = false

    /// Settled when the first write is attempted, so that retries after a
    /// failure land on the same file.
    private var draftID: String?
    private var draftCreatedAt = Date().timeIntervalSince1970
    /// The text now in the editor has not reached the draft store. An earlier
    /// version of it being there does not count.
    private var draftNeedsWrite = false
    private var draftMetadataNeedsWrite = false

    var language: Language {
        didSet {
            highlighter.language = language
            applyLanguageRules()
            highlightVisible()
            draftMetadataDidChange()
            delegate?.editorPaneDidChangeState(self)
        }
    }

    var directionMode: DirectionMode {
        didSet {
            resolveDirection(rescanDocument: true)
            highlightVisible()
            draftMetadataDidChange()
            delegate?.editorPaneDidChangeState(self)
        }
    }

    var title: String {
        url?.lastPathComponent ?? "Untitled"
    }

    /// What tells one untitled document from another: the first line with
    /// anything on it.
    private func openingLine(limit: Int) -> String? {
        // Read from a bounded prefix — this runs on every chrome refresh, and
        // a pasted buffer can be a single enormous line.
        let text = storage.string as NSString
        let head = text.substring(with: NSRange(location: 0, length: min(text.length, 200)))
        let visible = head.unicodeScalars.filter { $0 == "\u{A0}" || BiDi.invisibleName($0.value) == nil }
        guard let line = String(String.UnicodeScalarView(visible)).split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty }) else { return nil }
        return line.count <= limit ? line
            : line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    var toolTipText: String {
        if let url { return [url.path, fileState.note].compactMap { $0 }.joined(separator: "\n") }
        return openingLine(limit: 80) ?? "Unsaved document"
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
        // Switching away from Edt is as good a moment to write as a pause in
        // typing, and a more likely one to precede the app going away.
        center.addObserver(self, selector: #selector(applicationDidBecomeActive),
                           name: NSApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(applicationWillResignActive),
                           name: NSApplication.willResignActiveNotification, object: nil)

        applySettings()
        apply(theme: theme)
        resolveDirection(rescanDocument: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    deinit {
        autosaveTimer?.invalidate()
        fileWatch?.cancel()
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
        // Turning autosave on should not wait for the next keystroke to take
        // effect on a document that is already dirty.
        if isDirty { scheduleAutosave() }
    }

    @objc private func applicationDidBecomeActive() {
        scheduleDiskCheck()
    }

    @objc private func applicationWillResignActive() {
        flushAutosave()
    }

    private func applySettings() {
        let settings = Settings.shared
        font = EditorFont.monospaced(size: settings.fontSize)
        gutter.font = EditorFont.monospaced(size: max(9, settings.fontSize - 2))
        layoutManager.showsInvisibleMarks = settings.showsInvisibleMarks
        applyLanguageRules()
        rebuildTextAttributes()
        needsLayout = true
        gutter.needsDisplay = true
    }

    /// Pushes the language's editing rules into the text view. Called for a
    /// change of language and for a change of settings alike — the indent unit
    /// is the one rule that depends on both.
    private func applyLanguageRules() {
        let settings = Settings.shared
        textView.indentUnit = settings.insertsSpaces || language.forbidsTabIndent
            ? String(repeating: " ", count: settings.tabWidth)
            : "\t"
        textView.lineCommentPrefix = language.commentPrefix
        textView.colonOpensBlock = language.colonOpensBlock
    }

    /// How much taller than the font's own line height each line is set. The
    /// slack is what gives the text room to breathe.
    private static let lineHeightRatio: CGFloat = 1.28

    /// Rebuilds the font, tab stops and the two paragraph styles, then
    /// re-applies them across the document.
    private func rebuildTextAttributes() {
        // A new theme is only a new colour. Setting the font again would undo
        // every substitute AppKit has put in for characters it lacks, and in a
        // large document those are slow to find.
        let tabWidth = Settings.shared.tabWidth
        if let builtFor, builtFor.font == font, builtFor.tabWidth == tabWidth {
            storage.addAttribute(.foregroundColor, value: theme.foreground,
                                 range: NSRange(location: 0, length: storage.length))
            textView.typingAttributes[.foregroundColor] = theme.foreground
            return
        }
        builtFor = (font, tabWidth)

        let advance = max(("0" as NSString).size(withAttributes: [.font: font]).width, 1)
        layoutManager.characterAdvance = advance

        // TextKit puts every point of `lineHeightMultiple`'s slack *above* the
        // text, which leaves each line's glyphs sitting on the floor of their
        // fragment — and so leaves the selection band, the caret and the
        // gutter's numbers all riding high above the words they belong to.
        // Splitting the same slack between the multiplier and `lineSpacing`
        // puts half above the line and half below it, which centres the text
        // in its fragment and spares everything drawn against that fragment
        // from having to compensate.
        let slack = layoutManager.defaultLineHeight(for: font) * (Self.lineHeightRatio - 1)

        func makeStyle(_ direction: NSWritingDirection) -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            // `.natural` resolves against the paragraph's base direction, so
            // an RTL paragraph right-aligns without any extra bookkeeping.
            style.alignment = .natural
            style.baseWritingDirection = direction
            style.lineHeightMultiple = 1 + (Self.lineHeightRatio - 1) / 2
            style.lineSpacing = slack / 2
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
            applyUniformStyle(ltrStyle, range: full)

        case .forceRTL:
            documentDirection = .rtl
            applyUniformStyle(rtlStyle, range: full)

        case .auto:
            let detected = BiDi.documentDirection(in: text)
            documentDirection = detected == .rtl ? .rtl : .ltr
            if rescanDocument {
                // Paragraph-by-paragraph resolution is the interesting case but
                // it is O(document) — some 35 ms per million characters, once
                // per open — so text with no RTL in it is spared.
                if hasParagraphDirections || BiDi.containsRTL(in: text, range: full) {
                    applyParagraphDirections(in: full)
                } else {
                    applyUniformStyle(documentDirection == .rtl ? rtlStyle : ltrStyle, range: full)
                }
            }
        }

        // Every paragraph has its style by now, so this is for one with nothing
        // in it. The text view's own `baseWritingDirection` would go through
        // the whole text again, replacing each style with a copy.
        let style = documentDirection == .rtl ? rtlStyle : ltrStyle
        textView.defaultParagraphStyle = style
        let caret = min(textView.selectedRange().location, text.length)
        if text.paragraphRange(for: NSRange(location: caret, length: 0)).length == 0,
           directionMode != .auto || textView.typingAttributes[Self.paragraphDirectionKey] == nil {
            textView.typingAttributes[.paragraphStyle] = style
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

    private func style(for direction: TextDirection, fallback: NSParagraphStyle) -> NSParagraphStyle {
        switch direction {
        case .rtl: return rtlStyle
        case .ltr: return ltrStyle
        case .neutral: return fallback
        }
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
        // Opened only once there is something to change: even an empty edit
        // makes the layout manager measure the whole paragraph again.
        var isEditing = false
        var cursor = block.location
        let end = NSMaxRange(block)
        while cursor < end {
            let paragraph = text.paragraphRange(for: NSRange(location: cursor, length: 0))
            let direction = (hasParagraphDirections ? chosenDirection(of: paragraph) : nil)
                ?? BiDi.firstStrongDirection(in: text, range: paragraph)
            let style = style(for: direction, fallback: fallback)
            let existing = storage.attribute(.paragraphStyle, at: paragraph.location,
                                             effectiveRange: nil) as? NSParagraphStyle
            // Identity check: the styles are shared singletons, so this skips
            // a relayout on every keystroke in an unchanged paragraph.
            if existing !== style {
                if !isEditing { storage.beginEditing() }
                isEditing = true
                storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
            }
            cursor = max(NSMaxRange(paragraph), cursor + 1)
        }
        if isEditing { storage.endEditing() }
    }

    /// Gives the selected paragraphs a direction of their own, or with nil
    /// returns them to following their text.
    func setParagraphDirection(_ direction: TextDirection?) {
        guard directionMode == .auto else { return }
        let text = storage.string as NSString
        let value = direction == .rtl ? 1 : 0
        if direction != nil { hasParagraphDirections = true }

        storage.beginEditing()
        for selection in textView.selectedRanges {
            let paragraphs = text.paragraphRange(for: selection.rangeValue)
            storage.removeAttribute(Self.paragraphDirectionKey, range: paragraphs)
            if direction != nil {
                storage.addAttribute(Self.paragraphDirectionKey, value: value, range: paragraphs)
            }
        }
        storage.endEditing()
        for selection in textView.selectedRanges {
            applyParagraphDirections(in: selection.rangeValue)
        }

        // For what is typed next, which on an empty line is all there is.
        textView.typingAttributes[Self.paragraphDirectionKey] = direction == nil ? nil : value
        let resolved = direction ?? documentDirection
        textView.typingAttributes[.paragraphStyle] = resolved == .rtl ? rtlStyle : ltrStyle
        gutter.needsDisplay = true
        textView.needsDisplay = true
    }

    /// The direction set by hand at the caret, if there is one.
    var paragraphDirection: TextDirection? {
        guard hasParagraphDirections else { return nil }
        let paragraph = (storage.string as NSString).paragraphRange(for: textView.selectedRange())
        guard paragraph.length > 0 else {
            return Self.direction(textView.typingAttributes[Self.paragraphDirectionKey])
        }
        return chosenDirection(of: paragraph)
    }

    /// A plain text view keeps typing with the same attributes wherever the
    /// caret goes, and would carry a direction set by hand to other paragraphs.
    private func typeInDirectionOfParagraph() {
        let text = storage.string as NSString
        let caret = textView.selectedRange().location
        guard caret <= text.length else { return }
        var paragraph = text.paragraphRange(for: NSRange(location: caret, length: 0))
        // A new last line goes on as the one before it.
        if paragraph.length == 0, caret > 0 {
            paragraph = text.paragraphRange(for: NSRange(location: caret - 1, length: 0))
        }
        textView.typingAttributes[Self.paragraphDirectionKey] =
            chosenDirection(of: paragraph).map { $0 == .rtl ? 1 : 0 }
    }

    private static func direction(_ value: Any?) -> TextDirection? {
        (value as? Int).map { $0 == 1 ? .rtl : .ltr }
    }

    /// Looks through the whole paragraph, since text put in at the very start
    /// of it arrives without the mark.
    private func chosenDirection(of paragraph: NSRange) -> TextDirection? {
        var found: TextDirection?
        storage.enumerateAttribute(Self.paragraphDirectionKey, in: paragraph) { value, _, stop in
            guard let direction = Self.direction(value) else { return }
            found = direction
            stop.pointee = true
        }
        return found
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
        let file = try TextFile.resolve(url)
        show(try TextFile.read(file), from: file)
    }

    /// Takes on what was read from `file`, which is past any links.
    func show(_ contents: TextFile.Contents, from file: URL) {
        endings = contents.endings
        format = contents.format
        diskRevision = contents.revision
        isExact = contents.isExact
        fileIdentity = contents.identity ?? TextFile.Identity(of: file)
        acceptsLarge = contents.isLarge
        hasAskedAboutSize = false

        setContents(contents.text)
        url = file
        fileState = .present
        suspectsMissing = false
        OpenDocuments.shared.add(self)
        discardDraft()
        markClean()
        language = Languages.detect(url: file, contents: contents.text)
        watchFile()
        documentUndoManager.removeAllActions()
        delegate?.editorPaneDidChangeState(self)
    }

    /// Follows the file to where it has been moved. The revision check still
    /// stands between this document and whatever is there now.
    func fileDidMove(to url: URL) {
        self.url = url
        autosaveFailureReported = false
        watchFile()
        scheduleDiskCheck()
        delegate?.editorPaneDidChangeState(self)
    }

    /// Reopens a document from the draft store as an untitled tab. The clean
    /// baseline stays empty: a draft has never been saved anywhere the user can
    /// see, so it comes back still marked unsaved.
    func restore(draft: DraftStore.Draft) {
        setContents(draft.text)
        draftID = draft.id
        draftCreatedAt = draft.createdAt
        savedContents = ""
        updateDirtyState()
        language = Languages.named(draft.languageID) ?? Languages.plain
        directionMode = DirectionMode(rawValue: draft.direction) ?? .auto
        draftNeedsWrite = false
        draftMetadataNeedsWrite = false
        documentUndoManager.removeAllActions()
        delegate?.editorPaneDidChangeState(self)
    }

    func setContents(_ text: String) {
        hasParagraphDirections = false
        let full = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.replaceCharacters(in: full, with: styled(text))
        storage.endEditing()

        highlighter.reloadDocument()
        resolveDirection(rescanDocument: true)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scroll(.zero)
        highlightVisible()
        gutter.needsDisplay = true
    }

    /// `text` with its attributes, and for text with RTL in it the fonts that
    /// stand in for characters the editor's own lacks. AppKit would find those
    /// itself on first display, but by splitting one long list of runs in two
    /// over and over: 22 seconds for 10 MB. In pieces it takes under two.
    func styled(_ text: String) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: theme.foreground, .paragraphStyle: ltrStyle
        ]
        let source = text as NSString
        guard directionMode == .auto,
              BiDi.containsRTL(in: source, range: NSRange(location: 0, length: source.length)) else {
            return NSAttributedString(string: text, attributes: attributes)
        }
        let fallback = BiDi.documentDirection(in: source) == .rtl ? rtlStyle : ltrStyle
        let result = NSMutableAttributedString()
        var start = 0
        while start < source.length {
            autoreleasepool {
                let last = min(start + 16_384, source.length) - 1
                let end = NSMaxRange(source.paragraphRange(for: NSRange(location: last, length: 0)))
                let piece = NSMutableAttributedString(
                    string: source.substring(with: NSRange(location: start, length: end - start)),
                    attributes: attributes)
                let characters = piece.string as NSString
                var line = 0
                while line < characters.length {
                    let paragraph = characters.paragraphRange(for: NSRange(location: line, length: 0))
                    let style = style(for: BiDi.firstStrongDirection(in: characters, range: paragraph),
                                      fallback: fallback)
                    if style !== ltrStyle { piece.addAttribute(.paragraphStyle, value: style, range: paragraph) }
                    line = NSMaxRange(paragraph)
                }
                piece.fixAttributes(in: NSRange(location: 0, length: piece.length))
                result.append(piece)
                start = end
            }
        }
        return result
    }

    /// Where the document's file is now. Usually `url`; but if a link has been
    /// put there, only where it leads to that same file.
    private func ownFile(_ url: URL) throws -> URL {
        let file = TextFile.canonical(url)
        guard TextFile.isLink(url) || file.path != url.path,
              TextFile.Identity(of: url, followingLinks: false) != nil else { return url }
        guard let fileIdentity, TextFile.Identity(of: file) == fileIdentity else {
            throw SaveProblem.redirected
        }
        return file
    }

    /// Whether `file`, a path past any links, is this document's: it is where the
    /// document looks for its file, or it is that file under a new name.
    func isShowing(_ file: URL, _ identity: TextFile.Identity?) -> Bool {
        guard let url else { return false }
        let own = try? ownFile(url)
        if let own {
            if own.path == file.path { return true }
            // Another file is at the document's path now. It took the document
            // along, and this one is an earlier version.
            if let there = TextFile.Identity(of: own, followingLinks: false) { return there == identity }
        }
        return identity != nil && fileIdentity == identity
    }

    /// Writes the document to its own file, or to `target`. Throws a
    /// `SaveProblem`, with nothing written, where going ahead needs a decision.
    @discardableResult
    func save(to target: URL? = nil, consent: SaveConsent = SaveConsent()) throws -> URL {
        let isOwnFile: Bool
        let file: URL
        var expected: [DiskState]
        let selected = try target.map(TextFile.resolve)
        if let approved = consent.destination, approved.path != selected?.path {
            throw SaveProblem.destinationChanged
        }
        if let url, selected.map({ isShowing($0, TextFile.Identity(of: $0)) }) ?? true {
            isOwnFile = true
            file = try ownFile(url)
            if file.path != url.path, OpenDocuments.shared.pane(showing: file, excluding: self) != nil {
                throw SaveProblem.openElsewhere
            }
            expected = [diskRevision.map(DiskState.revision), consent.replacing].compactMap { $0 }
        } else if let target, let selected {
            isOwnFile = false
            file = selected
            expected = [consent.destination?.state ?? DiskState(at: file)]
            if OpenDocuments.shared.pane(showing: file, excluding: self) != nil {
                throw SaveProblem.openElsewhere
            }
            // Agreeing to replace a link is not agreeing to replace this.
            if TextFile.isLink(target), !consent.throughLink {
                throw SaveProblem.link(to: file.path)
            }
        } else {
            throw CocoaError(.fileNoSuchFile)
        }
        let newFormat = consent.utf8 ? TextFormat() : format
        if isOwnFile, !isExact, !consent.inexact, !consent.utf8 {
            throw SaveProblem.inexact
        }

        let text = storage.string.native
        let newEndings = endings.realigned(from: savedContents as String, to: text)
        guard let data = newFormat.encode(newEndings.apply(to: text)) else {
            throw SaveProblem.notEncodable
        }
        do {
            try TextFile.write(data, format: newFormat, to: file, expecting: expected)
        } catch is SaveProblem where !isOwnFile {
            throw SaveProblem.destinationChanged
        }

        url = file
        endings = newEndings
        format = newFormat
        diskRevision = SHA256.hash(data: data)
        fileIdentity = TextFile.Identity(of: file)
        isExact = true
        fileState = .present
        suspectsMissing = false
        hasAskedAboutSize = false
        OpenDocuments.shared.add(self)
        watchFile()
        markClean()
        // The document lives somewhere real now, so the draft mirror is dead
        // weight — and would otherwise reappear as a duplicate untitled tab.
        discardDraft()
        if language.id == "plain" {
            language = Languages.detect(url: file, contents: storage.string)
        }
        delegate?.editorPaneDidChangeState(self)
        return file
    }

    // MARK: - Changes made elsewhere

    /// Watches the file itself. Most programs save by putting a new file in the
    /// old one's place, so the watch is set again after everything it reports.
    /// With no file there, watches the nearest folder there is for its return.
    private func watchFile() {
        guard let url, !isRetired else { return }
        var descriptor = open(url.path, O_EVTONLY)
        // Without permission to read, a file cannot be watched afresh, but a
        // watch from before still sees the permission come back, if this is
        // still the file it is on.
        if descriptor < 0, errno == EACCES, fileWatch != nil, let watchedIdentity,
           watchedIdentity == TextFile.Identity(of: url) { return }
        fileWatch?.cancel()
        fileWatch = nil

        let isFolder = descriptor < 0
        watchedIdentity = isFolder ? nil : TextFile.Identity(of: url)
        var folder = url
        while descriptor < 0, folder.path != "/" {
            folder.deleteLastPathComponent()
            descriptor = open(folder.path, O_EVTONLY)
        }
        guard descriptor >= 0 else { return }
        let watched = descriptor
        let watch = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: watched, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main)
        watch.setEventHandler { [weak self] in
            // Other files come and go in a folder; they must not put this off.
            if isFolder, self?.pendingDiskCheck != nil { return }
            self?.scheduleDiskCheck()
        }
        watch.setCancelHandler { close(watched) }
        watch.resume()
        fileWatch = watch
    }

    /// A moment later, to let whoever is writing finish.
    private func scheduleDiskCheck(after delay: TimeInterval = 0.3) {
        guard url != nil, !isRetired else { return }
        pendingDiskCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            self?.pendingDiskCheck = nil
            // A question waits until the user is here and not answering another.
            let isBusy = NSApplication.shared.modalWindow != nil
                || RunLoop.main.currentMode == .eventTracking   // a menu is open
            self?.checkDisk(canAsk: NSApplication.shared.isActive && !isBusy)
            if isBusy { self?.scheduleDiskCheck(after: 1) }
        }
        pendingDiskCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: check)
    }

    /// Catches up with the file. With no edits here the new text is simply
    /// shown; otherwise it is for the user to say which version to keep.
    func checkDisk(canAsk: Bool = true) {
        guard let url, !isRetired else { return }
        guard !textView.hasMarkedText() else { return scheduleDiskCheck(after: 1) }
        watchFile()
        let data: Data
        do {
            let file = try ownFile(url)
            if file.path != url.path {
                guard OpenDocuments.shared.pane(showing: file, excluding: self) == nil else {
                    throw SaveProblem.redirected
                }
                return fileDidMove(to: file)
            }
            if !acceptsLarge, TextFile.size(of: file) > TextFile.largeSize {
                fileState = .tooLarge
                guard canAsk, !hasAskedAboutSize else { return }
                hasAskedAboutSize = true
                if isDirty {
                    delegate?.editorPaneDidFindConflict(self)
                    return
                }
                guard delegate?.editorPaneShouldLoadLargeFile(self) ?? false else { return }
                acceptsLarge = true
            }
            // Which file is here is kept up to date even when what it holds is
            // not taken on. An earlier one, moved aside, is no longer this
            // document's, though its contents may be the same.
            (data, fileIdentity) = try TextFile.data(at: file)
        } catch {
            let state = FileState(error)
            if state == .missing, fileState == .present, !suspectsMissing {
                suspectsMissing = true
                scheduleDiskCheck(after: 0.5)
            } else {
                fileState = state
            }
            if state == .unreadable { lookAgainLater() }
            return
        }
        suspectsMissing = false
        retry?.cancel()
        retryDelay = 1

        let revision = SHA256.hash(data: data)
        guard revision != diskRevision else {
            guard fileState != .present else { return }
            fileState = .present
            autosaveFailureReported = false
            if isDirty { scheduleAutosave() }
            return
        }
        // What is here is all there is to go on if the new file is not text.
        var incoming = try? TextFile.contents(of: data, at: url)
        incoming?.identity = fileIdentity
        // By the code unit: Swift takes an accented letter and its decomposed
        // form for equal, and here they are different text.
        let isSameText = incoming.map { $0.text.utf8.elementsEqual(storage.string.native.utf8) } ?? false
        if let incoming, incoming.isLarge, !acceptsLarge, !isDirty {
            fileState = .tooLarge
            guard canAsk, revision != reportedRevision else { return }
            reportedRevision = revision
            guard delegate?.editorPaneShouldLoadLargeFile(self) ?? false else { return }
        }
        fileState = incoming == nil ? .notText : .present
        if let incoming, !isDirty || isSameText {
            replaceContents(with: incoming, from: url)
        } else if isDirty, canAsk, revision != reportedRevision {
            reportedRevision = revision
            delegate?.editorPaneDidFindConflict(self)
        }
    }

    /// For a file that cannot be read and so may not be watched either.
    private func lookAgainLater() {
        retry?.cancel()
        let check = DispatchWorkItem { [weak self] in self?.scheduleDiskCheck(after: 0) }
        retry = check
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: check)
        retryDelay = min(retryDelay * 2, 30)
    }

    /// Reads the file again, keeping the user's place in it.
    func reload() throws {
        guard let url else { return }
        let file = try ownFile(url)
        replaceContents(with: try TextFile.read(file), from: file)
    }

    private func replaceContents(with contents: TextFile.Contents, from file: URL) {
        let selection = textView.selectedRange()
        let origin = scrollView.contentView.bounds.origin
        let chosen = language
        show(contents, from: file)
        if language.id != chosen.id { language = chosen }
        let location = min(selection.location, storage.length)
        textView.setSelectedRange(NSRange(location: location,
                                          length: min(selection.length, storage.length - location)))
        textView.scroll(origin)
        highlightVisible()
    }

    // MARK: - Dirty state

    /// Records the current text as what is on disk. Everything after this is
    /// measured against it.
    private func markClean() {
        // An explicit copy: `storage.string` can hand back the storage's own
        // mutable backing string, which would then track every later edit.
        savedContents = NSString(string: storage.string)
        isDirty = false
        lastFailure = nil
        autosaveFailureReported = false
        reportedRevision = nil
    }

    private func updateDirtyState() {
        let text = storage.string as NSString
        // Compared byte for byte rather than "has been edited at all": undo it,
        // or retype the original by hand, and the document is clean again. The
        // length test keeps the usual case — text got longer or shorter — free.
        isDirty = text.length != savedContents.length || !text.isEqual(savedContents)
    }

    // MARK: - Autosave

    /// Debounced: each edit pushes the write back, but never past
    /// `autosaveMaxDelay` from the first unwritten one, so an uninterrupted
    /// burst of typing still reaches disk.
    private func scheduleAutosave() {
        let now = Date()
        let deadline = autosaveDeadline ?? now.addingTimeInterval(EditorPane.autosaveMaxDelay)
        autosaveDeadline = deadline

        autosaveTimer?.invalidate()
        let timer = Timer(fire: min(now.addingTimeInterval(EditorPane.autosaveDelay), deadline),
                          interval: 0, repeats: false) { [weak self] _ in
            self?.autosave()
        }
        // `.common`, so the write still happens while a menu is open or the
        // view is mid-scroll.
        RunLoop.main.add(timer, forMode: .common)
        autosaveTimer = timer
    }

    /// Writes anything outstanding right now: the file itself for a saved
    /// document, the draft mirror for an untitled one. Called when waiting for
    /// the timer is no longer an option — the window is closing, the app is
    /// quitting or going to the background. `quietly` is for callers that go on
    /// to deal with a failure themselves.
    func flushAutosave(quietly: Bool = false) {
        autosave(force: true, quietly: quietly)
    }

    private func autosave(force: Bool = false, quietly: Bool = false) {
        autosaveTimer?.invalidate()
        autosaveTimer = nil
        autosaveDeadline = nil

        // Text still being composed — an IME candidate, say — is not part of
        // the document yet, so the timer lets it be: committing it fires
        // another change, which schedules the write again. A forced flush has
        // no later chance, and half-composed text beats none.
        guard !isRetired, force || !textView.hasMarkedText() else { return }
        do {
            if url == nil {
                try writeDraft()
            } else {
                guard isDirty, Settings.shared.autosaves else { return }
                try save()
            }
            lastFailure = nil
            autosaveFailureReported = false
        } catch {
            lastFailure = error
            if case SaveProblem.changedOnDisk = error {
                if !quietly { scheduleDiskCheck() }
                return
            }
            // Once per failing document: a file on a volume that has gone away
            // would otherwise raise a sheet every couple of seconds.
            guard !autosaveFailureReported else { return }
            autosaveFailureReported = true
            if !quietly { delegate?.editorPane(self, autosaveDidFail: error) }
        }
    }

    /// True when closing now would lose something: an edited file that has not
    /// been written, or an untitled document whose current text is not in the
    /// draft store.
    var isAtRisk: Bool {
        guard !isRetired else { return false }
        return url == nil ? draftNeedsWrite && storage.length > 0 : isDirty
    }

    /// Ends the document's life on screen. Nothing is written after this.
    func retire() {
        isRetired = true
        autosaveTimer?.invalidate()
        autosaveTimer = nil
        pendingDiskCheck?.cancel()
        retry?.cancel()
        fileWatch?.cancel()
        fileWatch = nil
        OpenDocuments.shared.remove(self)
    }

    /// Closes the document without its unsaved changes, on the user's say-so.
    func abandon() {
        retire()
        if url == nil { discardDraft() }
    }

    // MARK: - Drafts

    /// Mirrors an untitled document into the draft store. This happens whatever
    /// the autosave preference says: the preference governs writing to the
    /// user's own files, not keeping their scratch buffers alive.
    private func writeDraft() throws {
        let text = storage.string
        guard !text.isEmpty else {
            discardDraft()
            return
        }
        guard draftNeedsWrite || draftMetadataNeedsWrite else { return }

        let name = draftID ?? draftStore.newName(for: Date(timeIntervalSince1970: draftCreatedAt))
        draftID = name
        let wroteMetadata = try draftStore.write(DraftStore.Draft(id: name,
                                                                  text: text,
                                                                  languageID: language.id,
                                                                  direction: directionMode.rawValue,
                                                                  createdAt: draftCreatedAt))
        draftNeedsWrite = false
        draftMetadataNeedsWrite = !wroteMetadata
    }

    private func draftMetadataDidChange() {
        guard url == nil, storage.length > 0 else { return }
        draftMetadataNeedsWrite = true
        scheduleAutosave()
    }

    /// Drops the mirror — the document is either saved somewhere real now, or
    /// the user has thrown it away.
    func discardDraft() {
        if let draftID { draftStore.remove(id: draftID) }
        draftID = nil
        draftNeedsWrite = false
        draftMetadataNeedsWrite = false
    }

    /// Whether closing this document puts it in the Trash: it has never been
    /// saved, and holds more than blank space, which is not worth a file there.
    var closesToTrash: Bool {
        guard url == nil else { return false }
        let ink = CharacterSet.whitespacesAndNewlines.inverted
        return (storage.string as NSString).rangeOfCharacter(from: ink).location != NSNotFound
    }

    /// Moves an untitled document to the Trash. Returns false if its text could
    /// not be put there, in which case nothing has been thrown away.
    func trashDraft() -> Bool {
        guard url == nil else { return false }
        if closesToTrash {
            do {
                try draftStore.trash(text: storage.string, id: draftID)
            } catch {
                lastFailure = error
                return false
            }
        }
        discardDraft()
        return true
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

    /// The name of the invisible character the caret is up against, or that is
    /// all the selection holds. The one after the caret wins.
    var invisibleAtCaret: String? {
        let text = storage.string as NSString
        let selection = textView.selectedRange()
        guard selection.length <= 1 else { return nil }
        let candidates = selection.length == 1 ? [selection.location]
            : [selection.location, selection.location - 1]
        for index in candidates where index >= 0 && index < text.length {
            if let name = BiDi.invisibleName(UInt32(text.character(at: index))) { return name }
        }
        return nil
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

    func undoManager(for view: NSTextView) -> UndoManager? {
        documentUndoManager
    }

    func textDidChange(_ notification: Notification) {
        updateDirtyState()
        draftNeedsWrite = true
        scheduleAutosave()
        if hasPendingEdit {
            hasPendingEdit = false
            if directionMode == .auto {
                applyParagraphDirections(in: lastEditedRange)
                // A newly typed strong character can flip the whole document's
                // base direction when the file had none before.
                let detected = BiDi.documentDirection(in: storage.string as NSString)
                let resolved: TextDirection = detected == .rtl ? .rtl : .ltr
                if resolved != documentDirection {
                    // Paragraphs with no letters of their own follow along.
                    resolveDirection(rescanDocument: true)
                }
            }
        }
        highlightVisible()
        gutter.needsDisplay = true
        needsLayout = true
        delegate?.editorPaneDidChangeState(self)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if hasParagraphDirections { typeInDirectionOfParagraph() }
        gutter.needsDisplay = true
        delegate?.editorPaneDidChangeSelection(self)
    }
}

import AppKit
import UniformTypeIdentifiers

/// Plain opaque backdrop. Deliberately not layer-backed: the editor draws
/// enough of its own surface that an extra compositing layer buys nothing.
private final class BackgroundView: NSView {
    var fillColor: NSColor = .black { didSet { needsDisplay = true } }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        fillColor.setFill()
        // Clamped to `bounds`: AppKit hands out a dirty rect covering the whole
        // window and does not clip a sibling's drawing to its own frame, so an
        // unclamped fill here paints over the tab bar and the editor beneath.
        dirtyRect.intersection(bounds).fill()
    }
}

private final class WorkspaceView: NSView {
    var onAppearanceChange: (() -> Void)?
    var onDrop: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAppearanceChange?() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        urls(from: sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = urls(from: sender)
        guard !files.isEmpty else { return false }
        onDrop?(files)
        return true
    }

    private func urls(from info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                   options: options) as? [URL] ?? []
    }
}

final class WorkspaceViewController: NSViewController,
                                     NSMenuItemValidation,
                                     TabBarViewDelegate,
                                     StatusBarViewDelegate,
                                     EditorPaneDelegate {

    private(set) var panes: [EditorPane] = []
    private(set) var selectedIndex = 0

    private let tabBar = TabBarView()
    let statusBar = StatusBarView()
    /// Placed in the titlebar by the window controller; kept here for its theme.
    let viewMenuButton = ViewMenuButton()
    private lazy var statusBarBottom =
        statusBar.bottomAnchor.constraint(equalTo: view.bottomAnchor)
    private let container = BackgroundView()
    private let scrollFade = ScrollFadeView()
    private let resizeBorder = WindowResizeBorder()
    private(set) var theme: Theme = .dark
    private var hasAppliedTheme = false
    private var isRefreshingTheme = false

    var dialogs = Dialogs()
    /// Injectable for the same reason `EditorPane`'s is.
    var draftStore: DraftStore = .shared

    var currentPane: EditorPane? {
        panes.indices.contains(selectedIndex) ? panes[selectedIndex] : nil
    }

    // MARK: - Lifecycle

    override func loadView() {
        let root = WorkspaceView(frame: NSRect(x: 0, y: 0, width: 980, height: 660))
        root.onAppearanceChange = { [weak self] in self?.refreshTheme() }
        root.onDrop = { [weak self] urls in
            urls.forEach { self?.open(url: $0) }
        }
        view = root

        tabBar.delegate = self
        statusBar.delegate = self

        container.translatesAutoresizingMaskIntoConstraints = false
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        scrollFade.translatesAutoresizingMaskIntoConstraints = false
        resizeBorder.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(tabBar)
        root.addSubview(container)
        root.addSubview(scrollFade)
        root.addSubview(statusBar)
        // Last, so it lies over the editor and the status bar and sees a click
        // near a window edge before either of them does.
        root.addSubview(resizeBorder)

        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: root.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: TabBarView.preferredHeight),

            container.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            scrollFade.topAnchor.constraint(equalTo: container.topAnchor),
            scrollFade.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollFade.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollFade.heightAnchor.constraint(equalToConstant: ScrollFadeView.preferredHeight),

            statusBar.topAnchor.constraint(equalTo: container.bottomAnchor),
            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBarBottom,
            statusBar.heightAnchor.constraint(equalToConstant: StatusBarView.preferredHeight),

            // Everything below the tab strip; see WindowResizeBorder for why
            // the strip itself is left out.
            resizeBorder.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            resizeBorder.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            resizeBorder.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            resizeBorder.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged),
                                               name: .jotSettingsChanged, object: nil)
        refreshStatusBarVisibility()
        refreshTheme()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if panes.isEmpty { newTab(nil) }
        currentPane?.focus()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // The visible pane always fills the container. Driving this from
        // layout rather than an autoresizing mask keeps it correct even when
        // the pane is installed before the container has a size.
        if let pane = currentPane, pane.frame != container.bounds {
            pane.frame = container.bounds
            pane.needsLayout = true
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Theme

    @objc private func settingsChanged() {
        refreshStatusBarVisibility()
        refreshTheme()
    }

    /// Hidden, the bar keeps its height and sits just past the bottom edge, so
    /// the editor above it, which ends where the bar begins, fills the window.
    private func refreshStatusBarVisibility() {
        let shows = Settings.shared.showsStatusBar
        statusBar.isHidden = !shows
        statusBarBottom.constant = shows ? 0 : StatusBarView.preferredHeight
    }

    private func refreshTheme() {
        // Changing the appearance reports back here before it returns.
        guard !isRefreshingTheme else { return }
        isRefreshingTheme = true
        defer { isRefreshingTheme = false }

        // The override goes first: with it in place, the appearance to follow
        // would be the one set here last time.
        let appearance: NSAppearance?
        switch Settings.shared.themePreference {
        case .system: appearance = nil
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        }
        // The titlebar and its menu belong to the window, not to the view.
        view.window?.appearance = appearance
        view.appearance = appearance

        let resolved = Settings.shared.theme(for: view.effectiveAppearance)
        view.window?.backgroundColor = resolved.chrome
        guard !hasAppliedTheme || resolved.isDark != theme.isDark else { return }
        hasAppliedTheme = true
        theme = resolved
        tabBar.theme = theme
        statusBar.theme = theme
        viewMenuButton.theme = theme
        container.fillColor = theme.background
        scrollFade.color = theme.background
        panes.forEach { $0.apply(theme: theme) }
        refreshChrome()
    }

    // MARK: - Tabs

    @discardableResult
    func newTab(_ sender: Any?) -> EditorPane {
        let pane = EditorPane(theme: theme)
        pane.delegate = self
        pane.draftStore = draftStore
        pane.translatesAutoresizingMaskIntoConstraints = false
        panes.append(pane)
        select(index: panes.count - 1)
        refreshChrome()
        return pane
    }

    func open(url: URL) {
        // Go to an already open file, in whichever window has it, rather than
        // opening a second copy to compete with it.
        if let existing = OpenDocuments.shared.pane(showing: url),
           let workspace = existing.delegate as? WorkspaceViewController {
            let file = TextFile.canonical(url)
            if TextFile.Identity(of: existing.url!, followingLinks: false) != TextFile.Identity(of: file) {
                existing.fileDidMove(to: file)
            }
            workspace.reveal(existing)
            return
        }

        // Read before any tab is touched, so that failing changes nothing.
        do {
            let file = try TextFile.resolve(url)
            let size = TextFile.size(of: file)
            if size > TextFile.largeSize {
                let megabytes = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
                guard agreesToOpen(url, "It is \(megabytes). Opening it may take a while and use a lot of memory.")
                else { return }
            }
            let contents = try TextFile.read(file)
            if contents.longestLine > TextFile.largeLine {
                guard agreesToOpen(url, "It has a very long line, which will make typing slow.") else { return }
            }
            let target: EditorPane
            if let pane = currentPane, pane.url == nil, !pane.isDirty, pane.storage.length == 0 {
                target = pane
            } else {
                target = newTab(nil)
            }
            target.show(contents, from: file)
            NSDocumentController.shared.noteNewRecentDocumentURL(file)
        } catch {
            presentError(error, title: "Could not open “\(url.lastPathComponent)”")
        }
        refreshChrome()
    }

    private func agreesToOpen(_ url: URL, _ detail: String) -> Bool {
        dialogs.ask(Prompt(title: "Open “\(url.lastPathComponent)”?", detail: detail,
                           buttons: [(.cancel, "Cancel"), (.open, "Open")]), view.window) == .open
    }

    private func reveal(_ pane: EditorPane) {
        guard let index = panes.firstIndex(of: pane) else { return }
        if let window = view.window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        select(index: index)
    }

    func select(index: Int) {
        guard panes.indices.contains(index) else { return }
        panes.forEach { $0.removeFromSuperview() }
        selectedIndex = index
        let pane = panes[index]
        pane.translatesAutoresizingMaskIntoConstraints = true
        pane.autoresizingMask = [.width, .height]
        container.addSubview(pane)
        pane.frame = container.bounds
        pane.layoutSubtreeIfNeeded()
        pane.highlightVisible()
        pane.focus()
        refreshChrome()
    }

    /// Untitled documents from the last session, back as untitled tabs. Called
    /// for the first window the app puts on screen — and only that one, so a
    /// second window does not open a duplicate set.
    func restoreDrafts() {
        let drafts = draftStore.loadAll()
        guard !drafts.isEmpty else { return }
        for draft in drafts {
            // A new window arrives holding one empty untitled tab; the first
            // draft takes it over rather than sitting behind a blank one.
            let blank = panes.first { $0.url == nil && !$0.isDirty && $0.storage.length == 0 }
            (blank ?? newTab(nil)).restore(draft: draft)
        }
        select(index: 0)
    }

    /// Closes the tab if nothing would be lost by it. Returns false, with the
    /// tab still there, if the user has to be asked.
    func closeTabQuietly(at index: Int) -> Bool {
        guard panes.indices.contains(index) else { return true }
        let pane = panes[index]
        // A file document with autosave on is written here rather than
        // prompting about changes that were a second away from being saved.
        pane.flushAutosave(quietly: true)
        // An untitled document goes to the Trash, where it can be recovered, so
        // there is nothing to ask. The prompt is left for text that closing
        // would really lose: a file edited with autosave off or failing, or a
        // document the Trash would not take.
        guard !pane.isDirty || pane.trashDraft() else { return false }
        forceClose(pane: pane)
        return true
    }

    func closeTab(at index: Int) {
        guard !closeTabQuietly(at: index) else { return }
        let pane = panes[index]
        // Shown while it is being asked about, then back to where the user was.
        let previous = currentPane
        select(index: index)
        defer {
            if let previous, previous !== pane, let index = panes.firstIndex(of: previous) {
                select(index: index)
            }
        }
        let isDraft = pane.url == nil
        let prompt = Prompt(
            title: isDraft ? "“\(pane.title)” could not be moved to the Trash."
                : "Save changes to “\(pane.title)” before closing?",
            detail: [pane.lastFailure?.localizedDescription,
                     "Your changes will be lost if you don’t save them."]
                .compactMap { $0 }.joined(separator: "\n\n"),
            buttons: [(.save, isDraft ? "Save As…" : "Save"),
                      (.cancel, "Cancel"),
                      (.discard, "Don’t Save")])
        switch dialogs.ask(prompt, view.window) {
        case .save:
            if save(pane: pane, forcingPanel: isDraft) { forceClose(pane: pane) }
        case .discard:
            forceClose(pane: pane)
        default:
            break
        }
    }

    private func forceClose(pane: EditorPane) {
        guard let index = panes.firstIndex(of: pane) else { return }
        let selected = currentPane
        // Closing a tab is a deliberate discard, unlike closing the window or
        // quitting — so the draft mirror goes with it. Text worth keeping has
        // been saved or moved to the Trash by now, unless the user declined.
        pane.abandon()
        pane.removeFromSuperview()
        panes.remove(at: index)
        if panes.isEmpty {
            newTab(nil)
        } else if let selected, let kept = panes.firstIndex(of: selected) {
            selectedIndex = kept
        } else {
            select(index: min(index, panes.count - 1))
        }
        refreshChrome()
    }

    /// Writes out everything pending in these windows and asks about whatever
    /// could not be written, one document at a time. Returns false if any of
    /// them should stay open.
    ///
    /// Nothing is discarded until every question is answered, so cancelling at
    /// the last one still keeps the first.
    static func prepareToClose(_ workspaces: [WorkspaceViewController]) -> Bool {
        for pane in workspaces.flatMap(\.panes) { pane.flushAutosave(quietly: true) }

        var discarded: [EditorPane] = []
        for workspace in workspaces {
            for pane in workspace.panes {
                asking: while pane.isAtRisk {
                    switch workspace.askAboutClosing(pane) {
                    case .save:
                        guard workspace.save(pane: pane, forcingPanel: pane.url == nil) else { return false }
                    case .retry:
                        pane.flushAutosave(quietly: true)
                    case .discard:
                        discarded.append(pane)
                        break asking
                    default:
                        return false
                    }
                }
            }
        }
        discarded.forEach { $0.abandon() }
        return true
    }

    private func askAboutClosing(_ pane: EditorPane) -> Prompt.Choice {
        reveal(pane)
        let failure = pane.lastFailure?.localizedDescription
        if pane.url == nil {
            return dialogs.ask(Prompt(
                title: "“\(pane.title)” could not be backed up.",
                detail: [failure, "Closing now would lose text that has never been saved."]
                    .compactMap { $0 }.joined(separator: "\n\n"),
                buttons: [(.save, "Save As…"), (.cancel, "Cancel"),
                          (.retry, "Try Again"), (.discard, "Discard")]), view.window)
        }
        return dialogs.ask(Prompt(
            title: "Save changes to “\(pane.title)” before closing?",
            detail: [failure, "Your changes will be lost if you don’t save them."]
                .compactMap { $0 }.joined(separator: "\n\n"),
            buttons: [(.save, "Save"), (.cancel, "Cancel"), (.discard, "Don’t Save")]), view.window)
    }

    /// The window is gone. A last quiet flush covers one closed without being
    /// asked; documents the user chose to discard are past writing by now.
    func windowDidClose() {
        for pane in panes {
            pane.flushAutosave(quietly: true)
            pane.retire()
        }
    }

    private func refreshChrome() {
        tabBar.items = panes.map {
            TabItem(title: $0.title, isDirty: $0.isDirty, tooltip: $0.toolTipText, url: $0.url,
                    closesToTrash: $0.closesToTrash)
        }
        tabBar.selectedIndex = selectedIndex
        statusBar.update(with: currentPane)

        if let window = view.window {
            window.title = currentPane?.title ?? "Edt"
            window.representedURL = currentPane?.url
            window.isDocumentEdited = currentPane?.isDirty ?? false
        }
    }

    // MARK: - Saving

    @discardableResult
    func save(pane: EditorPane, forcingPanel: Bool) -> Bool {
        var destination: URL?
        var consent = SaveConsent()
        func choose(_ name: String) -> Bool {
            destination = dialogs.destination(name)
            consent = SaveConsent(utf8: consent.utf8)
            return destination != nil
        }
        if forcingPanel || pane.url == nil {
            guard choose(pane.title) else { return false }
        }
        while true {
            do {
                // Taken down right after the panel, which has asked about
                // replacing whatever is there.
                if let destination, consent.destination == nil {
                    consent.destination = try Destination(destination)
                }
                let saved = try pane.save(to: destination, consent: consent)
                NSDocumentController.shared.noteNewRecentDocumentURL(saved)
                refreshChrome()
                return true
            } catch let problem as SaveProblem {
                switch dialogs.ask(prompt(for: problem, saving: pane), view.window) {
                case .saveCopy:
                    guard choose(copyName(for: pane)) else { return false }
                    if problem == .notEncodable { consent.utf8 = true }
                case .convert:
                    if problem == .notEncodable { consent.utf8 = true } else { consent.inexact = true }
                case .throughLink:
                    consent.throughLink = true
                case .recreate:
                    consent.replacing = .absent
                case .overwrite:
                    guard confirm("Replace the version on disk?",
                                  "The changes made outside this tab will be lost.",
                                  .overwrite, "Replace"),
                          case .changedOnDisk(let shown) = problem else { return false }
                    consent.replacing = shown
                case .reload:
                    guard confirm("Discard your edits and reload?",
                                  "The text in this tab will be replaced by the version on disk.",
                                  .reload, "Reload") else { return false }
                    return reload(pane)
                default:
                    return false
                }
            } catch {
                presentError(error, title: "Could not save “\(pane.title)”")
                return false
            }
        }
    }

    private func confirm(_ title: String, _ detail: String,
                         _ choice: Prompt.Choice, _ button: String) -> Bool {
        dialogs.ask(Prompt(title: title, detail: detail,
                           buttons: [(.cancel, "Cancel"), (choice, button)]), view.window) == choice
    }

    private func reload(_ pane: EditorPane) -> Bool {
        do {
            try pane.reload()
            return true
        } catch {
            presentError(error, title: "Could not reload “\(pane.title)”")
            return false
        }
    }

    private func prompt(for problem: SaveProblem, saving pane: EditorPane) -> Prompt {
        let detail = problem.localizedDescription
        let copy = (choice: Prompt.Choice.saveCopy, title: "Save a Copy…")
        let cancel = (choice: Prompt.Choice.cancel, title: "Cancel")
        switch problem {
        case .changedOnDisk:
            return Prompt(title: "“\(pane.title)” has changed on disk.", detail: detail,
                          buttons: [copy, cancel, (.reload, "Reload…"), (.overwrite, "Replace…")])
        case .missing:
            return Prompt(title: "“\(pane.title)” is no longer there.", detail: detail,
                          buttons: [copy, cancel, (.recreate, "Put It Back")])
        case .notEncodable:
            return Prompt(title: "“\(pane.title)” cannot be saved in its current encoding.",
                          detail: detail + " A copy will be saved as UTF-8.",
                          buttons: [copy, cancel, (.convert, "Convert to UTF-8")])
        case .inexact:
            return Prompt(title: "Convert “\(pane.title)”?", detail: detail,
                          buttons: [copy, cancel, (.convert, "Convert")])
        case .openElsewhere:
            return Prompt(title: "That file is open in another tab.",
                          detail: "Close it there first, or save under another name.",
                          buttons: [(.saveCopy, "Choose Another Name…"), cancel])
        case .redirected:
            return Prompt(title: "“\(pane.title)” is no longer there.", detail: detail,
                          buttons: [copy, cancel])
        case .destinationChanged:
            return Prompt(title: "The file could not be saved there.", detail: detail,
                          buttons: [(.saveCopy, "Choose Again…"), cancel])
        case .link:
            return Prompt(title: "What you chose is a link.", detail: detail,
                          buttons: [(.saveCopy, "Choose Another Name…"), cancel, (.throughLink, "Replace")])
        }
    }

    private func copyName(for pane: EditorPane) -> String {
        guard let url = pane.url else { return pane.title }
        let name = url.deletingPathExtension().lastPathComponent + " copy"
        return url.pathExtension.isEmpty ? name : "\(name).\(url.pathExtension)"
    }

    private func presentError(_ error: Error, title: String) {
        dialogs.notify(title, error.localizedDescription, view.window)
    }

    // MARK: - Menu actions

    @objc func newTabAction(_ sender: Any?) {
        newTab(sender)
    }

    @objc func openFileAction(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { open(url: $0) }
    }

    @objc func saveFileAction(_ sender: Any?) {
        guard let pane = currentPane else { return }
        save(pane: pane, forcingPanel: false)
    }

    @objc func saveFileAsAction(_ sender: Any?) {
        guard let pane = currentPane else { return }
        save(pane: pane, forcingPanel: true)
    }

    @objc func toggleAutosave(_ sender: Any?) {
        Settings.shared.autosaves.toggle()
    }

    @objc func closeTabAction(_ sender: Any?) {
        closeTab(at: selectedIndex)
    }

    @objc func selectNextTab(_ sender: Any?) {
        guard !panes.isEmpty else { return }
        select(index: (selectedIndex + 1) % panes.count)
    }

    @objc func selectPreviousTab(_ sender: Any?) {
        guard !panes.isEmpty else { return }
        select(index: (selectedIndex - 1 + panes.count) % panes.count)
    }

    @objc func selectTabByNumber(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        let index = item.tag == 9 ? panes.count - 1 : item.tag
        select(index: index)
    }

    @objc func goToLine(_ sender: Any?) {
        guard let pane = currentPane, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "Go to Line"
        alert.informativeText = "Enter a line number between 1 and \(pane.highlighter.lineIndex.lineCount)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "Line"
        alert.accessoryView = field
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn, let line = Int(field.stringValue) else { return }
            pane.goToLine(line)
        }
        DispatchQueue.main.async { window.makeFirstResponder(field) }
    }

    @objc func setDirectionMode(_ sender: Any?) {
        guard let item = sender as? NSMenuItem,
              let mode = DirectionMode(rawValue: item.tag) else { return }
        currentPane?.directionMode = mode
        refreshChrome()
    }

    @objc func setLanguage(_ sender: Any?) {
        guard let item = sender as? NSMenuItem,
              let id = item.representedObject as? String else { return }
        applyLanguage(id: id)
    }

    private func applyLanguage(id: String) {
        guard let pane = currentPane else { return }
        pane.language = id == "plain" ? Languages.plain : (Languages.named(id) ?? Languages.plain)
        refreshChrome()
    }

    @objc func increaseFontSize(_ sender: Any?) {
        Settings.shared.fontSize += 1
    }

    @objc func decreaseFontSize(_ sender: Any?) {
        Settings.shared.fontSize -= 1
    }

    @objc func resetFontSize(_ sender: Any?) {
        Settings.shared.fontSize = Settings.defaultFontSize
    }

    @objc func toggleWrapsLines(_ sender: Any?) {
        Settings.shared.wrapsLines.toggle()
    }

    @objc func toggleLineNumbers(_ sender: Any?) {
        Settings.shared.showsLineNumbers.toggle()
    }

    @objc func toggleStatusBar(_ sender: Any?) {
        Settings.shared.showsStatusBar.toggle()
    }

    @objc func toggleInvisibleMarks(_ sender: Any?) {
        Settings.shared.showsInvisibleMarks.toggle()
    }

    @objc func setThemePreference(_ sender: Any?) {
        guard let item = sender as? NSMenuItem,
              let raw = item.representedObject as? String,
              let preference = ThemePreference(rawValue: raw) else { return }
        Settings.shared.themePreference = preference
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(setDirectionMode(_:)):
            menuItem.state = currentPane?.directionMode.rawValue == menuItem.tag ? .on : .off
        case #selector(setLanguage(_:)):
            let id = menuItem.representedObject as? String
            menuItem.state = currentPane?.language.id == id ? .on : .off
        case #selector(setThemePreference(_:)):
            let raw = menuItem.representedObject as? String
            menuItem.state = Settings.shared.themePreference.rawValue == raw ? .on : .off
        case #selector(toggleAutosave(_:)):
            menuItem.state = Settings.shared.autosaves ? .on : .off
        case #selector(toggleWrapsLines(_:)):
            menuItem.state = Settings.shared.wrapsLines ? .on : .off
        case #selector(toggleLineNumbers(_:)):
            menuItem.state = Settings.shared.showsLineNumbers ? .on : .off
        case #selector(toggleStatusBar(_:)):
            menuItem.state = Settings.shared.showsStatusBar ? .on : .off
        case #selector(toggleInvisibleMarks(_:)):
            menuItem.state = Settings.shared.showsInvisibleMarks ? .on : .off
        case #selector(selectTabByNumber(_:)):
            return menuItem.tag == 9 ? !panes.isEmpty : panes.indices.contains(menuItem.tag)
        default:
            break
        }
        return true
    }

    // MARK: - TabBarViewDelegate

    func tabBar(_ bar: TabBarView, didSelectTabAt index: Int) {
        select(index: index)
    }

    func tabBar(_ bar: TabBarView, didCloseTabAt index: Int) {
        closeTab(at: index)
    }

    func tabBar(_ bar: TabBarView, closeQuietlyTabAt index: Int) -> Bool {
        closeTabQuietly(at: index)
    }

    func tabBar(_ bar: TabBarView, didRequestCopyPathAt index: Int) {
        guard panes.indices.contains(index), let url = panes[index].url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    func tabBar(_ bar: TabBarView, didRequestRevealAt index: Int) {
        guard panes.indices.contains(index), let url = panes[index].url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func tabBar(_ bar: TabBarView, didRequestSaveAsAt index: Int) {
        guard panes.indices.contains(index) else { return }
        save(pane: panes[index], forcingPanel: true)
    }

    func tabBarDidRequestNewTab(_ bar: TabBarView) {
        newTab(nil)
    }

    // MARK: - StatusBarViewDelegate

    func statusBar(_ bar: StatusBarView, didSelectLanguageID id: String) {
        applyLanguage(id: id)
    }

    // MARK: - EditorPaneDelegate

    func editorPaneDidChangeState(_ pane: EditorPane) {
        refreshChrome()
    }

    func editorPaneDidChangeSelection(_ pane: EditorPane) {
        statusBar.update(with: pane)
    }

    func editorPaneShouldLoadLargeFile(_ pane: EditorPane) -> Bool {
        reveal(pane)
        return dialogs.ask(Prompt(title: "Load the new version of “\(pane.title)”?",
                                  detail: "The file has grown very large, or has a very long line. "
                                      + "The tab keeps the version it has until you do.",
                                  buttons: [(.cancel, "Not Now"), (.open, "Load")]), view.window) == .open
    }

    func editorPaneDidFindConflict(_ pane: EditorPane) {
        reveal(pane)
        // Saving is refused for the same reason, and asks what to do about it.
        save(pane: pane, forcingPanel: false)
    }

    func editorPane(_ pane: EditorPane, autosaveDidFail error: Error) {
        guard pane.url == nil else {
            presentError(error, title: "Could not autosave “\(pane.title)”")
            return
        }
        dialogs.notify("Could not back up “\(pane.title)”",
                       "\(error.localizedDescription)\n\nYour text is still in this window. "
                       + "Save it to a file to keep it safe.", view.window)
    }
}

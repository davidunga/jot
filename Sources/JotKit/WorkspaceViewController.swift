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
        theme = Settings.shared.theme(for: view.effectiveAppearance)
        view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        tabBar.theme = theme
        statusBar.theme = theme
        viewMenuButton.theme = theme
        container.fillColor = theme.background
        scrollFade.color = theme.background
        panes.forEach { $0.apply(theme: theme) }
        view.window?.backgroundColor = theme.chrome
        refreshChrome()
    }

    // MARK: - Tabs

    @discardableResult
    func newTab(_ sender: Any?) -> EditorPane {
        let pane = EditorPane(theme: theme)
        pane.delegate = self
        pane.translatesAutoresizingMaskIntoConstraints = false
        panes.append(pane)
        select(index: panes.count - 1)
        refreshChrome()
        return pane
    }

    func open(url: URL) {
        // Re-select rather than duplicate an already open file.
        if let existing = panes.firstIndex(where: { $0.url?.standardizedFileURL == url.standardizedFileURL }) {
            select(index: existing)
            return
        }

        let target: EditorPane
        if let pane = currentPane, pane.url == nil, !pane.isDirty, pane.storage.length == 0 {
            target = pane
        } else {
            target = newTab(nil)
        }

        do {
            try target.loadDocument(from: url)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch {
            presentError(error, title: "Could not open “\(url.lastPathComponent)”")
            if target.url == nil, panes.count > 1 { forceClose(pane: target) }
        }
        refreshChrome()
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
        let drafts = DraftStore.shared.loadAll()
        guard !drafts.isEmpty else { return }
        for draft in drafts {
            // A new window arrives holding one empty untitled tab; the first
            // draft takes it over rather than sitting behind a blank one.
            let blank = panes.first { $0.url == nil && !$0.isDirty && $0.storage.length == 0 }
            (blank ?? newTab(nil)).restore(draft: draft)
        }
        select(index: 0)
    }

    func closeTab(at index: Int) {
        guard panes.indices.contains(index) else { return }
        let pane = panes[index]
        // A file document with autosave on is written here rather than
        // prompting about changes that were a second away from being saved.
        pane.flushAutosave()
        // An untitled document goes to the Trash, where it can be recovered, so
        // there is nothing to ask. The prompt is left for text that closing
        // would really lose: a file edited with autosave off or failing, or a
        // document the Trash would not take.
        guard pane.isDirty, !pane.trashDraft() else {
            forceClose(pane: pane)
            return
        }

        let alert = NSAlert()
        alert.messageText = "Save changes to “\(pane.title)” before closing?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don’t Save")
        alert.addButton(withTitle: "Cancel")
        guard let window = view.window else { return }

        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                if self.save(pane: pane, forcingPanel: pane.url == nil) {
                    self.forceClose(pane: pane)
                }
            case .alertSecondButtonReturn:
                self.forceClose(pane: pane)
            default:
                break
            }
        }
    }

    private func forceClose(pane: EditorPane) {
        guard let index = panes.firstIndex(of: pane) else { return }
        // Closing a tab is a deliberate discard, unlike closing the window or
        // quitting — so the draft mirror goes with it. Text worth keeping has
        // been saved or moved to the Trash by now, unless the user declined.
        pane.discardDraft()
        pane.removeFromSuperview()
        panes.remove(at: index)
        if panes.isEmpty {
            newTab(nil)
        } else {
            select(index: min(index, panes.count - 1))
        }
        refreshChrome()
    }

    /// Writes every pending autosave immediately.
    func flushPendingWrites() {
        panes.forEach { $0.flushAutosave() }
    }

    /// True when closing now would actually lose something. Untitled documents
    /// are mirrored into the draft store and come back on the next launch, so
    /// they do not count; a file edited with autosave off does.
    func hasUnpreservedWork() -> Bool {
        panes.contains { $0.isDirty && $0.url != nil }
    }

    private func refreshChrome() {
        tabBar.items = panes.map {
            TabItem(title: $0.title, isDirty: $0.isDirty, tooltip: $0.toolTipText, url: $0.url,
                    closesToTrash: $0.closesToTrash)
        }
        tabBar.selectedIndex = selectedIndex
        statusBar.update(with: currentPane)

        if let window = view.window {
            window.title = currentPane?.title ?? "Jot"
            window.representedURL = currentPane?.url
            window.isDocumentEdited = currentPane?.isDirty ?? false
        }
    }

    // MARK: - Saving

    @discardableResult
    func save(pane: EditorPane, forcingPanel: Bool) -> Bool {
        var destination = pane.url
        if forcingPanel || destination == nil {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = pane.title
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let chosen = panel.url else { return false }
            destination = chosen
        }
        do {
            try pane.save(to: destination)
            if let saved = pane.url {
                NSDocumentController.shared.noteNewRecentDocumentURL(saved)
            }
            refreshChrome()
            return true
        } catch {
            presentError(error, title: "Could not save “\(pane.title)”")
            return false
        }
    }

    private func presentError(_ error: Error, title: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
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
        Settings.shared.fontSize = 13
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

    func editorPane(_ pane: EditorPane, autosaveDidFail error: Error) {
        presentError(error, title: "Could not autosave “\(pane.title)”")
    }
}

import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate {

    static private(set) var shared: AppDelegate?

    private var windowControllers: [MainWindowController] = []

    public override init() {
        super.init()
    }

    private var activeWorkspace: WorkspaceViewController? {
        if let controller = NSApp.keyWindow?.windowController as? MainWindowController {
            return controller.workspace
        }
        return windowControllers.last?.workspace
    }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        quitIfAlreadyRunning()
        NSApp.mainMenu = MenuBuilder.build()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if windowControllers.isEmpty {
            newWindow(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && windowControllers.isEmpty {
            newWindow(nil)
        }
        return true
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Autosave writes the files, the draft store keeps the untitled tabs;
        // what is left after that is genuinely at risk.
        WorkspaceViewController.prepareToClose(windowControllers.map(\.workspace))
            ? .terminateNow : .terminateCancel
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        let workspace = activeWorkspace ?? newWindow(nil).workspace
        urls.forEach { workspace.open(url: $0) }
    }

    /// Two copies running at once — most likely this one and a Jot not yet quit
    /// — would restore the same drafts and then write over each other's.
    private func quitIfAlreadyRunning() {
        guard let identifier = Bundle.main.bundleIdentifier else { return }
        func other() -> NSRunningApplication? {
            NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .first { $0 != .current && !$0.isTerminated }
        }
        // One that is just on its way out gets a moment to finish.
        let deadline = Date().addingTimeInterval(2)
        while other() != nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        while let running = other() {
            let alert = NSAlert()
            alert.messageText = "\(running.localizedName ?? "Another copy") is still running."
            alert.informativeText = "It shares its unsaved documents with Edt. Quit it first, then try again."
            alert.addButton(withTitle: "Try Again")
            alert.addButton(withTitle: "Quit Edt")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertSecondButtonReturn { exit(0) }
        }
    }

    // MARK: - Windows

    @discardableResult
    @objc func newWindow(_ sender: Any?) -> MainWindowController {
        // Last session's untitled work belongs to whichever window opens with
        // none already on screen: at launch, or after the user has closed them
        // all and reopened from the Dock. Drafts already showing in a window
        // stay where they are rather than being restored a second time.
        let restoresDrafts = windowControllers.isEmpty
        let controller = MainWindowController()
        windowControllers.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        if restoresDrafts { controller.workspace.restoreDrafts() }
        return controller
    }

    func windowControllerWillClose(_ controller: MainWindowController) {
        windowControllers.removeAll { $0 === controller }
    }

    // MARK: - App-level actions

    @objc func showAbout(_ sender: Any?) {
        let alert = NSAlert()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        alert.messageText = ["Edt", version].compactMap { $0 }.joined(separator: " ")
        alert.informativeText = """
        Text editor · unga

        Syntax highlighting, tabs, and first-class \
        right-to-left support — per-paragraph writing direction, \
        a direction-aware line-number gutter, and visible markers \
        for invisible bidirectional control characters.
        """
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

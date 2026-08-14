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
        windowControllers.forEach { $0.workspace.flushPendingWrites() }
        let unsaved = windowControllers.contains { $0.workspace.hasUnpreservedWork() }
        guard unsaved else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "You have unsaved changes."
        alert.informativeText = "Quitting now will discard them."
        alert.addButton(withTitle: "Discard and Quit")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        let workspace = activeWorkspace ?? newWindow(nil).workspace
        urls.forEach { workspace.open(url: $0) }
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
        alert.messageText = "Jot"
        alert.informativeText = """
        A small, fast text editor for macOS.

        Syntax highlighting, tabs, and first-class \
        right-to-left support — per-paragraph direction resolution, \
        a mirrored interface, and visible markers for invisible \
        bidirectional control characters.
        """
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

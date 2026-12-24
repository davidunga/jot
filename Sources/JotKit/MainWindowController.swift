import AppKit

final class MainWindowController: NSWindowController, NSWindowDelegate {

    let workspace = WorkspaceViewController()

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        // The titlebar is left in place — it keeps the traffic lights in their
        // own strip — but made transparent so it reads as one piece with the
        // tab bar beneath it.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 480, height: 320)
        window.tabbingMode = .disallowed
        // Kept from when the app was called Jot, like the bundle identifier and
        // the draft folder, so that an upgrade finds everything where it was.
        window.setFrameAutosaveName("JotMainWindow")

        self.init(window: window)
        window.delegate = self
        window.contentViewController = workspace
        window.title = "Edt"
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = workspace.viewMenuButton
        accessory.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(accessory)
        window.backgroundColor = Settings.shared.theme(for: window.effectiveAppearance).chrome
        window.center()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        WorkspaceViewController.prepareToClose([workspace])
    }

    func windowWillClose(_ notification: Notification) {
        workspace.windowDidClose()
        AppDelegate.shared?.windowControllerWillClose(self)
    }
}

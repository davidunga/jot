import AppKit

/// The View menu again, as a dropdown at the right-hand end of the titlebar.
final class ViewMenuButton: NSButton {

    static let preferredSize = NSSize(width: 38, height: 28)

    var theme: Theme = .dark {
        didSet {
            // The titlebar lies outside the workspace's view, so it does not
            // inherit the appearance set there; the menu takes it from here.
            appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            contentTintColor = theme.tabInactiveForeground
        }
    }

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.preferredSize))
        isBordered = false
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "View")
        toolTip = "View"
        menu = MenuBuilder.viewMenu()
        target = self
        action = #selector(showMenu(_:))
        sendAction(on: .leftMouseDown)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    /// The items have no target, as in the menu bar, so they reach the
    /// workspace of this window through the responder chain.
    @objc private func showMenu(_ sender: Any?) {
        guard let menu else { return }
        // Right-aligned under the button, so it opens into the window.
        let x = bounds.maxX - menu.size.width
        let y = isFlipped ? bounds.maxY + 4 : bounds.minY - 4
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: self)
    }
}

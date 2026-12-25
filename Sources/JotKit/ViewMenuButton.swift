import AppKit

/// The View menu in a more compact form, as a dropdown at the right-hand end of the titlebar.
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
        image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "View")
        toolTip = "View"
        menu = MenuBuilder.compactViewMenu()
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

/// A row of the dropdown holding a segmented control, for options that would
/// otherwise take an item each. Clicking one leaves the menu open, so the
/// effect can be seen and adjusted.
final class ViewMenuRow: NSView {

    let control: NSSegmentedControl
    private let update: (NSSegmentedControl) -> Void
    private let pick: (Int) -> Void

    private init(title: String, segments: [(image: NSImage?, toolTip: String)],
                 tracking: NSSegmentedControl.SwitchTracking,
                 update: @escaping (NSSegmentedControl) -> Void,
                 pick: @escaping (Int) -> Void) {
        control = NSSegmentedControl(images: segments.map { $0.image ?? NSImage() }, trackingMode: tracking,
                                     target: nil, action: nil)
        self.update = update
        self.pick = pick
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 32))
        autoresizingMask = .width

        control.target = self
        control.action = #selector(picked)
        control.segmentDistribution = .fillEqually
        control.setAccessibilityLabel(title)
        for (index, segment) in segments.enumerated() {
            control.setToolTip(segment.toolTip, forSegment: index)
        }
        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 0)
        for view in [label, control] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            // In line with the titles of the items below.
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            control.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            control.centerYAnchor.constraint(equalTo: centerYAnchor),
            control.widthAnchor.constraint(equalToConstant: 170)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: .jotSettingsChanged, object: nil)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    @objc private func refresh() { update(control) }
    @objc private func picked() { pick(control.selectedSegment) }

    static func theme() -> ViewMenuRow {
        let choices: [ThemePreference] = [.system, .light, .dark]
        return ViewMenuRow(
            title: "Theme",
            segments: zip(choices, ["circle.lefthalf.filled", "sun.max", "moon"]).map { choice, symbol in
                (NSImage(systemSymbolName: symbol, accessibilityDescription: choice.name),
                 choice == .system ? "Match the system" : choice.name)
            },
            tracking: .selectOne,
            update: { $0.selectedSegment = choices.firstIndex(of: Settings.shared.themePreference) ?? 0 },
            pick: { Settings.shared.themePreference = choices[$0] })
    }

    /// Smaller, reset and larger, each shown as its shortcut.
    static func fontSize() -> ViewMenuRow {
        ViewMenuRow(
            title: "Font Size",
            segments: [(shortcut("−", "Decrease"), "Decrease"), (shortcut("0", "Reset"), "Reset"),
                       (shortcut("+", "Increase"), "Increase")],
            tracking: .momentary,
            update: { _ in },
            pick: { segment in
                let settings = Settings.shared
                settings.fontSize = segment == 1 ? Settings.defaultFontSize
                    : settings.fontSize + (segment == 0 ? -1 : 1)
            })
    }

    /// The key with a small, faint ⌘ before it. A segment's own label has a
    /// single style, so this is drawn; as a template it still takes the
    /// control's colours.
    private static func shortcut(_ key: String, _ description: String) -> NSImage {
        let text = NSMutableAttributedString(string: "⌘", attributes: [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.black.withAlphaComponent(0.45),
            .baselineOffset: 1
        ])
        text.append(NSAttributedString(string: "\u{2009}" + key, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.black
        ]))
        let size = text.size()
        let image = NSImage(size: NSSize(width: ceil(size.width), height: ceil(size.height)), flipped: false) {
            text.draw(in: $0)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}

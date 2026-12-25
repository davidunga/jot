import AppKit

struct TabItem {
    var title: String
    var isDirty: Bool
    var tooltip: String
    /// Nil for a document that has never been saved, which is what decides
    /// whether the context menu offers the path commands or Save As.
    var url: URL?
    /// Closing the tab moves its text to the Trash, so its close button shows
    /// a trash can in place of the cross.
    var closesToTrash = false
}

protocol TabBarViewDelegate: AnyObject {
    func tabBar(_ bar: TabBarView, didSelectTabAt index: Int)
    func tabBar(_ bar: TabBarView, didCloseTabAt index: Int)
    /// Closes the tab only if that takes no question. Returns whether it did.
    func tabBar(_ bar: TabBarView, closeQuietlyTabAt index: Int) -> Bool
    func tabBar(_ bar: TabBarView, didRequestCopyPathAt index: Int)
    func tabBar(_ bar: TabBarView, didRequestRevealAt index: Int)
    func tabBar(_ bar: TabBarView, didRequestSaveAsAt index: Int)
    func tabBarDidRequestNewTab(_ bar: TabBarView)
}

final class TabBarView: NSView {

    weak var delegate: TabBarViewDelegate?
    var theme: Theme = .dark { didSet { needsDisplay = true } }

    var items: [TabItem] = [] {
        didSet {
            layoutTabs()
            if items.count != oldValue.count { revealSelectedTab() }
            updateListMenu()
            needsDisplay = true
        }
    }

    var selectedIndex = 0 {
        didSet {
            if selectedIndex != oldValue { revealSelectedTab() }
            updateListMenu()
            needsDisplay = true
        }
    }

    static let preferredHeight: CGFloat = 34
    private let edgeInset: CGFloat = 8
    private let plusWidth: CGFloat = 34
    private let cornerRadius: CGFloat = 5

    private var frames: [NSRect] = []
    private(set) var plusFrame: NSRect = .zero
    /// The button listing every tab, always at the far right.
    private(set) var overflowFrame: NSRect = .zero
    /// The part of the bar tabs are drawn in, and how far they are scrolled
    /// under it.
    private(set) var strip: NSRect = .zero
    private var scrollOffset: CGFloat = 0
    private let minimumTabWidth: CGFloat = 120
    private let overflowWidth: CGFloat = 26
    private var hoverIndex: Int?
    private var hoverIsClose = false
    private var hoverPlus = false
    private var hoverOverflow = false
    /// The tab list while it is open, kept in step with the tabs.
    private weak var listMenu: NSMenu?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func layout() {
        super.layout()
        layoutTabs()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutTabs()
        revealSelectedTab()
    }

    // MARK: - Layout

    private func layoutTabs() {
        frames.removeAll(keepingCapacity: true)
        let height = bounds.height
        let available = max(0, bounds.width - edgeInset * 2 - plusWidth - overflowWidth)
        let count = CGFloat(items.count)
        let width = max(minimumTabWidth, min(200, available / max(count, 1)))

        // The plus follows the last tab until they no longer fit. From then on
        // it stays put, and the tabs scroll in the space before it.
        strip = NSRect(x: edgeInset, y: 0, width: min(count * width, available), height: height)
        plusFrame = NSRect(x: strip.maxX, y: 0, width: plusWidth, height: height)
        overflowFrame = NSRect(x: bounds.width - edgeInset - overflowWidth, y: 0,
                               width: overflowWidth, height: height)
        scrollOffset = max(0, min(scrollOffset, count * width - strip.width))

        for index in items.indices {
            frames.append(NSRect(x: edgeInset + CGFloat(index) * width - scrollOffset, y: 0,
                                 width: width, height: height))
        }
        rebuildToolTips()
    }

    /// Scrolls just far enough to show the selected tab whole.
    private func revealSelectedTab() {
        guard frames.indices.contains(selectedIndex) else { return }
        let frame = frames[selectedIndex]
        if frame.minX < strip.minX || frame.width > strip.width {
            scrollOffset -= strip.minX - frame.minX
        } else if frame.maxX > strip.maxX {
            scrollOffset += frame.maxX - strip.maxX
        } else {
            return
        }
        layoutTabs()
        needsDisplay = true
    }

    /// One rect per tab rather than one across the strip: the tooltip is only
    /// re-asked for when the pointer crosses into a different rect, so a single
    /// rect would leave the first tab's path showing over all of them.
    private func rebuildToolTips() {
        removeAllToolTips()
        for frame in frames.map({ $0.intersection(strip) }) where !frame.isEmpty {
            // The close button gets a rect of its own, for the same reason.
            let (body, close) = frame.divided(atDistance: max(0, closeRect(in: frame).minX - frame.minX),
                                              from: .minXEdge)
            _ = addToolTip(body, owner: self, userData: nil)
            _ = addToolTip(close, owner: self, userData: nil)
        }
    }

    private func closeRect(in frame: NSRect) -> NSRect {
        let size: CGFloat = 16
        let y = frame.midY - size / 2
        return NSRect(x: frame.maxX - size - 6, y: y, width: size, height: size)
    }

    /// Rounded across the top and square where it meets the rule along the
    /// bottom: the shape is a rounded rect grown past the bottom edge, so only
    /// its top corners land inside the tab.
    private func tabShape(_ frame: NSRect) -> NSBezierPath {
        let extended = NSRect(x: frame.minX, y: frame.minY,
                              width: frame.width, height: frame.height + cornerRadius)
        return NSBezierPath(roundedRect: extended, xRadius: cornerRadius, yRadius: cornerRadius)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        theme.chrome.setFill()
        // See BackgroundView: the dirty rect spans the window, not this view.
        dirtyRect.intersection(bounds).fill()

        clipped(to: strip) {
            for (index, frame) in frames.enumerated()
            where frame.intersects(dirtyRect) && frame.intersects(strip) {
                drawTab(items[index], at: index, in: frame)
            }
        }

        drawPlus()
        drawOverflowChevron()

        // A single 1pt contour: it runs along the bottom, turns up and over the
        // active tab, and continues out to the far edge — so the active tab is
        // enclosed by the same line that separates the strip from the document.
        theme.chromeBorder.setFill()
        let bottom = bounds.height - 1
        let tab = frames.indices.contains(selectedIndex) ? frames[selectedIndex] : .zero
        let active = tab.intersection(strip)
        for segment in [NSRect(x: 0, y: bottom, width: active.minX, height: 1),
                        NSRect(x: active.maxX, y: bottom,
                               width: bounds.width - active.maxX, height: 1)]
        where segment.width > 0 {
            segment.fill()
        }
        if !active.isEmpty {
            // Up one side, around the corners and down the other. The bottom of
            // the shape falls below the strip, so the tab stays open to the
            // document and meets the two segments square.
            clipped(to: active) {
                let outline = tabShape(tab.insetBy(dx: 0.5, dy: 0).offsetBy(dx: 0, dy: 0.5))
                outline.lineWidth = 1
                theme.chromeBorder.setStroke()
                outline.stroke()
            }
        }
    }

    /// The tab shapes hang below the strip by a corner radius; a view is not
    /// guaranteed to clip its own drawing, so they are held to their frame here.
    private func clipped(to frame: NSRect, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: frame).addClip()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawTab(_ item: TabItem, at index: Int, in frame: NSRect) {
        let isSelected = index == selectedIndex

        if isSelected {
            theme.tabActiveBackground.setFill()
            clipped(to: frame) { tabShape(frame).fill() }
        } else if hoverIndex == index {
            theme.background.withAlphaComponent(0.45).setFill()
            clipped(to: frame) { tabShape(frame).fill() }
        }

        // No divider on the last tab, nor on the one just before the active tab
        // — there the contour's own left edge already separates them, and a
        // divider beside it would read as a single thick line.
        if !isSelected, index != frames.count - 1, index != selectedIndex - 1 {
            theme.chromeBorder.withAlphaComponent(0.5).setFill()
            NSRect(x: frame.maxX - 1, y: 9, width: 1, height: frame.height - 18).fill()
        }

        // The strip itself is always left-to-right, whatever the document says,
        // so a Hebrew or Arabic filename shapes RTL but still starts on the
        // left like every other tab.
        let style = NSMutableParagraphStyle()
        // A file name's extension matters; a draft's opening words matter most.
        style.lineBreakMode = item.url == nil ? .byTruncatingTail : .byTruncatingMiddle
        style.alignment = .left
        style.baseWritingDirection = .leftToRight

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: isSelected ? .medium : .regular),
            .foregroundColor: isSelected ? theme.tabActiveForeground : theme.tabInactiveForeground,
            .paragraphStyle: style
        ]

        let indicator = closeRect(in: frame)
        let textInsetLeading: CGFloat = 10
        let textInsetTrailing: CGFloat = 26
        let textRect = NSRect(x: frame.minX + textInsetLeading,
                              y: frame.midY - 8,
                              width: max(0, frame.width - textInsetLeading - textInsetTrailing),
                              height: 16)
        (item.title as NSString).draw(in: textRect, withAttributes: attributes)

        let showsClose = hoverIndex == index
        if showsClose {
            drawCloseGlyph(in: indicator,
                           trash: item.closesToTrash, theme: theme,
                           color: hoverIsClose ? theme.tabActiveForeground : theme.tabInactiveForeground,
                           highlighted: hoverIsClose)
        } else if item.isDirty {
            let dot = NSRect(x: indicator.midX - 3.5, y: indicator.midY - 3.5, width: 7, height: 7)
            (isSelected ? theme.accent : theme.tabInactiveForeground).setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
    }

    fileprivate func drawCloseGlyph(in rect: NSRect, trash: Bool, theme: Theme, color: NSColor, highlighted: Bool) {
        if highlighted {
            theme.foreground.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        }
        if trash {
            drawTrashGlyph(in: rect, color: color)
            return
        }
        let inset = rect.insetBy(dx: 5, dy: 5)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: inset.minX, y: inset.minY))
        path.line(to: NSPoint(x: inset.maxX, y: inset.maxY))
        path.move(to: NSPoint(x: inset.maxX, y: inset.minY))
        path.line(to: NSPoint(x: inset.minX, y: inset.maxY))
        path.lineWidth = 1.4
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }

    /// Stroked like the cross and the plus, so the three read as one set.
    private func drawTrashGlyph(in rect: NSRect, color: NSColor) {
        let x = rect.midX, y = rect.midY
        let path = NSBezierPath()
        // Lid, and the handle over it.
        path.move(to: NSPoint(x: x - 5, y: y - 3))
        path.line(to: NSPoint(x: x + 5, y: y - 3))
        path.move(to: NSPoint(x: x - 1.75, y: y - 3))
        path.line(to: NSPoint(x: x - 1.75, y: y - 5))
        path.line(to: NSPoint(x: x + 1.75, y: y - 5))
        path.line(to: NSPoint(x: x + 1.75, y: y - 3))
        // The can, tapering towards its base.
        path.move(to: NSPoint(x: x - 3.75, y: y - 3))
        path.line(to: NSPoint(x: x - 3, y: y + 5))
        path.line(to: NSPoint(x: x + 3, y: y + 5))
        path.line(to: NSPoint(x: x + 3.75, y: y - 3))
        // Ribs.
        for rib in [x - 1.1, x + 1.1] {
            path.move(to: NSPoint(x: rib, y: y - 0.75))
            path.line(to: NSPoint(x: rib, y: y + 2.75))
        }
        path.lineWidth = 1.1
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    private func drawPlus() {
        let color = hoverPlus ? theme.tabActiveForeground : theme.tabInactiveForeground
        let center = NSPoint(x: plusFrame.midX, y: plusFrame.midY)
        let arm: CGFloat = 5
        let path = NSBezierPath()
        path.move(to: NSPoint(x: center.x - arm, y: center.y))
        path.line(to: NSPoint(x: center.x + arm, y: center.y))
        path.move(to: NSPoint(x: center.x, y: center.y - arm))
        path.line(to: NSPoint(x: center.x, y: center.y + arm))
        path.lineWidth = 1.4
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }

    private func drawOverflowChevron() {
        let center = NSPoint(x: overflowFrame.midX, y: overflowFrame.midY)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: center.x - 4, y: center.y - 2))
        path.line(to: NSPoint(x: center.x, y: center.y + 2))
        path.line(to: NSPoint(x: center.x + 4, y: center.y - 2))
        path.lineWidth = 1.4
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        (hoverOverflow ? theme.tabActiveForeground : theme.tabInactiveForeground).setStroke()
        path.stroke()
    }

    // MARK: - Hit testing

    func tabIndex(at point: NSPoint) -> Int? {
        guard strip.contains(point) else { return nil }
        return frames.firstIndex { $0.contains(point) }
    }

    /// Every tab by name, each with the close button it has in the strip. It
    /// stays open through clicks, until dismissed like any other menu.
    func overflowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        listMenu = menu
        updateListMenu()
        return menu
    }

    private func updateListMenu() {
        guard let menu = listMenu else { return }
        while menu.items.count > items.count { menu.removeItem(at: menu.items.count - 1) }
        while menu.items.count < items.count {
            let entry = NSMenuItem()
            entry.view = TabMenuRow(bar: self)
            menu.addItem(entry)
        }
        for (index, entry) in menu.items.enumerated() {
            entry.title = items[index].title
            entry.tag = index
            entry.state = index == selectedIndex ? .on : .off
            (entry.view as? TabMenuRow)?.show(items[index], at: index, isSelected: index == selectedIndex)
        }
    }

    fileprivate func selectFromList(_ index: Int) {
        guard items.indices.contains(index) else { return }
        delegate?.tabBar(self, didSelectTabAt: index)
    }

    /// A question cannot be answered from under an open menu, so only then does
    /// the list give way.
    fileprivate func closeFromList(_ index: Int) {
        guard items.indices.contains(index),
              delegate?.tabBar(self, closeQuietlyTabAt: index) == false else { return }
        listMenu?.cancelTracking()
        DispatchQueue.main.async { [weak self] in
            // Common modes include the menu's own; wait for it to be gone.
            RunLoop.main.perform(inModes: [.default]) {
                guard let self, self.items.indices.contains(index) else { return }
                self.delegate?.tabBar(self, didCloseTabAt: index)
            }
        }
    }

    private func showOverflowMenu() {
        let menu = overflowMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: overflowFrame.maxX - menu.size.width, y: bounds.maxY),
                   in: self)
    }

    override func scrollWheel(with event: NSEvent) {
        guard CGFloat(items.count) * (frames.first?.width ?? 0) > strip.width else { return super.scrollWheel(with: event) }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            ? event.scrollingDeltaX : event.scrollingDeltaY
        scrollOffset -= event.hasPreciseScrollingDeltas ? delta : delta * 10
        layoutTabs()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        if plusFrame.contains(point) {
            delegate?.tabBarDidRequestNewTab(self)
            return
        }
        if overflowFrame.contains(point) {
            showOverflowMenu()
            return
        }
        if let index = tabIndex(at: point) {
            if closeRect(in: frames[index]).contains(point) {
                delegate?.tabBar(self, didCloseTabAt: index)
            } else {
                delegate?.tabBar(self, didSelectTabAt: index)
            }
            return
        }
        // Dragging the empty strip should move the window, as in any titlebar.
        window?.performDrag(with: event)
    }

    /// Right-clicking acts on the tab under the pointer without selecting it —
    /// copying a path is not a reason to leave the document you were in.
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = tabIndex(at: point) else { return nil }
        return contextMenu(forTabAt: index)
    }

    /// Kept apart from the hit test above so the menu can be built, and its
    /// commands checked, without an event to hand.
    func contextMenu(forTabAt index: Int) -> NSMenu? {
        guard items.indices.contains(index) else { return nil }

        let menu = NSMenu()
        menu.autoenablesItems = false
        // An unsaved document has no path to copy and nothing on disk to show;
        // what it can do is become a file.
        let commands: [(String, Selector)] = items[index].url == nil
            ? [("Save As…", #selector(saveAs(_:)))]
            : [("Copy Path", #selector(copyPath(_:))),
               ("Reveal in Finder", #selector(revealInFinder(_:)))]
        for (title, action) in commands {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        return menu
    }

    @objc private func saveAs(_ sender: NSMenuItem) {
        delegate?.tabBar(self, didRequestSaveAsAt: sender.tag)
    }

    @objc private func copyPath(_ sender: NSMenuItem) {
        delegate?.tabBar(self, didRequestCopyPathAt: sender.tag)
    }

    @objc private func revealInFinder(_ sender: NSMenuItem) {
        delegate?.tabBar(self, didRequestRevealAt: sender.tag)
    }

    override func otherMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = tabIndex(at: point) { delegate?.tabBar(self, didCloseTabAt: index) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let newHover = tabIndex(at: point)
        let newHoverClose = newHover.map { closeRect(in: frames[$0]).contains(point) } ?? false
        let newPlus = plusFrame.contains(point)
        let newOverflow = overflowFrame.contains(point)
        if newOverflow != hoverOverflow || newHover != hoverIndex || newHoverClose != hoverIsClose || newPlus != hoverPlus {
            hoverIndex = newHover
            hoverIsClose = newHoverClose
            hoverPlus = newPlus
            hoverOverflow = newOverflow
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverIndex != nil || hoverPlus || hoverOverflow {
            hoverIndex = nil
            hoverIsClose = false
            hoverPlus = false
            hoverOverflow = false
            needsDisplay = true
        }
    }
}

extension TabBarView: NSViewToolTipOwner {

    /// The full path, or for an untitled document whatever tells it apart —
    /// the title in the strip is truncated well before either is readable.
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag,
              point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let index = tabIndex(at: point),
              items.indices.contains(index) else { return "" }
        if items[index].closesToTrash, point.x >= closeRect(in: frames[index]).minX {
            return "Move to Trash"
        }
        return items[index].tooltip
    }
}

// MARK: - Tab list

/// A tab in the list of all of them: click to go to it, or on its button to
/// close it.
final class TabMenuRow: NSView {
    private var item = TabItem(title: "", isDirty: false, tooltip: "", url: nil)
    private var index = 0
    private var isSelected = false
    private unowned let bar: TabBarView
    private var hoverIsClose = false

    static let size = NSSize(width: 280, height: 24)

    init(bar: TabBarView) {
        self.bar = bar
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        autoresizingMask = .width
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
    }

    func show(_ item: TabItem, at index: Int, isSelected: Bool) {
        self.item = item
        self.index = index
        self.isSelected = isSelected
        toolTip = item.tooltip
        setAccessibilityLabel(item.isDirty ? "\(item.title), edited" : item.title)
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: closeLabel) { [weak self] in self?.act(closing: true); return true }
        ])
        needsDisplay = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    private var closeLabel: String { item.closesToTrash ? "Move to Trash" : "Close Tab" }
    override var isFlipped: Bool { true }

    var closeRect: NSRect { NSRect(x: bounds.maxX - 28, y: bounds.midY - 8, width: 16, height: 16) }

    override func draw(_ dirtyRect: NSRect) {
        let isHighlighted = enclosingMenuItem?.isHighlighted ?? false
        if isHighlighted {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 5, yRadius: 5).fill()
        }
        let color: NSColor = isHighlighted ? .selectedMenuItemTextColor : .labelColor
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        style.baseWritingDirection = .leftToRight
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.menuFont(ofSize: 0), .foregroundColor: color, .paragraphStyle: style
        ]
        if isSelected { ("✓" as NSString).draw(at: NSPoint(x: 11, y: 3), withAttributes: attributes) }
        (item.title as NSString).draw(in: NSRect(x: 28, y: 3, width: closeRect.minX - 48, height: 18),
                                      withAttributes: attributes)
        if item.isDirty {
            color.withAlphaComponent(0.6).setFill()
            NSBezierPath(ovalIn: NSRect(x: closeRect.minX - 13, y: bounds.midY - 3, width: 6, height: 6)).fill()
        }
        if hoverIsClose {
            color.withAlphaComponent(0.2).setFill()
            NSBezierPath(roundedRect: closeRect, xRadius: 4, yRadius: 4).fill()
        }
        bar.drawCloseGlyph(in: closeRect, trash: item.closesToTrash, theme: bar.theme,
                           color: color, highlighted: false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        hoverIsClose = closeRect.contains(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) {
        hoverIsClose = false
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        click(at: convert(event.locationInWindow, from: nil))
    }

    func click(at point: NSPoint) {
        act(closing: closeRect.insetBy(dx: -3, dy: -3).contains(point))
    }

    override func accessibilityPerformPress() -> Bool {
        act(closing: false)
        return true
    }

    /// On the next turn, as closing may remove this very row.
    private func act(closing: Bool) {
        let (bar, index) = (bar, index)
        DispatchQueue.main.async { closing ? bar.closeFromList(index) : bar.selectFromList(index) }
    }
}

// MARK: - Accessibility

/// A part of the bar for VoiceOver, which cannot see into its drawing.
private final class TabBarElement: NSAccessibilityElement {
    var press: () -> Void = {}

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}

extension TabBarView {

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .tabGroup }
    override func accessibilityLabel() -> String? { "Tabs" }

    override func accessibilityChildren() -> [Any]? {
        var children: [TabBarElement] = []
        func add(_ role: NSAccessibility.Role, _ label: String, _ frame: NSRect,
                 press: @escaping () -> Void) -> TabBarElement {
            let element = TabBarElement()
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(role)
            element.setAccessibilityLabel(label)
            if let window { element.setAccessibilityFrame(window.convertToScreen(convert(frame, to: nil))) }
            element.press = press
            children.append(element)
            return element
        }
        for (index, item) in items.enumerated() {
            let tab = add(.radioButton, item.isDirty ? "\(item.title), edited" : item.title,
                          frames[index].intersection(strip)) { [weak self] in
                guard let self else { return }
                self.delegate?.tabBar(self, didSelectTabAt: index)
            }
            tab.setAccessibilityValue(index == selectedIndex)
            tab.setAccessibilityHelp(item.tooltip)
            let close = NSAccessibilityCustomAction(name: item.closesToTrash ? "Move to Trash" : "Close Tab") { [weak self] in
                guard let self else { return false }
                self.delegate?.tabBar(self, didCloseTabAt: index)
                return true
            }
            tab.setAccessibilityCustomActions([close])
        }
        _ = add(.menuButton, "All Tabs", overflowFrame) { [weak self] in self?.showOverflowMenu() }
        _ = add(.button, "New Tab", plusFrame) { [weak self] in
            guard let self else { return }
            self.delegate?.tabBarDidRequestNewTab(self)
        }
        return children
    }
}

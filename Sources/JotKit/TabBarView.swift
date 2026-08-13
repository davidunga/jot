import AppKit

struct TabItem {
    var title: String
    var isDirty: Bool
    var tooltip: String
}

protocol TabBarViewDelegate: AnyObject {
    func tabBar(_ bar: TabBarView, didSelectTabAt index: Int)
    func tabBar(_ bar: TabBarView, didCloseTabAt index: Int)
    func tabBarDidRequestNewTab(_ bar: TabBarView)
}

final class TabBarView: NSView {

    weak var delegate: TabBarViewDelegate?
    var theme: Theme = .dark { didSet { needsDisplay = true } }

    var items: [TabItem] = [] {
        didSet { layoutTabs(); needsDisplay = true }
    }

    var selectedIndex = 0 {
        didSet { needsDisplay = true }
    }

    static let preferredHeight: CGFloat = 34
    private let edgeInset: CGFloat = 8
    private let plusWidth: CGFloat = 34

    private var frames: [NSRect] = []
    private var plusFrame: NSRect = .zero
    private var hoverIndex: Int?
    private var hoverIsClose = false
    private var hoverPlus = false

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func layout() {
        super.layout()
        layoutTabs()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutTabs()
    }

    // MARK: - Layout

    private func layoutTabs() {
        frames.removeAll(keepingCapacity: true)
        let height = bounds.height
        let available = max(0, bounds.width - edgeInset * 2 - plusWidth - 12)
        guard !items.isEmpty else {
            plusFrame = NSRect(x: edgeInset, y: 0, width: plusWidth, height: height)
            return
        }

        let width = max(84, min(200, available / CGFloat(items.count)))
        var x = edgeInset
        for _ in items {
            frames.append(NSRect(x: x, y: 0, width: width, height: height))
            x += width
        }
        plusFrame = NSRect(x: x, y: 0, width: plusWidth, height: height)
    }

    private func closeRect(in frame: NSRect) -> NSRect {
        let size: CGFloat = 16
        let y = frame.midY - size / 2
        return NSRect(x: frame.maxX - size - 6, y: y, width: size, height: size)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        theme.chrome.setFill()
        // See BackgroundView: the dirty rect spans the window, not this view.
        dirtyRect.intersection(bounds).fill()

        for (index, frame) in frames.enumerated() where frame.intersects(dirtyRect) {
            drawTab(items[index], at: index, in: frame)
        }

        drawPlus()

        // A single 1pt contour: it runs along the bottom, turns up and over the
        // active tab, and continues out to the far edge — so the active tab is
        // enclosed by the same line that separates the strip from the document.
        theme.chromeBorder.setFill()
        let bottom = bounds.height - 1
        let active = frames.indices.contains(selectedIndex) ? frames[selectedIndex] : .zero
        var contour = [
            NSRect(x: 0, y: bottom, width: active.minX, height: 1),
            NSRect(x: active.maxX, y: bottom, width: bounds.width - active.maxX, height: 1)
        ]
        if !active.isEmpty {
            // Left and right run the full height so they meet the bottom
            // segments square, closing both corners.
            contour.append(NSRect(x: active.minX, y: 0, width: 1, height: active.height))
            contour.append(NSRect(x: active.maxX - 1, y: 0, width: 1, height: active.height))
            contour.append(NSRect(x: active.minX, y: 0, width: active.width, height: 1))
        }
        for segment in contour where segment.width > 0 {
            segment.fill()
        }
    }

    private func drawTab(_ item: TabItem, at index: Int, in frame: NSRect) {
        let isSelected = index == selectedIndex

        if isSelected {
            theme.tabActiveBackground.setFill()
            frame.fill()
        } else if hoverIndex == index {
            theme.background.withAlphaComponent(0.45).setFill()
            frame.fill()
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
        style.lineBreakMode = .byTruncatingMiddle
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
                           color: hoverIsClose ? theme.tabActiveForeground : theme.tabInactiveForeground,
                           highlighted: hoverIsClose)
        } else if item.isDirty {
            let dot = NSRect(x: indicator.midX - 3.5, y: indicator.midY - 3.5, width: 7, height: 7)
            (isSelected ? theme.accent : theme.tabInactiveForeground).setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
    }

    private func drawCloseGlyph(in rect: NSRect, color: NSColor, highlighted: Bool) {
        if highlighted {
            theme.foreground.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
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

    // MARK: - Hit testing

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        if plusFrame.contains(point) {
            delegate?.tabBarDidRequestNewTab(self)
            return
        }
        for (index, frame) in frames.enumerated() where frame.contains(point) {
            if closeRect(in: frame).contains(point) {
                delegate?.tabBar(self, didCloseTabAt: index)
            } else if event.clickCount == 2 {
                delegate?.tabBar(self, didSelectTabAt: index)
            } else {
                delegate?.tabBar(self, didSelectTabAt: index)
            }
            return
        }
        // Dragging the empty strip should move the window, as in any titlebar.
        window?.performDrag(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        for (index, frame) in frames.enumerated() where frame.contains(point) {
            delegate?.tabBar(self, didCloseTabAt: index)
            return
        }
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
        var newHover: Int?
        var newHoverClose = false
        for (index, frame) in frames.enumerated() where frame.contains(point) {
            newHover = index
            newHoverClose = closeRect(in: frame).contains(point)
            break
        }
        let newPlus = plusFrame.contains(point)
        if newHover != hoverIndex || newHoverClose != hoverIsClose || newPlus != hoverPlus {
            hoverIndex = newHover
            hoverIsClose = newHoverClose
            hoverPlus = newPlus
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverIndex != nil || hoverPlus {
            hoverIndex = nil
            hoverIsClose = false
            hoverPlus = false
            needsDisplay = true
        }
    }
}

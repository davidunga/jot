import AppKit

/// Widens the strip along a window's sides where a drag resizes it.
///
/// AppKit gives a titled window about three points of grabbable border down
/// each side — measured, not guessed — against sixteen-point squares at the
/// corners. Three points is a small target, and in an editor whose text runs
/// out to the window's edge the cursor over that strip is an I-beam, so
/// nothing hints the border is there at all. This view lies over the content
/// and takes the drag anywhere within `depth` of a side.
///
/// AppKit hit-tests its own border first, so this only ever picks up what
/// falls past it: the corners and the titlebar stay entirely AppKit's, and so
/// do the innermost few points of each side.
///
/// It covers everything below the tab strip. The strip runs out to both edges
/// and answers to clicks along its whole length, so the first tab would lose
/// its left few points to a resize — better to leave that band to AppKit than
/// to argue with it point by point.
final class WindowResizeBorder: NSView {

    /// How far into the window each side stays grabbable. Comfortably more
    /// than AppKit's three points, and short of the sixteen it gives a corner,
    /// so the corner keeps its own larger target.
    static let depth: CGFloat = 8

    enum Side {
        case left, right, bottom
    }

    // MARK: - Geometry

    /// Which side of the window a point belongs to, in this view's own
    /// coordinates. A point near two sides is a corner, and corners are
    /// AppKit's — it claims a sixteen-point square at each, so in practice one
    /// never reaches here.
    func side(at point: NSPoint) -> Side? {
        let near: [(Side, Bool)] = [
            (.left, point.x < Self.depth),
            (.right, point.x > bounds.maxX - Self.depth),
            // Unflipped, like the window's content view: y grows upward.
            (.bottom, point.y < Self.depth)
        ]
        let sides = near.filter(\.1).map(\.0)
        return sides.count == 1 ? sides[0] : nil
    }

    /// The frame a drag of `delta` produces, in screen coordinates. The side
    /// opposite the one being dragged stays put. Kept apart from the tracking
    /// loop, and from any window, because this is the part with arithmetic in
    /// it worth testing.
    static func frame(resizing frame: NSRect, side: Side, by delta: NSSize,
                      between smallest: NSSize, and largest: NSSize) -> NSRect {
        func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            min(max(value, low), max(low, high))
        }

        var result = frame
        switch side {
        case .right:
            result.size.width = clamp(frame.width + delta.width, smallest.width, largest.width)
        case .left:
            result.size.width = clamp(frame.width - delta.width, smallest.width, largest.width)
            result.origin.x = frame.maxX - result.width
        case .bottom:
            result.size.height = clamp(frame.height - delta.height, smallest.height, largest.height)
            result.origin.y = frame.maxY - result.height
        }
        return result
    }

    // MARK: - Hit testing

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Nothing here checks the point against the view the way the stock
        // implementation would, and the view stops below the tab strip, so the
        // bounds test has to be made by hand.
        let local = convert(point, from: superview)
        guard NSMouseInRect(local, bounds, isFlipped),
              side(at: local) != nil,
              !isSpokenFor(point) else { return nil }
        return self
    }

    /// Whether something under this point already answers to a click. The
    /// scroller and the status bar's language popup both come within a few
    /// points of an edge, and a wider border must not swallow them; where one
    /// of them does, the side falls back to the border AppKit draws for
    /// itself. A label is not one of these — it has no action, and the strip
    /// of window edge behind it is worth more than it is.
    private func isSpokenFor(_ pointInSuperview: NSPoint) -> Bool {
        guard let superview else { return false }
        // Front to back: the first view to answer is the one that would have
        // taken the click.
        for sibling in superview.subviews.reversed() where sibling !== self {
            guard let hit = sibling.hitTest(pointInSuperview) else { continue }
            guard let control = hit as? NSControl else { return false }
            return control.isEnabled && (control.action != nil || control is NSScroller)
        }
        return false
    }

    override func resetCursorRects() {
        let depth = Self.depth
        addCursorRect(NSRect(x: 0, y: 0, width: depth, height: bounds.height),
                      cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: bounds.maxX - depth, y: 0, width: depth, height: bounds.height),
                      cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: 0, y: 0, width: bounds.width, height: depth),
                      cursor: .resizeUpDown)
    }

    // MARK: - Dragging

    /// A background window resizes on the first click, the way AppKit's own
    /// border does, rather than spending it on coming forward.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window,
              let side = side(at: convert(event.locationInWindow, from: nil)) else { return }

        // On screen, not in the window: the window is about to move out from
        // under the pointer, and a drag is a distance the pointer travels.
        let anchor = window.convertPoint(toScreen: event.locationInWindow)
        let original = window.frame
        let smallest = window.minSize
        let largest = window.maxSize

        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp],
                           timeout: NSEvent.foreverDuration,
                           mode: .eventTracking) { tracked, stop in
            guard let tracked, tracked.type == .leftMouseDragged else {
                stop.pointee = true
                return
            }
            let now = window.convertPoint(toScreen: tracked.locationInWindow)
            window.setFrame(Self.frame(resizing: original, side: side,
                                       by: NSSize(width: now.x - anchor.x,
                                                  height: now.y - anchor.y),
                                       between: smallest, and: largest),
                            display: true)
        }
    }
}

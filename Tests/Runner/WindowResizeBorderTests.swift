import AppKit

/// A window with the border installed, laid out and ready to hit-test. Hit
/// tests go through the content view rather than the window so they exercise
/// the border directly — AppKit's own frame would otherwise answer first for
/// the outermost few points, which is exactly the arrangement being relied on.
private func borderedWindow(size: NSSize = NSSize(width: 700, height: 460))
    -> (NSWindow, WindowResizeBorder, NSView) {
    let controller = MainWindowController()
    let window = controller.window!
    window.setContentSize(size)
    _ = controller.workspace.view
    controller.workspace.newTab(nil)
    let content = window.contentView!
    content.layoutSubtreeIfNeeded()
    let border = content.subviews.compactMap { $0 as? WindowResizeBorder }.first!
    return (window, border, content)
}

func windowResizeBorderTests() {
    suite("Window resize border") {

        let depth = WindowResizeBorder.depth

        test("the border is wider than the one AppKit draws") {
            // Measured: AppKit claims about three and a half points down each
            // side. Anything at or under that is not worth installing a view
            // for.
            check(depth > 4, "expected more than four points, got \(depth)")
        }

        test("each side is grabbable to its full depth") {
            let (_, border, content) = borderedWindow()
            // Mid-height and mid-width, well clear of the corners.
            let midY = content.bounds.midY, midX = content.bounds.midX
            for inward in stride(from: CGFloat(1), to: depth, by: 1) {
                expectEqual(content.hitTest(NSPoint(x: inward, y: midY)) as? WindowResizeBorder,
                            border, "left edge \(inward)pt in")
                expectEqual(content.hitTest(NSPoint(x: content.bounds.maxX - inward, y: midY))
                                as? WindowResizeBorder,
                            border, "right edge \(inward)pt in")
                expectEqual(content.hitTest(NSPoint(x: midX, y: inward)) as? WindowResizeBorder,
                            border, "bottom edge \(inward)pt in")
            }
        }

        test("past the border the content answers as it always did") {
            let (_, _, content) = borderedWindow()
            let hit = content.hitTest(NSPoint(x: depth + 2, y: content.bounds.midY))
            check(hit is WindowResizeBorder == false, "expected content, got \(String(describing: hit))")
        }

        test("the tab strip keeps its whole width, first tab included") {
            let (_, border, content) = borderedWindow()
            // The strip runs from the top of the content down to the border.
            for y in stride(from: border.frame.maxY + 1, to: content.bounds.maxY, by: 4) {
                for x in [CGFloat(1), depth / 2, depth - 1] {
                    let hit = content.hitTest(NSPoint(x: x, y: y))
                    check(hit is WindowResizeBorder == false,
                          "the strip at (\(x), \(y)) is not a resize edge")
                }
            }
        }

        test("a corner is left to AppKit, which already makes it generous") {
            let (_, border, _) = borderedWindow()
            expectEqual(border.side(at: NSPoint(x: 2, y: 2)), nil, "bottom-left")
            expectEqual(border.side(at: NSPoint(x: border.bounds.maxX - 2, y: 2)), nil, "bottom-right")
            expectEqual(border.side(at: NSPoint(x: 2, y: border.bounds.midY)), .left)
        }

        test("the border yields to anything that answers to a click") {
            let (_, _, content) = borderedWindow()
            // The language popup sits at the bottom right, inside the bottom
            // edge's depth. Resizing must not cost the user the menu.
            let popup = descendants(of: content).compactMap { $0 as? NSPopUpButton }.first
            guard let popup else { return check(false, "no language popup found") }
            let box = popup.convert(popup.bounds, to: content)
            let onIt = NSPoint(x: box.midX, y: box.minY + 1)
            check(onIt.y < depth,
                  "the popup should reach into the border to be a real test: \(box)")
            let hit = content.hitTest(onIt)
            check(hit is WindowResizeBorder == false,
                  "expected the popup, got \(String(describing: hit))")
        }

        test("dragging a side moves it and leaves the other three") {
            let start = NSRect(x: 100, y: 200, width: 700, height: 460)
            let smallest = NSSize(width: 480, height: 320)
            let largest = NSSize(width: 4000, height: 4000)

            let right = WindowResizeBorder.frame(resizing: start, side: .right,
                                                 by: NSSize(width: 40, height: 0),
                                                 between: smallest, and: largest)
            expectEqual(right, NSRect(x: 100, y: 200, width: 740, height: 460))

            // Dragging the left side left widens the window without moving its
            // right edge — the arithmetic that is easy to get backwards.
            let left = WindowResizeBorder.frame(resizing: start, side: .left,
                                                by: NSSize(width: -40, height: 0),
                                                between: smallest, and: largest)
            expectEqual(left, NSRect(x: 60, y: 200, width: 740, height: 460))
            expectEqual(left.maxX, start.maxX, "the right edge stayed put")

            // Screen coordinates run upward, so dragging the bottom down is a
            // negative delta that makes the window taller.
            let bottom = WindowResizeBorder.frame(resizing: start, side: .bottom,
                                                  by: NSSize(width: 0, height: -30),
                                                  between: smallest, and: largest)
            expectEqual(bottom, NSRect(x: 100, y: 170, width: 700, height: 490))
            expectEqual(bottom.maxY, start.maxY, "the top edge stayed put")
        }

        test("a drag past the minimum stops at it, without dragging the window") {
            let start = NSRect(x: 100, y: 200, width: 700, height: 460)
            let smallest = NSSize(width: 480, height: 320)
            let largest = NSSize(width: 4000, height: 4000)

            // Far more than the window has to give, from the left.
            let left = WindowResizeBorder.frame(resizing: start, side: .left,
                                                by: NSSize(width: 900, height: 0),
                                                between: smallest, and: largest)
            expectEqual(left.width, 480, "clamped to the minimum")
            expectEqual(left.maxX, start.maxX, "and still anchored to the right edge")

            let bottom = WindowResizeBorder.frame(resizing: start, side: .bottom,
                                                  by: NSSize(width: 0, height: 900),
                                                  between: smallest, and: largest)
            expectEqual(bottom.height, 320, "clamped to the minimum")
            expectEqual(bottom.maxY, start.maxY, "and still anchored to the top edge")
        }
    }
}

private func descendants(of view: NSView) -> [NSView] {
    view.subviews + view.subviews.flatMap(descendants(of:))
}

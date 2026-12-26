import AppKit

/// Lies over the top of the editor and fades the text into the background as
/// it nears the tab strip, so a scrolled document slips under the bar rather
/// than being cut off at its line.
///
/// It fades to the document's own colour instead of casting a shadow: a shadow
/// is lost on a near-black theme, and would cross the foot of the active tab,
/// which is drawn open to the document.
final class ScrollFadeView: NSView {

    /// Shorter than the editor's own top inset, so a document that is not
    /// scrolled has nothing under the fade.
    static let preferredHeight: CGFloat = 8

    var color: NSColor = .clear { didSet { needsDisplay = true } }

    override var isOpaque: Bool { false }

    /// Clicks, scrolls and the cursor all belong to the editor beneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        // Drawn as half-point strips, not an NSGradient: a PDF context, which
        // is how EdtShot captures the window, drops a gradient's alpha.
        let step: CGFloat = 0.5
        for y in stride(from: 0, to: bounds.height, by: step) {
            // Unflipped: clear at the bottom, solid for the last two points, a
            // sliver of padding under the bar's line.
            let alpha = min(1, (y + step / 2) / (bounds.height - 2))
            color.withAlphaComponent(alpha).setFill()
            NSRect(x: 0, y: y, width: bounds.width, height: step).fill(using: .sourceOver)
        }
    }
}

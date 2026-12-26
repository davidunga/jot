import AppKit

/// Renders a fully configured editor window into a PNG without needing an
/// interactive display session. Used to inspect the UI from a terminal.
public enum Screenshot {

    public struct Options {
        public var files: [URL]
        public var size: NSSize
        public var selectedTab: Int
        public var theme: ThemeChoice
        public var wrapsLines: Bool
        public var showsLineNumbers: Bool
        public var showsStatusBar: Bool
        public var settle: TimeInterval

        public enum ThemeChoice: String {
            case system, dark, light
        }

        public init(files: [URL],
                    size: NSSize = NSSize(width: 1100, height: 720),
                    selectedTab: Int = 0,
                    theme: ThemeChoice = .dark,
                    wrapsLines: Bool = false,
                    showsLineNumbers: Bool = true,
                    showsStatusBar: Bool = true,
                    settle: TimeInterval = 0.6) {
            self.files = files
            self.size = size
            self.selectedTab = selectedTab
            self.theme = theme
            self.wrapsLines = wrapsLines
            self.showsLineNumbers = showsLineNumbers
            self.showsStatusBar = showsStatusBar
            self.settle = settle
        }
    }

    public enum RenderError: Error {
        case couldNotCreateBitmap
        case couldNotEncodePNG
    }

    /// `capture`, when given, photographs the window on screen, title bar and
    /// all, in place of drawing its content.
    @MainActor
    public static func render(_ options: Options, to output: URL,
                              capture: ((NSWindow) -> Data?)? = nil) throws {
        switch options.theme {
        case .dark: Settings.shared.themePreference = .dark
        case .light: Settings.shared.themePreference = .light
        case .system: Settings.shared.themePreference = .system
        }
        Settings.shared.wrapsLines = options.wrapsLines
        Settings.shared.showsLineNumbers = options.showsLineNumbers
        Settings.shared.showsStatusBar = options.showsStatusBar

        let controller = MainWindowController()
        guard let window = controller.window else { throw RenderError.couldNotCreateBitmap }
        window.setContentSize(options.size)

        let workspace = controller.workspace
        _ = workspace.view  // force loadView
        window.orderFront(nil)

        if options.files.isEmpty {
            workspace.newTab(nil)
        } else {
            options.files.forEach { workspace.open(url: $0) }
        }
        if workspace.panes.indices.contains(options.selectedTab) {
            workspace.select(index: options.selectedTab)
        }

        // Let TextKit finish layout and the views draw at least once.
        RunLoop.current.run(until: Date().addingTimeInterval(options.settle))
        window.contentView?.layoutSubtreeIfNeeded()
        workspace.panes.forEach { $0.highlightVisible() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        if let capture {
            guard let data = capture(window) else { throw RenderError.couldNotCreateBitmap }
            try data.write(to: output)
            window.orderOut(nil)
            return
        }

        guard let content = window.contentView else { throw RenderError.couldNotCreateBitmap }

        // Syntax colours live in the layout manager's *temporary* attributes,
        // which AppKit deliberately ignores outside an on-screen context — so
        // an offscreen capture would come out monochrome. Copy them onto the
        // text storage just for the render.
        workspace.panes.forEach { flattenTemporaryAttributes(of: $0) }

        // Vector capture. `cacheDisplay` returns blank output for this layer
        // -backed hierarchy, so drive every view's draw(_:) via PDF and
        // rasterize at 2x.
        let pdf = content.dataWithPDF(inside: content.bounds)
        guard let image = NSImage(data: pdf) else { throw RenderError.couldNotEncodePNG }
        let scale = 2
        let width = Int(content.bounds.width) * scale
        let height = Int(content.bounds.height) * scale
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else {
            throw RenderError.couldNotCreateBitmap
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw RenderError.couldNotEncodePNG
        }
        try data.write(to: output)
        window.orderOut(nil)
    }

    @MainActor
    private static func flattenTemporaryAttributes(of pane: EditorPane) {
        let storage = pane.storage
        let layoutManager = pane.layoutManager
        let length = storage.length
        guard length > 0 else { return }

        storage.beginEditing()
        var index = 0
        while index < length {
            var effective = NSRange(location: index, length: 0)
            let attributes = layoutManager.temporaryAttributes(atCharacterIndex: index,
                                                               effectiveRange: &effective)
            if effective.length > 0 {
                for (key, value) in attributes where key == .foregroundColor
                    || key == .obliqueness || key == .strokeWidth
                    || key == .underlineStyle || key == .backgroundColor {
                    storage.addAttribute(key, value: value, range: effective)
                }
            }
            index = max(NSMaxRange(effective), index + 1)
        }
        storage.endEditing()
    }
}

import AppKit
import JotKit

// Usage: JotShot <out.png> [--dark|--light] [--wrap] [--no-numbers] [--no-status]
//                         [--window] [--select N] [--size WxH] <files...>
// --window captures the real window, with its title bar and shadow, and so
// needs a display.

var arguments = Array(CommandLine.arguments.dropFirst())
guard !arguments.isEmpty else {
    FileHandle.standardError.write(Data("usage: JotShot <out.png> [options] <files...>\n".utf8))
    exit(2)
}

let output = URL(fileURLWithPath: arguments.removeFirst())
var theme = Screenshot.Options.ThemeChoice.dark
var wraps = false
var numbers = true
var status = true
var wholeWindow = false
var selected = 0
var size = NSSize(width: 1100, height: 720)
var files: [URL] = []

while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--dark": theme = .dark
    case "--light": theme = .light
    case "--system": theme = .system
    case "--wrap": wraps = true
    case "--no-numbers": numbers = false
    case "--no-status": status = false
    case "--window": wholeWindow = true
    case "--select":
        if !arguments.isEmpty { selected = Int(arguments.removeFirst()) ?? 0 }
    case "--size":
        if !arguments.isEmpty {
            let parts = arguments.removeFirst().split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 { size = NSSize(width: parts[0], height: parts[1]) }
        }
    default:
        files.append(URL(fileURLWithPath: argument))
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()

let options = Screenshot.Options(files: files, size: size, selectedTab: selected, theme: theme,
                                 wrapsLines: wraps, showsLineNumbers: numbers, showsStatusBar: status)

/// A program may capture its own windows without screen recording permission.
/// The function is still in the system but no longer in the SDK's headers.
func capture(_ window: NSWindow) -> Data? {
    typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    // Drawn as the front window, with coloured buttons, but without taking the
    // keyboard from whatever is in use.
    let active: @convention(block) (AnyObject) -> Bool = { _ in true }
    for name in ["isKeyWindow", "isMainWindow", "_hasActiveAppearance", "hasKeyAppearance", "hasMainAppearance"] {
        guard let method = class_getInstanceMethod(NSWindow.self, Selector(name)) else { continue }
        method_setImplementation(method, imp_implementationWithBlock(active))
    }
    window.becomeKey()
    window.becomeMain()
    RunLoop.current.run(until: Date().addingTimeInterval(0.4))

    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
    let create = unsafeBitCast(symbol, to: Capture.self)
    let onlyThisWindow: UInt32 = 1 << 3, bestResolution: UInt32 = 1 << 3
    guard let image = create(.null, onlyThisWindow, UInt32(window.windowNumber), bestResolution)?
        .takeRetainedValue() else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
}
do {
    try MainActor.assumeIsolated {
        try Screenshot.render(options, to: output, capture: wholeWindow ? capture : nil)
    }
    print("Wrote \(output.path)")
} catch {
    FileHandle.standardError.write(Data("render failed: \(error)\n".utf8))
    exit(1)
}

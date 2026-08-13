import AppKit
import JotKit

// Usage: JotShot <out.png> [--dark|--light] [--select N] [--size WxH] <files...>

var arguments = Array(CommandLine.arguments.dropFirst())
guard !arguments.isEmpty else {
    FileHandle.standardError.write(Data("usage: JotShot <out.png> [options] <files...>\n".utf8))
    exit(2)
}

let output = URL(fileURLWithPath: arguments.removeFirst())
var theme = Screenshot.Options.ThemeChoice.dark
var selected = 0
var size = NSSize(width: 1100, height: 720)
var files: [URL] = []

while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--dark": theme = .dark
    case "--light": theme = .light
    case "--system": theme = .system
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

let options = Screenshot.Options(files: files, size: size, selectedTab: selected, theme: theme)
do {
    try MainActor.assumeIsolated {
        try Screenshot.render(options, to: output)
    }
    print("Wrote \(output.path)")
} catch {
    FileHandle.standardError.write(Data("render failed: \(error)\n".utf8))
    exit(1)
}

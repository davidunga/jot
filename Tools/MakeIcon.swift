#!/usr/bin/env swift
import AppKit
import Foundation

// Renders the app icon: a dark tile with three text bars, alternating the side
// they start from — the mark is the mixed-direction line, which is what this
// editor is about.

let output = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: "Jot.icns")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

func render(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                              pixelsWide: size, pixelsHigh: size,
                              bitsPerSample: 8, samplesPerPixel: 4,
                              hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB,
                              bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context

    let s = CGFloat(size)
    let tile = NSRect(x: s * 0.045, y: s * 0.045, width: s * 0.91, height: s * 0.91)
    let radius = s * 0.222

    let gradient = NSGradient(colors: [color(0x272B34), color(0x15171C)])!
    let path = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)
    gradient.draw(in: path, angle: -90)

    color(0xFFFFFF, 0.07).setStroke()
    path.lineWidth = max(1, s * 0.006)
    path.stroke()

    // width, y, leading?, color
    let bars: [(CGFloat, CGFloat, Bool, NSColor)] = [
        (0.46, 0.615, true, color(0x6EA8FE)),
        (0.46, 0.462, false, color(0xC8CCD4)),
        (0.28, 0.309, true, color(0x6B7280))
    ]

    for (width, y, isLeading, barColor) in bars {
        let barWidth = s * width
        let barHeight = s * 0.076
        let x = isLeading ? s * 0.20 : s * 0.80 - barWidth
        let rect = NSRect(x: x, y: s * y - barHeight / 2, width: barWidth, height: barHeight)
        barColor.setFill()
        NSBezierPath(roundedRect: rect, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let workspace = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("Jot-\(UUID().uuidString).iconset")
try? FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]

for variant in variants {
    let rep = render(size: variant.pixels)
    guard let data = rep.representation(using: .png, properties: [:]) else { continue }
    try data.write(to: workspace.appendingPathComponent("\(variant.name).png"))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", workspace.path, "-o", output.path]
try process.run()
process.waitUntilExit()
try? FileManager.default.removeItem(at: workspace)

if process.terminationStatus == 0 {
    print("Wrote \(output.path)")
} else {
    print("iconutil failed with status \(process.terminationStatus)")
    exit(1)
}

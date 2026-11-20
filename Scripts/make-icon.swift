#!/usr/bin/env swift
// Renders the app icon (SF Symbol on a gradient rounded square) as a 1024px PNG.
// Usage: swift Scripts/make-icon.swift <output.png>
import AppKit

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.png>\n".utf8))
    exit(2)
}
let size = 1024
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let ctx = NSGraphicsContext(bitmapImageRep: rep) else { fatalError("cannot create bitmap") }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx

// Standard macOS icon grid: 824pt rounded square centred in 1024.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.42, green: 0.27, blue: 0.95, alpha: 1),
                    NSColor(red: 0.95, green: 0.25, blue: 0.55, alpha: 1)])!.draw(in: shape, angle: -55)

func symbol(_ name: String, pointSize: CGFloat) -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        .applying(.init(paletteColors: [.white]))
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    else { fatalError("missing symbol \(name)") }
    return image
}
func draw(_ image: NSImage, centeredAt c: NSPoint, alpha: CGFloat = 1) {
    let s = image.size
    image.draw(in: NSRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height),
               from: .zero, operation: .sourceOver, fraction: alpha)
}
draw(symbol("waveform", pointSize: 400), centeredAt: NSPoint(x: 512, y: 540))
draw(symbol("tag.fill", pointSize: 190), centeredAt: NSPoint(x: 700, y: 310), alpha: 0.95)

NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("png encode failed") }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

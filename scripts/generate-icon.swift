#!/usr/bin/env swift
// Generates Resources/AppIcon.icns from scratch — a dark indigo squircle
// with a white mic glyph and a small waveform accent, in line with macOS
// app icon conventions (1024x1024 canvas, ~82% content area). Not part of
// the SwiftPM target; a one-off design tool run by hand, not at app build
// time. Re-run this after any tweak, then re-run build-app.sh.
import AppKit

let canvasSize: CGFloat = 1024
let outputDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources")
let pngURL = outputDir.appendingPathComponent("AppIcon-1024.png")

let image = NSImage(size: NSSize(width: canvasSize, height: canvasSize), flipped: false) { rect in
    guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

    // Background squircle — macOS-style rounded square, not a full circle.
    let radius = canvasSize * 0.18
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    let bgGradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.36, green: 0.27, blue: 0.62, alpha: 1.0), // soft violet
        NSColor(calibratedRed: 0.13, green: 0.11, blue: 0.30, alpha: 1.0)  // deep indigo
    ])
    bgGradient?.draw(in: bgPath, angle: -90)

    // Faint radial highlight behind the glyph for a bit of depth, kept
    // subtle so it reads flat/modern rather than glossy-skeuomorphic.
    ctx.saveGState()
    bgPath.setClip()
    if let glow = NSGradient(colors: [
        NSColor(white: 1.0, alpha: 0.16),
        NSColor(white: 1.0, alpha: 0.0)
    ]) {
        let glowCenter = NSPoint(x: canvasSize * 0.5, y: canvasSize * 0.62)
        glow.draw(fromCenter: glowCenter, radius: 0, toCenter: glowCenter, radius: canvasSize * 0.42, options: [])
    }
    ctx.restoreGState()

    // Mic glyph, centered slightly above middle to leave room for the
    // waveform accent underneath.
    let micConfig = NSImage.SymbolConfiguration(pointSize: canvasSize * 0.42, weight: .medium)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    if let mic = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(micConfig) {
        let micRect = NSRect(
            x: (canvasSize - mic.size.width) / 2,
            y: (canvasSize - mic.size.height) / 2 + canvasSize * 0.05,
            width: mic.size.width,
            height: mic.size.height
        )
        mic.draw(in: micRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    // Small waveform accent under the mic — reads as "notes/audio" at a
    // glance, distinguishes this from a plain system mic glyph.
    let barCount = 5
    let barWidth: CGFloat = canvasSize * 0.028
    let gap: CGFloat = canvasSize * 0.022
    let heights: [CGFloat] = [0.05, 0.09, 0.05, 0.09, 0.05].map { $0 * canvasSize }
    let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * gap
    var x = (canvasSize - totalWidth) / 2
    let baseline = canvasSize * 0.27
    NSColor.white.withAlphaComponent(0.85).setFill()
    for h in heights {
        let bar = NSBezierPath(roundedRect: NSRect(x: x, y: baseline - h / 2, width: barWidth, height: h), xRadius: barWidth / 2, yRadius: barWidth / 2)
        bar.fill()
        x += barWidth + gap
    }

    return true
}

guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    fputs("error: failed to rasterize icon\n", stderr)
    exit(1)
}
try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
try png.write(to: pngURL)
print("Wrote \(pngURL.path)")

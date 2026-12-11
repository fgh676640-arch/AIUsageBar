#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: generate_icon.swift <iconset_output_dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])

func renderIcon(size: Int) -> Data? {
    let cgSize = CGSize(width: size, height: size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    ctx.shouldAntialias = true

    let scale = CGFloat(size) / 1024.0
    let rect = NSRect(origin: .zero, size: cgSize)
    let inset = 64.0 * scale
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let cornerRadius = 210.0 * scale

    // Background rounded squircle
    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)
    let bgGradient = NSGradient(
        starting: NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.16, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.14, green: 0.18, blue: 0.28, alpha: 1.0)
    )
    bgGradient?.draw(in: bgPath, angle: -55)

    // Subtle border
    NSColor.white.withAlphaComponent(0.14).setStroke()
    bgPath.lineWidth = 10.0 * scale
    bgPath.stroke()

    let center = NSPoint(x: cgSize.width / 2.0, y: cgSize.height / 2.0)

    func drawArc(radius: CGFloat, lineWidth: CGFloat, fraction: CGFloat, color: NSColor) {
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        NSColor.white.withAlphaComponent(0.10).setStroke()
        track.lineWidth = lineWidth
        track.stroke()

        let startAngle: CGFloat = 90
        let endAngle: CGFloat = 90 - 360 * fraction
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
        color.setStroke()
        arc.lineWidth = lineWidth
        arc.lineCapStyle = .round
        arc.stroke()
    }

    // Concentric quota rings for ChatGPT (Green), Claude (Terracotta), Gemini (Blue)
    drawArc(
        radius: 315 * scale,
        lineWidth: 54 * scale,
        fraction: 0.78,
        color: NSColor(calibratedRed: 0.06, green: 0.72, blue: 0.56, alpha: 1.0)
    )
    drawArc(
        radius: 230 * scale,
        lineWidth: 54 * scale,
        fraction: 0.62,
        color: NSColor(calibratedRed: 0.90, green: 0.50, blue: 0.36, alpha: 1.0)
    )
    drawArc(
        radius: 145 * scale,
        lineWidth: 54 * scale,
        fraction: 0.86,
        color: NSColor(calibratedRed: 0.32, green: 0.58, blue: 1.0, alpha: 1.0)
    )

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    if let pngData = renderIcon(size: px) {
        try pngData.write(to: outputDir.appendingPathComponent(filename))
    }
}

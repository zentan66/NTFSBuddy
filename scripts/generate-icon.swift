#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
let workDir = outputICNS.deletingLastPathComponent()
let iconsetURL = workDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)

let fm = FileManager.default
try? fm.removeItem(at: iconsetURL)
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return nil
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS Big Sur / Tahoe style rounded squircle inset
    let inset = s * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Background gradient (deep slate-blue to rich emerald-teal)
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.08, green: 0.14, blue: 0.24, alpha: 1.0),
        CGColor(red: 0.07, green: 0.36, blue: 0.42, alpha: 1.0),
        CGColor(red: 0.11, green: 0.62, blue: 0.52, alpha: 1.0)
    ] as CFArray
    let locations: [CGFloat] = [0.0, 0.55, 1.0]
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: locations) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // Subtle top specular highlight
    let glowColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.22),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: s * 0.35, y: s * 0.82),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.35, y: s * 0.82),
            endRadius: s * 0.55,
            options: []
        )
    }
    ctx.restoreGState()

    // Crisp outer rim
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1, s * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    // Drive enclosure body (frosted silver/white rounded rectangle)
    let driveRect = CGRect(x: s * 0.21, y: s * 0.25, width: s * 0.58, height: s * 0.44)
    let driveRadius = s * 0.075
    let drivePath = CGPath(roundedRect: driveRect, cornerWidth: driveRadius, cornerHeight: driveRadius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.025), blur: s * 0.06, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.32))
    ctx.addPath(drivePath)
    ctx.setFillColor(CGColor(red: 0.96, green: 0.98, blue: 0.99, alpha: 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    // Bottom drive bezel strip
    let bezelRect = CGRect(x: driveRect.minX, y: driveRect.minY, width: driveRect.width, height: driveRect.height * 0.34)
    ctx.saveGState()
    ctx.addPath(drivePath)
    ctx.clip()
    ctx.setFillColor(CGColor(red: 0.86, green: 0.90, blue: 0.93, alpha: 1.0))
    ctx.fill(bezelRect)
    ctx.restoreGState()

    // Status LED dot (vivid emerald green)
    let ledSize = s * 0.065
    let ledRect = CGRect(
        x: driveRect.maxX - s * 0.125,
        y: bezelRect.midY - ledSize / 2,
        width: ledSize,
        height: ledSize
    )
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.04, color: CGColor(red: 0.12, green: 0.85, blue: 0.48, alpha: 0.9))
    ctx.setFillColor(CGColor(red: 0.13, green: 0.82, blue: 0.46, alpha: 1.0))
    ctx.fillEllipse(in: ledRect)
    ctx.restoreGState()

    // Ventilation / slot bar on left of bezel
    let slotRect = CGRect(
        x: driveRect.minX + s * 0.06,
        y: bezelRect.midY - s * 0.018,
        width: s * 0.24,
        height: s * 0.036
    )
    let slotPath = CGPath(roundedRect: slotRect, cornerWidth: s * 0.018, cornerHeight: s * 0.018, transform: nil)
    ctx.addPath(slotPath)
    ctx.setFillColor(CGColor(red: 0.45, green: 0.54, blue: 0.62, alpha: 0.7))
    ctx.fillPath()

    // "NTFS" typography on the upper silver face of the drive
    if size >= 32 {
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx

        let fontSize = s * 0.145
        let font = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(calibratedRed: 0.08, green: 0.24, blue: 0.32, alpha: 1.0)
        ]
        let text = "NTFS" as NSString
        let textSize = text.size(withAttributes: attrs)
        let upperMidY = bezelRect.maxY + (driveRect.maxY - bezelRect.maxY) / 2
        let textOrigin = CGPoint(
            x: driveRect.midX - textSize.width / 2,
            y: upperMidY - textSize.height / 2
        )
        text.draw(at: textOrigin, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    // Small glowing bidirectional read/write badge on top-right corner of drive
    let badgeSize = s * 0.22
    let badgeRect = CGRect(
        x: driveRect.maxX - badgeSize * 0.65,
        y: driveRect.maxY - badgeSize * 0.65,
        width: badgeSize,
        height: badgeSize
    )
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.035, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.25))
    ctx.setFillColor(CGColor(red: 0.14, green: 0.78, blue: 0.48, alpha: 1.0))
    ctx.fillEllipse(in: badgeRect)
    ctx.restoreGState()

    // Crisp checkmark inside the green badge
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1.0))
    ctx.setLineWidth(max(1.5, s * 0.026))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: badgeRect.minX + badgeSize * 0.27, y: badgeRect.midY))
    ctx.addLine(to: CGPoint(x: badgeRect.minX + badgeSize * 0.45, y: badgeRect.minY + badgeSize * 0.30))
    ctx.addLine(to: CGPoint(x: badgeRect.minX + badgeSize * 0.74, y: badgeRect.minY + badgeSize * 0.68))
    ctx.strokePath()
    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])
}

let specs: [(name: String, px: Int)] = [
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

for spec in specs {
    guard let png = renderIcon(size: spec.px) else {
        fputs("Failed to render \(spec.name)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetURL.appendingPathComponent(spec.name))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetURL.path, "-o", outputICNS.path]
try proc.run()
proc.waitUntilExit()

try? fm.removeItem(at: iconsetURL)

if proc.terminationStatus != 0 {
    fputs("iconutil failed with exit code \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
print("Generated icon: \(outputICNS.path)")

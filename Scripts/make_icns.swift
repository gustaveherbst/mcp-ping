import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("Usage: make_icns.swift <input-image> <output-iconset-dir>\n", stderr)
    exit(1)
}

let inputPath = args[1]
let iconsetDir = args[2]

guard let srcImage = NSImage(contentsOfFile: inputPath) else {
    fputs("Failed to load image at \(inputPath)\n", stderr)
    exit(1)
}

try? FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

func renderIconPNG(pixelSize: Int, outPath: String) throws {
    let size = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1)
    }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.interpolationQuality = .high

    // Apple macOS 11+ squircle grid: 824/1024 body inset with ~22.37% corner radius
    let inset = size * (100.0 / 1024.0)
    let bodyRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = bodyRect.width * 0.225

    // Subtle drop shadow outside squircle
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.035,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.48).cgColor
    )
    let shadowPath = NSBezierPath(roundedRect: bodyRect, xRadius: radius, yRadius: radius)
    NSColor.black.setFill()
    shadowPath.fill()
    cg.restoreGState()

    // Clip to squircle and draw artwork slightly zoomed so full detail sits nicely inside
    cg.saveGState()
    let clipPath = NSBezierPath(roundedRect: bodyRect, xRadius: radius, yRadius: radius)
    clipPath.addClip()
    srcImage.draw(
        in: bodyRect,
        from: NSRect(origin: .zero, size: srcImage.size),
        operation: .sourceOver,
        fraction: 1.0
    )

    // Subtle glass inner rim highlight
    let rimPath = NSBezierPath(roundedRect: bodyRect.insetBy(dx: max(0.5, size * 0.004), dy: max(0.5, size * 0.004)), xRadius: radius, yRadius: radius)
    rimPath.lineWidth = max(1.0, size * 0.008)
    NSColor(calibratedRed: 0.45, green: 0.80, blue: 1.0, alpha: 0.24).setStroke()
    rimPath.stroke()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 3)
    }
    try pngData.write(to: URL(fileURLWithPath: outPath))
}

let specs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in specs {
    try renderIconPNG(pixelSize: px, outPath: "\(iconsetDir)/\(filename)")
}
print("Generated iconset in \(iconsetDir)")

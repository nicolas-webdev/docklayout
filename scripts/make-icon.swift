// Draws the app icon into an .iconset folder: the brand duck on cobalt.
// scripts/build-app.sh runs this, then turns the folder into AppIcon.icns with
// iconutil.
//
//   swift scripts/make-icon.swift build/AppIcon.iconset docs/brand
import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 3 else {
    fail("usage: make-icon.swift <output.iconset> <brand folder>")
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let brand = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: 1
    )
}

func loadMark(_ name: String) -> NSImage {
    let file = brand.appendingPathComponent(name)
    guard let image = NSImage(contentsOf: file), image.isValid, image.size.width > 0, image.size.height > 0 else {
        fail("can't read \(file.path) as an image")
    }
    image.cacheMode = .never
    return image
}

let mark = loadMark("mark.svg")
let smallMark = loadMark("mark-small.svg")

func render(pixels: Int) -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { fail("can't make a \(pixels) px bitmap") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024
    /// Measured from the top left of a 1024pt canvas, as in the SVG artwork.
    func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
        NSRect(x: x * s, y: (1024 - y - height) * s, width: width * s, height: height * s)
    }

    // Apple's icon grid: an 824pt body centred on a 1024pt canvas.
    let body = NSBezierPath(roundedRect: rect(100, 100, 824, 824), xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(starting: color(0x4562DF), ending: color(0x283DB9))!.draw(in: body, angle: -90)

    if pixels <= 32 {
        // The ripple and the wing turn to mud here; the small mark keeps the silhouette.
        let height: CGFloat = 680 * 64 / 66
        smallMark.draw(in: rect(172, 512 - height / 2, 680, height), from: .zero, operation: .sourceOver, fraction: 1)
    } else {
        let ripple = NSBezierPath(ovalIn: rect(192, 604, 640, 160))
        color(0x132B94).setFill()
        ripple.fill()
        color(0x879DF1).setStroke()
        ripple.lineWidth = 6 * s
        ripple.stroke()
        mark.draw(in: rect(192, 250, 640, 640 * 246 / 332), from: .zero, operation: .sourceOver, fraction: 1)
    }
    NSGraphicsContext.restoreGraphicsState()

    // An SVG that loads but draws nothing would leave a plain blue square.
    guard let duck = rep.colorAt(x: pixels * 500 / 1024, y: pixels * 600 / 1024)?.usingColorSpace(.sRGB),
          duck.redComponent > 0.7, duck.blueComponent < 0.4
    else { fail("the duck is missing from the \(pixels) px icon") }
    guard let png = rep.representation(using: .png, properties: [:]) else { fail("can't write the \(pixels) px icon") }
    return png
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try render(pixels: points * scale).write(to: output.appendingPathComponent(name))
    }
}

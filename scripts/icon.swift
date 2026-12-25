// Draws Resources/AppIcon.icns: a glass bin filled with the app's storage blocks.
// Run with: swift scripts/icon.swift
import AppKit

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func draw() {
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: rgb(0xFFFFFF), ending: rgb(0xDCE6F2))!.draw(in: plate, angle: -90)

    // The bin: wider at the top, rounded at the foot.
    let bin = NSBezierPath()
    bin.move(to: NSPoint(x: 292, y: 690))
    bin.line(to: NSPoint(x: 330, y: 270))
    bin.curve(to: NSPoint(x: 386, y: 218), controlPoint1: NSPoint(x: 333, y: 238), controlPoint2: NSPoint(x: 354, y: 218))
    bin.line(to: NSPoint(x: 638, y: 218))
    bin.curve(to: NSPoint(x: 694, y: 270), controlPoint1: NSPoint(x: 670, y: 218), controlPoint2: NSPoint(x: 691, y: 238))
    bin.line(to: NSPoint(x: 732, y: 690))
    bin.close()

    NSGraphicsContext.saveGraphicsState()
    bin.addClip()
    rgb(0x257DE0, 0.12).setFill()
    NSRect(x: 280, y: 200, width: 470, height: 500).fill()
    let gap: CGFloat = 10
    for (hex, x, y, w, h) in [
        (0x257DE0, 280, 200, 250, 190), (0xF47230, 530, 200, 220, 120), (0x00B894, 530, 320, 220, 160),
        (0xF2A600, 280, 390, 140, 150), (0xEE7FAC, 420, 390, 110, 150), (0x008A17, 530, 480, 130, 90),
    ] as [(UInt32, CGFloat, CGFloat, CGFloat, CGFloat)] {
        let block = NSBezierPath(roundedRect: NSRect(x: x + gap / 2, y: y + gap / 2, width: w - gap, height: h - gap), xRadius: 20, yRadius: 20)
        NSGradient(starting: rgb(hex).blended(withFraction: 0.16, of: .white)!, ending: rgb(hex))!.draw(in: block, angle: -90)
    }
    NSGraphicsContext.restoreGraphicsState()

    rgb(0x1F3B5C).setStroke()
    bin.lineWidth = 26
    bin.lineJoinStyle = .round
    bin.stroke()

    let lid = NSBezierPath(roundedRect: NSRect(x: 252, y: 700, width: 520, height: 54), xRadius: 27, yRadius: 27)
    rgb(0x1F3B5C).setFill()
    lid.fill()
    let handle = NSBezierPath(roundedRect: NSRect(x: 432, y: 748, width: 160, height: 62), xRadius: 26, yRadius: 26)
    handle.lineWidth = 26
    handle.stroke()
}

let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(getpid()).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        draw()
        NSGraphicsContext.current!.flushGraphics()
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appending(path: "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
let tool = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"])
tool.waitUntilExit()
try FileManager.default.removeItem(at: iconset)
exit(tool.terminationStatus)

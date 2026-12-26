// Draws the app icon. Usage: swift make-icon.swift <output.iconset>
import AppKit

let folder = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: .init(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
    }
    let green = NSColor(red: 0.07, green: 0.33, blue: 0.29, alpha: 1)
    box(100, 100, 824, 824, 185, green)
    box(292, 232, 440, 540, 48, NSColor(red: 0.95, green: 0.96, blue: 0.93, alpha: 1))
    box(402, 712, 220, 110, 36, NSColor(red: 0.95, green: 0.70, blue: 0.25, alpha: 1))
    green.setFill()
    NSBezierPath(ovalIn: .init(x: 447, y: 480, width: 130, height: 130)).fill() // Keyhole
    box(482, 350, 60, 180, 20, green)
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: URL(filePath: "\(folder)/icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: URL(filePath: "\(folder)/icon_\(size)x\(size)@2x.png"))
}

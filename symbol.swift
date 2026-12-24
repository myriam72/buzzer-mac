// Zeichnet das App-Symbol. Aufruf: symbol <Zielordner.iconset>
import AppKit
let ziel = CommandLine.arguments[1]
for (punkte, faktor) in [16, 32, 128, 256, 512].flatMap({ [($0, 1), ($0, 2)] }) {
    let n = punkte * faktor
    let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                             isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b)
    let s = CGFloat(n) / 1024
    func kreis(_ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: (512 - r) * s, y: (512 - r) * s, width: 2 * r * s, height: 2 * r * s)) }
    NSGradient(starting: NSColor(red: 0.16, green: 0.19, blue: 0.27, alpha: 1), ending: NSColor(red: 0.07, green: 0.09, blue: 0.14, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s), xRadius: 185 * s, yRadius: 185 * s), angle: -90)
    NSGradient(starting: NSColor(red: 0.25, green: 0.45, blue: 1, alpha: 1), ending: NSColor(red: 1, green: 0.35, blue: 0.65, alpha: 1))!.draw(in: kreis(300), angle: 45)
    NSColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1).setFill(); kreis(235).fill()
    NSColor(red: 0.16, green: 0.19, blue: 0.27, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 494 * s, y: 610 * s, width: 36 * s, height: 105 * s), xRadius: 18 * s, yRadius: 18 * s).fill()
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(punkte)x\(punkte)\(faktor == 2 ? "@2x" : "").png"
    try! b.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ziel).appendingPathComponent(name))
}

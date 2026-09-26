import AppKit

let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let background = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(calibratedRed: 0.22, green: 0.56, blue: 0.98, alpha: 1),
           ending: NSColor(calibratedRed: 0.09, green: 0.29, blue: 0.74, alpha: 1))!.draw(in: background, angle: -90)

NSColor(calibratedRed: 0.93, green: 0.62, blue: 0.12, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 230, y: 560, width: 250, height: 120), xRadius: 30, yRadius: 30).fill()
let body = NSBezierPath(roundedRect: NSRect(x: 230, y: 270, width: 564, height: 380), xRadius: 40, yRadius: 40)
NSGradient(starting: NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.35, alpha: 1),
           ending: NSColor(calibratedRed: 0.97, green: 0.66, blue: 0.16, alpha: 1))!.draw(in: body, angle: -90)

NSColor(white: 1, alpha: 0.92).setFill()
for i in 0..<3 {
    NSBezierPath(roundedRect: NSRect(x: 300, y: 540 - i * 80, width: i == 2 ? 260 : 424, height: 34), xRadius: 17, yRadius: 17).fill()
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

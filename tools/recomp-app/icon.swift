// Draws the app's icon (a 1024x1024 PNG): a disc on a rounded square. Run by build.sh.
import AppKit

let side = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let box = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: box, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.36, green: 0.25, blue: 0.83, alpha: 1), NSColor(red: 0.13, green: 0.10, blue: 0.38, alpha: 1)])!
    .draw(in: shape, angle: -90)

// The disc: rings around a hole, lit from the top left.
let center = NSPoint(x: 512, y: 540)
func ring(_ radius: CGFloat, _ color: NSColor) {
    color.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
}
ring(262, NSColor(white: 1, alpha: 0.96))
ring(236, NSColor(red: 0.80, green: 0.83, blue: 0.95, alpha: 1))
ring(92, NSColor(white: 1, alpha: 0.96))
ring(44, NSColor(red: 0.20, green: 0.15, blue: 0.52, alpha: 1))
let shine = NSBezierPath()
shine.move(to: center)
shine.appendArc(withCenter: center, radius: 236, startAngle: 110, endAngle: 150)
shine.close()
NSColor(white: 1, alpha: 0.55).setFill()
shine.fill()
ring(92, NSColor(white: 1, alpha: 0.96))
ring(44, NSColor(red: 0.20, green: 0.15, blue: 0.52, alpha: 1))

// "ARM64" under the disc: what the disc's code becomes.
let text = NSAttributedString(string: "ARM64", attributes: [
    .font: NSFont.systemFont(ofSize: 92, weight: .heavy),
    .foregroundColor: NSColor(white: 1, alpha: 0.95),
    .kern: 6,
])
let size = text.size()
text.draw(at: NSPoint(x: 512 - size.width / 2, y: 150))
NSGraphicsContext.current?.flushGraphics()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

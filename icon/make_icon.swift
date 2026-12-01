// Draws the app icon (1024×1024 PNG). Usage: swift make_icon.swift out.png
import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: 824×824 rounded square centred in 1024.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
ctx.saveGState()
let shadow = NSShadow(); shadow.shadowBlurRadius = 28; shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35); shadow.set()
NSColor.black.setFill(); tilePath.fill()
ctx.restoreGState()
tilePath.addClip()
NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.22, blue: 0.27, alpha: 1),
           ending: NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.10, alpha: 1))!.draw(in: tile, angle: -90)

// Stand.
let stand = NSBezierPath()
stand.move(to: NSPoint(x: 445, y: 400)); stand.line(to: NSPoint(x: 579, y: 400))
stand.line(to: NSPoint(x: 610, y: 250)); stand.line(to: NSPoint(x: 414, y: 250)); stand.close()
NSGradient(starting: NSColor(white: 0.78, alpha: 1), ending: NSColor(white: 0.55, alpha: 1))!.draw(in: stand, angle: -90)
let foot = NSBezierPath(roundedRect: NSRect(x: 370, y: 232, width: 284, height: 26), xRadius: 13, yRadius: 13)
NSColor(white: 0.70, alpha: 1).setFill(); foot.fill()

// Display body (silver bezel) and screen.
let body = NSRect(x: 190, y: 370, width: 644, height: 430)
let bodyPath = NSBezierPath(roundedRect: body, xRadius: 34, yRadius: 34)
NSGradient(starting: NSColor(white: 0.92, alpha: 1), ending: NSColor(white: 0.68, alpha: 1))!.draw(in: bodyPath, angle: -90)
let screen = body.insetBy(dx: 22, dy: 22)
let screenPath = NSBezierPath(roundedRect: screen, xRadius: 16, yRadius: 16)
NSGradient(colors: [NSColor(calibratedRed: 0.05, green: 0.10, blue: 0.22, alpha: 1),
                    NSColor(calibratedRed: 0.10, green: 0.22, blue: 0.45, alpha: 1)])!.draw(in: screenPath, angle: 90)

// EQ grid lines.
NSColor.white.withAlphaComponent(0.10).setStroke()
for i in 1..<4 {
    let y = screen.minY + screen.height * CGFloat(i) / 4
    let l = NSBezierPath(); l.move(to: NSPoint(x: screen.minX + 30, y: y)); l.line(to: NSPoint(x: screen.maxX - 30, y: y))
    l.lineWidth = 3; l.stroke()
}

// Low-shelf curve: low on the left (bass cut), flat on the right.
let curve = NSBezierPath()
let x0 = screen.minX + 40, x1 = screen.maxX - 40
let lowY = screen.minY + screen.height * 0.25, flatY = screen.minY + screen.height * 0.62
for i in 0...200 {
    let t = CGFloat(i) / 200
    let x = x0 + (x1 - x0) * t
    let s = 1 / (1 + exp(-(t - 0.32) * 18))   // smooth step = shelf
    let y = lowY + (flatY - lowY) * s
    i == 0 ? curve.move(to: NSPoint(x: x, y: y)) : curve.line(to: NSPoint(x: x, y: y))
}
curve.lineWidth = 20; curve.lineCapStyle = .round; curve.lineJoinStyle = .round
ctx.saveGState()
let glow = NSShadow(); glow.shadowBlurRadius = 24; glow.shadowColor = NSColor(calibratedRed: 0.35, green: 0.85, blue: 0.65, alpha: 0.9); glow.set()
NSColor(calibratedRed: 0.42, green: 0.92, blue: 0.70, alpha: 1).setStroke(); curve.stroke()
ctx.restoreGState()

// Shelf handle dot.
let dot = NSRect(x: x0 + (x1 - x0) * 0.32 - 26, y: (lowY + flatY) / 2 - 26, width: 52, height: 52)
NSColor.white.setFill(); NSBezierPath(ovalIn: dot).fill()

img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

// Draws Signet's app icon: the idle orb with its arc of light. Usage: swift icon.swift out.png
import AppKit

let s: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s), pixelsHigh: Int(s), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let g = NSGraphicsContext.current!.cgContext
let space = CGColorSpaceCreateDeviceRGB()
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }
func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { $0.1 } as CFArray, locations: stops.map { $0.0 })!
}
let center = CGPoint(x: s / 2, y: s / 2)
let tint = (r: CGFloat(0.42), g: CGFloat(0.52), b: CGFloat(1.0))

// Canvas: near-black, with one soft light behind the orb.
g.setFillColor(rgb(0.035, 0.035, 0.045)); g.fill(CGRect(x: 0, y: 0, width: s, height: s))
g.drawRadialGradient(gradient([(0, rgb(tint.r, tint.g, tint.b, 0.42)), (0.55, rgb(tint.r, tint.g, tint.b, 0.10)), (1, rgb(tint.r, tint.g, tint.b, 0))]),
                     startCenter: CGPoint(x: 560, y: 640), startRadius: 0, endCenter: CGPoint(x: 560, y: 640), endRadius: 620, options: [])

// Orb: a glass disc, lighter at the top, with a hairline rim.
let orbRadius: CGFloat = 250
let orb = CGRect(x: center.x - orbRadius, y: center.y - orbRadius, width: orbRadius * 2, height: orbRadius * 2)
g.saveGState(); g.addEllipse(in: orb); g.clip()
g.drawLinearGradient(gradient([(0, rgb(1, 1, 1, 0.20)), (1, rgb(1, 1, 1, 0.05))]),
                     start: CGPoint(x: center.x, y: orb.maxY), end: CGPoint(x: center.x, y: orb.minY), options: [])
g.restoreGState()
g.saveGState(); g.addEllipse(in: orb.insetBy(dx: 2, dy: 2)); g.setLineWidth(4); g.replacePathWithStrokedPath(); g.clip()
g.drawLinearGradient(gradient([(0, rgb(1, 1, 1, 0.55)), (1, rgb(1, 1, 1, 0.06))]),
                     start: CGPoint(x: center.x, y: orb.maxY), end: CGPoint(x: center.x, y: orb.minY), options: [])
g.restoreGState()

// Arc of light: fades in around the orb and ends in a bright point.
let arcRadius: CGFloat = 340
let start: CGFloat = .pi * 1.30, sweep: CGFloat = .pi * 1.25, steps = 220
g.setLineCap(.round)
for i in 0..<steps {
    let t = CGFloat(i) / CGFloat(steps - 1)
    let a0 = start - sweep * CGFloat(i) / CGFloat(steps), a1 = start - sweep * CGFloat(i + 1) / CGFloat(steps) - 0.004
    let alpha = pow(t, 1.6)
    g.setStrokeColor(rgb(tint.r + (1 - tint.r) * t * 0.75, tint.g + (1 - tint.g) * t * 0.75, 1, alpha))
    g.setLineWidth(10 + 12 * t)
    g.setShadow(offset: .zero, blur: 46, color: rgb(tint.r, tint.g, tint.b, 0.9 * alpha))
    g.addArc(center: center, radius: arcRadius, startAngle: a0, endAngle: a1, clockwise: true)
    g.strokePath()
}
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

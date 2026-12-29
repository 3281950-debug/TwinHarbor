import AppKit

// Draw the application mark at each icon resolution, in a 1024-point grid.
let target = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let px = size * scale
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let base = NSBezierPath(
      roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 187, yRadius: 187)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowBlurRadius = 18
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.systemTeal.setFill()
    base.fill()
    NSGraphicsContext.restoreGraphicsState()
    let aqua = NSColor(srgbRed: 0.01, green: 0.78, blue: 0.70, alpha: 1)
    let navy = NSColor(srgbRed: 0.04, green: 0.20, blue: 0.46, alpha: 1)
    NSGradient(starting: navy, ending: aqua)!.draw(in: base, angle: 68)
    base.addClip()
    for (i, h) in [290.0, 215.0].enumerated() {
      let swell = NSBezierPath()
      swell.move(to: NSPoint(x: 0, y: h))
      swell.curve(
        to: NSPoint(x: 1024, y: h + 44), controlPoint1: NSPoint(x: 340, y: h + 130),
        controlPoint2: NSPoint(x: 640, y: h - 150))
      swell.line(to: NSPoint(x: 1024, y: 0))
      swell.line(to: .zero)
      swell.close()
      NSColor.white.withAlphaComponent(i == 0 ? 0.26 : 0.16).setFill()
      swell.fill()
    }
    func sail(_ points: [(Double, Double)], _ color: NSColor) {
      let shape = NSBezierPath()
      for (i, pt) in points.enumerated() {
        let p = NSPoint(x: pt.0, y: pt.1)
        if i == 0 { shape.move(to: p) } else { shape.line(to: p) }
      }
      shape.close()
      color.set()
      shape.lineWidth = 24
      shape.lineJoinStyle = .round
      shape.fill()
      shape.stroke()
    }
    sail([(242, 421), (492, 762), (492, 421)], .white)
    sail(
      [(558, 421), (558, 670), (762, 421)], NSColor(srgbRed: 0.62, green: 1, blue: 0.92, alpha: 1))
    sail([(248, 362), (777, 362), (685, 286), (339, 320)], .white)
    NSGraphicsContext.current = nil
    let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    try bitmap.representation(using: .png, properties: [:])!.write(
      to: target.appendingPathComponent(name))
  }
}

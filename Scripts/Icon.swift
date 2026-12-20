import AppKit

// Three air currents and a sensor dot. The menu bar gets only the outline
// in a template image so macOS can supply either white or black ink.
let target = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let resources =
  CommandLine.arguments.count > 2
  ? URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true) : nil

func mark(_ context: CGContext, small: Bool, template: Bool) {
  context.saveGState()
  defer { context.restoreGState() }
  if template {
    context.translateBy(x: 512, y: 512)
    context.scaleBy(x: 1.43, y: 1.43)
    context.translateBy(x: -512, y: -512)
  }
  let color = template ? NSColor.black : NSColor.white
  color.setFill()
  color.setStroke()
  let width: CGFloat = small ? 77 : 67
  let flow = NSBezierPath()
  flow.lineWidth = width
  flow.lineCapStyle = .round
  flow.lineJoinStyle = .round
  flow.move(to: NSPoint(x: 285, y: 625))
  flow.curve(
    to: NSPoint(x: 588, y: 687), controlPoint1: NSPoint(x: 408, y: 583),
    controlPoint2: NSPoint(x: 499, y: 628))
  flow.move(to: NSPoint(x: 226, y: 476))
  flow.curve(
    to: NSPoint(x: 798, y: 548), controlPoint1: NSPoint(x: 494, y: 353),
    controlPoint2: NSPoint(x: 541, y: 671))
  flow.move(to: NSPoint(x: 331, y: 297))
  flow.curve(
    to: NSPoint(x: 739, y: 399), controlPoint1: NSPoint(x: 501, y: 263),
    controlPoint2: NSPoint(x: 594, y: 449))
  flow.stroke()
  let r: CGFloat = small ? 49 : 45
  NSBezierPath(ovalIn: NSRect(x: 733 - r, y: 715 - r, width: r * 2, height: r * 2)).fill()
}

func render(_ n: Int, to url: URL, template: Bool = false) throws {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
    bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let c = NSGraphicsContext.current!.cgContext
  c.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
  if !template {
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 90, y: 90, width: 844, height: 844), xRadius: 196, yRadius: 196)
    c.saveGState()
    c.setShadow(
      offset: CGSize(width: 0, height: -12), blur: 21,
      color: NSColor.black.withAlphaComponent(0.23).cgColor)
    NSColor.black.setFill()
    tile.fill()
    c.restoreGState()
    NSGradient(starting: NSColor(white: 0.012, alpha: 1), ending: NSColor(white: 0.115, alpha: 1))!
      .draw(in: tile, angle: 80)
    NSColor.white.withAlphaComponent(0.13).setStroke()
    tile.lineWidth = 3
    tile.stroke()
  }
  mark(c, small: n <= 48, template: template)
  NSGraphicsContext.restoreGraphicsState()
  try rep.representation(using: .png, properties: [:])!.write(to: url)
}

for points in [16, 32, 128, 256, 512] {
  for scale in 1...2 {
    let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try render(points * scale, to: target.appendingPathComponent(name))
  }
}
if let resources {
  for scale in 1...2 {
    let name = "AirMarkTemplate" + (scale == 2 ? "@2x" : "") + ".png"
    try render(18 * scale, to: resources.appendingPathComponent(name), template: true)
  }
}

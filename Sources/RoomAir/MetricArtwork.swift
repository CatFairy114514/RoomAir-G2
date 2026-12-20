import AirCore
import AppKit
import QuartzCore
import SwiftUI

/// Only the selected scene exists. Core Animation moves the individual
/// illustrated elements without waking the dashboard or redrawing the plot.
struct MetricArtwork: NSViewRepresentable {
  let metric: Metric
  let value: Double
  @Environment(\.colorScheme) private var scheme
  @Environment(\.airStaticArtwork) private var reduce

  func makeNSView(context: Context) -> ArtworkSurface { ArtworkSurface() }

  func updateNSView(_ view: ArtworkSurface, context: Context) {
    view.show(metric, value: value, dark: scheme == .dark, reduce: reduce)
  }
}

final class ArtworkSurface: NSView {
  private var scene: MetricScene?
  private let viewport = CALayer()
  private let edge = CAGradientLayer()
  private let stage = CALayer()

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    stage.isGeometryFlipped = true
    stage.bounds = CGRect(x: 0, y: 0, width: 400, height: 220)
    // Let fine particles fade out before they reach the numbers, including
    // when the compact window leaves little space for the illustration.
    edge.colors = [CGColor.clear, CGColor.clear, CGColor.black, CGColor.black, CGColor.clear]
    edge.locations = [0, 0.035, 0.15, 0.92, 1]
    edge.startPoint = CGPoint(x: 0, y: 0.5)
    edge.endPoint = CGPoint(x: 1, y: 0.5)
    viewport.mask = edge
    layer?.addSublayer(viewport)
    viewport.addSublayer(stage)
  }
  required init?(coder: NSCoder) { nil }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    viewport.frame = bounds
    edge.frame = viewport.bounds
    let scale = max(0.01, min(bounds.width / 342, bounds.height / 206))
    stage.position = CGPoint(x: bounds.midX, y: bounds.midY - 6)
    stage.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
    CATransaction.commit()
  }

  func show(_ metric: Metric, value: Double, dark: Bool, reduce: Bool) {
    let previous = scene?.metric == metric ? scene?.current?.climate : nil
    guard let reading = ArtworkReading(metric, value, previous: previous) else { return }
    if let scene, scene.metric == metric, scene.dark == dark, scene.motion == !reduce {
      scene.update(reading, animated: window?.isVisible == true)
      return
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let next = MetricScene(metric, dark: dark, motion: !reduce)
    next.update(reading, animated: false)
    stage.removeAnimation(forKey: "scene")
    if !reduce, scene != nil, window?.isVisible == true {
      let fade = CATransition()
      fade.duration = 0.35
      fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      fade.type = .fade
      stage.add(fade, forKey: "scene")
    }
    scene?.root.removeFromSuperlayer()
    scene = next
    stage.addSublayer(next.root)
    CATransaction.commit()
    needsLayout = true
  }

  func clearScene() {
    stage.removeAllAnimations()
    scene?.root.removeFromSuperlayer()
    scene = nil
  }
}

extension MetricArtwork {
  static func dismantleNSView(_ view: ArtworkSurface, coordinator: ()) {
    view.clearScene()
  }
}

/// Coordinates use a 400 × 220 artboard. Each scene draws a bounded set of
/// sprites once. The ambient loops and the sample-driven transitions have
/// separate animation keys, so a five-second poll never rewinds a loop.
final class MetricScene {
  let metric: Metric
  let dark: Bool
  let motion: Bool
  let root = CALayer()
  private struct Response {
    let layer: CALayer
    let key: String
    let target: (ArtworkReading) -> CGFloat
  }
  private var responses: [Response] = []
  private(set) var current: ArtworkReading?
  init(_ metric: Metric, dark: Bool, motion: Bool) {
    self.metric = metric
    self.dark = dark
    self.motion = motion
    root.frame = CGRect(x: 0, y: 0, width: 400, height: 220)
    switch metric {
    case .co2: carbonDioxide()
    case .temperature: thermal()
    case .humidity: condensation()
    case .pm25: fineDust()
    case .pm10: airborneGrains()
    case .tvoc: evaporation()
    case .formaldehyde: formaldehyde()
    }
  }

  func bind(
    _ layer: CALayer, _ key: String = "opacity",
    to target: @escaping (ArtworkReading) -> CGFloat
  ) {
    responses.append(Response(layer: layer, key: key, target: target))
  }

  /// A fixed key replaces any in-flight transition instead of queueing
  /// old samples. Use the presentation value so fast changes stay continuous.
  func update(_ reading: ArtworkReading, animated: Bool) {
    guard current != reading else { return }
    let smooth = motion && animated && current != nil
    current = reading
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for response in responses {
      let layer = response.layer
      let key = response.key
      let target = Double(response.target(reading))
      let old = (layer.value(forKeyPath: key) as? NSNumber)?.doubleValue ?? target
      guard abs(target - old) > 0.000001 else { continue }
      let name = "reading." + key
      let start =
        smooth ? (layer.presentation()?.value(forKeyPath: key) as? NSNumber)?.doubleValue : nil
      layer.setValue(target, forKeyPath: key)
      if smooth {
        let tween = CABasicAnimation(keyPath: key)
        tween.fromValue = start ?? old
        tween.toValue = target
        tween.duration = 0.95
        tween.timingFunction = CAMediaTimingFunction(controlPoints: 0.28, 0.06, 0.2, 1)
        layer.add(tween, forKey: name)
      } else {
        layer.removeAnimation(forKey: name)
      }
    }
    CATransaction.commit()
  }

  @discardableResult
  func sprite(
    _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
    in parent: CALayer? = nil, _ draw: (ArtPen) -> Void
  ) -> CALayer {
    let item = CALayer()
    item.bounds = CGRect(x: 0, y: 0, width: w, height: h)
    item.position = CGPoint(x: x, y: y)
    item.contentsScale = 2
    item.contents = ArtPen.paint(w, h, draw)
    (parent ?? root).addSublayer(item)
    return item
  }

  @discardableResult
  func group(_ x: CGFloat = 200, _ y: CGFloat = 110, in parent: CALayer? = nil) -> CALayer {
    let item = CALayer()
    item.bounds = CGRect(x: 0, y: 0, width: 400, height: 220)
    item.position = CGPoint(x: x, y: y)
    (parent ?? root).addSublayer(item)
    return item
  }

  func cycle(
    _ layer: CALayer, _ key: String, _ values: [CGFloat], _ duration: Double,
    _ offset: Double = 0, linear: Bool = false
  ) {
    guard motion else { return }
    let a = CAKeyframeAnimation(keyPath: key)
    a.values = values
    a.duration = duration
    a.repeatCount = .infinity
    a.timeOffset = duration * offset
    a.timingFunctions = Array(
      repeating: CAMediaTimingFunction(name: linear ? .linear : .easeInEaseOut),
      count: values.count - 1)
    layer.add(a, forKey: key)
  }

  func hover(
    _ layer: CALayer, x: CGFloat = 0, y: CGFloat, turn: CGFloat = 0,
    duration: Double, phase: Double = 0
  ) {
    if x != 0 { cycle(layer, "transform.translation.x", [-x, x, -x], duration * 1.24, phase) }
    if y != 0 { cycle(layer, "transform.translation.y", [-y, y, -y], duration, phase) }
    if turn != 0 {
      cycle(layer, "transform.rotation.z", [-turn, turn, -turn], duration * 1.56, phase)
    }
  }

  @discardableResult
  func aura(_ color: UInt, _ second: UInt, in parent: CALayer? = nil) -> CALayer {
    sprite(200, 110, 400, 220, in: parent) { p in
      p.glow(176, 110, 167, 106, color, dark ? 0.21 : 0.19)
      p.glow(259, 105, 137, 100, second, dark ? 0.18 : 0.16)
    }
  }
}

/// Small vector drawing primitives shared by the seven illustrations.
struct ArtPen {
  let c: CGContext
  static let space = CGColorSpace(name: CGColorSpace.sRGB)!
  static func paint(_ w: CGFloat, _ h: CGFloat, _ draw: (ArtPen) -> Void) -> CGImage? {
    let width = Int(ceil(w * 2))
    let height = Int(ceil(h * 2))
    guard
      let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 2, y: -2)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    draw(Self(c: ctx))
    return ctx.makeImage()
  }

  func ink(_ rgb: UInt, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
      srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: alpha)
  }
  func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: Self.space, colors: colors as CFArray, locations: nil)!
  }
  func linear(_ path: CGPath, _ a: CGPoint, _ b: CGPoint, _ colors: [CGColor]) {
    c.saveGState()
    c.addPath(path)
    c.clip()
    c.drawLinearGradient(
      gradient(colors), start: a, end: b,
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()
  }
  func radial(_ path: CGPath, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ colors: [CGColor]) {
    c.saveGState()
    c.addPath(path)
    c.clip()
    let center = CGPoint(x: x, y: y)
    c.drawRadialGradient(
      gradient(colors), startCenter: center, startRadius: 0, endCenter: center, endRadius: r,
      options: .drawsAfterEndLocation)
    c.restoreGState()
  }
  func glow(
    _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ rgb: UInt, _ strength: CGFloat
  ) {
    c.saveGState()
    c.translateBy(x: x, y: y)
    c.scaleBy(x: rx, y: ry)
    c.drawRadialGradient(
      gradient([ink(rgb, strength), ink(rgb, strength * 0.57), ink(rgb, 0)]),
      startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
    c.restoreGState()
  }
  func fill(_ path: CGPath, _ rgb: UInt, _ alpha: CGFloat = 1) {
    c.addPath(path)
    c.setFillColor(ink(rgb, alpha))
    c.fillPath()
  }
  func stroke(_ path: CGPath, _ rgb: UInt, _ alpha: CGFloat, _ width: CGFloat) {
    c.addPath(path)
    c.setStrokeColor(ink(rgb, alpha))
    c.setLineWidth(width)
    c.strokePath()
  }
  func spot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ rgb: UInt, _ alpha: CGFloat = 1) {
    c.setFillColor(ink(rgb, alpha))
    c.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
  }
}

func artOval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> CGPath {
  CGPath(ellipseIn: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry), transform: nil)
}
func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
/// Stable distribution of specks, even when switching back and forth.
func scatter(_ n: Int) -> CGFloat {
  let f = sin(CGFloat(n) * 12.9898 + 78.233) * 43758.5453
  return f - floor(f)
}

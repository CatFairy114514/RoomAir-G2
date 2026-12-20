import AirCore
import AppKit
import QuartzCore

/// A fixed viewport above the stationary value grid. The signal and clock move
/// in layer space, so a normal scroll sample only changes two transforms.
/// Coordinates here are local to the top-left corner of the plot area.
@MainActor final class PlotRibbon: NSView {
  private let stage = CALayer()
  private let grid = ValueGrid()
  private(set) var scaling = PlotScaleDriver()
  var reduceMotion = false
  private let viewport = CALayer()
  private let strip = CALayer()
  private let clock = CALayer()
  private let clockViewport = CALayer()
  private let marker = CALayer()
  private var labels: [Int: CATextLayer] = [:]
  private var clockStep: Double = 0
  private var clockColor = NSColor.airQuiet
  private var clockBase: Double = 0
  private var clockAnchor: Int?
  private var displayScale: CGFloat { window?.backingScaleFactor ?? 2 }
  private var region: CGRect = .zero

  override init(frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    stage.isGeometryFlipped = true
    layer?.addSublayer(stage)
    stage.addSublayer(grid.root)
    stage.addSublayer(viewport)
    viewport.masksToBounds = true
    viewport.addSublayer(strip)
    viewport.addSublayer(marker)
    stage.addSublayer(clockViewport)
    clockViewport.masksToBounds = true
    clockViewport.addSublayer(clock)
    strip.anchorPoint = .zero
    clock.anchorPoint = .zero
    marker.bounds = CGRect(x: 0, y: 0, width: 7.2, height: 7.2)
    marker.cornerRadius = 3.6
    marker.borderWidth = 1.25
    marker.isHidden = true
  }
  required init?(coder: NSCoder) { nil }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func reset() {
    withoutTransitions {
      strip.sublayers = nil
      scaling = PlotScaleDriver()
      grid.clear()
      marker.removeAllAnimations()
      marker.isHidden = true
      clearClock()
    }
  }

  /// Called when a page, scale, size or appearance changes. Each page owns a
  /// cached backing store. Adjacent endpoints close the seam only if both
  /// samples belong to the same uninterrupted run.
  func rebuild(
    _ layout: ChartLayout, pages: [Int: HistoryWindow], preview: AirRange?,
    refreshClock: Bool, animateScale: Bool = true
  ) {
    let g = layout
    guard g.area.width > 1, g.area.height > 1 else { return }
    withoutTransitions {
      effectiveAppearance.performAsCurrentDrawingAppearance {
        let next = PlotScale(g.data.scale)
        let animate = !reduceMotion && animateScale && region == g.area
        let refreshGrid =
          next != scaling.target || refreshClock || region != g.area
          || (!animate && scaling.motion != nil)
        scaling.update(next, animated: animate, now: CACurrentMediaTime())
        if refreshClock || region != g.area {
          clearClock()
          clockColor = NSColor(cgColor: NSColor.airQuiet.cgColor) ?? .airQuiet
        }
        region = g.area
        stage.frame = bounds
        if refreshGrid { grid.present(g, motion: scaling.motion, pixelScale: displayScale) }
        viewport.frame = g.area.insetBy(dx: -5, dy: -4)
        clockViewport.frame = CGRect(
          x: g.area.minX - 6, y: g.area.maxY + 10,
          width: g.area.width + 12, height: 19)
        let ink = g.data.metric.accent.cgColor
        marker.backgroundColor = ink
        marker.borderColor = NSColor.airPanel.cgColor
        strip.sublayers = nil
        for key in pages.keys.sorted() {
          guard let values = pages[key]?.points, !values.isEmpty else { continue }
          let lower = g.start.addingTimeInterval(Double(key) * g.duration)
          let page = makePage(
            values, start: lower, before: pages[key - 1]?.points.last,
            after: pages[key + 1]?.points.first, in: g, color: ink)
          page.position = CGPoint(x: Double(key) * g.area.width, y: 0)
          strip.addSublayer(page)
        }
        let entering = marker.isHidden
        move(g, preview: preview)
        marker.removeAnimation(forKey: "scale.position.y")
        if !animate { marker.removeAnimation(forKey: "scale.opacity") }
        if let motion = scaling.motion, let last = g.data.points.last {
          if entering && !marker.isHidden {
            motion.apply(marker, "opacity", from: Float(0), to: Float(1))
          }
          motion.apply(
            marker, "position.y", from: motion.from.y(last.value, height: g.area.height) + 4,
            to: motion.to.y(last.value, height: g.area.height) + 4)
        }
      }
    }
  }

  private func makePage(
    _ values: [HistoryPoint], start: Date, before: HistoryPoint?,
    after: HistoryPoint?, in g: ChartLayout, color: CGColor
  ) -> CALayer {
    let w = g.area.width
    let h = g.area.height
    let page = CALayer()
    page.anchorPoint = .zero
    page.bounds = CGRect(x: 0, y: 0, width: w, height: h + 8)
    page.masksToBounds = true
    // Build both projections with the exact same x positions and segment
    // topology, including any interrupted readings and isolated points.
    func paths(at scale: PlotScale) -> (signal: CGPath, fills: CGPath, dots: CGPath) {
      let signal = CGMutablePath()
      let fills = CGMutablePath()
      let dots = CGMutablePath()
      var segment: Int?
      var first = CGPoint.zero
      var last = CGPoint.zero
      func close() {
        guard segment != nil else { return }
        if first.x == last.x {
          dots.addEllipse(in: CGRect(x: first.x - 2.2, y: first.y - 2.2, width: 4.4, height: 4.4))
        } else {
          fills.addLine(to: CGPoint(x: last.x, y: h + 4))
          fills.addLine(to: CGPoint(x: first.x, y: h + 4))
          fills.closeSubpath()
        }
      }
      func append(_ p: HistoryPoint, as localSegment: Int? = nil) {
        let xy = CGPoint(
          x: p.date.timeIntervalSince(start) / g.duration * w,
          y: scale.y(p.value, height: h) + 4)
        let group = localSegment ?? p.segment
        if segment != group {
          close()
          segment = group
          first = xy
          signal.move(to: xy)
          fills.move(to: xy)
        } else {
          signal.addLine(to: xy)
          fills.addLine(to: xy)
        }
        last = xy
      }
      if let before, let first = values.first, first.continues(before) {
        append(before, as: first.segment)
      }
      for p in values { append(p) }
      if let after, let last = values.last, after.continues(last) {
        append(after, as: last.segment)
      }
      close()
      return (signal, fills, dots)
    }
    let (signal, fills, dots) = paths(at: PlotScale(g.data.scale))
    let origin = scaling.motion.map { paths(at: $0.from) }
    if !fills.isEmpty {
      let fill = CAGradientLayer()
      fill.frame = page.bounds
      fill.colors = [color.copy(alpha: 0.19)!, color.copy(alpha: 0.012)!]
      let mask = CAShapeLayer()
      mask.frame = page.bounds
      mask.path = fills
      if let origin { scaling.motion?.apply(mask, "path", from: origin.fills, to: fills) }
      mask.contentsScale = displayScale
      fill.mask = mask
      page.addSublayer(fill)
    }
    let line = CAShapeLayer()
    line.frame = page.bounds
    line.path = signal
    if let origin { scaling.motion?.apply(line, "path", from: origin.signal, to: signal) }
    line.fillColor = nil
    line.strokeColor = color
    line.lineJoin = .round
    line.lineCap = .round
    line.lineWidth = 2.1
    line.contentsScale = displayScale
    page.addSublayer(line)
    if !dots.isEmpty {
      let singles = CAShapeLayer()
      singles.frame = page.bounds
      singles.fillColor = color
      singles.contentsScale = displayScale
      singles.path = dots
      if let origin { scaling.motion?.apply(singles, "path", from: origin.dots, to: dots) }
      page.addSublayer(singles)
    }
    page.rasterizationScale = displayScale
    page.shouldRasterize = true
    return page
  }

  func move(_ base: ChartLayout, preview: AirRange?) {
    let duration = preview?.seconds ?? base.duration
    let end = preview?.fixedEnd ?? base.start.addingTimeInterval(base.duration)
    let first = end.addingTimeInterval(-duration)
    let zoom = base.duration / duration
    let dx = base.start.timeIntervalSince(first) * region.width / duration
    withoutTransitions {
      strip.position = CGPoint(x: 5 + dx, y: 0)
      if strip.transform.m11 != zoom {
        strip.setAffineTransform(CGAffineTransform(scaleX: zoom, y: 1))
      }
      if let p = base.data.points.last, p.date >= first, p.date <= end {
        marker.isHidden = false
        marker.position = CGPoint(
          x: 5 + p.date.timeIntervalSince(first) * region.width / duration,
          y: base.y(p.value) - region.minY + 4)
      } else {
        marker.isHidden = true
      }
      moveClock(to: first, duration: duration)
    }
  }

  private func clearClock() {
    labels.removeAll()
    clock.sublayers = nil
    clockAnchor = nil
    clockStep = 0
  }

  private static let steps: [Double] = [
    10, 15, 20, 30, 60, 90, 120, 180, 300, 600, 900, 1200, 1800, 3600,
    7200, 10800, 14400, 21600, 28800, 43200, 86400, 172800, 259200, 432000,
    604800, 864000, 1_296_000,
  ]

  private func moveClock(to start: Date, duration: Double) {
    let stepWidth: CGFloat =
      duration >= 86400 && duration <= 172800 ? 110 : (duration <= 600 ? 79 : 67)
    let count = max(2, min(9, Int(region.width / stepWidth)))
    let minimum = max(duration / Double(count), duration > 172800 ? 86400 : 1)
    let interval = Self.steps.first { $0 >= minimum } ?? minimum
    let s = start.timeIntervalSince1970
    if clockStep != interval {
      clearClock()
      clockStep = interval
      let offset = Double(TimeZone.current.secondsFromGMT(for: start))
      clockBase = floor((s + offset) / interval) * interval - offset
    }
    let first = Int(floor((s - clockBase) / interval))
    let unit = interval * region.width / duration
    let change = first != clockAnchor
    if change {
      let df =
        duration <= 600
        ? PlotText.second
        : duration < 86400
          ? PlotText.time
          : duration <= 172800 ? PlotText.hour : PlotText.day
      clockAnchor = first
      let range = (first - 1)...(first + count + 2)
      for i in labels.keys.filter({ !range.contains($0) }) {
        labels.removeValue(forKey: i)?.removeFromSuperlayer()
      }
      for i in range where labels[i] == nil {
        let date = Date(timeIntervalSince1970: clockBase + Double(i) * interval)
        let s = PlotText.attributed(df.string(from: date), color: clockColor)
        let label = CATextLayer()
        label.string = s
        label.contentsScale = displayScale
        label.alignmentMode = .center
        label.bounds = CGRect(x: 0, y: 0, width: ceil(s.size().width) + 2, height: 18)
        labels[i] = label
        clock.addSublayer(label)
      }
    }
    if change || unit != lastUnit {
      for (i, label) in labels { label.position = CGPoint(x: Double(i) * unit, y: 9) }
      lastUnit = unit
    }
    let origin = 6 + (clockBase - s) * region.width / duration
    clock.position = CGPoint(x: origin, y: 0)
    // Fade whole stamps at the margins. Never show a cropped minute or day.
    for label in labels.values {
      let x = origin + label.position.x
      let inset = min(x, region.width + 12 - x) - label.bounds.width / 2
      let alpha = Float(min(1, max(0, inset / 5)))
      if label.opacity != alpha { label.opacity = alpha }
    }
  }
  private var lastUnit: CGFloat = 0

  private func withoutTransitions(_ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body()
    CATransaction.commit()
  }
}

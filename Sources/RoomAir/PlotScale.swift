import AirCore
import AppKit
import QuartzCore

/// The projection itself is linear. Blending projections (instead of their
/// endpoints) keeps every sample on a straight, monotone vertical trajectory,
/// even when a peak leaves a short window and the scale changes by 100x.
struct PlotScale: Equatable {
  let lower: Double
  let span: Double
  init(_ range: ClosedRange<Double>) {
    lower = range.lowerBound
    span = range.upperBound - lower
  }

  private init(lower: Double, span: Double) {
    self.lower = lower
    self.span = span
  }

  func y(_ value: Double, height: CGFloat) -> CGFloat {
    height * (1 - (value - lower) / span)
  }

  func blended(to target: PlotScale, by fraction: Double) -> PlotScale {
    if fraction <= 0 { return self }
    if fraction >= 1 { return target }
    let a = (1 - fraction) / span
    let b = fraction / target.span
    return PlotScale(lower: (a * lower + b * target.lower) / (a + b), span: 1 / (a + b))
  }
}

/// Every component shares one timebase. A cache fill can reconstruct paths
/// with the original animation clock without snapping or starting over.
struct PlotScaleMotion: Equatable {
  let from: PlotScale
  let to: PlotScale
  let start: CFTimeInterval
  let duration: CFTimeInterval
  var end: CFTimeInterval { start + duration }

  func at(_ time: CFTimeInterval) -> PlotScale {
    let f = min(1, max(0, (time - start) / duration))
    return from.blended(to: to, by: f * f * (3 - 2 * f))
  }

  func apply(_ layer: CALayer, _ key: String, from: Any, to: Any) {
    let a = CABasicAnimation(keyPath: key)
    a.fromValue = from
    a.toValue = to
    a.beginTime = start
    a.duration = duration
    a.fillMode = .backwards
    a.timingFunction = CAMediaTimingFunction(controlPoints: 1.0 / 3, 0, 2.0 / 3, 1)
    layer.add(a, forKey: "scale." + key)
  }
}

struct PlotScaleDriver {
  private(set) var target: PlotScale?
  private(set) var motion: PlotScaleMotion?

  mutating func update(_ next: PlotScale, animated: Bool, now: CFTimeInterval) {
    if !animated || target == nil {
      motion = nil
    } else if let old = target, old != next {
      let current = motion?.at(now) ?? old
      motion =
        current == next ? nil : PlotScaleMotion(from: current, to: next, start: now, duration: 0.38)
    } else if let current = motion, now >= current.end {
      motion = nil
    }
    target = next
  }
}

@MainActor final class ValueGrid {
  let root = CALayer()
  private var rows: [Double: CALayer] = [:]

  func clear() {
    rows.removeAll()
    root.sublayers = nil
  }

  func present(_ g: ChartLayout, motion: PlotScaleMotion?, pixelScale: CGFloat) {
    root.frame = CGRect(x: 0, y: 0, width: g.area.maxX + 1, height: g.area.maxY + 10)
    root.masksToBounds = true
    // Capture any unfinished fade before detaching the rows. A second
    // swipe can begin before the first set of ticks has settled.
    let previous = rows.mapValues { row in
      let visible = row.presentation()
      return (layer: row, y: visible?.position.y, alpha: visible?.opacity ?? row.opacity)
    }
    rows.removeAll()
    root.sublayers = nil
    let foreground = NSColor(cgColor: NSColor.airQuiet.cgColor) ?? .airQuiet
    let stroke = NSColor.airLine.withAlphaComponent(0.86).cgColor
    for tick in g.data.ticks {
      let row = CALayer()
      row.anchorPoint = CGPoint(x: 0, y: 0.5)
      row.bounds = CGRect(x: 0, y: 0, width: root.bounds.width, height: 20)
      let line = CAShapeLayer()
      line.frame = row.bounds
      line.lineDashPattern = [3, 4]
      line.lineWidth = 0.75
      let path = CGMutablePath()
      path.move(to: CGPoint(x: g.area.minX, y: 10))
      path.addLine(to: CGPoint(x: g.area.maxX, y: 10))
      line.path = path
      line.strokeColor = stroke
      line.contentsScale = pixelScale
      row.addSublayer(line)
      let label = CATextLayer()
      label.alignmentMode = .right
      label.contentsScale = pixelScale
      label.string = PlotText.attributed(g.data.metric.display(tick), color: foreground)
      label.frame = CGRect(x: 0, y: 3, width: g.area.minX - 10, height: 17)
      row.addSublayer(label)
      let y = g.y(tick)
      row.position = CGPoint(x: 0, y: y)
      root.addSublayer(row)
      rows[tick] = row
      if let motion {
        let sourceY = g.area.minY + motion.from.y(tick, height: g.area.height)
        // Inside the viewport the grid uses the same projection as the
        // curve. Limit the travel of ticks starting far beyond the edges.
        let initial = previous[tick]?.y ?? bounded(sourceY, in: g.area)
        motion.apply(row, "position.y", from: initial, to: y)
        if let old = previous[tick] {
          if old.alpha < 1 { motion.apply(row, "opacity", from: old.alpha, to: Float(1)) }
        } else {
          fade(row, incoming: true, with: motion)
        }
      }
    }
    if let motion {
      for (tick, snapshot) in previous where rows[tick] == nil {
        let old = snapshot.layer
        let y = snapshot.y ?? old.position.y
        let alpha = snapshot.alpha
        old.removeAllAnimations()
        let end = bounded(g.y(tick), in: g.area)
        old.position.y = end
        old.opacity = 0
        root.addSublayer(old)
        motion.apply(old, "position.y", from: y, to: end)
        fade(old, incoming: false, with: motion, alpha: alpha)
      }
    }
  }

  private func bounded(_ y: CGFloat, in area: CGRect) -> CGFloat {
    let pad = area.height * 0.37
    return min(area.maxY + pad, max(area.minY - pad, y))
  }

  private func fade(_ row: CALayer, incoming: Bool, with motion: PlotScaleMotion, alpha: Float = 1)
  {
    let a = CABasicAnimation(keyPath: "opacity")
    // Overlap the two sets slightly so the axis never flashes completely
    // blank when there are no common tick values.
    a.beginTime = motion.start + (incoming ? 0.24 * motion.duration : 0)
    a.duration = motion.duration * (incoming ? 0.57 : 0.63)
    a.fillMode = .backwards
    a.fromValue = incoming ? 0 : alpha
    a.toValue = incoming ? alpha : 0
    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    row.add(a, forKey: "scale.opacity")
  }
}

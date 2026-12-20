import CoreGraphics
import Foundation
import QuartzCore

extension MetricScene {
  func fineDust() {
    let haze = aura(0xAA86F8, 0xEA96E7)
    bind(haze) { 0.25 + 0.75 * $0.intensity }
    let dots: [UInt] =
      dark ? [0xF5ECFF, 0xCAA5FF, 0xFFAAD2, 0x8F9AFE] : [0x6B3BD3, 0xA253D5, 0xD657A3, 0x5149C3]
    // Small stable batches keep each speck on its own trajectory when
    // density changes, without hundreds of individually animated layers.
    for j in 0..<6 {
      let drift = sprite(200, 108, 378, 180) { p in
        let seed = j * 772
        for i in 0..<85 {
          let u = scatter(seed + i)
          let y = 92 + 30 * cos(6 * u + CGFloat(j) * 1.4) + (scatter(seed + 322 + i) - 0.5) * 102
          let r = 0.35 + 1.8 * pow(scatter(i + 986), 4)
          p.spot(18 + 337 * u, y, r, dots[i % 4], 0.22 + 0.54 * scatter(seed + 611 + i))
        }
      }
      bind(drift) { $0.visibility(j, of: 6) }
      hover(drift, x: 16, y: 6, duration: 9 + Double(j), phase: Double(j) * 0.19)
    }
    let glass = group(200, 110)
    sprite(194, 113, 280, 212, in: glass) { p in
      p.c.saveGState()
      p.c.translateBy(x: 167, y: 124)
      p.c.rotate(by: 0.625)
      let grip = CGPath(
        roundedRect: CGRect(x: 0, y: -11, width: 108, height: 22), cornerWidth: 10,
        cornerHeight: 10, transform: nil)
      p.linear(
        grip, pt(0, -11), pt(0, 11),
        [
          p.ink(0x7850B9), p.ink(0xD7C8FF), p.ink(0xA07CF3), p.ink(0x6737A6), p.ink(0x462770),
          p.ink(0xBA89CA),
        ])
      p.stroke(grip, 0xFCF3FF, 0.59, 0.9)
      for x: CGFloat in [28, 33] {
        let ring = CGPath(rect: CGRect(x: x, y: -11, width: 3, height: 22), transform: nil)
        p.linear(ring, pt(x, -11), pt(x, 11), [p.ink(0x9685BE), p.ink(0xFFFFFF), p.ink(0x594C86)])
      }
      p.c.restoreGState()
      let rim = artOval(125, 92, 81, 81)
      p.linear(
        rim, pt(70, 25), pt(179, 158),
        [
          p.ink(0xFFFAFF), p.ink(0xAC80E6), p.ink(0x563291), p.ink(0xE2A6EF), p.ink(0xFFFEFF),
          p.ink(0xA763DA), p.ink(0x593598),
        ])
      p.stroke(rim, 0xFAECFF, 0.8, 1.1)
      let field = artOval(125, 92, 71, 71)
      p.radial(
        field, 113, 82, 88,
        dark
          ? [p.ink(0x241C4A), p.ink(0x372160), p.ink(0x6642AE), p.ink(0xB893FF)]
          : [p.ink(0xFAF2FF), p.ink(0xEED9FC), p.ink(0xCCA5F8), p.ink(0xA888FE)])
      p.stroke(field, 0xFAE7FF, 0.9, 1.4)
    }
    for j in 0..<10 {
      let field = sprite(179, 99, 142, 142, in: glass) { p in
        let seed = 712 + j * 997
        for i in 0..<39 {
          let angle = scatter(i + seed) * 2 * CGFloat.pi
          let r = sqrt(scatter(358 + i + seed)) * 66
          let x = 71 + r * cos(angle)
          let y = 71 + r * sin(angle)
          let size = 0.48 + pow(scatter(i + seed + 146), 4) * 3.1
          let color = dots[Int(scatter(i + 180) * 4)]
          if size > 2.9 {
            p.glow(x, y, 6, 6, color, 0.42)
            p.spot(x, y, size, color, 0.9)
            p.spot(x - size * 0.27, y - size * 0.34, size * 0.38, 0xFFFFFF, 0.55)
          } else {
            p.spot(x, y, size, color, 0.4 + scatter(i + 744) * 0.53)
          }
        }
      }
      bind(field) { $0.visibility(j, of: 10) }
      cycle(
        field, "transform.rotation.z", [0, j.isMultiple(of: 2) ? 2 * CGFloat.pi : -2 * CGFloat.pi],
        62 + 3 * Double(j), linear: true)
    }
    sprite(179, 99, 162, 162, in: glass) { p in
      let reflection = CGMutablePath()
      reflection.move(to: pt(22, 64))
      reflection.addCurve(to: pt(74, 19), control1: pt(28, 39), control2: pt(46, 22))
      p.stroke(reflection, 0xFFFFFF, 0.72, 4.1)
      p.spot(20, 75, 2, 0xFFFFFF, 0.82)
      p.glow(116, 127, 24, 12, 0xE5E6FF, 0.45)
      p.star(139, 25, 9, 0xFFFFFF, 0.96)
    }
    hover(glass, x: 9, y: 4, turn: 0.045, duration: 7.3)
  }
}

extension MetricScene {
  func airborneGrains() {
    let haze = aura(0x7198F6, 0x899AFB)
    bind(haze) { 0.21 + 0.79 * $0.intensity }
    // Slow settling grains sit in front of a much finer suspended background.
    for j in 0..<3 {
      let air = group()
      bind(air) { min(1, (1.6 - 0.3 * CGFloat(j)) * $0.intensity) }
      let field = sprite(200, 110, 374, 200, in: air) { p in
        let seed = 556 * j
        for i in 0..<64 {
          let x = 20 + scatter(seed + i) * 330
          let y = 25 + scatter(seed + i + 88) * 143
          let r = 0.4 + scatter(seed + i + 244) * 1.9
          let trail = CGMutablePath()
          trail.move(to: pt(x - 11 * r, y - 4 * r))
          trail.addLine(to: pt(x, y))
          p.stroke(trail, dark ? 0xBDD7FF : 0x687FE1, 0.08, r)
          p.spot(x, y, r, dark ? 0xB1BEFF : 0x647ADB, 0.17 + scatter(i + 817) * 0.44)
        }
      }
      let offset = Double(j) / 3
      cycle(field, "transform.translation.x", [-42, 38], 7.2, offset, linear: true)
      cycle(field, "transform.translation.y", [-12, 16], 7.2, offset, linear: true)
      cycle(field, "opacity", [0, 1, 1, 0], 7.2, offset)
    }
    let grains: [(CGFloat, CGFloat, CGFloat)] = [
      (184, 111, 53), (285, 79, 32), (104, 145, 25), (146, 46, 19),
      (255, 159, 18), (69, 87, 13), (330, 134, 10), (230, 38, 8),
      (157, 185, 9), (327, 42, 11), (87, 32, 7), (300, 175, 13),
    ]
    for (j, (x, y, r)) in grains.enumerated() {
      let grain = sprite(x, y, 2.4 * r, 2.4 * r) { p in
        p.c.translateBy(x: 1.2 * r, y: 1.2 * r)
        p.c.scaleBy(x: r, y: r)
        p.grain(seed: (j + 7) * 261, dark: dark)
      }
      bind(grain) { $0.visibility(j, of: 12) }
      let delay = Double(scatter(j + 110))
      let seconds = 6 + Double(scatter(j + 24)) * 5
      hover(grain, x: 6, y: 8, turn: 0.28, duration: seconds, phase: delay)
    }
  }
}

extension ArtPen {
  fileprivate func grain(seed: Int, dark: Bool) {
    func facet(_ pts: [CGPoint]) -> CGPath {
      let line = CGMutablePath()
      line.addLines(between: pts)
      line.closeSubpath()
      return line
    }
    let n = 13
    let center = pt(-0.24, -0.3)
    func outline(_ small: Bool) -> [CGPoint] {
      (0..<n).map { i in
        let a = 2 * CGFloat.pi * (CGFloat(i) + (small ? 0.38 : 0)) / CGFloat(n)
        let v = scatter(seed + i + (small ? 202 : 101))
        let r = small ? 0.32 + v * 0.31 : 0.78 + v * 0.31
        return pt((small ? -0.12 : 0) + r * cos(a), (small ? -0.09 : 0) + r * sin(a))
      }
    }
    let edge = outline(false)
    let inner = outline(true)
    let hull = facet(edge)
    linear(
      hull, pt(-0.35, -1), pt(0.4, 1),
      [ink(0xD4F2FF), ink(0x819CEA), ink(0x485CA6), ink(0x3C437F), ink(0x8097DE)])
    for i in 0..<n {
      let k = (i + 1) % n
      let bright = scatter(seed + i + 568)
      fill(
        facet([edge[i], edge[k], inner[i]]), bright > 0.60 ? 0xECF9FF : 0x23358B,
        0.08 + 0.38 * bright)
      fill(
        facet([inner[i], inner[k], edge[k]]), bright > 0.46 ? 0xADCDF8 : 0x1B2454,
        0.12 + 0.39 * scatter(seed + i + 277))
      fill(
        facet([center, inner[i], inner[k]]), i % 3 == 0 ? 0xB4DEFF : 0x536EC6, 0.14 + bright * 0.48)
    }
    c.saveGState()
    c.addPath(hull)
    c.clip()
    for i in 0..<120 {
      let x = 2 * scatter(seed + i + 240) - 1
      let y = 2 * scatter(seed + i + 970) - 1
      spot(
        x, y, 0.009 + 0.028 * scatter(seed + i + 481), i % 3 == 0 ? 0x161C53 : 0xCEDEFF,
        0.1 + 0.35 * scatter(i + 24))
    }
    glow(-0.39, -0.55, 0.74, 0.62, 0xDCFFFF, 0.67)
    c.restoreGState()
    stroke(hull, 0xE7FBFF, dark ? 0.7 : 0.54, 0.018)
  }
}

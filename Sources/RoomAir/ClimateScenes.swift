import AppKit
import CoreGraphics
import Foundation
import QuartzCore

extension MetricScene {
  func thermal() {
    let winter = group()
    let spring = group()
    let summer = group()
    winter.name = "temperature.frost"
    spring.name = "temperature.breeze"
    summer.name = "temperature.sun"
    bind(winter) { $0.climate == .frost ? 1 : 0 }
    bind(spring) { $0.climate == .breeze ? 1 : 0 }
    bind(summer) { $0.climate == .sun ? 1 : 0 }
    frost(in: winter)
    breeze(in: spring)
    heat(in: summer)
    thermometer()
  }

  private func heat(in parent: CALayer) {
    aura(0xFFB33C, 0xF76C53, in: parent)
    let sun = sprite(164, 103, 200, 200, in: parent) { p in
      p.glow(100, 100, 100, 100, 0xFFAC19, 0.55)
      for i in 0..<44 {
        let a = 2 * CGFloat.pi * CGFloat(i) / 44
        let r: CGFloat = i.isMultiple(of: 2) ? 82 : 74
        let line = CGMutablePath()
        line.move(to: pt(100 + 68 * cos(a), 100 + 68 * sin(a)))
        line.addLine(to: pt(100 + r * cos(a), 100 + r * sin(a)))
        p.stroke(line, dark ? 0xFFD187 : 0xE69326, 0.57, 1.6)
      }
    }
    cycle(sun, "transform.rotation.z", [0, CGFloat.pi * 2], 95, linear: true)
    let core = sprite(164, 103, 130, 130, in: parent) { p in
      let disk = artOval(65, 65, 59, 59)
      p.radial(
        disk, 42, 35, 102,
        [p.ink(0xFFF8C8), p.ink(0xFFE085), p.ink(0xFFAE34), p.ink(0xFF7136), p.ink(0xEA5250)])
      p.stroke(disk, 0xFFF9DB, 0.76, 1.5)
      p.glow(49, 44, 39, 39, 0xFFFEBD, 0.48)
    }
    cycle(core, "transform.scale", [0.96, 1.035, 0.96], 6.4)
    // Heated air rises at different speeds above the lower, warmer layers.
    for i in 0..<8 {
      let x: CGFloat = [76, 104, 133, 164, 214, 266, 290, 315][i]
      let wisp = sprite(x, 112 + 24 * scatter(i), 35, 80, in: parent) { p in
        let line = CGMutablePath()
        line.move(to: pt(15, 78))
        line.addCurve(to: pt(19, 38), control1: pt(29, 65), control2: pt(29, 56))
        line.addCurve(to: pt(15, 2), control1: pt(10, 26), control2: pt(4, 17))
        p.stroke(line, i > 1 && i < 5 ? 0xFFFBDB : dark ? 0xFFC886 : 0xE98629, 0.58, 1.7)
      }
      let t = 4.8 + Double(scatter(117 + i)) * 3
      let delay = Double(scatter(i + 65))
      cycle(wisp, "transform.translation.y", [34, -58], t, delay, linear: true)
      cycle(wisp, "transform.translation.x", [-4, 5, -4], t, delay)
      cycle(wisp, "opacity", [0, 0.52, 0.72, 0], t, delay)
    }
    for j in 0..<3 {
      let wave = sprite(200, 145 + CGFloat(j) * 12, 360, 54, in: parent) { p in
        let s = CGFloat(j) * 8
        let curve = CGMutablePath()
        curve.move(to: pt(2, 29))
        curve.addCurve(to: pt(181, 25), control1: pt(86, 59 - s), control2: pt(113, 4 - s))
        curve.addCurve(to: pt(358, 20), control1: pt(253, 50 - s), control2: pt(285, 4 + s))
        curve.addCurve(to: pt(181, 32), control1: pt(301, 14 + s), control2: pt(253, 63 - s))
        curve.addCurve(to: pt(2, 29), control1: pt(102, 9 - s), control2: pt(86, 66 - s))
        p.linear(
          curve, pt(0, 20), pt(360, 20),
          [p.ink(0xF7C557, 0), p.ink(0xFA8D32, 0.39), p.ink(0xFF684C, 0.56), p.ink(0xF9955A, 0)])
      }
      hover(wave, x: 9, y: 3, duration: 5.1 + Double(j), phase: Double(j) * 0.31)
    }

  }

  private func thermometer() {
    let instrument = group(239, 106)
    let glass = sprite(200, 110, 100, 200, in: instrument) { p in
      let shell = CGPath(
        roundedRect: CGRect(x: 29, y: 4, width: 42, height: 161),
        cornerWidth: 21, cornerHeight: 21, transform: nil)
      p.c.setShadow(offset: CGSize(width: 3, height: -4), blur: 7, color: p.ink(0x102742, 0.26))
      p.linear(
        shell, pt(29, 0), pt(71, 0),
        [
          p.ink(0x8BA4B7), p.ink(0xF2F9FF), p.ink(0xFFFFFF), p.ink(0xE4F1F5), p.ink(0xAEC0D3),
          p.ink(0x667D9A),
        ])
      p.c.setShadow(offset: .zero, blur: 0, color: nil)
      p.stroke(shell, 0xFFFFFF, 0.9, 1.5)
      let track = CGPath(
        roundedRect: CGRect(x: 37, y: 14, width: 14, height: 138), cornerWidth: 7, cornerHeight: 7,
        transform: nil)
      p.linear(track, pt(37, 0), pt(51, 0), [p.ink(0x698597), p.ink(0xC7DAE6), p.ink(0x9DB3CB)])
      for j in 0...16 {
        let y = 128 - CGFloat(j) * 106 / 16
        let major = j.isMultiple(of: 4)
        let tick = CGMutablePath()
        tick.move(to: pt(major ? 53 : 57, y))
        tick.addLine(to: pt(63, y))
        p.stroke(tick, 0x283F59, major ? 0.86 : 0.58, major ? 1.7 : 1.1)
      }
      p.globe(50, 164, 31, 0xF2FCFF, 0xCADFE8, 0x658294)
    }
    // The meniscus moves exactly between the 0 and 40 ticks, with its base
    // anchored inside the bulb. The three colour skins share one level.
    let skins: [(UInt, UInt, UInt, KeyPath<ArtworkReading, CGFloat>)] = [
      (0x7BF2C5, 0x0EBB96, 0x076D78, \.mild),
      (0x75EFFF, 0x239BF6, 0x244FAF, \.cold),
      (0xFFAC69, 0xFD5635, 0xB92424, \.hot),
    ]
    for (index, skin) in skins.enumerated() {
      let (light, mid, shade, weight) = skin
      let shell = CALayer()
      shell.frame = glass.bounds
      glass.addSublayer(shell)
      // The neutral skin remains opaque under the cool or warm overlay.
      if index != 0 { bind(shell) { $0[keyPath: weight] } }
      let liquid = CAGradientLayer()
      liquid.name = "temperature.column"
      liquid.colors = [shade, mid, light, mid, shade].map { NSColor(rgb: $0).cgColor }
      liquid.startPoint = pt(0, 0.5)
      liquid.endPoint = pt(1, 0.5)
      liquid.anchorPoint = pt(0.5, 1)
      liquid.bounds = CGRect(x: 0, y: 0, width: 11, height: 27)
      liquid.position = pt(44, 155)
      liquid.cornerRadius = 5.5
      shell.addSublayer(liquid)
      bind(liquid, "bounds.size.height") { 27 + 106 * $0.intensity }
      sprite(50, 164, 54, 54, in: shell) { p in
        p.globe(27, 27, 25.4, light, mid, shade)
      }
    }
    let angle: CGFloat = 0.26
    instrument.setAffineTransform(CGAffineTransform(rotationAngle: angle))
    cycle(instrument, "transform.rotation.z", [angle - 0.022, angle + 0.022, angle - 0.022], 11)
    hover(instrument, y: 2.2, duration: 7.8)
  }
}

extension MetricScene {
  func condensation() {
    let fog = aura(0x43B2EF, 0x28D4E9)
    bind(fog) { 0.15 + 0.85 * $0.intensity }
    let pool = group()
    bind(pool) { min(1, 1.5 * $0.intensity) }
    for i in 0..<3 {
      let ripple = sprite(200, 174, 290, 54, in: pool) { p in
        p.stroke(artOval(145, 27, 136, 21), dark ? 0x8FE7FF : 0x2B8ECF, 0.89, 1.4)
        p.stroke(artOval(145, 27, 136, 18.8), 0xF6FFFF, 0.6, 1.25)
      }
      let scale = CGFloat(0.42 + Double(i) * 0.27)
      ripple.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
      ripple.opacity = 0.64 - Float(i) * 0.14
      let phase = Double(i) / 3
      cycle(ripple, "transform.scale", [0.1, 0.62, 1.06], 5.8, phase, linear: true)
      cycle(ripple, "opacity", [0, 0.94, 0.41, 0], 5.8, phase)
    }
    let shadow = sprite(200, 174, 168, 36) { p in
      p.glow(84, 18, 80, 16, 0x0864CC, dark ? 0.47 : 0.28)
    }
    cycle(shadow, "transform.scale", [0.88, 1.08, 0.88], 5.8)
    // Condensed droplets grow, slip down the glass, then disappear softly.
    for (i, xy) in [
      pt(77, 72), pt(123, 126), pt(113, 43), pt(271, 68), pt(318, 111), pt(274, 141), pt(312, 41),
      pt(94, 154),
    ].enumerated() {
      let radius: CGFloat = [8, 15, 4, 12, 7, 5, 3, 3][i]
      let visible = group()
      bind(visible) { $0.visibility(i, of: 8) }
      let bead = sprite(xy.x, xy.y, 2 * radius + 2, 2 * radius + 2, in: visible) { p in
        p.globe(radius + 1, radius + 1, radius, 0xBEFCFC, 0x53CBFB, 0x167BD7)
      }
      bead.opacity = 0.67
      let t = 6.5 + Double(scatter(i + 90)) * 3
      let phase = Double(scatter(i + 133))
      cycle(bead, "transform.translation.y", [-18, -16, -10, 14, 36], t, phase)
      cycle(bead, "transform.scale", [0.3, 0.91, 1.0, 1.04, 1.06], t, phase)
      cycle(bead, "opacity", [0, 0.78, 0.86, 0.78, 0], t, phase)
    }
    let d = CGMutablePath()
    d.move(to: pt(66, 6))
    d.addCurve(to: pt(117, 100), control1: pt(82, 40), control2: pt(117, 64))
    d.addCurve(to: pt(66, 149), control1: pt(117, 128), control2: pt(94, 149))
    d.addCurve(to: pt(15, 100), control1: pt(38, 149), control2: pt(15, 128))
    d.addCurve(to: pt(66, 6), control1: pt(15, 64), control2: pt(50, 40))
    d.closeSubpath()
    let drop = sprite(200, 89, 132, 154) { p in
      p.radial(
        d, 42, 48, 112,
        [
          p.ink(0xEAFFFF, 0.42), p.ink(0x79D9FF, 0.26),
          p.ink(0x4FB9FF, 0.51), p.ink(0x1876C1, 0.8), p.ink(0x76DDFD, 0.67),
        ])
    }
    // Move the surface horizontally within the teardrop. Only relative
    // humidity moves the waterline vertically, from y 149 to 6.
    let water = CALayer()
    water.frame = drop.bounds
    let mask = CAShapeLayer()
    mask.frame = drop.bounds
    mask.path = d
    water.mask = mask
    drop.addSublayer(water)
    bind(water) { min(1, 50 * $0.intensity) }
    for i in 0..<2 {
      let wave = sprite(66, 229, 230, 180, in: water) { p in
        let shape = CGMutablePath()
        shape.move(to: pt(0, 10))
        for x: CGFloat in [0, 115] {
          shape.addCurve(to: pt(x + 115, 10), control1: pt(x + 38, -2), control2: pt(x + 76, 22))
        }
        shape.addLine(to: pt(230, 180))
        shape.addLine(to: pt(0, 180))
        shape.closeSubpath()
        p.linear(
          shape, pt(91, 7), pt(117, 150),
          i == 0
            ? [p.ink(0x60F2FF, 0.78), p.ink(0x0087E9, 0.73)]
            : [p.ink(0x55E5FD), p.ink(0x298DF3), p.ink(0x165ACB), p.ink(0x4EDCFB)])
        p.stroke(shape, 0xD6FFFF, 0.89, 1.2)
      }
      let sign: CGFloat = i == 0 ? 1 : -1
      bind(wave, "position.y") { 229 - 143 * $0.intensity + sign * 2.4 }
      cycle(
        wave, "transform.translation.x", [-30 * sign, 30 * sign, -30 * sign], i == 0 ? 5.8 : 4.2)
    }
    sprite(66, 77, 132, 154, in: drop) { p in
      p.c.saveGState()
      p.c.addPath(d)
      p.c.clip()
      p.glow(77, 135, 45, 22, 0xA3FEFF, 0.72)
      p.glow(43, 49, 26, 49, 0xFFFFFF, 0.68)
      p.c.restoreGState()
      p.stroke(d, dark ? 0xC4F2FF : 0xF7FEFF, 0.83, 1.75)
      let glint = CGMutablePath()
      glint.move(to: pt(28, 84))
      glint.addCurve(to: pt(59, 35), control1: pt(33, 64), control2: pt(52, 51))
      p.stroke(glint, 0xFFFFFF, 0.92, 5.6)
      p.spot(26, 96, 2.4, 0xFFFFFF, 0.89)
      let rim = CGMutablePath()
      rim.move(to: pt(110, 100))
      rim.addCurve(to: pt(57, 141), control1: pt(109, 133), control2: pt(77, 146))
      p.stroke(rim, 0xBCF9FF, 0.75, 2.6)
      p.star(98, 75, 5, 0xE2FDFF, 0.72)
    }
    hover(drop, y: 4, duration: 5.8)
    cycle(drop, "transform.scale.y", [1.015, 0.955, 1.015], 5.8)
  }
}

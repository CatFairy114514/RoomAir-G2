import AirCore
import CoreGraphics
import Foundation
import QuartzCore

extension ArtPen {
  /// A glass ball with a bright limb and two reflected softboxes.
  func globe(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ light: UInt, _ mid: UInt, _ shade: UInt) {
    c.saveGState()
    c.translateBy(x: x, y: y)
    c.scaleBy(x: r, y: r)
    let ball = artOval(0, 0, 1, 1)
    radial(
      ball, -0.34, -0.56, 1.55,
      [
        ink(0xFFFFFF, 0.99), ink(light, 0.98), ink(mid, 0.97), ink(shade, 0.99), ink(mid, 0.97),
        ink(light),
      ])
    c.addPath(ball)
    c.clip()
    glow(0.45, 0.86, 0.76, 0.36, 0xD5F7FF, 0.88)
    glow(-0.25, -0.48, 0.92, 0.55, 0xFFFFFF, 0.25)
    let rim = CGMutablePath()
    rim.move(to: pt(-0.92, 0.07))
    rim.addCurve(to: pt(0.4, 0.82), control1: pt(-0.8, 0.9), control2: pt(0.05, 0.95))
    stroke(rim, light, 0.72, 0.035)
    let glint = CGMutablePath()
    glint.move(to: pt(-0.74, -0.41))
    glint.addQuadCurve(to: pt(-0.22, -0.83), control: pt(-0.55, -0.77))
    stroke(glint, 0xFFFFFF, 0.96, 0.072)
    spot(-0.82, -0.23, 0.036, 0xFFFFFF, 0.93)
    stroke(ball, 0xFFFFFF, 0.72, 0.052)
    c.restoreGState()
  }
  func bond(_ from: CGPoint, _ to: CGPoint, width: CGFloat, double: Bool) {
    c.saveGState()
    c.translateBy(x: from.x, y: from.y)
    let dx = to.x - from.x
    let dy = to.y - from.y
    c.rotate(by: atan2(dy, dx))
    for side: CGFloat in (double ? [-0.85, 0.85] : [0]) {
      let top = width * (side - 0.5)
      let line = CGPath(
        rect: CGRect(x: 0, y: top, width: hypot(dx, dy), height: width), transform: nil)
      linear(
        line, pt(0, top), pt(0, top + width),
        [ink(0x6596AA), ink(0xEDFFFC), ink(0xB5D8E5), ink(0x436B88)])
    }
    c.restoreGState()
  }

  func star(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: UInt, _ alpha: CGFloat) {
    let sparkle = CGMutablePath()
    sparkle.move(to: pt(x, y - size))
    for end in [pt(x + size * 0.72, y), pt(x, y + size), pt(x - size * 0.72, y), pt(x, y - size)] {
      sparkle.addQuadCurve(to: end, control: pt(x, y))
    }
    fill(sparkle, color, alpha)
  }
}

extension MetricScene {
  func carbonDioxide() {
    let fresh = aura(0x2BCEB4, 0x3CACEB)
    let dense = aura(0xED9D47, 0xF65275)
    bind(fresh) { 1 - 0.68 * $0.haze(start: 850, end: 1900) }
    bind(dense) { $0.haze(start: 850, end: 2000) }
    for i in 0..<2 {
      let stream = sprite(200, 110, 396, 205) { p in
        for j in 0..<5 {
          let k = CGFloat(j) * 5
          let arc = CGMutablePath()
          arc.move(to: pt(28, 121 + k))
          arc.addCurve(to: pt(362, 68 + k), control1: pt(122, 12 - k), control2: pt(264, 207 - k))
          p.stroke(arc, dark ? 0x6EEBCC : 0x258BA0, 0.15 - 0.02 * CGFloat(j), 0.9)
        }
        for j in 0..<27 {
          let x = 32 + scatter(j + 11 * i) * 332
          let y = 20 + scatter(j + 80 + 4 * i) * 168
          let r = 0.7 + 2 * scatter(j + 19)
          p.spot(x, y, r, dark ? 0x9CF6E0 : 0x179EAD, 0.16 + scatter(j + 76) * 0.36)
        }
      }
      if i == 1 { stream.setAffineTransform(CGAffineTransform(scaleX: 0.91, y: -0.83)) }
      hover(stream, x: 14, y: 6, duration: 8 + Double(i) * 2, phase: Double(i) * 0.55)
    }
    // Fill the negative space around the large foreground molecule first.
    // Stable depth, angle and trajectory prevent the gas from "shuffling"
    // each time just one extra molecule becomes visible.
    let sites: [(CGFloat, CGFloat, CGFloat)] = [
      (84, 54, 0.94), (298, 163, 0.96), (183, 39, 0.68), (185, 177, 0.79),
      (331, 111, 0.73), (58, 143, 0.61), (250, 35, 0.62), (128, 83, 0.49),
      (251, 129, 0.56), (57, 98, 0.51), (116, 183, 0.53), (316, 36, 0.54),
      (135, 37, 0.45), (241, 184, 0.49), (345, 72, 0.39), (61, 183, 0.38),
    ]
    for (i, site) in sites.enumerated() {
      let (x, y, size) = site
      let small = sprite(x, y, 77, 48) { p in
        p.bond(pt(15, 13), pt(62, 35), width: 3, double: false)
        p.globe(15, 13, 8, 0x99F5FF, 0x2AB9CF, 0x247D9B)
        p.globe(62, 35, 8, 0x96FFDD, 0x26BC9E, 0x0A8077)
        p.globe(38, 24, 10, 0xBAECF4, 0x409AA6, 0x265171)
      }
      small.name = "co2.satellite.\(i)"
      small.setAffineTransform(CGAffineTransform(scaleX: size, y: size))
      let maxOpacity = 0.38 + size * 0.48
      let capacity = sites.count
      bind(small) { $0.visibility(i, of: capacity) * maxOpacity }
      hover(
        small, x: 5 + size * 3, y: 5, turn: 0.24 + scatter(i) * 0.66,
        duration: 6.2 + Double(i % 5), phase: Double(scatter(i + 30)))
    }
    let molecule = sprite(201, 109, 280, 160) { p in
      let left = pt(52, 108)
      let right = pt(228, 52)
      p.glow(140, 120, 93, 23, 0x065D6F, 0.14)
      p.bond(left, right, width: 7.8, double: true)
      p.globe(left.x, left.y, 32, 0x74F5D2, 0x1BBEA1, 0x03605E)
      p.globe(right.x, right.y, 32, 0x91F8E7, 0x22BAC4, 0x047887)
      p.globe(140, 80, 39, 0xC1DDF2, 0x507498, 0x182D4E)
    }
    hover(molecule, x: 4, y: 6, turn: 0.115, duration: 6.2)
  }

  func formaldehyde() {
    let glow = aura(0xED729E, 0xB965E5)
    bind(glow) { 0.2 + 0.8 * $0.intensity }
    for j in 0..<3 {
      let orbit = sprite(200, 110, 362, 160) { p in
        let r = CGFloat(j) * 9
        p.stroke(artOval(181, 80, 154 - r, 39 + r), dark ? 0xFEC9EF : 0xAC5486, 0.38, 1)
        p.spot(335 - r, 80, 3.5, 0xF791B9)
      }
      let angle = CGFloat(j - 1) * 0.33
      bind(orbit) { 0.12 + 0.88 * $0.visibility(j, of: 3) }
      orbit.setAffineTransform(CGAffineTransform(rotationAngle: angle))
      cycle(
        orbit, "transform.rotation.z", [angle - 0.13, angle + 0.13, angle - 0.13], 7.0 + Double(j))
    }
    let sites = [pt(72, 53), pt(306, 162), pt(226, 27), pt(101, 155), pt(322, 62), pt(220, 186)]
    for (i, site) in sites.enumerated() {
      let unit = sprite(site.x, site.y, 52, 46) { p in
        p.bond(pt(19, 23), pt(40, 23), width: 2, double: true)
        for y: CGFloat in [7, 39] {
          p.bond(pt(11, y), pt(19, 23), width: 2, double: false)
          p.globe(11, y, 4, 0xFFEDFA, 0xFBD3EB, 0xA679A9)
        }
        p.globe(19, 23, 8, 0xE0C3F1, 0x876B99, 0x483756)
        p.globe(40, 23, 7, 0xFFBCE6, 0xEA6A96, 0xAC3157)
      }
      bind(unit) { 0.67 * $0.visibility(i, of: 6) }
      hover(
        unit, x: 5, y: 7, turn: 0.41, duration: 6 + Double(i % 3), phase: Double(scatter(i + 5)))
    }
    let compound = sprite(198, 111, 260, 188) { p in
      let center = pt(108, 94)
      p.bond(center, pt(205, 94), width: 7, double: true)
      for v in [pt(67, 23), pt(67, 165)] {
        p.bond(center, v, width: 8, double: false)
        p.globe(v.x, v.y, 18, 0xFFEDFA, 0xFBD3EB, 0xA679A9)
      }
      p.globe(205, 94, 31, 0xFFBCE6, 0xEA6A96, 0xAC3157)
      p.globe(108, 94, 36, 0xE0C3F1, 0x876B99, 0x483756)
    }
    hover(compound, x: 6, y: 4, turn: 0.1, duration: 6.5)
  }
}

extension MetricScene {
  func evaporation() {
    let glow = aura(0x5ECF9F, 0xB8D858)
    bind(glow) { 0.21 + 0.79 * $0.intensity }
    let cloud = aura(0xFFCB71, 0xF8C440)
    bind(cloud) { $0.haze(start: 250, end: 1100) }
    sprite(198, 188, 248, 38) { p in p.glow(124, 19, 120, 17, 0x149560, 0.24) }
    // The rising translucent plumes and molecular outlines represent a
    // mixture. TVOC does not identify individual compounds.
    for i in 0..<3 {
      let plumeHolder = group()
      bind(plumeHolder) { $0.visibility(i, of: 3) }
      bind(plumeHolder, "position.y") { 132 - 22 * $0.intensity }
      let vapor = sprite(191 + CGFloat(i - 1) * 6, 48, 106, 84, in: plumeHolder) { p in
        let plume = CGMutablePath()
        plume.move(to: pt(49, 80))
        plume.addCurve(to: pt(67, 43), control1: pt(24, 49), control2: pt(48, 54))
        plume.addQuadCurve(to: pt(58, 1), control: pt(100, 22))
        plume.addCurve(to: pt(81, 49), control1: pt(82, 10), control2: pt(119, 29))
        plume.addQuadCurve(to: pt(49, 80), control: pt(30, 62))
        p.linear(
          plume, pt(0, 5), pt(0, 80),
          [p.ink(0xBDE963, 0.02), p.ink(0x7AD67F, 0.67), p.ink(0x27B478, 0.24)])
      }
      if i == 0 { vapor.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1)) }
      let phase = Double(i) / 3
      cycle(vapor, "transform.translation.y", [13, -14], 4.5, phase, linear: true)
      cycle(vapor, "transform.translation.x", [-6, 5, -6], 4.5, phase)
      cycle(vapor, "opacity", [0, 0.9, 0.65, 0], 4.5, phase)
    }
    for (j, xy) in [pt(90, 94), pt(278, 65), pt(311, 133), pt(125, 38)].enumerated() {
      let holder = group()
      bind(holder) { $0.visibility(j, of: 4) }
      let molecule = sprite(xy.x, xy.y, 66, 66, in: holder) { p in
        let radius: CGFloat = [19, 24, 12, 10][j]
        let shape = CGMutablePath()
        for index in 0..<6 {
          let a = CGFloat(index) * CGFloat.pi / 3 + CGFloat(j) * 0.42
          let point = pt(33 + cos(a) * radius, 33 + sin(a) * radius)
          if index == 0 { shape.move(to: point) } else { shape.addLine(to: point) }
          if index.isMultiple(of: 2) {
            p.spot(point.x, point.y, 3, dark ? 0xA1EDB3 : 0x23A276, 0.94)
          }
        }
        shape.closeSubpath()
        p.stroke(shape, dark ? 0xA4F0A7 : 0x3DA263, 0.77, 1.8)
        p.stroke(
          artOval(33, 33, radius * 0.55, radius * 0.55), dark ? 0xAEF093 : 0x42AD73, 0.46, 1.4)
      }
      hover(molecule, x: 7, y: 9, turn: 0.29, duration: 5.8 + Double(j), phase: Double(j) * 0.22)
      cycle(molecule, "opacity", [0.31, 0.90, 0.31], 5.8 + Double(j), Double(j) * 0.22)
    }
    sprite(191, 126, 171, 153) { p in
      let outer = CGMutablePath()
      outer.move(to: pt(65, 18))
      outer.addLine(to: pt(65, 49))
      outer.addLine(to: pt(15, 119))
      outer.addQuadCurve(to: pt(28, 141), control: pt(3, 141))
      outer.addLine(to: pt(143, 141))
      outer.addQuadCurve(to: pt(156, 119), control: pt(168, 141))
      outer.addLine(to: pt(106, 49))
      outer.addLine(to: pt(106, 18))
      outer.closeSubpath()
      p.linear(
        outer, pt(16, 60), pt(156, 60),
        [
          p.ink(0x6DB8A1, 0.86), p.ink(0xF3FFFE, 0.9), p.ink(0xAEF7E0, 0.68), p.ink(0xE2FFF9, 0.4),
          p.ink(0x68CCBE, 0.78), p.ink(0x0D916D, 0.84),
        ])
      p.stroke(outer, dark ? 0xDEFFF0 : 0x70C4A4, 0.93, 1.8)
      let liquid = CGMutablePath()
      liquid.move(to: pt(53, 76))
      liquid.addCurve(to: pt(115, 72), control1: pt(75, 89), control2: pt(88, 61))
      liquid.addLine(to: pt(149, 121))
      liquid.addQuadCurve(to: pt(141, 135), control: pt(157, 135))
      liquid.addLine(to: pt(30, 135))
      liquid.addQuadCurve(to: pt(22, 121), control: pt(14, 135))
      liquid.closeSubpath()
      p.linear(
        liquid, pt(60, 71), pt(86, 137),
        [p.ink(0xCCF95C), p.ink(0x69DE77), p.ink(0x18BD83), p.ink(0x088F6B)])
      p.stroke(liquid, 0xE7FFBE, 0.73, 1.4)
      let neck = CGPath(
        roundedRect: CGRect(x: 58, y: 9, width: 55, height: 13), cornerWidth: 6, cornerHeight: 6,
        transform: nil)
      p.linear(
        neck, pt(0, 9), pt(0, 22),
        [p.ink(0x5AAB8F), p.ink(0xEDFFF2), p.ink(0x9DEEDB), p.ink(0x358B80)])
      p.stroke(neck, 0xFFFFFF, 0.64, 1.3)
      let shine = CGMutablePath()
      shine.move(to: pt(74, 28))
      shine.addLine(to: pt(74, 50))
      shine.addLine(to: pt(32, 116))
      p.stroke(shine, 0xFFFFFF, 0.69, 4)
      for i in 0..<4 {
        let level = CGMutablePath()
        let x = 108 + CGFloat(i) * 7
        let y = 88 + CGFloat(i) * 10
        level.move(to: pt(x - 12, y))
        level.addLine(to: pt(x, y))
        p.stroke(level, 0xEAFFEB, 0.8, 2.3)
      }
    }
    for i in 0..<12 {
      let x = 167 + scatter(i + 243) * 43
      let size = 1.4 + scatter(i + 43) * 3.9
      let holder = group()
      bind(holder) { $0.visibility(i, of: 12) }
      let bubble = sprite(x, 136 + scatter(i + 23) * 39, 14, 14, in: holder) { p in
        p.stroke(artOval(7, 7, size, size), 0xE5FFF0, 0.8, 0.9)
        p.spot(7 - size * 0.36, 7 - size * 0.43, size * 0.29, 0xFFFFFF, 0.9)
      }
      let seconds = 2 + Double(scatter(i + 93)) * 2.5
      let phase = Double(scatter(i + 235))
      cycle(bubble, "position.y", [178, 149, 117], seconds, phase, linear: true)
      cycle(bubble, "opacity", [0, 0.63, 0.93, 0], seconds, phase)
    }
  }
}

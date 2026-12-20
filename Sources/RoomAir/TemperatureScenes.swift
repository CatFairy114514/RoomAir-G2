import CoreGraphics
import Foundation
import QuartzCore

extension MetricScene {
  func frost(in parent: CALayer) {
    aura(0x399AFA, 0x50DDFB, in: parent)
    let mist = sprite(200, 111, 380, 207, in: parent) { p in
      p.glow(151, 96, 104, 98, 0x318BE6, dark ? 0.32 : 0.53)
      for j in 0..<3 {
        let y = CGFloat(146 + j * 12)
        let snow = CGMutablePath()
        snow.move(to: pt(5, y + 15))
        snow.addCurve(to: pt(186, y), control1: pt(73, y + 11), control2: pt(119, y - 27))
        snow.addCurve(to: pt(371, y - 20), control1: pt(267, y + 22), control2: pt(292, y - 46))
        snow.addLine(to: pt(375, 201))
        snow.addLine(to: pt(5, 201))
        p.linear(
          snow, pt(190, y - 15), pt(190, 199),
          [p.ink(0xE2F9FF, 0.65), p.ink(0x82D2F7, 0.24), p.ink(0x9FDEFF, 0)])
      }
      p.c.setBlendMode(.destinationIn)
      let ramp = [0, 0.5, 1, 1, 1, 1, 1, 1, 0.5, 0].map { p.ink(0xFFFFFF, CGFloat($0)) }
      p.c.drawLinearGradient(p.gradient(ramp), start: pt(0, 0), end: pt(380, 0), options: [])
    }
    hover(mist, x: 8, y: 1, duration: 10.6)
    let crystal = sprite(152, 101, 157, 157, in: parent) { p in
      p.ice(x: 78, y: 78, r: 68, blue: 0x489CDC)
    }
    cycle(crystal, "transform.rotation.z", [0, 2 * CGFloat.pi], 112, linear: true)
    hover(crystal, x: 3, y: 4, duration: 8.2)
    for i in 0..<21 {
      let size: CGFloat = i.isMultiple(of: 4) ? 18 + 12 * scatter(i) : 4 + 6 * scatter(i)
      let flake = sprite(
        58 + scatter(i + 5) * 281, 28 + scatter(i + 66) * 148, size + 2, size + 2, in: parent
      ) { p in
        if size > 16 {
          p.ice(x: size / 2 + 1, y: size / 2 + 1, r: size / 2, blue: 0x5BAAE6)
        } else {
          p.glow(size / 2 + 1, size / 2 + 1, size / 2, size / 2, 0xF2FAFF, 0.86)
          p.spot(size / 2 + 1, size / 2 + 1, size / 4, dark ? 0xF6FCFF : 0x65B9EE, 0.85)
        }
      }
      let phase = Double(scatter(i + 821))
      let duration = 6 + 5 * Double(scatter(i + 915))
      cycle(flake, "position.y", [10, 193], duration, phase, linear: true)
      cycle(flake, "transform.translation.x", [-12, 14, -12], duration, phase)
      cycle(flake, "opacity", [0, 0.94, 0.9, 0], duration, phase)
      if size > 16 {
        cycle(
          flake, "transform.rotation.z", [0, 2 * CGFloat.pi], duration * 2.4, phase, linear: true)
      }
    }
  }

  func breeze(in parent: CALayer) {
    aura(0x46CEF3, 0x6BD590, in: parent)
    // A luminous, breezy indoor-comfort motif with puffed clouds and
    // fluttering leaves. No location, forecasts or external assets needed.
    for (j, xy) in [pt(284, 81), pt(134, 87)].enumerated() {
      let cloud = sprite(xy.x, xy.y, 177, 100, in: parent) { p in
        p.glow(89, 79, 83, 17, 0x247AAD, 0.18)
        let c = CGMutablePath()
        c.move(to: pt(36, 83))
        c.addCurve(to: pt(42, 36), control1: pt(2, 82), control2: pt(8, 32))
        c.addCurve(to: pt(112, 28), control1: pt(48, 2), control2: pt(93, 0))
        c.addCurve(to: pt(144, 50), control1: pt(130, 20), control2: pt(145, 32))
        c.addCurve(to: pt(141, 83), control1: pt(172, 48), control2: pt(172, 81))
        c.closeSubpath()
        p.linear(
          c, pt(90, 15), pt(90, 85),
          [p.ink(0xFFFFFF), p.ink(0xE9FCFC), p.ink(0xB7E7F5), p.ink(0x6CBEDB)])
        p.stroke(c, 0xFFFFFF, 0.93, 1.15)
        p.c.saveGState()
        p.c.addPath(c)
        p.c.clip()
        p.glow(82, 42, 50, 43, 0xFFFFFF, 0.85)
        p.glow(43, 55, 23, 23, 0xFFFFFF, 0.93)
        p.glow(122, 46, 23, 23, 0xFFFFFF, 0.84)
        p.glow(135, 81, 35, 24, 0x60BAE3, 0.4)
        p.c.restoreGState()
      }
      if j == 0 {
        cloud.opacity = 0.58
        cloud.setAffineTransform(CGAffineTransform(scaleX: 0.6, y: 0.6))
      }
      hover(cloud, x: 10, y: 2.6, duration: 10 + Double(j), phase: Double(j) * 0.5)
    }
    for j in 0..<3 {
      let wind = sprite(187, 132 + CGFloat(j) * 13, 323, 42, in: parent) { p in
        let line = CGMutablePath()
        line.move(to: pt(21, 15))
        line.addCurve(to: pt(150, 18), control1: pt(83, 45), control2: pt(105, 7))
        line.addCurve(to: pt(297, 12), control1: pt(196, 35), control2: pt(276, 37))
        line.addCurve(to: pt(279, 7), control1: pt(316, -1), control2: pt(273, -2))
        p.stroke(line, dark ? 0xA1EFE0 : 0x239FAD, 0.58 - 0.09 * CGFloat(j), 1.6)
      }
      hover(wind, x: 11, y: 2, duration: 5.3 + Double(j), phase: Double(j) * 0.2)
    }
    for (i, xy) in [pt(118, 147), pt(290, 134), pt(189, 46), pt(66, 124), pt(167, 171)].enumerated()
    {
      let leaf = sprite(xy.x, xy.y, 65, 43, in: parent) { p in
        let outline = CGMutablePath()
        outline.move(to: pt(5, 35))
        outline.addCurve(to: pt(59, 5), control1: pt(6, 1), control2: pt(38, 14))
        outline.addCurve(to: pt(5, 35), control1: pt(52, 30), control2: pt(39, 48))
        p.linear(
          outline, pt(25, 6), pt(39, 39),
          [p.ink(0xE9FCA0), p.ink(0x7FD976), p.ink(0x16A17A), p.ink(0x076960)])
        let rib = CGMutablePath()
        rib.move(to: pt(2, 38))
        rib.addQuadCurve(to: pt(49, 14), control: pt(15, 26))
        p.stroke(rib, 0xECFFD6, 0.81, 1.2)
      }
      let s: CGFloat = [0.92, 0.68, 0.51, 0.42, 0.35][i]
      let angle: CGFloat = [0.08, 1.26, 0.78, 1.07, -0.35][i]
      leaf.setAffineTransform(CGAffineTransform(rotationAngle: angle).scaledBy(x: s, y: s))
      let phase = Double(scatter(i + 7))
      cycle(
        leaf, "transform.rotation.z", [angle - 0.23, angle + 0.27, angle - 0.23], 6 + Double(i),
        phase)
      hover(leaf, x: 9, y: 5, duration: 4.9 + Double(i) * 0.8, phase: phase)
    }
  }
}

extension ArtPen {
  fileprivate func ice(x: CGFloat, y: CGFloat, r: CGFloat, blue: UInt) {
    c.saveGState()
    c.translateBy(x: x, y: y)
    c.scaleBy(x: r / 64, y: r / 64)
    for _ in 0..<6 {
      let stem = CGMutablePath()
      stem.move(to: .zero)
      stem.addLine(to: pt(0, -61))
      for sign: CGFloat in [-1, 1] {
        for (offset, width) in [(CGFloat(19), CGFloat(16)), (39, 16), (50, 8)] {
          stem.move(to: pt(0, -offset))
          stem.addLine(to: pt(sign * width, -offset - width * 0.77))
        }
      }
      stroke(stem, blue, 0.93, 7.2)
      stroke(stem, 0xE6FCFF, 1, 4.6)
      stroke(stem, 0xFFFFFF, 0.97, 1.6)
      c.rotate(by: CGFloat.pi / 3)
    }
    fill(artOval(0, 0, 9, 9), 0xC1F6FF)
    spot(0, 0, 5, 0xFFFFFF)
    c.restoreGState()
  }
}

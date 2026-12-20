import AirCore
import AppKit
import SwiftUI

// NSColor resolves the same palette in SwiftUI, AppKit and the plot renderer.
// The application uses the system appearance unless a preference overrides it.
extension NSColor {
  convenience init(rgb: UInt) {
    self.init(
      srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }
  static func paired(_ light: UInt, _ dark: UInt) -> NSColor {
    NSColor(name: nil) { appearance in
      NSColor(rgb: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
    }
  }
  static let airInk = paired(0x18232F, 0xEDF1F6)
  static let airQuiet = paired(0x5F6B7B, 0xACB8C9)
  static let airPanel = paired(0xFFFFFF, 0x21252D)
  static let airCanvas = paired(0xF6F8FB, 0x16191F)
  static let airRail = paired(0xEBEFF4, 0x1C1F26)
  static let airLine = paired(0xDDE4EB, 0x383F4B)
  static let airAccent = paired(0x007269, 0x58D9BE)
  static let airWarning = paired(0x9B4B13, 0xFFC086)
}

extension Color {
  static let ink = Color(nsColor: .airInk)
  static let quiet = Color(nsColor: .airQuiet)
  static let lake = Color(nsColor: .airAccent)
  static let airSurface = Color(nsColor: .airPanel)
  static let airBase = Color(nsColor: .airCanvas)
  static let airSidebar = Color(nsColor: .airRail)
  static let airDivider = Color(nsColor: .airLine)
  static let airWarning = Color(nsColor: .airWarning)
}

extension Metric {
  var presentation: (name: String, icon: String, tint: Color, info: String) {
    switch self {
    case .co2:
      return (
        "二氧化碳", "wind", Color(nsColor: accent),
        "CO₂ 以 ppm 表示。预热时等待读数。这版固件把发布值限制在 400 至 3000 ppm，达到上限时，模块原值可能更高。"
      )
    case .temperature:
      return (
        "温度", "thermometer.medium", Color(nsColor: accent),
        "传感器所在位置的室温，已经过设备的温度补偿。靠近暖气、窗户或出风口会影响读数。"
      )
    case .humidity:
      return (
        "相对湿度", "drop.fill", Color(nsColor: accent), "相对湿度随空气温度和水汽含量变化。降温时，即使水汽没有增加，相对湿度也可能升高。"
      )
    case .pm25:
      return (
        "PM2.5", "aqi.medium", Color(nsColor: accent),
        "细颗粒物浓度。这版固件只对 PM2.5 进行曲线补偿，所以显示值有时会高于同一帧的 PM10。"
      )
    case .pm10:
      return (
        "PM10", "circle.hexagongrid.fill", Color(nsColor: accent),
        "可吸入颗粒物浓度。固件直接发布 PM10 原值。颗粒物的测量间隔通常长于应用的读取间隔。"
      )
    case .tvoc:
      return (
        "TVOC", "leaf.fill", Color(nsColor: accent), "总挥发性有机物读数。零是设备可报告的有效数值。TVOC 不能替代单独的甲醛测量。"
      )
    case .formaldehyde:
      return ("甲醛", "atom", Color(nsColor: accent), "甲醛来自大金 G2 的选配模块。失去有效测量后保留历史，不把缺测当作零。")
    }
  }
  var accent: NSColor {
    switch self {
    case .co2: return .airAccent
    case .temperature: return .paired(0xC05F23, 0xFFAD6D)
    case .humidity: return .paired(0x246ECC, 0x7DBBFF)
    case .pm25: return .paired(0x8652BD, 0xC4A0FF)
    case .pm10: return .paired(0x5263B8, 0x9FABFF)
    case .tvoc: return .paired(0x41813C, 0x99D884)
    case .formaldehyde: return .paired(0xAE4671, 0xFF98BE)
    }
  }
  func display(_ value: Double) -> String {
    String(format: precision, locale: Locale(identifier: "en_US_POSIX"), value)
  }
}

struct AirButtonStyle: ButtonStyle {
  var radius: CGFloat = 9
  @Environment(\.airReduceMotion) private var reduce
  func makeBody(configuration: Configuration) -> some View {
    Pressable(configuration: configuration, radius: radius, reduce: reduce)
  }
  private struct Pressable: View {
    let configuration: ButtonStyle.Configuration
    let radius: CGFloat
    let reduce: Bool
    @LocalState private var over = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
      configuration.label
        .contentShape(Rectangle())
        .background(
          Color.ink.opacity(!enabled ? 0 : configuration.isPressed ? 0.115 : over ? 0.065 : 0),
          in: RoundedRectangle(cornerRadius: radius, style: .continuous)
        )
        .scaleEffect(!reduce && configuration.isPressed ? 0.97 : 1)
        .opacity(enabled ? 1 : 0.36)
        .animation(reduce ? nil : .easeOut(duration: 0.13), value: over)
        .animation(reduce ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
        .onHover { over = $0 }
    }
  }
}

typealias LocalState<Value> = SwiftUI.State<Value>

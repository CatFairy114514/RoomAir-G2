/// OpenIoT G2 1.0.0 (8778fd), device web UI's AIR table. These are the
/// reference bands for a single reading, independent of the LED settings.
public struct ReadingScale: Equatable, Sendable {
  public enum Tone: Sendable {
    case ok, warning, high
  }

  public struct Band: Equatable, Sendable {
    public let lower: Double?  // exclusive
    public let upper: Double?  // inclusive
    public let label: String
    public let tone: Tone
  }

  public struct Rating: Equatable, Sendable {
    public let value: Double
    public let band: Band
  }

  public let bands: [Band]
  /// Endpoint of the web gauge only. Do not clip values before grading them.
  public let gaugeMaximum: Double

  fileprivate init(_ maximum: Double, _ steps: [(Double, String, Tone)]) {
    gaugeMaximum = maximum
    var lower: Double?
    bands = steps.map { limit, name, tone in
      defer { lower = limit }
      return Band(lower: lower, upper: limit.isFinite ? limit : nil, label: name, tone: tone)
    }
  }

  public func rating(for value: Double) -> Rating? {
    guard value.isFinite,
      let band = bands.first(where: { value <= ($0.upper ?? .infinity) })
    else { return nil }
    return Rating(value: value, band: band)
  }
}

extension Metric {
  public var readingScale: ReadingScale {
    switch self {
    case .co2: return .co2
    case .temperature: return .temperature
    case .humidity: return .humidity
    case .pm25: return .pm25
    case .pm10: return .pm10
    case .tvoc: return .tvoc
    case .formaldehyde: return .formaldehyde
    }
  }
}

extension ReadingScale {
  fileprivate static let co2 = ReadingScale(
    2500,
    [
      (1000, "舒适", .ok), (1500, "偏高", .warning), (.infinity, "建议通风", .high),
    ])
  fileprivate static let temperature = ReadingScale(
    40,
    [
      (18, "偏冷", .warning), (26, "舒适", .ok), (.infinity, "偏热", .warning),
    ])
  fileprivate static let humidity = ReadingScale(
    100,
    [
      (40, "偏干", .warning), (60, "舒适", .ok), (.infinity, "偏湿", .warning),
    ])
  fileprivate static let pm25 = particulates(35, 60, 115, 150, 250)
  fileprivate static let pm10 = particulates(50, 120, 250, 350, 420)
  fileprivate static let tvoc = ReadingScale(
    1000,
    [
      (300, "参考范围内", .ok), (.infinity, "建议通风", .warning),
    ])
  fileprivate static let formaldehyde = ReadingScale(
    0.2,
    [
      (0.08, "达标", .ok), (0.10, "略高", .warning), (.infinity, "超标", .high),
    ])

  private static func particulates(
    _ excellent: Double, _ good: Double, _ light: Double, _ moderate: Double, _ heavy: Double
  ) -> ReadingScale {
    ReadingScale(
      heavy,
      [
        (excellent, "优", .ok), (good, "良", .ok),
        (light, "轻度污染", .warning), (moderate, "中度污染", .warning),
        (heavy, "重度污染", .high), (.infinity, "严重污染", .high),
      ])
  }
}

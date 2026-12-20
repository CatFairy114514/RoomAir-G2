import AirCore
import Foundation

/// A visual mapping only. The grade and number continue to use the sensor's
/// unmodified value. Animated properties are always bounded, even above range.
struct ArtworkReading: Equatable {
  enum Climate { case frost, breeze, sun }
  private(set) var climate: Climate = .breeze
  let value: Double
  let intensity: CGFloat
  private(set) var cold: CGFloat = 0
  private(set) var hot: CGFloat = 0
  var mild: CGFloat { 1 - cold - hot }

  init?(_ metric: Metric, _ value: Double?, previous: Climate? = nil) {
    guard let value, value.isFinite else { return nil }
    self.value = value
    switch metric {
    case .temperature:
      // The thermometer uses the same 0–40 °C linear scale as the G2.
      intensity = unit(value / metric.readingScale.gaugeMaximum)
      // Only the scenery has a small release margin. Both the liquid
      // and the numerical grade follow every sample without hysteresis.
      let lower = metric.readingScale.bands[0].upper!
      let upper = metric.readingScale.bands[1].upper!
      if value <= lower || (previous == .frost && value < lower + 0.3) {
        climate = .frost
      } else if value > upper || (previous == .sun && value > upper - 0.3) {
        climate = .sun
      }
      cold = 1 - ease(value, from: 17, to: 20)
      hot = ease(value, from: 24, to: 27)
    case .humidity:
      intensity = unit(value / 100)
    case .co2:
      // Make the whole published range visible, including 2500–3000 ppm
      // where the web gauge already stops. A single foreground molecule stays.
      intensity = unit((value - 400) / 2600)
    case .pm25, .pm10, .tvoc, .formaldehyde:
      // More resolution at ordinary room levels, with room above the last
      // boundary so even severe readings remain distinct.
      let ceiling = metric.readingScale.gaugeMaximum * 1.2
      intensity = sqrt(unit(value / ceiling))
    }
  }

  /// Each item keeps its identity. Only the frontier between present and
  /// absent particles fades as a new reading arrives.
  func visibility(_ index: Int, of count: Int) -> CGFloat {
    min(1, max(0, intensity * CGFloat(count) - CGFloat(index)))
  }

  func haze(start: Double, end: Double) -> CGFloat {
    ease(value, from: start, to: end)
  }
}

private func unit(_ raw: Double) -> CGFloat { CGFloat(min(1, max(0, raw))) }

private func ease(_ value: Double, from start: Double, to end: Double) -> CGFloat {
  let u = unit((value - start) / (end - start))
  return u * u * (3 - 2 * u)
}

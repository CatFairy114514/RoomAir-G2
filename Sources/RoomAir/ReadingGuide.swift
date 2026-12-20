import AirCore
import SwiftUI

extension ReadingScale.Tone {
  var ink: Color {
    switch self {
    case .ok: return Color(nsColor: .paired(0x006659, 0x69E0C1))
    case .warning: return .airWarning
    case .high: return Color(nsColor: .paired(0xB02242, 0xFF91A4))
    }
  }

  var track: Color {
    switch self {
    case .ok: return Color(nsColor: .paired(0x169D83, 0x53CFAB))
    case .warning: return Color(nsColor: .paired(0xDA852D, 0xF6AF58))
    case .high: return Color(nsColor: .paired(0xD6445D, 0xF36D86))
    }
  }
}

extension Metric {
  func threshold(_ limit: Double) -> String {
    String(
      format: self == .formaldehyde ? "%.2f" : "%.0f",
      locale: Locale(identifier: "en_US_POSIX"), limit)
  }

  func interval(_ band: ReadingScale.Band, for value: Double? = nil) -> String {
    switch (band.lower, band.upper) {
    case (nil, let high?): return "≤ \(threshold(high))"
    case (let low?, nil): return "> \(threshold(low))"
    case (let low?, let high?):
      if self == .co2 || self == .pm25 || self == .pm10,
        let value, value.rounded() == value
      {
        return "\(threshold(low + 1))–\(threshold(high))"
      }
      return "> \(threshold(low)) 且 ≤ \(threshold(high))"
    case (nil, nil): return "全部"
    }
  }
}

struct LevelBadge: View {
  let band: ReadingScale.Band
  let narrow: Bool

  var body: some View {
    Text(band.label)
      .font(.system(size: narrow ? 10.5 : 11.5, weight: .semibold))
      .foregroundStyle(band.tone.ink)
      .lineLimit(1).fixedSize()
      .padding(.horizontal, narrow ? 5 : 7).padding(.vertical, 2)
      .background(band.tone.track.opacity(0.12), in: Capsule())
  }
}

/// The scale is linear, like the device's web page. The small pointer is
/// constrained to the track even when the reading exceeds the scale.
private struct ReferenceTrack: View {
  let metric: Metric
  let rating: ReadingScale.Rating
  let narrow: Bool
  @Environment(\.airReduceMotion) private var reduce

  var body: some View {
    let scale = metric.readingScale
    GeometryReader { proxy in
      let width = proxy.size.width
      let maximum = scale.gaugeMaximum
      let position: (Double) -> CGFloat = { min(1, max(0, $0 / maximum)) * width }
      ZStack(alignment: .topLeading) {
        ForEach(scale.bands.indices, id: \.self) { index in
          let band = scale.bands[index]
          let start = position(band.lower ?? 0)
          let end = position(band.upper ?? maximum)
          if end > start {
            Capsule()
              .fill(band.tone.track.opacity(band == rating.band ? 1 : 0.48))
              .frame(width: max(1, end - start - 2.5), height: 6)
              .position(x: (end + start) / 2, y: 8)
          }
          if let bound = band.upper {
            Text(metric.threshold(bound))
              .font(.system(size: narrow ? 10 : 11.5, weight: .medium, design: .rounded))
              .monospacedDigit().foregroundStyle(Color.quiet).fixedSize()
              .position(x: end == width ? width - 8 : end, y: 25)
          }
        }
        Circle().fill(rating.band.tone.ink)
          .overlay(Circle().strokeBorder(Color.airSurface, lineWidth: 2.5))
          .shadow(color: Color.black.opacity(0.22), radius: 1.8, y: 1)
          .frame(width: 14, height: 14)
          .position(x: position(rating.value), y: 8)
          .animation(reduce ? nil : .smooth(duration: 0.3), value: rating.value)
      }
    }.frame(height: 33).accessibilityHidden(true)
  }
}

/// The grade stays next to the number. The same disclosure works for
/// users who click the numerical range or the scale.
struct ReadingGuide: View {
  let metric: Metric
  let tile: TileState
  let compact: Bool
  let low: Bool
  @Binding var infoOpen: Bool
  @Environment(\.airReduceMotion) private var reduce
  @LocalState private var hovering = false

  var body: some View {
    let band = tile.rating?.band
    let text = tile.rating.map { "\(metric.interval($0.band, for: $0.value)) \(metric.unit)" }
    let tone = band?.tone.ink ?? Color.quiet
    Button {
      infoOpen.toggle()
    } label: {
      VStack(alignment: .leading, spacing: low ? 5 : 9) {
        HStack(spacing: compact ? 10 : 14) {
          HStack(alignment: .firstTextBaseline, spacing: compact ? 5 : 8) {
            ReadingNumber(tile.number ?? "—", distance: 6)
              .font(
                .system(size: low ? 45 : compact ? 50 : 65, weight: .semibold, design: .rounded)
              )
              .foregroundStyle(tile.stale ? Color.quiet : Color.ink)
            Text(metric.unit).font(
              .system(size: compact || low ? 16 : 20, weight: .medium, design: .rounded)
            )
            .foregroundStyle(Color.quiet).fixedSize()
          }.lineLimit(1).minimumScaleFactor(0.62)
          Spacer(minLength: 0)
          VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
              Text(band?.label ?? "暂无评价")
                .font(.system(size: compact ? 15 : 18, weight: .semibold))
              Image(systemName: "chevron.down")
                .font(.system(size: compact ? 9 : 10.5, weight: .bold))
                .offset(y: hovering && !reduce ? 1.5 : 0)
            }.foregroundStyle(tone)
            Text(text ?? "查看分档")
              .font(.system(size: compact ? 12 : 13.5, weight: .medium, design: .rounded))
              .monospacedDigit().foregroundStyle(Color.quiet)
          }.lineLimit(1).fixedSize()
            .background {
              RoundedRectangle(cornerRadius: 9)
                .fill(tone.opacity(hovering || infoOpen ? 0.09 : 0))
                .padding(.vertical, -4).padding(.horizontal, -7)
            }
            .animation(reduce ? nil : .easeOut(duration: 0.16), value: hovering)
        }
        if let rating = tile.rating {
          ReferenceTrack(metric: metric, rating: rating, narrow: compact)
            .padding(.horizontal, 4)
        }
      }.contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
    .accessibilityLabel("\(metric.presentation.name)读数与分档")
    .accessibilityValue(
      [
        tile.number.map { "\($0) \(metric.unit)" },
        band.map { "\($0.label)，\(metric.interval($0)) \(metric.unit)" } ?? "暂无评价",
      ].compactMap { $0 }.joined(separator: "，")
    )
    .help("查看\(metric.presentation.name)的全部分档与测量说明")
  }
}

struct ReadingDetails: View {
  @ObservedObject var model: DashboardModel
  let metric: Metric

  var body: some View {
    let style = metric.presentation
    let bands = metric.readingScale.bands
    TimelineView(.periodic(from: .now, by: 1)) { clock in
      let tile = model.tile(for: metric, at: clock.date)
      VStack(alignment: .leading, spacing: 11) {
        HStack {
          Label(style.name, systemImage: style.icon)
            .font(.system(size: 15, weight: .semibold)).foregroundStyle(style.tint)
          Spacer()
          Text(tile.rating == nil ? "暂无评价" : "当前 \(tile.number ?? "—") \(metric.unit)")
            .font(.system(size: 13, weight: .medium)).monospacedDigit()
        }
        VStack(spacing: 3) {
          HStack {
            Text("设备网页分档")
            Spacer()
            Text("读数区间（\(metric.unit)）")
          }.font(.system(size: 12, weight: .medium)).foregroundStyle(Color.quiet)
            .padding(.horizontal, 9).padding(.bottom, 4)
          ForEach(bands.indices, id: \.self) { index in
            let band = bands[index]
            let active = tile.rating?.band == band
            HStack(spacing: 7) {
              Circle().fill(band.tone.track).frame(width: 7, height: 7)
              Text(band.label).foregroundStyle(active ? band.tone.ink : Color.ink)
              if active {
                Image(systemName: "checkmark").foregroundStyle(band.tone.ink)
                  .font(.system(size: 11, weight: .bold)).accessibilityLabel("当前分档")
              }
              Spacer()
              Text(metric.interval(band)).monospacedDigit()
            }
            .font(.system(size: 13, weight: active ? .semibold : .regular))
            .padding(.horizontal, 9).frame(height: 28)
            .background(
              band.tone.track.opacity(active ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 7)
            )
            .accessibilityElement(children: .combine)
          }
        }
        Divider()
        Text(style.info)
        if metric == .pm25 || metric == .pm10 {
          Text("仅供判断这一刻的颗粒物浓度，不能当作空气质量指数（AQI）。")
            .foregroundStyle(Color.quiet)
        }
        Text("按四舍五入前的读数分档。测量时间由本机接收时间减去设备报告的采样年龄估算。")
          .foregroundStyle(Color.quiet)
      }
      .font(.system(size: 12.5)).foregroundStyle(Color.ink).lineSpacing(3)
      .fixedSize(horizontal: false, vertical: true)
      .padding(18).frame(width: 324, alignment: .leading)
    }
  }
}

import AirCore
import Foundation
import SwiftUI

enum AirPeriod: Int, CaseIterable, Identifiable {
  case half = 1800
  case hour = 3600
  case six = 21600
  case day = 86400
  case week = 604800
  case month = 2_592_000
  var id: Int { rawValue }
  var seconds: Double { Double(rawValue) }
  var title: String {
    switch self {
    case .half: return "30 分"
    case .hour: return "1 小时"
    case .six: return "6 小时"
    case .day: return "24 小时"
    case .week: return "7 天"
    case .month: return "30 天"
    }
  }
}

struct AirRange: Hashable, Sendable {
  let seconds: TimeInterval
  let fixedEnd: Date?
  static let current = AirRange(seconds: 3600, fixedEnd: nil)
  static let maximum: TimeInterval = 2_592_000
  var period: AirPeriod? { AirPeriod.allCases.first { $0.seconds == seconds } }
  var followsNow: Bool { fixedEnd == nil }

  func previous(at end: Date) -> Self {
    Self(seconds: seconds, fixedEnd: (fixedEnd ?? end).addingTimeInterval(-seconds))
  }

  func next(at now: Date) -> Self {
    guard let end = fixedEnd else { return self }
    let advanced = end.addingTimeInterval(seconds)
    return Self(seconds: seconds, fixedEnd: advanced >= now.addingTimeInterval(-5) ? nil : advanced)
  }

  static func custom(from: Date, to: Date, now: Date = Date()) -> Self? {
    let end = min(now, to)
    let duration = end.timeIntervalSince(from)
    guard duration >= 60 && duration <= maximum else { return nil }
    return Self(seconds: duration, fixedEnd: end)
  }
}

struct PlotSeries: Sendable {
  let id = UUID()
  let metric: Metric
  let start: Date
  let end: Date
  let samples: HistoryWindow
  let scale: ClosedRange<Double>
  let ticks: [Double]
  let decimals: Int
  var points: [HistoryPoint] { samples.points }
  var duration: Double { end.timeIntervalSince(start) }

  init(metric: Metric, start: Date, end: Date, samples: HistoryWindow) {
    self.metric = metric
    self.start = start
    self.end = end
    self.samples = samples
    let low = samples.min
    let high = samples.max
    let decimals =
      metric == .formaldehyde ? 3 : ([Metric.temperature, .humidity].contains(metric) ? 1 : 0)
    self.decimals = decimals
    let minStep = pow(10.0, -Double(decimals))
    let raw = max(minStep, (high - low) / 3.8)
    let base = pow(10.0, floor(log10(raw)))
    let step = max(
      minStep,
      ([1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0].first {
        $0 * base >= raw && abs(($0 * base / minStep).rounded() - $0 * base / minStep) < 0.00001
      } ?? 10) * base)
    let range = max(4, ceil(high / step) - floor(low / step))
    var bottom = floor(((low + high) / step - range) / 2 + 0.5)
    if low < bottom * step { bottom -= 1 }
    if high > (bottom + range) * step { bottom += 1 }
    if metric != .temperature && low >= 0 { bottom = max(0, bottom) }
    let marks = (0...Int(range)).map { (bottom + Double($0)) * step }
    ticks = marks
    scale = ((marks.first ?? low) - step * 0.18)...((marks.last ?? high) + step * 0.18)
  }

  /// Return the closest *actual* sample. Do not snap to a point on the
  /// opposite side of an outage, or to yesterday's reading in an empty region.
  func nearest(_ date: Date, tolerance: TimeInterval? = nil) -> Int? {
    let values = samples.points
    guard !values.isEmpty else { return nil }
    var lo = 0
    var hi = values.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if values[mid].date < date { lo = mid + 1 } else { hi = mid }
    }
    let index: Int
    if lo == values.count {
      index = lo - 1
    } else if lo == 0 {
      index = 0
    } else if date.timeIntervalSince(values[lo - 1].date) <= values[lo].date.timeIntervalSince(date)
    {
      index = lo - 1
    } else {
      index = lo
    }
    if let tolerance, abs(values[index].date.timeIntervalSince(date)) > tolerance,
      lo == 0 || lo == values.count || values[lo - 1].segment != values[lo].segment
    {
      return nil
    }
    return index
  }
}

struct HistoryIdentity: Hashable {
  let device: String
  let metric: Metric
  let window: AirRange
}

struct HomeUpdate: Equatable {
  let device: String?
  let metrics: [Metric]
  let recorded: Date?
  var revision = 0
}

struct RangeUpdate: Equatable {
  let key: HistoryIdentity?
  let revision: Int
}

@MainActor final class AirTimeline: ObservableObject {
  @Published var selected: Metric = .co2
  @Published var range = AirRange.current
  @Published private var recent: [Metric: PlotSeries] = [:]
  @Published private var saved: [HistoryIdentity: PlotSeries] = [:]
  @Published private var failed: HistoryIdentity?
  @Published private var recentFailed = false
  private var order: [HistoryIdentity] = []
  private var revisions: [HistoryIdentity: Int] = [:]
  private var source: String?
  private let hourReader = HistoryReader()
  private let rangeReader = HistoryReader()

  init(period: AirPeriod = .hour) {
    range = AirRange(seconds: period.seconds, fixedEnd: nil)
  }
  static func device(for model: DashboardModel) -> String? { model.deviceID }
  func key(_ device: String?) -> HistoryIdentity? {
    guard let device else { return nil }
    return HistoryIdentity(device: device, metric: selected, window: range)
  }
  func series(for key: HistoryIdentity?) -> PlotSeries? {
    guard let key else { return nil }
    if key.window == .current { return hour(for: key.metric, device: key.device) }
    return saved[key]
  }
  func hasError(for key: HistoryIdentity?) -> Bool {
    guard let key else { return false }
    return key.window == .current ? recentFailed : failed == key
  }
  func hour(for metric: Metric, device: String?) -> PlotSeries? {
    guard device != nil, device == source else { return nil }
    return recent[metric]
  }
  func resetDevice() {
    recent.removeAll()
    source = nil
    order.removeAll()
    revisions.removeAll()
    saved.removeAll()
    recentFailed = false
    failed = nil
    range = .current
    selected = .co2
  }

  func reloadHour(_ update: HomeUpdate) async {
    guard let device = update.device else { return }
    repeat {
      let end = Date()
      let start = end.addingTimeInterval(-3600)
      var batch: [Metric: PlotSeries] = [:]
      do {
        for metric in update.metrics {
          let samples = try await hourReader.window(
            deviceID: device, metric: metric, from: start, to: end)
          try Task.checkCancellation()
          batch[metric] = PlotSeries(metric: metric, start: start, end: end, samples: samples)
        }
        source = device
        recent = batch
        if recentFailed { recentFailed = false }
      } catch {
        if !Task.isCancelled { recentFailed = true }
      }
      // Without a LAN poll, "last hour" must still follow the clock. This
      // only rereads the local store while a dashboard is visible.
      guard update.recorded == nil else { return }
      do { try await Task.sleep(for: .seconds(60)) } catch { return }
    } while !Task.isCancelled
  }

  func load(_ key: HistoryIdentity?, revision: Int = 0) async {
    guard let key, key.window != .current else { return }
    if failed != nil { failed = nil }
    if !key.window.followsNow, saved[key] != nil, revisions[key] == revision { return }
    do {
      repeat {
        try Task.checkCancellation()
        let end = key.window.fixedEnd ?? Date()
        let start = end.addingTimeInterval(-key.window.seconds)
        let s = try await rangeReader.window(
          deviceID: key.device, metric: key.metric, from: start, to: end)
        try Task.checkCancellation()
        let data = PlotSeries(metric: key.metric, start: start, end: end, samples: s)
        guard key.metric == selected, key.window == range else { return }
        order.removeAll { $0 == key }
        order.append(key)
        if order.count > 15 {
          let expired = order.removeFirst()
          saved.removeValue(forKey: expired)
          revisions.removeValue(forKey: expired)
        }
        revisions[key] = revision
        saved[key] = data
        guard key.window.followsNow else { return }
        try await Task.sleep(for: .seconds(key.window.seconds > 86_400 ? 30 : 5))
      } while !Task.isCancelled
    } catch {
      if !Task.isCancelled { failed = key }
    }
  }
}

import AirCore
import Foundation

/// The exact statistics and cursor always come from the settled AirTimeline
/// query. This small read-only cache supplies only the moving preview.
@MainActor final class PlotNeighbors {
  private let reader = HistoryReader()
  private var loads: [Int: Task<Void, Never>] = [:]
  private var anchor: PlotSeries?
  private var device = ""
  private var center: Int?
  private(set) var pages: [Int: HistoryWindow] = [:]
  var onReady: (() -> Void)?

  deinit { for task in loads.values { task.cancel() } }

  func reset() {
    for task in loads.values { task.cancel() }
    loads.removeAll()
    center = nil
    pages.removeAll()
    anchor = nil
  }

  func set(_ series: PlotSeries, device: String) {
    reset()
    self.device = device
    anchor = series
    pages[0] = series.samples
    follow(end: series.end)
  }

  @discardableResult
  func follow(end: Date) -> Bool {
    guard let anchor, anchor.duration > 0 else { return false }
    let page = Int((end.timeIntervalSince(anchor.end) / anchor.duration).rounded())
    guard center != page else { return false }
    center = page
    // One full page in either direction, regardless of total database size.
    let wanted = (page - 1)...(page + 1)
    for i in loads.keys.filter({ !wanted.contains($0) }) {
      loads.removeValue(forKey: i)?.cancel()
    }
    pages = pages.filter { wanted.contains($0.key) }
    let restoredAnchor = wanted.contains(0) && pages[0] == nil
    if restoredAnchor { pages[0] = anchor.samples }
    for i in [page, page - 1, page + 1] where pages[i] == nil && loads[i] == nil {
      let start = anchor.start.addingTimeInterval(Double(i) * anchor.duration)
      let end = start.addingTimeInterval(anchor.duration)
      let now = Date()
      if start >= now || (i == 1 && now.timeIntervalSince(anchor.end) < 1) {
        pages[i] = .empty
        continue
      }
      loads[i] = Task(priority: .utility) { [weak self, reader, device] in
        guard !Task.isCancelled else { return }
        let result =
          (try? await reader.window(
            deviceID: device, metric: anchor.metric,
            from: start, to: min(now, end))) ?? .empty
        guard !Task.isCancelled, let self, self.anchor?.id == anchor.id else { return }
        self.loads[i] = nil
        self.pages[i] = result
        self.onReady?()
      }
    }
    return restoredAnchor
  }
}

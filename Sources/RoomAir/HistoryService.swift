import AirCore
import AirPrivacy
import Foundation

struct ArchiveStatus: Equatable {
  var sync: SyncState?
  var syncing = false
  var localOnly = false
  var issue: String?
  var maintenanceFailed = false
  var revision = 0
  var downloaded: Int?
  var coverage: CloudCoverage?
  var retryAt: Date?

  var followUpInterrupted: Bool {
    guard !syncing, let attempt = sync?.followUp else { return false }
    return attempt.finished == nil
  }

  var needsAttention: Bool { issue != nil || followUpInterrupted }

  static func time(_ date: Date) -> String {
    let format = Date.FormatStyle().locale(Locale(identifier: "zh_CN"))
      .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
    return Calendar.current.isDateInToday(date)
      ? date.formatted(format) : date.formatted(format.month(.defaultDigits).day())
  }

  var summary: String {
    if syncing { return "同步中…" }
    if localOnly { return "仅本机记录" }
    if issue != nil { return "同步待重试" }
    if let date = sync?.followUpAt { return Self.time(date) + " 补读一次" }
    if followUpInterrupted { return "补读未完成" }
    if let date = sync?.followUp?.finished {
      return sync?.tailPending == true ? "补读后仍有延迟" : "已补读 " + Self.time(date)
    }
    if let completed = sync?.completed { return "已同步 " + Self.time(completed) }
    return "等待同步"
  }

  var coverageNote: String? {
    guard !syncing, issue == nil, let coverage, coverage.missing > 0 else { return nil }
    var detail = "云端缺报 \(coverage.missing) 分钟"
    if coverage.full > 0 { detail += "，本机补齐 \(coverage.full) 分钟" }
    if coverage.partial > 0 { detail += "，部分补齐 \(coverage.partial) 分钟" }
    if coverage.empty > 0 { detail += "，仍空缺 \(coverage.empty) 分钟" }
    return detail + "。"
  }

  var detail: String {
    if localOnly { return "局域网采集可独立使用。配置自己的云端后，点击检查配置。" }
    if let issue {
      return issue + (retryAt.map { "，" + Self.time($0) + " 重试" } ?? "")
    }
    if syncing { return "正在下载分钟记录，直连采集照常进行" }
    guard let sync, let completed = sync.completed else { return "每天自动下载，启动或唤醒时检查遗漏" }
    let finish = sync.followUp?.finished
    var result = finish.map { "上次补读 " + Self.time($0) } ?? ("上次同步 " + Self.time(completed))
    if let downloaded { result += "  ·  新增 \(downloaded) 条" }
    if let last = sync.latestSample {
      result += "\n云端记录至 " + Self.time(last)
      let lag = Int((finish ?? completed).timeIntervalSince(last) / 60)
      if lag >= 5 { result += "  ·  当时落后 \(lag) 分钟" }
    } else {
      result += "\n云端暂无记录"
    }
    if let next = sync.followUpAt {
      result += "\n等待设备上报，" + Self.time(next) + " 补读一次"
    } else if followUpInterrupted {
      result += "\n补读未完成，可手动同步或等下次同步"
    } else if sync.tailPending {
      result += "\n仍有延迟，后续记录留到下次同步"
    }
    return result
  }
}

/// Independent of windows, LAN availability and chart reads. A slow network
/// operation never blocks the next LAN poll or the local retention pass.
@MainActor final class HistoryService {
  private let store: HistoryStore
  private let feed: any HistoryFeed
  private let now: () -> Date
  private let publish: (ArchiveStatus) -> Void
  private var device: String?
  private var generation = 0
  private var failures = 0
  private var retryManual = false
  private var maintenance: Task<Void, Never>?
  private var download: Task<Void, Never>?
  private(set) var status = ArchiveStatus() {
    didSet { if oldValue != status { publish(status) } }
  }

  init(
    store: HistoryStore, feed: any HistoryFeed = CloudClient(),
    now: @escaping () -> Date = Date.init, publish: @escaping (ArchiveStatus) -> Void
  ) {
    self.store = store
    self.feed = feed
    self.now = now
    self.publish = publish
  }

  func start(device: String?) {
    stop()
    status.localOnly = false
    if device != self.device {
      self.device = device
      retryManual = false
      status = ArchiveStatus(revision: status.revision + 1)
    }
    failures = status.issue == nil ? 0 : 1
    status.retryAt = nil
    let token = generation
    maintenance = Task(priority: .utility) { @MainActor [weak self, store, now] in
      var lastRefresh = Date.distantPast
      while !Task.isCancelled {
        let date = now()
        do {
          let removed = try await store.compact(at: date)
          guard let self, self.generation == token, !Task.isCancelled else { return }
          let recovered = self.status.maintenanceFailed
          self.status.maintenanceFailed = false
          // Group chart invalidations while the 24 h cutoff advances.
          if recovered || lastRefresh == .distantPast
            || (removed > 0 && abs(date.timeIntervalSince(lastRefresh)) >= 60)
          {
            self.status.revision += 1
            lastRefresh = date
          }
        } catch {
          guard self?.generation == token, !Task.isCancelled else { return }
          self?.status.maintenanceFailed = true
        }
        self?.requestSync()
        do { try await Task.sleep(for: .seconds(5)) } catch { return }
      }
    }
  }

  func stop() {
    generation += 1
    maintenance?.cancel()
    maintenance = nil
    download?.cancel()
    download = nil
    status.syncing = false
  }

  deinit {
    maintenance?.cancel()
    download?.cancel()
  }

  func requestSync(manual: Bool = false) {
    guard let device, maintenance != nil, download == nil else { return }
    let date = now()
    if !manual {
      guard !status.localOnly else { return }
      if let retry = status.retryAt {
        guard date >= retry else { return }
      } else if status.issue == nil, let sync = status.sync,
        !sync.isDue(at: date) && !sync.followUpDue(at: date)
      {
        return
      }
    }

    let token = generation
    status.issue = nil
    status.localOnly = false
    status.retryAt = nil
    status.syncing = true
    let force = manual || retryManual
    download = Task(priority: .utility) { @MainActor [weak self, store, feed, now] in
      var followUp: CloudFollowUp?
      defer {
        if let self, self.generation == token {
          self.download = nil
          self.status.syncing = false
        }
      }
      do {
        let source = try await feed.source(for: device)
        try Task.checkCancellation()
        var state = try await store.syncState(deviceID: device, source: source)
        guard let self, self.generation == token, !Task.isCancelled else { return }
        self.status.sync = state
        let decisionTime = now()
        var fetch = force || state.isDue(at: decisionTime)
        if !fetch && state.followUpDue(at: decisionTime) {
          guard
            let claimed = try await store.beginCloudFollowUp(
              deviceID: device, source: source, now: decisionTime),
            let attempt = claimed.followUp, self.generation == token, !Task.isCancelled
          else { return }
          followUp = attempt
          state = claimed
          self.status.sync = claimed
          self.status.downloaded = nil
          fetch = true
        }
        var count = 0
        while fetch && !Task.isCancelled {
          let data = try await feed.page(device: device, source: source, after: state.cursor)
          try Task.checkCancellation()
          let receipt = try await store.importCloud(
            data, deviceID: device, source: source, after: state.cursor, now: now(),
            followUp: followUp)
          guard self.generation == token, !Task.isCancelled else { return }
          state = receipt.state
          self.status.sync = state
          count += receipt.received
          // A supplemental download is capped at one HTTP request, even if
          // the Mac woke up so late that the page contains all 500 rows.
          if receipt.finished || followUp != nil {
            self.failures = 0
            self.retryManual = false
            self.status.downloaded = count
            if count > 0 { self.status.revision += 1 }
            fetch = false
          }
        }
        // Coverage is local information. Failure to calculate it must not
        // turn a committed download into a new network request.
        try Task.checkCancellation()
        let coverage = try? await store.cloudCoverage(deviceID: device)
        guard self.generation == token, !Task.isCancelled else { return }
        self.status.coverage = coverage
      } catch {
        guard let self, self.generation == token, !Task.isCancelled else { return }
        if case CloudAccessIssue.unconfigured = error {
          self.failures = 0
          self.retryManual = false
          self.status.localOnly = true
          self.status.sync = nil
          self.status.downloaded = nil
          self.status.coverage = nil
          return
        }
        // Its durable claim already consumed the one optional attempt. Do not
        // pass it into the ordinary network-error retry schedule.
        if followUp != nil {
          self.failures = 0
          self.retryManual = false
          return
        }
        self.retryManual = force
        self.failures += 1
        self.status.issue = Self.message(for: error)
        self.status.retryAt = now().addingTimeInterval(Self.retryDelay(attempt: self.failures))
        // Even when the last page failed, earlier pages may have committed.
        self.status.revision += 1
      }
    }
  }

  static func retryDelay(attempt: Int) -> TimeInterval {
    [60, 300, 900, 3600][min(3, max(attempt - 1, 0))]
  }

  private static func message(for error: Error) -> String {
    switch error {
    case CloudAccessIssue.unconfigured: return "本机尚未配置云端只读访问"
    case CloudAccessIssue.differentDevice, CloudHistoryError.sourceMismatch:
      return "设备与云端来源不匹配"
    case CloudAccessIssue.unsafeProfile: return "请核对只读配置和文件权限"
    case CloudAccessIssue.denied: return "云端拒绝了只读访问"
    case CloudAccessIssue.response, is CloudHistoryError: return "云端记录校验未通过"
    case CloudAccessIssue.unavailable, is URLError: return "暂时无法连接云端"
    default: return "未完成写入，请检查本机存储"
    }
  }
}

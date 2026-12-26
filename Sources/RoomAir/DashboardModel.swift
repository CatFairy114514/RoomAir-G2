import AirCore
import AirPrivacy
import Foundation
import SwiftUI

enum AirSheet: String, Identifiable {
  case setup, settings, health
  var id: String { rawValue }
}

struct TileState: Equatable {
  let number: String?
  let note: String
  let stale: Bool
  var rating: ReadingScale.Rating? = nil
}

// A frame's observation time never moves forward just because it is read again.
struct Observation {
  let snapshot: Snapshot
  let requestDate: Date
  let baseDate: Date

  init(_ snapshot: Snapshot, at date: Date, previous: Observation?) {
    self.snapshot = snapshot
    self.requestDate = date
    if let last = previous, last.snapshot.deviceID == snapshot.deviceID,
      last.snapshot.uptimeMS == snapshot.uptimeMS
    {
      baseDate = last.baseDate
    } else {
      baseDate = date
    }
  }

  func tile(_ metric: Metric, now: Date, offline: Bool) -> TileState {
    func missing(_ reason: String) -> TileState { .init(number: nil, note: reason, stale: true) }
    if metric == .co2 && snapshot.warmupSeconds > 0 {
      return missing(offline ? "没有可用读数" : "传感器预热中")
    }
    if metric == .co2 && snapshot.readings[metric]?.received != true {
      return missing("暂无有效读数")
    }
    guard let r = snapshot.readings[metric], r.received else {
      return missing(metric == .formaldehyde && snapshot.formaldehydePresent ? "模块无响应" : "等待测量")
    }
    guard r.valid, let value = r.value, value.isFinite else { return missing("暂无有效读数") }
    let number = metric.liveDisplay(value)
    if offline { return .init(number: number, note: "上次读数", stale: true) }
    guard let age = r.ageMS else { return .init(number: number, note: "采样时间未知", stale: false) }
    let elapsed = max(0, now.timeIntervalSince(baseDate)) * 1000
    let ms = Double(age) + elapsed
    if ms >= Double(r.maxAgeMS ?? 20000) { return missing("读数已过期") }
    let seconds = Int(ms / 1000)
    let note = seconds < 1 ? "刚刚测得" : seconds < 60 ? "\(seconds) 秒前测得" : "\(seconds / 60) 分钟前测得"
    // A long PM sampling interval is valid while new status frames arrive.
    // As on the G2 web page, a frozen status frame loses its grade after 20 s.
    let validLifetime =
      r.maxAgeMS.map {
        (metric == .pm25 || metric == .pm10) && (1...3_600_000).contains($0)
      } ?? true
    let rating = elapsed < 20_000 && validLifetime ? metric.readingScale.rating(for: value) : nil
    return .init(number: number, note: note, stale: false, rating: rating)
  }
}

extension Metric {
  /// A value of 60.014 %RH is above 60 despite rounding to "60.0". Show
  /// just enough detail to keep the displayed value consistent with its band.
  func liveDisplay(_ value: Double) -> String {
    let normal = display(value)
    guard let limit = readingScale.rating(for: value)?.band.lower,
      display(limit) == normal
    else { return normal }
    let extra =
      self == .formaldehyde ? "%.4f" : self == .temperature || self == .humidity ? "%.2f" : "%.1f"
    func precise(_ x: Double) -> String {
      String(format: extra, locale: Locale(identifier: "en_US_POSIX"), x)
    }
    let expanded = precise(value)
    return expanded == precise(limit) ? ">\(normal)" : expanded
  }

  var precision: String {
    switch self {
    case .temperature, .humidity: return "%.1f"
    case .formaldehyde: return "%.3f"
    default: return "%.0f"
    }
  }
}

@MainActor
final class DashboardModel: ObservableObject {
  @Published private(set) var observation: Observation?
  @Published private(set) var failure: String?
  @Published var sheet: AirSheet?
  @Published var address = ""
  lazy var preferences = AirPreferences(live: true)
  let history = HistoryStore()
  @Published private(set) var archive = ArchiveStatus()
  lazy var historyService = HistoryService(store: history) { [weak self] state in
    self?.archive = state
  }
  @Published private(set) var health = CloudHealth()
  lazy var alerts = CloudAlerts(defaults: defaults)
  lazy var healthService = CloudHealthService(
    defaults: defaults,
    notify: { [weak self] notice, detail in self?.alerts.deliver(notice, detail: detail) },
    publish: { [weak self] status in self?.acceptHealth(status) })

  func acceptHealth(_ status: CloudHealth) {
    if health != status { health = status }
  }

  var historyEnabled: Bool { !asleep && !connecting }
  var showingCloud: Bool {
    guard deviceID != nil, offline, !paused, let last = archive.sync?.latestSample
    else { return false }
    return last > (observation?.requestDate ?? .distantPast)
  }
  private let client = DeviceClient()
  private let keychain = DeviceKeychain()
  private let defaults: UserDefaults
  private let bindingKey = "RoomAir.localDevice"
  @Published private(set) var generation = 0
  @Published private(set) var deviceID: String?
  @Published private(set) var storageProblem = false
  @Published private(set) var recording: RecordingRun?
  var recordedAt: Date? { recording?.last }
  @Published private(set) var hasFormaldehyde = false
  @Published private(set) var paused = false
  private var failures = 0
  private var retryOnPathChange = false
  private var connecting = false
  private var asleep = false
  private var firstRead: ContinuousClock.Instant?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let saved = defaults.dictionary(forKey: bindingKey),
      let host = saved["host"] as? String, let target = try? DeviceAddress(host),
      let id = saved["id"] as? String, id.utf8.count == 12,
      id.allSatisfy({ $0.isASCII && $0.isHexDigit })
    {
      deviceID = id
      address = target.host
      hasFormaldehyde = saved["hcho"] as? Bool ?? false
    }
  }

  var metrics: [Metric] {
    var all: [Metric] = [.co2, .temperature, .humidity, .pm25, .pm10, .tvoc]
    if hasFormaldehyde || observation?.snapshot.formaldehydePresent == true {
      all.append(.formaldehyde)
    }
    return all
  }

  var offline: Bool { failure != nil }
  var status: String {
    if deviceID == nil { return "未连接" }
    if paused { return "已暂停" }
    if showingCloud { return "云端历史" }
    if failure != nil { return failures >= 3 ? "已离线" : "重连中" }
    if observation == nil { return "连接中" }
    return "在线"
  }

  func identify(_ target: DeviceAddress) async throws -> DeviceInfo {
    return try await client.identify(address: target)
  }

  // Only commit the new binding after an authenticated status response.
  func connect(_ target: DeviceAddress, info: DeviceInfo, password: String) async throws {
    guard !connecting, !asleep else { throw ConnectionIssue.busy }
    connecting = true
    generation += 1
    let session = generation
    defer {
      connecting = false
      generation += 1
    }
    let secret = info.authRequired ? password : nil
    let started = ContinuousClock.now
    let frame = try await client.read(address: target, deviceID: info.deviceID, password: secret)
    try Task.checkCancellation()
    guard generation == session, !asleep else { throw CancellationError() }
    if let secret {
      try keychain.save(secret, deviceID: info.deviceID)
    } else {
      try keychain.remove(deviceID: info.deviceID)
    }
    if let old = deviceID, old != info.deviceID {
      do { try keychain.remove(deviceID: old) } catch {
        try? keychain.remove(deviceID: info.deviceID)
        throw error
      }
    }
    hasFormaldehyde = (deviceID == info.deviceID && hasFormaldehyde) || frame.formaldehydePresent
    if deviceID != info.deviceID { recording = nil }
    deviceID = info.deviceID
    address = target.host
    saveBinding()
    observation = nil
    firstRead = started
    await accept(frame, session: session)
  }

  private func saveBinding() {
    guard let deviceID else { return }
    defaults.set(
      ["id": deviceID, "host": address, "hcho": hasFormaldehyde],
      forKey: bindingKey)
  }

  func forget() throws {
    guard let deviceID, !connecting else { return }
    try keychain.remove(deviceID: deviceID)
    generation += 1
    defaults.removeObject(forKey: bindingKey)
    self.deviceID = nil
    address = ""
    observation = nil
    failure = nil
    hasFormaldehyde = false
    recording = nil
    storageProblem = false
    firstRead = nil
    failures = 0
    retryOnPathChange = false
    paused = false
  }

  /// A private address on a different Wi-Fi network can point to an
  /// unrelated host. On returning home, retry the public identity check.
  /// A failed password or denied permission still needs a user action.
  func networkAvailable() {
    guard historyEnabled, deviceID != nil, failure != nil, retryOnPathChange else { return }
    retryOnPathChange = false
    paused = false
    firstRead = nil
    generation += 1
  }

  func sleepChanged(_ sleeping: Bool) {
    if sleeping, let id = deviceID {
      recording = nil
      Task { try? await history.markGap(deviceID: id) }
    }
    asleep = sleeping
    if !sleeping && retryOnPathChange { paused = false }
    firstRead = nil
    generation += 1
    if !sleeping && !paused { observation = nil }
  }

  private func accept(_ frame: Snapshot, session: Int) async {
    guard generation == session, deviceID == frame.deviceID else { return }
    let now = Date()
    observation = Observation(frame, at: now, previous: observation)
    failure = nil
    failures = 0
    retryOnPathChange = false
    paused = false
    if frame.formaldehydePresent && !hasFormaldehyde {
      hasFormaldehyde = true
      saveBinding()
    }
    do {
      let run = try await history.record(frame, receivedAt: now)
      if session == generation {
        if storageProblem { storageProblem = false }
        recording = run
      }
    } catch {
      if session == generation {
        recording = nil
        storageProblem = true
        try? await history.markGap(deviceID: frame.deviceID)
      }
    }
  }

  // A single task owns the status loop. Missed ticks never queue behind a slow read.
  func poll() async {
    let session = generation
    guard !asleep, !connecting, !paused, let deviceID, let target = try? DeviceAddress(address)
    else { return }
    let clock = ContinuousClock()
    var next = firstRead?.advanced(by: .seconds(5)) ?? clock.now
    firstRead = nil
    while !Task.isCancelled && session == generation {
      do { try await clock.sleep(until: next) } catch { return }
      guard session == generation, !Task.isCancelled else { return }
      let start = clock.now
      do {
        let password = try keychain.load(deviceID: deviceID)
        let frame = try await client.read(address: target, deviceID: deviceID, password: password)
        guard !Task.isCancelled, session == generation else { return }
        await accept(frame, session: session)
        guard !Task.isCancelled, session == generation else { return }
        healthService.didRead(address: target, deviceID: deviceID, password: password)
        next = start.advanced(by: .seconds(5))
        if next <= clock.now { next = clock.now.advanced(by: .seconds(5)) }
      } catch {
        guard session == generation, !Task.isCancelled, !(error is CancellationError) else {
          return
        }
        failures += 1
        if failures == 1 {
          recording = nil
          try? await history.markGap(deviceID: deviceID)
          guard session == generation, !Task.isCancelled else { return }
        }
        let issue = error as? ConnectionIssue
        retryOnPathChange = issue?.canRecheckAfterNetworkChange == true
        failure = issue?.message ?? "钥匙串访问失败，请重新连接设备。"
        guard let delay = issue?.retryDelay(attempt: failures) else {
          paused = true
          if issue == .identityChanged || issue == .unauthorized { observation = nil }
          return
        }
        next = clock.now.advanced(by: .seconds(delay))
      }
    }
  }

  func tile(for metric: Metric, at now: Date) -> TileState {
    if deviceID == nil { return .init(number: nil, note: "尚未连接设备", stale: true) }
    if showingCloud, let state = archive.sync, let date = state.latestSample {
      guard let value = state.latestValues[metric] else {
        return .init(number: nil, note: "该分钟无读数", stale: true)
      }
      return .init(
        number: metric.liveDisplay(value), note: "云端 " + ArchiveStatus.time(date), stale: true)
    }
    return observation?.tile(metric, now: now, offline: offline)
      ?? .init(number: nil, note: "等待数据", stale: true)
  }
}

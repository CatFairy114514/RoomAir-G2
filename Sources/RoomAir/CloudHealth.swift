import AirPrivacy
import Foundation

/// Severity is also the escalation order within one incident.
enum HealthLevel: Int, Codable, Sendable { case quiet, warning, critical }

enum HealthKind: String, Codable, Sendable {
  case checking, unconfigured, starting, current, cloudOnly, pending, catchingUp, busy
  case delayed, memory, backlog, full, loss, storage, safeBoot, disabled, clock
  case access, unavailable, denied, uploadDenied, remoteStale, noSamples, recovered

  var title: String {
    switch self {
    case .checking: "正在核对云端"
    case .unconfigured: "仅本机记录"
    case .starting: "等待首次上报"
    case .current: "云端正常"
    case .cloudOnly: "云端有新记录"
    case .pending: "自动上云中"
    case .catchingUp: "自动补发中"
    case .busy: "设备正忙"
    case .delayed: "上报延迟"
    case .memory: "内存限制上报"
    case .backlog: "待发队列将满"
    case .full: "待发队列已满"
    case .loss: "有记录未获确认"
    case .storage: "设备存储异常"
    case .safeBoot: "设备保护启动"
    case .disabled: "上报已停用"
    case .clock: "请检查时间"
    case .access: "请核对只读配置"
    case .unavailable: "暂时无法核对云端"
    case .denied: "云端读取被拒"
    case .uploadDenied: "设备上报被拒"
    case .remoteStale: "云端记录滞后"
    case .noSamples: "云端暂无记录"
    case .recovered: "云端已恢复"
    }
  }
}

struct HealthFinding: Equatable, Sendable {
  var kind: HealthKind
  var level: HealthLevel
  var detail: String
  init(_ kind: HealthKind, _ detail: String, _ level: HealthLevel = .quiet) {
    self.kind = kind
    self.level = level
    self.detail = detail
  }
  var alert: Bool { level != .quiet }
  var symbol: String {
    if alert {
      return level == .critical ? "exclamationmark.triangle.fill" : "exclamationmark.icloud"
    }
    switch kind {
    case .current, .cloudOnly, .recovered: return "checkmark.icloud"
    case .unconfigured, .unavailable: return "icloud.slash"
    case .pending, .catchingUp: return "icloud.and.arrow.up"
    default: return "icloud"
    }
  }
}

struct HealthNotice: Codable, Equatable, Sendable {
  let kind: HealthKind
  let date: Date
}

/// State for one verified (device, cloud source). The archive's download
/// cursor is deliberately absent. A download can be hours older than the feed.
struct CloudHealth: Equatable, Sendable {
  var configured = false
  var checking = false
  var device: Uplink?
  var deviceAt: Date?
  var deviceIssue: ConnectionIssue?
  var cloudSample: Date?
  var cloudAt: Date?
  var cloudIssue: CloudAccessIssue?
  var firstReadFailure: Date?
  var staleSince: Date?
  var riskSince: Date?
  var blockedAt: Date?
  var lossAt: Date?
  var advancing = false
  var notice: HealthNotice?
  var finding = HealthFinding(.checking, "正在检查已配对的只读来源。")

  // One frame per minute, 60 buffered. Normal retries need no operator.
  // Keep 15 slots of headroom when deciding whether to flag a data risk.
  static let riskCount = 45
  private static let riskAge = TimeInterval(riskCount * 60)

  func recentDevice(at now: Date) -> Uplink? {
    guard let deviceAt, (-5...95).contains(now.timeIntervalSince(deviceAt)) else { return nil }
    return device
  }

  mutating func observe(_ next: Uplink, at now: Date) {
    // A single low-heap check can resolve by itself. Require repeated
    // observations with no send attempts, including on older firmware.
    let prior = recentDevice(at: now)
    let held = next.hold.map { $0 != 0 } ?? (prior.map { next.lowMemory > $0.lowMemory } ?? false)
    if next.queued == 0 || !held {
      blockedAt = nil
    } else if let prior, next.continues(prior), prior.attempts == next.attempts {
      blockedAt = blockedAt ?? now
    } else {
      blockedAt = now
    }
    if let old = device, next.continues(old) {
      if next.lost > old.lost || next.rejected > old.rejected { lossAt = now }
      advancing = next.sent > old.sent && next.queued > 0
    } else {
      lossAt = nil
      advancing = false
    }
    device = next
    deviceAt = now
    deviceIssue = nil
  }

  mutating func observeCloud(_ sample: Date?, at now: Date) {
    // Do not combine an old read from before sleep with the first one on wake.
    let continuous = cloudAt.map { (0...300).contains(now.timeIntervalSince($0)) } == true
    if !continuous || (cloudSample == nil) != (sample == nil) { riskSince = nil }
    cloudAt = now
    cloudSample = sample
    cloudIssue = nil
    firstReadFailure = nil
    if sample.map({ now.timeIntervalSince($0) >= 300 }) ?? true {
      if staleSince == nil { staleSince = now }
    } else {
      staleSince = nil
    }
    if sample.map({ now.timeIntervalSince($0) >= Self.riskAge }) ?? true {
      riskSince = riskSince ?? now
    } else {
      riskSince = nil
    }
  }

  mutating func failed(_ issue: CloudAccessIssue, at now: Date) {
    if cloudIssue != issue || firstReadFailure == nil { firstReadFailure = now }
    cloudIssue = issue
    staleSince = nil
    riskSince = nil
  }

  func evaluate(at now: Date) -> HealthFinding {
    if cloudIssue == .unconfigured {
      return .init(.unconfigured, "这台 Mac 没有配置云端读取，局域网采集照常进行。")
    }
    if cloudIssue == .differentDevice || cloudIssue == .unsafeProfile {
      return .init(.access, "设备绑定、来源或文件权限不匹配，已停止读取。请检查原配对资料。", .warning)
    }
    guard configured else { return .init(.checking, "正在核对设备和云端来源。") }

    let local = recentDevice(at: now)
    let remote = cloudAt.flatMap { (-5...300).contains(now.timeIntervalSince($0)) ? $0 : nil }
    let remoteAge = remote.flatMap { read in cloudSample.map { read.timeIntervalSince($0) } }
    let fresh =
      cloudIssue == nil && remote != nil
      && (cloudSample.map { (-120..<300).contains(now.timeIntervalSince($0)) } ?? false)
    let recentLoss = lossAt.map { (0..<180).contains(now.timeIntervalSince($0)) } == true

    if let d = local {
      if d.storageError { return .init(.storage, "设备无法读写上报配置，请保留现有配对资料。", .critical) }
      if d.safeBoot { return .init(.safeBoot, "设备在保护模式下暂停了上报，请检查供电和启动状态。", .critical) }
      if !d.enabled { return .init(.disabled, "设备没有启用独立上报。请核对设备设置。", .warning) }
      if d.queued >= Self.riskCount {
        let full = d.queued == 60
        return .init(
          full ? .full : .backlog,
          "待发 \(d.queued)/60 条。\(full ? "新样本会挤出最早的记录。" : "队列接近容量上限。")设备会继续补发，请保持供电并检查网络。", .critical
        )
      }
      if !d.timeOK || (d.sampled.map { $0.timeIntervalSince(now) > 120 } ?? false) {
        return .init(
          .clock, "设备尚未校时或时钟偏差较大，请检查设备网络和 Mac 时间。",
          d.uptimeMS < 300_000 ? .quiet : .warning)
      }
      if recentLoss {
        return .init(.loss, "设备刚发生队列丢弃或云端拒收。可在本机历史中核对这段读数。", .critical)
      }
      if d.queued > 0 && [401, 403].contains(d.http) {
        return .init(.uploadDenied, "云端拒绝了设备写入，请核对原配对和接收端配置。", .warning)
      }
      if d.queued > 0, let blockedAt, let deviceAt, deviceAt.timeIntervalSince(blockedAt) >= 300 {
        let reason: String
        switch d.hold {
        case 1: reason = "设备可用内存不足"
        case 2: reason = "连续内存不足"
        case 3, 4, 5: reason = "分配发送资源失败"
        default: reason = "设备因内存保护暂停发送"
        }
        return .init(.memory, "\(reason)，已连续 5 分钟无法发起请求。设备会自动重试，请保持供电。", .warning)
      }
      if d.uptimeMS < 300_000 && d.ack == nil {
        return .init(.starting, "设备刚启动，正在预热并等待第一条发送回执。")
      }
      if let deviceAt,
        d.sampled.map({ deviceAt.timeIntervalSince($0) >= 300 }) ?? (d.uptimeMS >= 390_000)
      {
        return .init(.delayed, "设备已连续 5 分钟没有生成新的分钟样本，请检查校时和设备状态。", .warning)
      }
    }

    if cloudIssue == .denied {
      return .init(.denied, "只读请求被拒绝，请核对 Mac 读取配置。设备可独立上报。", .warning)
    }
    if cloudIssue == .response {
      let persistent = firstReadFailure.map { now.timeIntervalSince($0) >= 300 } ?? false
      return .init(.unavailable, "云端响应未通过校验，Mac 会自动复查。", persistent ? .warning : .quiet)
    }
    if let age = remoteAge, age < -120 {
      return .init(.clock, "云端时间超前，请核对 Mac 和设备时钟。", .warning)
    }
    if let since = riskSince, let read = remote, cloudIssue == nil {
      // A live queue has a more precise headroom measurement. Otherwise
      // require two successful reads, never a timer tick or a network error.
      let wait = cloudSample == nil ? Self.riskAge : 30
      if read.timeIntervalSince(since) >= wait && (local == nil || local?.queued == 0) {
        return .init(
          cloudSample == nil ? .noSamples : .remoteStale,
          cloudSample == nil
            ? "连续 45 分钟未查到云端记录，请检查设备供电和网络。"
            : "云端最新样本仍落后至少 45 分钟，请检查设备供电和网络。", .warning)
      }
    }
    if let d = local, d.queued > 0 {
      let progress =
        d.ack.map { "最近确认的样本距今 \(max(0, Int(now.timeIntervalSince($0) / 60))) 分钟。" }
        ?? "正在等待首次确认。"
      let note = fresh ? "云端已有近期样本。" : ""
      return .init(
        advancing || d.queued > 1 ? .catchingUp : .pending,
        "\(note)\(progress)G2 自动上传，云端确认后将对应记录移出待发队列。")
    }
    if cloudIssue != nil {
      return .init(.unavailable, "Mac 暂时读不到云端，会自动复查。设备可以独立上报。")
    }
    if staleSince != nil, remote != nil {
      return .init(
        cloudSample == nil ? .noSamples : .remoteStale,
        cloudSample == nil ? "正在等待云端第一条记录，Mac 会自动复查。" : "云端最新样本有延迟，Mac 会自动复查。")
    }
    if fresh {
      if let d = local, let ack = d.ack, now.timeIntervalSince(ack) < 300 {
        return .init(.current, "设备上报有回执，云端也已读到近期样本。")
      }
      if deviceIssue == .busy { return .init(.busy, "云端有近期样本，稍后再核对设备队列。") }
      return .init(.cloudOnly, "云端有近期样本，尚未核对设备当前队列。")
    }
    return .init(.checking, "正在独立核对云端最新采样和设备回执。")
  }
}

/// Only the incident level, category and dates are persisted, under a hashed scope.
struct Incident: Codable, Equatable {
  var level: HealthLevel = .quiet
  var needsDevice = false
  var notice: HealthNotice?

  mutating func update(_ health: CloudHealth, at now: Date) -> HealthNotice? {
    let finding = health.finding
    if finding.alert {
      if [.backlog, .full, .loss, .memory, .delayed, .storage, .safeBoot, .disabled, .uploadDenied]
        .contains(finding.kind)
        || (finding.kind == .clock && health.recentDevice(at: now)?.timeOK == false)
      {
        needsDevice = true
      }
      guard finding.level.rawValue > level.rawValue else { return nil }
      level = finding.level
      notice = HealthNotice(kind: finding.kind, date: now)
    } else {
      guard level != .quiet, let old = notice, let verified = health.cloudAt,
        verified > old.date, let sample = health.cloudSample,
        now.timeIntervalSince(sample) < 180, now.timeIntervalSince(sample) >= -120,
        finding.kind == .current || (!needsDevice && finding.kind == .cloudOnly)
      else { return nil }
      if needsDevice {
        guard sample > old.date,
          let d = health.recentDevice(at: now), let ack = d.ack, ack > old.date,
          d.queued == 0, (health.deviceAt ?? .distantPast) > old.date
        else { return nil }
      }
      level = .quiet
      needsDevice = false
      notice = HealthNotice(kind: .recovered, date: now)
    }
    return notice
  }
}

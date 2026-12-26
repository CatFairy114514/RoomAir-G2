import AirPrivacy
import CryptoKit
import Foundation

/// Independent probes never call sync, edit the pairing or write history.
/// A successful status poll offers a short-lived opportunity to check the LAN.
/// The cloud continues to be checked when the Mac is away from home.
@MainActor final class CloudHealthService {
  private let remote: any HealthFeed
  private let local: any UplinkFeed
  private let defaults: UserDefaults
  private let now: () -> Date
  private let publish: (CloudHealth) -> Void
  private let notify: (HealthNotice, String) -> Void
  private var timer, readCloud, readDevice: Task<Void, Never>?
  private var generation = 0
  private var device: String?
  private var source: String?
  private var incidentKey: String?
  private var incident = Incident()
  private var nextDeviceRead = Date.distantPast
  private var nextCloudRead = Date.distantPast
  private(set) var status = CloudHealth()

  init(
    remote: any HealthFeed = CloudClient(), local: any UplinkFeed = DeviceClient(),
    defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
    notify: @escaping (HealthNotice, String) -> Void,
    publish: @escaping (CloudHealth) -> Void
  ) {
    self.remote = remote
    self.local = local
    self.defaults = defaults
    self.now = now
    self.notify = notify
    self.publish = publish
  }

  func start(device: String) {
    stop()
    self.device = device
    let token = generation
    refresh()
    timer = Task(priority: .utility) { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(15)) } catch { return }
        guard self?.generation == token else { return }
        self?.tick()
      }
    }
  }

  func stop() {
    generation += 1
    timer?.cancel()
    readDevice?.cancel()
    readCloud?.cancel()
    timer = nil
    readDevice = nil
    readCloud = nil
    device = nil
    source = nil
    incidentKey = nil
    incident = Incident()
    nextDeviceRead = .distantPast
    nextCloudRead = .distantPast
    if status != CloudHealth() {
      status = CloudHealth()
      publish(status)
    }
  }

  deinit {
    timer?.cancel()
    readDevice?.cancel()
    readCloud?.cancel()
  }

  /// Manual refresh reuses any outstanding request. No password is cached.
  func refresh() {
    nextDeviceRead = .distantPast
    checkCloud()
  }

  func tick() {
    guard device != nil else { return }
    let current = now()
    if current >= nextCloudRead || nextCloudRead.timeIntervalSince(current) > 310 {
      checkCloud()
    }
    report()
  }

  private func checkCloud() {
    guard let device, readCloud == nil else { return }
    status.checking = true
    report()
    let token = generation
    readCloud = Task(priority: .utility) { @MainActor [weak self, remote] in
      do {
        let source = try await remote.source(for: device)
        guard self?.generation == token, !Task.isCancelled else { return }
        self?.bind(device: device, source: source)
        let sample = try await remote.latest(device: device, source: source)
        guard let self, self.generation == token, !Task.isCancelled else { return }
        self.status.observeCloud(sample, at: self.now())
      } catch {
        guard let self, self.generation == token, !Task.isCancelled else { return }
        let issue = error as? CloudAccessIssue ?? .unavailable
        if [.unconfigured, .unsafeProfile, .differentDevice].contains(issue) {
          self.readDevice?.cancel()
          self.readDevice = nil
          self.source = nil
          self.status = CloudHealth()
          self.selectIncident(device: device, source: nil)
        }
        self.status.failed(issue, at: self.now())
      }
      guard let self, self.generation == token, !Task.isCancelled else { return }
      self.readCloud = nil
      self.status.checking = false
      let retry =
        self.status.staleSince != nil || self.status.cloudIssue != nil
        || self.incident.level != .quiet || (self.status.device?.queued ?? 0) >= 3
      let delay: TimeInterval = !self.status.configured ? 300 : retry ? 60 : 120
      self.nextCloudRead = self.now().addingTimeInterval(delay)
      self.report()
    }
  }

  private func bind(device: String, source: String) {
    if self.source != source {
      readDevice?.cancel()
      readDevice = nil
      self.source = source
      status = CloudHealth(configured: true, checking: true)
      selectIncident(device: device, source: source)
      nextDeviceRead = .distantPast
      report()
    }
  }

  private func selectIncident(device: String, source: String?) {
    let scope = Data((device + "\n" + (source ?? "profile")).utf8)
    let hash = SHA256.hash(data: scope).map { String(format: "%02x", $0) }.joined()
    let key = "RoomAir.health." + hash
    guard key != incidentKey else { return }
    incidentKey = key
    incident =
      defaults.data(forKey: key).flatMap {
        try? JSONDecoder().decode(Incident.self, from: $0)
      } ?? Incident()
  }

  func didRead(address: DeviceAddress, deviceID: String, password: String?) {
    let current = now()
    guard deviceID == device, let source, readDevice == nil,
      current >= nextDeviceRead || nextDeviceRead.timeIntervalSince(current) > 35
    else { return }
    let token = generation
    nextDeviceRead = current.addingTimeInterval(30)
    readDevice = Task(priority: .utility) { @MainActor [weak self, local] in
      do {
        let state = try await local.health(address: address, deviceID: deviceID, password: password)
        guard let self, self.generation == token, self.source == source, !Task.isCancelled else {
          return
        }
        self.status.observe(state, at: self.now())
      } catch {
        guard let self, self.generation == token, self.source == source, !Task.isCancelled else {
          return
        }
        let issue = error as? ConnectionIssue ?? .invalidResponse
        self.status.deviceIssue = issue
        if issue == .busy { self.nextDeviceRead = self.now().addingTimeInterval(10) }
        if issue == .unauthorized || issue == .identityChanged {
          self.status.device = nil
          self.status.deviceAt = nil
        }
      }
      guard let self, self.generation == token, self.source == source, !Task.isCancelled else {
        return
      }
      self.readDevice = nil
      self.report()
    }
  }

  private func report() {
    let date = now()
    status.finding = status.evaluate(at: date)
    if let key = incidentKey {
      let before = incident
      let event = incident.update(status, at: date)
      if incident != before, let data = try? JSONEncoder().encode(incident) {
        defaults.set(data, forKey: key)
      }
      status.notice = incident.notice
      // Keep verified recovery in the detail view without another banner.
      if let event, status.finding.alert {
        notify(event, status.finding.detail)
        nextCloudRead = min(nextCloudRead, date.addingTimeInterval(60))
      }
    }
    publish(status)
  }
}

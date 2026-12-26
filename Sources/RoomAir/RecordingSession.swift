import AppKit
import Combine
import Network

/// The application owns exactly one polling task. Neither a SwiftUI scene nor
/// a popover opening, closing, or becoming occluded controls its lifetime.
@MainActor final class RecordingSession {
  private let model: DashboardModel
  private let poll: @MainActor (DashboardModel) async -> Void
  private var subscriptions = Set<AnyCancellable>()
  private var loop: Task<Void, Never>?
  private var network: NWPathMonitor?

  init(_ model: DashboardModel,
       poll: @escaping @MainActor (DashboardModel) async -> Void = { await $0.poll() }) {
    self.model = model
    self.poll = poll
  }

  func start() {
    guard subscriptions.isEmpty else { return }
    model.$generation.sink { [weak self] generation in
      self?.replaceLoop(generation)
    }.store(in: &subscriptions)
    let monitor = NWPathMonitor()
    network = monitor
    monitor.pathUpdateHandler = { [weak model] path in
      guard path.status == .satisfied else { return }
      Task { @MainActor in model?.networkAvailable() }
    }
    monitor.start(queue: .main)
    let center = NSWorkspace.shared.notificationCenter
    for (name, sleeping) in [
      (NSWorkspace.willSleepNotification, true),
      (NSWorkspace.didWakeNotification, false),
    ] {
      center.publisher(for: name).receive(on: RunLoop.main).sink { [weak model] _ in
        model?.sleepChanged(sleeping)
      }.store(in: &subscriptions)
    }
  }

  func stop() {
    subscriptions.removeAll()
    network?.cancel()
    network = nil
    model.historyService.stop()
    model.healthService.stop()
    loop?.cancel()
    loop = nil
  }

  deinit {
    network?.cancel()
    loop?.cancel()
  }

  private func replaceLoop(_ generation: Int) {
    model.historyService.stop()
    model.healthService.stop()
    let previous = loop
    previous?.cancel()
    loop = Task { @MainActor [model, poll] in
      // A reconnect can publish multiple generations in one run-loop turn.
      // Allow an in-flight cancellation to finish before the next request.
      await previous?.value
      guard !Task.isCancelled, model.generation == generation else { return }
      if model.historyEnabled, let device = model.deviceID {
        model.historyService.start(device: device)
        model.healthService.start(device: device)
      }
      let activity: NSObjectProtocol? =
        model.deviceID != nil
        ? ProcessInfo.processInfo.beginActivity(
          options: .userInitiatedAllowingIdleSystemSleep,
          reason: "按用户设置持续采集并保存室内空气读数") : nil
      defer {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
      }
      await poll(model)
    }
  }
}

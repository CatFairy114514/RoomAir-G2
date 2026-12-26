import AppKit
import Foundation
import UserNotifications

/// The menu bar warning does not need notification permission. Only a user
/// action in the health sheet may cause the macOS authorization prompt.
@MainActor final class CloudAlerts: ObservableObject {
  enum Permission: Equatable { case unknown, allowed, denied, unavailable }
  @Published private(set) var permission: Permission = .unknown
  @Published private(set) var enabled: Bool
  @Published private(set) var requesting = false
  @Published private(set) var deliveryFailed = false

  private let defaults: UserDefaults
  private let key = "RoomAir.systemHealthAlerts"
  private var center: UNUserNotificationCenter? {
    guard Bundle.main.bundleURL.pathExtension == "app",
      Bundle.main.bundleIdentifier == "local.roomair.g2"
    else { return nil }
    return UNUserNotificationCenter.current()
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    enabled = defaults.object(forKey: key) as? Bool ?? true
  }

  func refresh() async {
    guard let center else {
      permission = .unavailable
      return
    }
    switch await center.notificationSettings().authorizationStatus {
    case .notDetermined: permission = .unknown
    case .authorized, .provisional, .ephemeral: permission = .allowed
    case .denied: permission = .denied
    @unknown default: permission = .unavailable
    }
  }

  func setEnabled(_ choice: Bool) {
    guard !requesting else { return }
    enabled = choice
    defaults.set(choice, forKey: key)
    if !choice {
      center?.removePendingNotificationRequests(withIdentifiers: ["RoomAir.cloudHealth"])
      return
    }
    requesting = true
    Task {
      defer { requesting = false }
      await refresh()
      if permission == .unknown, let center {
        do { _ = try await center.requestAuthorization(options: [.alert, .sound]) } catch {
          permission = .unavailable
          return
        }
        await refresh()
      }
    }
  }

  func deliver(_ event: HealthNotice, detail: String) {
    guard event.kind != .recovered, enabled, let center else { return }
    Task {
      await refresh()
      guard enabled, permission == .allowed else { return }
      let content = UNMutableNotificationContent()
      content.title = "室内空气 · " + event.kind.title
      content.body = detail
      content.threadIdentifier = "RoomAir.cloudHealth"
      content.sound = .default
      do {
        try await center.add(
          UNNotificationRequest(
            identifier: "RoomAir.cloudHealth", content: content, trigger: nil))
        deliveryFailed = false
      } catch { deliveryFailed = true }
    }
  }
}

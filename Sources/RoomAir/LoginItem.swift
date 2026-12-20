import AppKit
import Combine
import ServiceManagement

/// The system is the source of truth. Only the packaged live application
/// should ever register, and only in response to an explicit opt-in.
@MainActor final class LoginItem: ObservableObject {
  enum State: Equatable {
    case off, enabled, needsApproval, unavailable
    var label: String {
      switch self {
      case .off: return "off"
      case .enabled: return "enabled"
      case .needsApproval: return "requiresApproval"
      case .unavailable: return "notFound"
      }
    }
  }
  @Published private(set) var state: State
  @Published private(set) var message: String?
  private let service: SMAppService?

  init(live: Bool) {
    service = live && Bundle.main.bundleIdentifier == "local.roomair.g2" ? .mainApp : nil
    state = Self.state(for: service?.status)
  }

  static func state(for status: SMAppService.Status?) -> State {
    switch status {
    case .enabled: return .enabled
    case .notRegistered: return .off
    case .requiresApproval: return .needsApproval
    default: return .unavailable
    }
  }

  func refresh() {
    state = Self.state(for: service?.status)
    if state == .enabled { message = nil }
  }

  func setEnabled(_ enabled: Bool) {
    guard let service else { return }
    refresh()
    guard (state == .enabled) != enabled, state != .needsApproval else { return }
    message = nil
    do {
      if enabled { try service.register() } else { try service.unregister() }
      refresh()
    } catch {
      refresh()
      if (state == .enabled) != enabled && state != .needsApproval {
        message = enabled ? "未能开启登录自启，请检查系统登录项。" : "未能关闭，请检查系统登录项。"
      }
    }
  }

  func openSettings() {
    guard service != nil else { return }
    SMAppService.openSystemSettingsLoginItems()
  }

  static func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
    guard let event else { return false }
    let item = AEKeyword(keyAELaunchedAsLogInItem)
    return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == item
      || event.paramDescriptor(forKeyword: item)?.booleanValue == true
  }
}

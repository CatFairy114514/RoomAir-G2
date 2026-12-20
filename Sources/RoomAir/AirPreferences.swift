import AppKit
import SwiftUI

enum AirAppearance: String, CaseIterable, Identifiable {
  case system, light, dark
  var id: Self { self }
  var label: String {
    switch self {
    case .system: return "跟随系统"
    case .light: return "浅色"
    case .dark: return "深色"
    }
  }
  var native: NSAppearance? {
    switch self {
    case .system: return nil
    case .light: return NSAppearance(named: .aqua)
    case .dark: return NSAppearance(named: .darkAqua)
    }
  }
}

/// Login registration belongs to macOS. Only presentation preferences are
/// stored here, in the current application domain.
@MainActor final class AirPreferences: ObservableObject {
  private let defaults: UserDefaults
  let login: LoginItem
  @Published var appearance: AirAppearance {
    didSet { defaults.set(appearance.rawValue, forKey: "RoomAir.appearance") }
  }
  @Published var motion: Bool {
    didSet { defaults.set(motion, forKey: "RoomAir.motion") }
  }
  @Published var artwork: Bool {
    didSet { defaults.set(artwork, forKey: "RoomAir.artwork") }
  }
  @Published var period: AirPeriod {
    didSet { defaults.set(period.rawValue, forKey: "RoomAir.initialPeriod") }
  }

  init(live: Bool, defaults: UserDefaults = .standard) {
    self.defaults = defaults
    login = LoginItem(live: live)
    appearance =
      AirAppearance(rawValue: defaults.string(forKey: "RoomAir.appearance") ?? "") ?? .system
    motion = defaults.object(forKey: "RoomAir.motion") as? Bool ?? true
    artwork = defaults.object(forKey: "RoomAir.artwork") as? Bool ?? true
    period = AirPeriod(rawValue: defaults.integer(forKey: "RoomAir.initialPeriod")) ?? .hour
  }
}

private enum AirMotionKey: EnvironmentKey { static let defaultValue = false }
private enum ArtworkMotionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
  var airReduceMotion: Bool {
    get { self[AirMotionKey.self] }
    set { self[AirMotionKey.self] = newValue }
  }
  var airStaticArtwork: Bool {
    get { self[ArtworkMotionKey.self] }
    set { self[ArtworkMotionKey.self] = newValue }
  }
}

struct AirPreferencesScope: ViewModifier {
  @ObservedObject var preferences: AirPreferences
  @Environment(\.accessibilityReduceMotion) private var systemReduce
  func body(content: Content) -> some View {
    content
      .environment(\.airReduceMotion, systemReduce || !preferences.motion)
      .environment(\.airStaticArtwork, systemReduce || !preferences.artwork)
  }
}

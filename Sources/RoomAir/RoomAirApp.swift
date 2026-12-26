import AirCore
import AirPrivacy
import AppKit
import Combine
import SwiftUI
import UserNotifications

extension Notification.Name {
  static let airHistoryAction = Notification.Name("RoomAir.selectHistory")
}

@main @MainActor
struct RoomAirApp {
  static func main() {
    let args = CommandLine.arguments
    if args.contains("--login-item-status") {
      print(LoginItem(live: true).state.label)
      return
    }
    if args.contains("--notification-status") {
      // Querying settings never shows an authorization prompt.
      let alerts = CloudAlerts()
      Task {
        await alerts.refresh()
        print(alerts.enabled ? String(describing: alerts.permission) : "off")
        exit(EXIT_SUCCESS)
      }
      RunLoop.main.run(until: Date().addingTimeInterval(8))
      exit(EXIT_FAILURE)
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }

}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  private var window: NSWindow?
  private var metricSubscription: AnyCancellable?
  private var appearanceSubscription: AnyCancellable?
  private let historyMenu = NSMenu(title: "查看")
  private let model = DashboardModel()
  private lazy var recorder = RecordingSession(model)
  private lazy var timeline = AirTimeline(period: model.preferences.period)
  private var tray: StatusTray?
  private var loginLaunch = false

  func applicationWillFinishLaunching(_ notification: Notification) {
    loginLaunch = LoginItem.isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent)
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    appearanceSubscription = model.preferences.$appearance.removeDuplicates().sink {
      NSApp.appearance = $0.native
    }
    if Bundle.main.bundleURL.pathExtension == "app",
      Bundle.main.bundleIdentifier == "local.roomair.g2"
    {
      UNUserNotificationCenter.current().delegate = self
    }
    tray = StatusTray(
      model: model, open: { [weak self] metric in self?.showWindow(metric) },
      health: { [weak self] in self?.showHealth() })
    recorder.start()
    let menu = NSMenu()
    let appMenu = NSMenu()
    appMenu.addItem(
      withTitle: "关于室内空气", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
      keyEquivalent: "")
    appMenu.addItem(.separator())
    let settings = appMenu.addItem(
      withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
    settings.target = self
    let health = appMenu.addItem(
      withTitle: "云端健康…", action: #selector(showHealth), keyEquivalent: "u")
    health.target = self
    appMenu.addItem(.separator())
    let show = appMenu.addItem(
      withTitle: "打开主窗口", action: #selector(showMain), keyEquivalent: "1")
    show.keyEquivalentModifierMask = [.command, .option]
    show.target = self
    let summary = appMenu.addItem(
      withTitle: "菜单栏摘要", action: #selector(showSummary), keyEquivalent: "s")
    summary.keyEquivalentModifierMask = [.command, .option]
    summary.target = self
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "隐藏室内空气", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    appMenu.addItem(
      withTitle: "退出室内空气", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
    let edit = NSMenu(title: "编辑")
    for (title, selector, key) in [
      ("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"), ("粘贴", "paste:", "v"),
      ("全选", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
    }
    menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
    menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = historyMenu
    let rangeItem = historyMenu.addItem(
      withTitle: "自选历史时段…", action: #selector(browse(_:)), keyEquivalent: "h")
    rangeItem.keyEquivalentModifierMask = [.command, .shift]
    rangeItem.tag = -1
    rangeItem.target = self
    let recent = historyMenu.addItem(
      withTitle: "最近一小时", action: #selector(browse(_:)), keyEquivalent: "0")
    recent.target = self
    recent.tag = 0
    historyMenu.addItem(.separator())
    rebuildMetrics()
    metricSubscription = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
      self?.rebuildMetrics()
    }
    let winMenu = NSMenu(title: "窗口")
    winMenu.addItem(
      withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    winMenu.addItem(
      withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = winMenu
    NSApp.mainMenu = menu
    loginLaunch =
      loginLaunch || LoginItem.isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent)
    if !loginLaunch && !CommandLine.arguments.contains("--background") { showWindow(nil) }
  }

  @objc private func showMain() { showWindow(nil) }
  @objc private func showSummary() { tray?.toggle() }
  @objc func showHealth() {
    showWindow(nil)
    if model.sheet == nil { model.sheet = .health }
  }
  @objc private func showSettings() {
    showWindow(nil)
    if model.sheet == nil { model.sheet = .settings }
  }

  private func showWindow(_ metric: Metric?) {
    if let metric, model.metrics.contains(metric) { timeline.selected = metric }
    if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    if let window {
      if window.isMiniaturized { window.deminiaturize(nil) }
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1070, height: 738),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    win.isReleasedWhenClosed = false
    win.title = "室内空气 · 大金 G2"
    win.titlebarAppearsTransparent = true
    win.titleVisibility = .hidden
    win.appearance = nil
    win.backgroundColor = .airCanvas
    win.delegate = self
    win.contentView = NSHostingView(
      rootView: Dashboard(model: model, timeline: timeline)
        .modifier(AirPreferencesScope(preferences: model.preferences)))
    win.minSize = NSSize(width: 590, height: 540)
    win.center()
    win.setFrameAutosaveName("RoomAir")
    window = win
    win.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func windowWillClose(_ notification: Notification) {
    guard let closing = notification.object as? NSWindow, closing === window else { return }
    closing.delegate = nil
    window = nil
    // Keep the selection and database, release the chart, artwork and view
    // tasks. The application-owned polling task continues on its own.
    closing.contentView = nil
    NSApp.setActivationPolicy(.accessory)
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    showWindow(nil)
    return false
  }
  func applicationWillTerminate(_ notification: Notification) {
    recorder.stop()
    tray?.remove()
  }
  private func rebuildMetrics() {
    let metrics = model.metrics
    guard metrics.count + 3 != historyMenu.numberOfItems else { return }
    while historyMenu.numberOfItems > 3 { historyMenu.removeItem(at: 3) }
    for (index, m) in metrics.enumerated() {
      let item = historyMenu.addItem(
        withTitle: m.presentation.name, action: #selector(browse(_:)),
        keyEquivalent: String(index + 1))
      item.target = self
      item.tag = index + 1
    }
  }
  @objc private func browse(_ sender: NSMenuItem) {
    NotificationCenter.default.post(name: .airHistoryAction, object: sender.tag)
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completion([.banner, .list, .sound])
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completion: @escaping () -> Void
  ) {
    if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
      Task { @MainActor [weak self] in self?.showHealth() }
    }
    completion()
  }
}

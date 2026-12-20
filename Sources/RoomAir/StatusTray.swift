import AirCore
import AppKit
import SwiftUI

/// Kept alive by the application even when no windows exist. The popover
/// and its TimelineView are created only while the user is reading them.
@MainActor final class StatusTray: NSObject, NSPopoverDelegate {
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private var panel: NSPopover?
  private let model: DashboardModel
  private let open: (Metric?) -> Void

  init(model: DashboardModel, open: @escaping (Metric?) -> Void) {
    self.model = model
    self.open = open
    super.init()
    guard let button = item.button else { return }
    let mark =
      Bundle.main.image(forResource: "AirMarkTemplate")
      ?? NSImage(systemSymbolName: "wind", accessibilityDescription: "室内空气")
    mark?.isTemplate = true
    mark?.size = NSSize(width: 18, height: 18)
    button.image = mark
    button.imagePosition = .imageOnly
    button.setAccessibilityLabel("室内空气")
    button.setAccessibilityHelp("查看实时读数、打开主窗口或退出")
    button.toolTip = "室内空气 · 点击查看实时读数"
    button.target = self
    button.action = #selector(toggle)
  }

  @objc func toggle() {
    if let panel, panel.isShown {
      panel.performClose(nil)
      return
    }
    guard let button = item.button else {
      open(nil)
      return
    }
    let view = StatusSummary(
      model: model,
      open: { [weak self] metric in
        self?.panel?.performClose(nil)
        self?.open(metric)
      },
      quit: { [weak self] in
        self?.panel?.animates = false
        self?.panel?.close()
        NSApp.terminate(nil)
      }
    ).modifier(AirPreferencesScope(preferences: model.preferences))
    let controller = NSHostingController(rootView: view)
    controller.sizingOptions = [.preferredContentSize]
    let popover = NSPopover()
    popover.behavior = .transient
    popover.animates =
      model.preferences.motion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    popover.appearance = model.preferences.appearance.native
    popover.delegate = self
    popover.contentViewController = controller
    popover.contentSize = controller.view.fittingSize
    panel = popover
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    popover.contentViewController?.view.window?.makeKey()
  }

  func popoverDidClose(_ notification: Notification) {
    guard let closed = notification.object as? NSPopover, closed === panel else { return }
    closed.delegate = nil
    panel = nil
  }

  func remove() {
    panel?.close()
    panel = nil
    NSStatusBar.system.removeStatusItem(item)
  }
}

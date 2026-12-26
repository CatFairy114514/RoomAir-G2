import AirCore
import AppKit
import SwiftUI
import Combine

/// Kept alive by the application even when no windows exist. The popover
/// and its TimelineView are created only while the user is reading them.
@MainActor final class StatusTray: NSObject, NSPopoverDelegate {
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private var panel: NSPopover?
  private let model: DashboardModel
  private let open: (Metric?) -> Void

  private let health: () -> Void
  private var subscription: AnyCancellable?

  init(model: DashboardModel, open: @escaping (Metric?) -> Void, health: @escaping () -> Void) {
    self.health = health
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
    subscription = model.$health.map(\.finding).removeDuplicates().sink { [weak self] finding in
      guard let self, let button = self.item.button else { return }
      self.item.length = finding.alert ? NSStatusItem.variableLength : NSStatusItem.squareLength
      button.image = finding.alert
        ? NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: finding.kind.title)
        : mark
      button.title = finding.alert ? " 云端" : ""
      button.imagePosition = finding.alert ? .imageLeading : .imageOnly
      let text = "室内空气 · " + finding.kind.title
      button.toolTip = text + (finding.alert ? "\n" + finding.detail : "")
      button.setAccessibilityLabel(text)
    }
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
      },
      health: { [weak self] in
        self?.panel?.performClose(nil)
        self?.health()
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
    subscription = nil
    panel?.close()
    panel = nil
    NSStatusBar.system.removeStatusItem(item)
  }
}

import AirCore
import AppKit
import SwiftUI

// Independent value grid, moving time strip and cursor. Cursor motion never
// invalidates the underlying chart or the SwiftUI dashboard.
struct TrendPlot: NSViewRepresentable {
  let series: PlotSeries?
  let request: HistoryIdentity
  let onChange: (AirRange) -> Void
  @Environment(\.colorScheme) private var scheme
  @Environment(\.airReduceMotion) private var reduce

  func makeNSView(context: Context) -> TrendNSView { TrendNSView() }
  func updateNSView(_ view: TrendNSView, context: Context) {
    view.onChange = onChange
    view.update(series, request: request, dark: scheme == .dark, reduce: reduce)
  }
  static func dismantleNSView(_ view: TrendNSView, coordinator: ()) {
    view.stop()
  }
}

enum PlotText {
  static let time = date("HH:mm")
  static let second = date("HH:mm:ss")
  static let exact = date("MM/dd  HH:mm:ss")
  static let hour = date("M/d HH:mm")
  static let day = date("M/d")
  private static func date(_ format: String) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.timeZone = .autoupdatingCurrent
    f.dateFormat = format
    return f
  }
  static func attributed(
    _ text: String, size: CGFloat = 11.5, bold: Bool = false, color: NSColor = .airQuiet
  ) -> NSAttributedString {
    NSAttributedString(
      string: text,
      attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: bold ? .semibold : .regular),
        .foregroundColor: color,
      ])
  }
}

struct ChartLayout {
  let data: PlotSeries
  let area: CGRect
  let start: Date
  let duration: TimeInterval
  init(_ series: PlotSeries, bounds: CGRect, preview: AirRange? = nil) {
    data = series
    duration = preview?.seconds ?? series.duration
    start =
      preview.map { ($0.fixedEnd ?? series.end).addingTimeInterval(-$0.seconds) } ?? series.start
    let margin: CGFloat = series.decimals == 3 ? 51 : 44
    area = CGRect(
      x: margin, y: 11, width: max(1, bounds.width - margin - 11),
      height: max(1, bounds.height - 41))
  }
  func x(_ date: Date) -> CGFloat {
    area.minX + date.timeIntervalSince(start) / duration * area.width
  }
  func date(_ x: CGFloat) -> Date {
    start.addingTimeInterval(duration * min(1, max(0, (x - area.minX) / area.width)))
  }
  func y(_ value: Double) -> CGFloat {
    let scale = data.scale
    return area.maxY - (value - scale.lowerBound) / (scale.upperBound - scale.lowerBound)
      * area.height
  }
  func location(_ p: HistoryPoint) -> CGPoint { CGPoint(x: x(p.date), y: y(p.value)) }
}

private final class PlotCursorView: NSView {
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  var layoutInfo: ChartLayout?
  var position: Date? {
    didSet { if position == nil { stopDisplayLink() } }
  }
  var refit: PlotScaleMotion? {
    didSet { if refit == nil { stopDisplayLink() } }
  }
  private var link: CADisplayLink?

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { stopDisplayLink() }
  }

  private func stopDisplayLink() {
    link?.invalidate()
    link = nil
  }

  @objc private func followRefit(_ sender: CADisplayLink) {
    needsDisplay = true
    guard position != nil, window?.isVisible == true, let refit, CACurrentMediaTime() < refit.end
    else {
      stopDisplayLink()
      return
    }
  }
  var index: Int?
  var locked = false
  var guideX: CGFloat?
  private var tipBelow = false
  var selectionStart: Date?
  override func draw(_ dirtyRect: NSRect) {
    guard let g = layoutInfo, let date = position else { return }
    let metric = g.data.metric
    let color = metric.accent
    let point = index.flatMap { g.data.points.indices.contains($0) ? g.data.points[$0] : nil }
    var center = point.map { g.location($0) } ?? CGPoint(x: g.x(date), y: g.area.midY)
    // If a pointer enters before the refit finishes, its dot follows the
    // actual projection. There is no display link during ordinary panning.
    if let refit, let point, CACurrentMediaTime() < refit.end {
      center.y = g.area.minY + refit.at(CACurrentMediaTime()).y(point.value, height: g.area.height)
      if link == nil, window?.isVisible == true {
        let display = displayLink(target: self, selector: #selector(followRefit(_:)))
        display.add(to: .main, forMode: .common)
        link = display
      }
    }
    let markerX = locked ? center.x : guideX ?? center.x
    if let first = selectionStart {
      let delta = markerX - g.x(first)
      let region = CGRect(
        x: min(g.x(first), markerX), y: g.area.minY, width: abs(delta), height: g.area.height)
      color.withAlphaComponent(0.12).setFill()
      region.fill()
      color.withAlphaComponent(0.55).setStroke()
      NSBezierPath.strokeLine(
        from: NSPoint(x: g.x(first), y: g.area.minY), to: NSPoint(x: g.x(first), y: g.area.maxY))
    }
    let rule = NSBezierPath()
    rule.move(to: NSPoint(x: markerX, y: g.area.minY))
    rule.line(to: NSPoint(x: markerX, y: g.area.maxY))
    if !locked { rule.setLineDash([3, 3], count: 2, phase: 0) }
    rule.lineWidth = 1
    color.withAlphaComponent(0.65).setStroke()
    rule.stroke()
    if point != nil {
      color.withAlphaComponent(0.16).setFill()
      NSBezierPath(ovalIn: CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20)).fill()
      let dot = NSBezierPath(
        ovalIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
      color.setFill()
      dot.fill()
      NSColor.airPanel.setStroke()
      dot.lineWidth = 2
      dot.stroke()
    }
    let when = PlotText.exact.string(from: point?.date ?? date)
    let source: String
    switch point?.source {
    case .cloud: source = "  ·  云端"
    case .localMinute: source = "  ·  本机分钟"
    default: source = ""
    }
    let stamp = PlotText.attributed(when + source, size: 11, color: .airQuiet)
    let text = point.map { metric.display($0.value) + " " + metric.unit } ?? "暂无采样"
    let value = PlotText.attributed(text, size: 15, bold: true, color: .airInk)
    let width = max(stamp.size().width, value.size().width) + 24 + (locked ? 12 : 0)
    // Follow the hand continuously even with sparse PM samples. The dot,
    // value and timestamp stay attached to the nearest real measurement.
    let x = min(bounds.maxX - width - 2, max(2, markerX - width / 2))
    if center.y < 73 { tipBelow = true } else if center.y > bounds.maxY - 73 { tipBelow = false }
    let y = tipBelow ? max(3, bounds.maxY - 63) : 3
    let tip = NSBezierPath(
      roundedRect: NSRect(x: x, y: y, width: width, height: 59), xRadius: 11, yRadius: 11)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.15)
    shadow.shadowBlurRadius = 9
    shadow.shadowOffset = NSSize(width: 0, height: -2)
    shadow.set()
    NSColor.airPanel.setFill()
    tip.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.airLine.setStroke()
    tip.lineWidth = 0.8
    tip.stroke()
    stamp.draw(at: NSPoint(x: x + 12, y: y + 8))
    value.draw(at: NSPoint(x: x + 12, y: y + 28))
    if locked {
      let pin = NSBezierPath(ovalIn: NSRect(x: x + width - 15, y: y + 13, width: 5, height: 5))
      color.setFill()
      pin.fill()
    }
  }
}

private final class EmptyPlotLabel: NSTextField {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class TrendNSView: NSView {
  var onChange: ((AirRange) -> Void)?
  private var data: PlotSeries?
  private var windowRange = AirRange.current
  private var mouseTracking: NSTrackingArea?
  private var pointer: CGPoint?
  private var pinchScale = 1.0
  private var pinchAnchor: CGFloat?
  private var mouseOrigin: NSPoint?
  private var wasLocked: Date?
  private var latestAppearance: Bool?
  private var panRange: AirRange?
  private var liveEdge: Date?
  // A nil fixedEnd is a command to resume live data. A preview still needs
  // the actual time at the right edge, even while coming from a fixed date.
  private var displayedRange: AirRange? {
    guard let panRange, panRange.followsNow, let liveEdge else { return panRange }
    return AirRange(seconds: panRange.seconds, fixedEnd: liveEdge)
  }
  private var settle: Timer?
  private var horizontal: Bool?
  private var sentRange: AirRange?
  private var refreshAfterPan: (PlotSeries, HistoryIdentity, Bool, Bool)?
  private let ribbon = PlotRibbon(frame: .zero)
  private let adjacent = PlotNeighbors()
  private var grid: ChartLayout?
  private let empty = EmptyPlotLabel(labelWithString: "这段时间没有采样\n左右滑动查看其他时段，或返回最新记录。")
  private let overlay = PlotCursorView()
  override var acceptsFirstResponder: Bool { true }
  override var isFlipped: Bool { true }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    ribbon.frame = bounds
    ribbon.autoresizingMask = [.width, .height]
    addSubview(ribbon)
    empty.alignment = .center
    empty.font = .systemFont(ofSize: 13)
    empty.textColor = .airQuiet
    empty.isHidden = true
    addSubview(empty)
    adjacent.onReady = { [weak self] in self?.redrawStrip() }
    overlay.wantsLayer = true
    overlay.autoresizingMask = [.width, .height]
    overlay.frame = bounds
    addSubview(overlay)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityHelp("左右方向键逐点查看，按回车返回实时。按住 Shift 拖动可放大区间。")
  }
  required init?(coder: NSCoder) { nil }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let mouseTracking { removeTrackingArea(mouseTracking) }
    let tracker = NSTrackingArea(
      rect: .zero,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(tracker)
    mouseTracking = tracker
  }

  func stop() {
    invalidateGesture()
    overlay.refit = nil
    adjacent.reset()
    ribbon.reset()
    onChange = nil
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    redrawStrip(refreshClock: true)
    needsDisplay = true
    overlay.needsDisplay = true
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    redrawStrip(refreshClock: true)
  }

  override func layout() {
    super.layout()
    empty.frame = CGRect(x: 0, y: bounds.midY - 19, width: bounds.width, height: 38)
    guard let data else { return }
    let next = ChartLayout(data, bounds: bounds)
    guard next.area != overlay.layoutInfo?.area else { return }
    overlay.layoutInfo = next
    grid = next
    redrawStrip(refreshClock: true)
    overlay.needsDisplay = true
    needsDisplay = true
  }

  private func invalidateGesture() {
    settle?.invalidate()
    settle = nil
    horizontal = nil
    pinchAnchor = nil
    panRange = nil
    liveEdge = nil
    sentRange = nil
    refreshAfterPan = nil
    mouseOrigin = nil
    pointer = nil
  }

  func update(_ result: PlotSeries?, request: HistoryIdentity, dark: Bool, reduce: Bool) {
    let window = request.window
    let sameMetric = request.metric == data?.metric
    // A live update, or an older answer arriving between two swipes, must
    // never move the time origin underneath the user's fingers.
    if sameMetric, settle != nil || pinchAnchor != nil,
      window == windowRange || window == sentRange
    {
      if let result { refreshAfterPan = (result, request, dark, reduce) }
      return
    }
    guard let series = result else {
      if !sameMetric {
        invalidateGesture()
        adjacent.reset()
        ribbon.reset()
        empty.isHidden = true
        clear()
        data = nil
        grid = nil
        overlay.layoutInfo = nil
        needsDisplay = true
      } else if window != windowRange && window != sentRange {
        invalidateGesture()
        clear()
      }
      return
    }
    let motionChanged = ribbon.reduceMotion != reduce
    guard series.id != data?.id || dark != latestAppearance || panRange != nil || motionChanged
    else { return }
    ribbon.reduceMotion = reduce
    if reduce { layer?.removeAnimation(forKey: "signal") }
    let changed = !sameMetric || window != windowRange
    let inMotion = sameMetric && sentRange == window
    let restyle = dark != latestAppearance
    if changed || panRange != nil {
      invalidateGesture()
      clear()
    }
    latestAppearance = dark
    let replace = data?.id != series.id
    data = series
    windowRange = window
    if replace { adjacent.set(series, device: request.device) }
    grid = ChartLayout(series, bounds: bounds)
    overlay.layoutInfo = grid
    redrawStrip(
      refreshClock: (changed && !inMotion) || restyle || motionChanged,
      animateScale: sameMetric && (inMotion || !changed) && !restyle)
    if let pos = overlay.position, pos >= series.start && pos <= series.end {
      if overlay.locked {
        inspect(date: pos, allowGap: true)
      } else if let pointer {
        inspect(pointer)
      }
    } else {
      clear()
    }
    needsDisplay = true
    overlay.needsDisplay = true
    setAccessibilityLabel(
      series.metric.presentation.name + "历史曲线，" + String(series.samples.count) + " 次采样")
    if changed && !reduce && self.window != nil && !inMotion {
      let fade = CATransition()
      fade.duration = 0.17
      fade.type = .fade
      fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
      layer?.add(fade, forKey: "signal")
    }
  }

  private func redrawStrip(refreshClock: Bool = false, animateScale: Bool = true) {
    guard let data, let grid else { return }
    let noData = data.points.isEmpty && panRange == nil
    empty.isHidden = !noData
    ribbon.isHidden = noData
    guard !noData else {
      ribbon.reset()
      overlay.refit = nil
      return
    }
    if expandScaleIfNeeded() { return }
    ribbon.rebuild(
      grid, pages: adjacent.pages, preview: displayedRange, refreshClock: refreshClock,
      animateScale: animateScale)
    overlay.refit = ribbon.scaling.motion
  }

  /// Keep the y axis fixed unless a newly visible neighbour would fall off
  /// the chart. Grow it at most once per new extreme, then refit on release.
  private func expandScaleIfNeeded() -> Bool {
    guard let data, let grid, let range = displayedRange else { return false }
    let end = range.fixedEnd ?? data.end
    let from = end.addingTimeInterval(-range.seconds)
    var lo = grid.data.samples.count > 0 ? grid.data.samples.min : Double.infinity
    var hi = grid.data.samples.count > 0 ? grid.data.samples.max : -Double.infinity
    for (i, page) in adjacent.pages where page.count > 0 {
      let start = data.start.addingTimeInterval(Double(i) * data.duration)
      guard start < end, start.addingTimeInterval(data.duration) > from else { continue }
      // A spike in the hidden part of a prefetched page must not resize a
      // flat or quiet trace on the first pixel of a swipe.
      let scale = grid.data.scale
      guard page.min < scale.lowerBound || page.max > scale.upperBound,
        page.points.contains(where: {
          $0.date >= from && $0.date <= end && !scale.contains($0.value)
        })
      else { continue }
      lo = min(lo, page.min)
      hi = max(hi, page.max)
    }
    guard lo.isFinite, hi.isFinite,
      lo < grid.data.scale.lowerBound || hi > grid.data.scale.upperBound
    else {
      return false
    }
    let fit = PlotSeries(
      metric: data.metric, start: data.start, end: data.end,
      samples:
        HistoryWindow(
          points: data.points, count: max(1, data.samples.count), min: lo, max: hi,
          mean: data.samples.mean))
    let expanded = ChartLayout(fit, bounds: bounds)
    self.grid = expanded
    ribbon.rebuild(expanded, pages: adjacent.pages, preview: displayedRange, refreshClock: false)
    needsDisplay = true
    return true
  }

  private func clear() {
    overlay.locked = false
    overlay.guideX = nil
    overlay.position = nil
    overlay.index = nil
    overlay.selectionStart = nil
    overlay.needsDisplay = true
    setAccessibilityValue(nil)
  }
  private func inspect(date: Date, allowGap: Bool) {
    guard let g = overlay.layoutInfo else { return }
    let delta = max(1.5, 5 * g.data.duration / g.area.width)
    let idx = g.data.nearest(date, tolerance: allowGap ? delta : nil)
    let newDate = idx.map { g.data.points[$0].date } ?? date
    if overlay.index == idx && overlay.position == newDate { return }
    overlay.position = newDate
    overlay.index = idx
    overlay.needsDisplay = true
    if let index = idx {
      let reading = g.data.points[index]
      setAccessibilityValue(
        PlotText.exact.string(from: reading.date) + " " + g.data.metric.display(reading.value) + " "
          + g.data.metric.unit)
    } else {
      setAccessibilityValue("这段时间没有采样")
    }
  }

  private func inspect(_ pt: CGPoint, drag: Bool = false) {
    guard let g = overlay.layoutInfo, panRange == nil else { return }
    if !drag && !g.area.insetBy(dx: -4, dy: -5).contains(pt) {
      clear()
      return
    }
    let x = min(g.area.maxX, max(g.area.minX, pt.x))
    if overlay.guideX != x {
      overlay.guideX = x
      overlay.needsDisplay = true
    }
    inspect(date: g.date(x), allowGap: true)
  }
  private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
  override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
  override func mouseMoved(with event: NSEvent) {
    pointer = location(event)
    if !overlay.locked, let pointer { inspect(pointer) }
  }
  override func mouseExited(with event: NSEvent) {
    pointer = nil
    if !overlay.locked && mouseOrigin == nil { clear() }
  }
  override func mouseDown(with event: NSEvent) {
    guard let g = overlay.layoutInfo else { return }
    if panRange != nil {
      commitRange()
      return
    }
    let pos = location(event)
    guard g.area.insetBy(dx: -6, dy: -5).contains(pos) else {
      clear()
      return
    }
    window?.makeFirstResponder(self)
    if event.clickCount == 2 {
      clear()
      mouseOrigin = nil
      zoom(scale: 2, around: pos.x)
      return
    }
    mouseOrigin = pos
    wasLocked = overlay.locked ? overlay.position : nil
    overlay.locked = false
    overlay.selectionStart = event.modifierFlags.contains(.shift) ? g.date(pos.x) : nil
    inspect(pos, drag: true)
    overlay.needsDisplay = true
  }
  override func mouseDragged(with event: NSEvent) {
    guard mouseOrigin != nil else { return }
    inspect(location(event), drag: true)
  }
  override func mouseUp(with event: NSEvent) {
    defer {
      mouseOrigin = nil
      wasLocked = nil
    }
    guard let origin = mouseOrigin, let g = overlay.layoutInfo else { return }
    let pt = location(event)
    inspect(pt, drag: true)
    if let first = overlay.selectionStart {
      let last = g.date(pt.x)
      clear()
      if let range = AirRange.custom(from: min(first, last), to: max(first, last)) {
        onChange?(range)
      }
      return
    }
    let same = abs(origin.x - pt.x) < 3 && wasLocked != nil && wasLocked == overlay.position
    if same || overlay.index == nil {
      clear()
    } else {
      overlay.locked = true
      overlay.needsDisplay = true
    }
  }
  override func keyDown(with event: NSEvent) {
    guard let data, !data.points.isEmpty else {
      super.keyDown(with: event)
      return
    }
    switch event.keyCode {
    case 123, 124:
      let last = data.points.count - 1
      let start = overlay.index ?? (event.keyCode == 123 ? last + 1 : -1)
      let i = min(last, max(0, start + (event.keyCode == 123 ? -1 : 1)))
      overlay.locked = true
      inspect(date: data.points[i].date, allowGap: false)
      overlay.needsDisplay = true
    case 36, 53, 49: clear()
    default: super.keyDown(with: event)
    }
  }
  override func cancelOperation(_ sender: Any?) { clear() }

  private func zoom(scale: CGFloat, around x: CGFloat, preview: Bool = false) {
    guard let g = overlay.layoutInfo else { return }
    let seconds = max(60, min(AirRange.maximum, g.data.duration / scale))
    let fraction = min(1, max(0, (x - g.area.minX) / g.area.width))
    let end = g.date(x).addingTimeInterval((1 - fraction) * seconds)
    let next = AirRange(seconds: seconds, fixedEnd: min(Date(), end))
    previewRange(next)
    if !preview { commitRange() }
  }
  private func previewRange(_ value: AirRange?) {
    guard let data, let grid else { return }
    if panRange == nil {
      clear()
      layer?.removeAnimation(forKey: "signal")
    }
    panRange = value
    guard let value = displayedRange else {
      liveEdge = nil
      adjacent.follow(end: data.end)
      self.grid = overlay.layoutInfo
      redrawStrip()
      needsDisplay = true
      return
    }
    let end = value.fixedEnd ?? (windowRange.followsNow ? data.end : Date())
    let restored = adjacent.follow(end: end)
    if ribbon.isHidden || restored {
      redrawStrip()
      needsDisplay = true
    } else if !expandScaleIfNeeded() {
      ribbon.move(grid, preview: value)
    }
  }

  private func commitRange() {
    settle?.invalidate()
    settle = nil
    horizontal = nil
    guard let value = panRange else { return }
    if value != (sentRange ?? windowRange) {
      refreshAfterPan = nil
      sentRange = value
      onChange?(value)
    } else if let (result, key, dark, reduce) = refreshAfterPan {
      refreshAfterPan = nil
      update(result, request: key, dark: dark, reduce: reduce)
    } else if sentRange == nil {
      previewRange(nil)
    }
  }

  /// A single reschedulable timer covers wheel mice and the small gap between
  /// lifting two fingers and the system beginning the momentum phase.
  private func scheduleCommit(after delay: TimeInterval) {
    let deadline = Date(timeIntervalSinceNow: delay)
    if let settle {
      settle.fireDate = deadline
      return
    }
    let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.commitRange() }
    }
    settle = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  override func magnify(with event: NSEvent) {
    settle?.invalidate()
    settle = nil
    horizontal = nil
    if event.phase == .began || pinchAnchor == nil {
      pinchAnchor = location(event).x
      pinchScale = 1
    }
    pinchScale = max(0.05, pinchScale * (1 + event.magnification))
    if event.phase == .cancelled {
      pinchAnchor = nil
      previewRange(nil)
    } else if let x = pinchAnchor {
      let ended = event.phase == .ended || event.phase.isEmpty
      if ended { pinchAnchor = nil }
      zoom(scale: pinchScale, around: x, preview: !ended)
    }
  }

  override func scrollWheel(with event: NSEvent) {
    guard let g = overlay.layoutInfo, g.area.width > 1 else {
      super.scrollWheel(with: event)
      return
    }
    let x = event.scrollingDeltaX
    let y = event.scrollingDeltaY
    let phased = !event.phase.isEmpty || !event.momentumPhase.isEmpty
    if event.phase.contains(.began) || !phased { horizontal = nil }
    if event.phase.contains(.cancelled) || event.momentumPhase.contains(.cancelled) {
      if horizontal == true { commitRange() }
      horizontal = nil
      return
    }
    if horizontal == nil && (x != 0 || y != 0) {
      horizontal = abs(x) >= abs(y) && x != 0
    }
    guard horizontal == true else {
      super.scrollWheel(with: event)
      return
    }
    if x != 0 {
      let seconds = panRange?.seconds ?? windowRange.seconds
      let boundary = liveEdge ?? (windowRange.followsNow ? g.data.end : Date())
      let base = panRange.map { $0.fixedEnd ?? boundary } ?? g.data.end
      let delta = x * (event.hasPreciseScrollingDeltas ? 1 : 22)
      let end = base.addingTimeInterval(-delta / g.area.width * seconds)
      let next = AirRange(seconds: seconds, fixedEnd: end >= boundary ? nil : end)
      if next != (panRange ?? windowRange) {
        liveEdge = boundary
        previewRange(next)
      }
    }
    if event.momentumPhase.contains(.ended) {
      commitRange()
    } else if panRange != nil {
      // A pause with fingers still down is not the end of a trackpad
      // gesture. The long timeout only covers a lost terminal event.
      scheduleCommit(after: event.phase.contains(.ended) ? 0.055 : phased ? 1.2 : 0.12)
    }
  }
}

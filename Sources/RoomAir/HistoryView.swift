import AirCore
import SwiftUI

struct HistoryView: View {
  @ObservedObject var timeline: AirTimeline
  let device: String?
  let compact: Bool
  let low: Bool
  @Binding var calendarOpen: Bool
  var revision = 0
  var lastCloud: Date?
  @Environment(\.airReduceMotion) private var reduce
  @LocalState private var showHelp = false
  @Namespace private var periodMarker
  @LocalState private var waiting = false
  // Keep only the three figures during a short local query after a swipe.
  // Never carry them to a different target or past the loading indicator.
  private struct Statistics {
    let min, mean, max: Double
    init(_ samples: HistoryWindow) {
      min = samples.min
      mean = samples.mean
      max = samples.max
    }
  }
  @LocalState private var transitioning: (HistoryIdentity, Statistics)?

  private var key: HistoryIdentity? { timeline.key(device) }
  private var accent: Color { timeline.selected.presentation.tint }
  private var range: AirRange { timeline.range }
  private var shown: PlotSeries? { timeline.series(for: key) }
  private var usable: PlotSeries? { shown.flatMap { $0.points.isEmpty ? nil : $0 } }
  private var pad: CGFloat { compact ? 15 : 22 }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Text("历史曲线").font(.system(size: compact ? 15 : 17, weight: .semibold))
          .fixedSize(horizontal: true, vertical: true)
        Button {
          showHelp.toggle()
        } label: {
          Image(systemName: "questionmark.circle").font(.system(size: 13)).frame(
            width: 24, height: 24)
        }.buttonStyle(AirButtonStyle()).foregroundStyle(Color.quiet)
          .help("曲线操作说明").accessibilityLabel("曲线操作说明")
          .popover(isPresented: $showHelp) { PlotHelp() }
        Spacer(minLength: 0)
        periodStrip
      }.padding(.bottom, low ? 8 : 12)
      navigator
        .padding(.bottom, low ? 6 : 14)
      Group {
        if key == nil {
          notice("还没有连接设备", "连接后，本机将保存有效读数。", icon: "sensor")
        } else if timeline.hasError(for: key) {
          notice("无法读取本地历史", "请检查本机磁盘空间和访问权限。", icon: "internaldrive.badge.exclamationmark")
        } else if let key {
          ZStack {
            TrendPlot(series: shown, request: key) { next in
              if let usable, !reduce, range.seconds == next.seconds {
                transitioning = (
                  HistoryIdentity(device: key.device, metric: key.metric, window: next),
                  Statistics(usable.samples)
                )
              } else {
                transitioning = nil
              }
              timeline.range = next
            }
            .id(key.device).frame(maxWidth: .infinity, maxHeight: .infinity)
            if waiting && shown == nil {
              ProgressView().controlSize(.small).accessibilityLabel("正在读取本地历史")
            }
          }
          .task(id: shown == nil) {
            waiting = false
            guard shown == nil else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            if !Task.isCancelled { waiting = true }
          }
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .transaction { $0.animation = nil }
      stats.padding(.top, low ? 6 : 13)
    }
    .padding(.horizontal, pad).padding(.top, low ? 14 : 20).padding(.bottom, low ? 13 : 18)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color.airSurface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 21, style: .continuous)
        .stroke(Color.airDivider.opacity(0.72), lineWidth: 0.8).allowsHitTesting(false)
    )
    .shadow(color: .black.opacity(0.028), radius: 10, y: 4)
    .onChange(of: shown?.id) { _, id in if id != nil { transitioning = nil } }
    .task(id: RangeUpdate(key: key, revision: revision)) {
      await timeline.load(key, revision: revision)
    }
  }

  private var periodStrip: some View {
    Group {
      if compact {
        Menu {
          ForEach(AirPeriod.allCases) { period in
            Button {
              choosePeriod(period)
            } label: {
              if range.period == period {
                Label(period.title, systemImage: "checkmark")
              } else {
                Text(period.title)
              }
            }
          }
          Divider()
          Button("自选时间…") { calendarOpen = true }
        } label: {
          Text(range.period?.title ?? "自选时间")
        }.frame(width: 108).controlSize(.large).help("选择时间跨度")
      } else {
        HStack(spacing: 1) {
          ForEach(AirPeriod.allCases) { period in
            let on = range.period == period
            Button {
              choosePeriod(period)
            } label: {
              Text(period.title)
                .font(.system(size: 12.5, weight: on ? .semibold : .medium))
                .foregroundStyle(on ? Color.ink : Color.quiet)
                .frame(minWidth: 55, minHeight: 27)
                .background {
                  if on {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                      .fill(Color.airSurface)
                      .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
                      .matchedGeometryEffect(id: "period", in: periodMarker)
                  }
                }.contentShape(Rectangle())
            }
            .buttonStyle(AirButtonStyle(radius: 8))
            .accessibilityAddTraits(on ? .isSelected : [])
          }
        }
        .padding(3)
        .background(
          Color.airSidebar.opacity(0.85), in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
      }
    }.disabled(device == nil)
  }

  private var navigator: some View {
    HStack(spacing: 3) {
      navigationButton("chevron.left", "上一时段") {
        choose(range.previous(at: shown?.end ?? Date()))
      }
      Button {
        calendarOpen.toggle()
      } label: {
        HStack(spacing: 7) {
          Image(systemName: "calendar").font(.system(size: 12.5, weight: .medium))
          Text(spanTitle)
            .font(.system(size: 12.5, weight: .medium))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
        }.padding(.horizontal, 5).frame(height: 27)
      }
      .buttonStyle(AirButtonStyle())
      .help("按日期和时间选取记录")
      .popover(isPresented: $calendarOpen) {
        let end = shown?.end ?? range.fixedEnd ?? Date()
        TimeRangeEditor(first: end.addingTimeInterval(-range.seconds), last: end, onChange: choose)
      }
      navigationButton("chevron.right", "下一时段") { choose(range.next(at: Date())) }
        .disabled(range.followsNow)
      Spacer(minLength: 1)
      if range.followsNow, let shown, shown.points.isEmpty, let lastCloud,
        lastCloud < shown.start
      {
        Button {
          choose(
            AirRange(seconds: range.seconds, fixedEnd: min(Date(), lastCloud.addingTimeInterval(5)))
          )
        } label: {
          Label(compact ? "云端" : "查看上次同步", systemImage: "icloud")
            .font(.system(size: 12, weight: .medium)).foregroundStyle(accent)
            .padding(.horizontal, 7).frame(height: 26)
        }.buttonStyle(AirButtonStyle()).help("跳到已同步记录的最后一分钟")
      }
      if let s = usable, let a = s.points.first, let b = s.points.last,
        b.date.timeIntervalSince(a.date) > 0,
        b.date.timeIntervalSince(a.date) < s.duration * 0.55, !compact
      {
        Button {
          let now = Date()
          let width = max(60, b.date.timeIntervalSince(a.date) * 1.08)
          let end = min(now, b.date.addingTimeInterval(width * 0.04))
          choose(AirRange(seconds: width, fixedEnd: end))
        } label: {
          Label("聚焦数据", systemImage: "arrow.up.left.and.down.right.magnifyingglass")
            .padding(.horizontal, 7).frame(height: 26)
        }.buttonStyle(AirButtonStyle()).help("放大有记录的时段")
      }
      if !range.followsNow || range.period == nil {
        Button {
          latest()
        } label: {
          Label("最新", systemImage: "arrow.uturn.forward")
            .font(.system(size: 12, weight: .medium)).foregroundStyle(accent)
            .padding(.horizontal, 8).frame(height: 26)
            .background(accent.opacity(0.09), in: Capsule())
        }.buttonStyle(AirButtonStyle(radius: 13)).help("返回最新记录")
      } else if !compact, let s = usable {
        Text(sampleLabel(s.samples)).font(.system(size: 12))
          .monospacedDigit().lineLimit(1).help(sourceDetail(s.samples))
      }
    }.frame(height: 27).foregroundStyle(Color.quiet).disabled(device == nil)
  }

  private func sampleLabel(_ samples: HistoryWindow) -> String {
    let format =
      samples.directCount == 0 ? "分钟记录" : samples.directCount < samples.count ? "直连与分钟记录" : "直连"
    return "\(format)  ·  \(samples.count) 条"
  }

  private func sourceDetail(_ samples: HistoryWindow) -> String {
    return
      "局域网直连 \(samples.directCount) 条，云端 \(samples.cloudCount) 条，本机分钟记录 \(samples.localMinuteCount) 条"
  }

  private func navigationButton(_ icon: String, _ name: String, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 11, weight: .semibold)).frame(
        width: 26, height: 26)
    }.buttonStyle(AirButtonStyle()).help(name).accessibilityLabel(name)
  }

  private static let clock: DateFormatter = formatter("HH:mm")
  private static let day: DateFormatter = formatter("M月d日")
  private static let full: DateFormatter = formatter("MM/dd HH:mm")
  private static let seconds: DateFormatter = formatter("HH:mm:ss")
  private static func formatter(_ format: String) -> DateFormatter {
    let df = DateFormatter()
    df.locale = Locale(identifier: "zh_CN")
    df.timeZone = .autoupdatingCurrent
    df.dateFormat = format
    return df
  }
  private var spanTitle: String {
    let end = shown?.end ?? range.fixedEnd ?? Date()
    let start = end.addingTimeInterval(-range.seconds)
    if Calendar.current.isDate(start, inSameDayAs: end) {
      let day = Calendar.current.isDateInToday(end) ? "今天" : Self.day.string(from: start)
      let f = range.seconds < 1200 ? Self.seconds : Self.clock
      return "\(day)  \(f.string(from:start)) – \(f.string(from:end))"
    }
    return Self.full.string(from: start) + " – " + Self.full.string(from: end)
  }

  private func choose(_ next: AirRange) {
    guard next != range else { return }
    withAnimation(reduce ? nil : .smooth(duration: 0.23)) {
      timeline.range = next
    }
  }
  private func latest() {
    choose(AirRange(seconds: range.period?.seconds ?? 3600, fixedEnd: nil))
  }
  private func choosePeriod(_ p: AirPeriod) {
    choose(AirRange(seconds: p.seconds, fixedEnd: range.fixedEnd))
  }

  private func notice(_ title: String, _ note: String, icon: String) -> some View {
    VStack(spacing: 7) {
      Image(systemName: icon).font(.system(size: 21)).foregroundStyle(accent)
      Text(title).font(.headline)
      Text(note).foregroundStyle(Color.quiet).font(.callout).multilineTextAlignment(.center)
    }
  }

  private var stats: some View {
    let holding =
      shown == nil && !waiting && !timeline.hasError(for: key) && key == transitioning?.0
    let item = usable.map { Statistics($0.samples) } ?? (holding ? transitioning?.1 : nil)
    return VStack(spacing: low ? 10 : 16) {
      Rectangle().fill(Color.airDivider).frame(height: 0.7)
      HStack(spacing: 0) {
        stat("最低", system: "arrow.down.right", value: item?.min)
        separator
        stat("平均", system: "waveform.path", value: item?.mean, average: true)
        separator
        stat("最高", system: "arrow.up.right", value: item?.max)
      }
    }
  }
  private var separator: some View {
    Rectangle().fill(Color.airDivider).frame(width: 0.7, height: low ? 32 : 39)
  }
  private func stat(_ label: String, system: String, value: Double?, average: Bool = false)
    -> some View
  {
    let metric = timeline.selected
    let string =
      value.map { v in
        average && metric.precision == "%.0f" ? String(format: "%.1f", v) : metric.display(v)
      } ?? "—"
    return VStack(spacing: low ? 4 : 6) {
      HStack(spacing: 5) {
        Image(systemName: system).font(.system(size: 11, weight: .medium))
        Text(label)
      }.font(.system(size: 12.5)).foregroundStyle(Color.quiet)
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        ReadingNumber(string).font(
          .system(size: low || compact ? 18 : 21, weight: .semibold, design: .rounded)
        )
        Text(metric.unit).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.quiet)
      }.lineLimit(1).minimumScaleFactor(0.68)
    }.frame(maxWidth: .infinity)
      .accessibilityElement(children: .combine)
  }
}

private struct TimeRangeEditor: View {
  @Environment(\.dismiss) private var dismiss
  @LocalState private var start: Date
  @LocalState private var end: Date
  let onChange: (AirRange) -> Void
  init(first: Date, last: Date, onChange: @escaping (AirRange) -> Void) {
    let calendar = Calendar.current
    _start = LocalState(
      initialValue: calendar.dateInterval(of: .minute, for: first)?.start ?? first)
    _end = LocalState(initialValue: calendar.dateInterval(of: .minute, for: last)?.start ?? last)
    self.onChange = onChange
  }
  var body: some View {
    let available = AirRange.custom(from: start, to: end)
    VStack(alignment: .leading, spacing: 15) {
      Text("自选时间").font(.title3.weight(.semibold))
      DatePicker(
        "开始", selection: $start, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
      DatePicker(
        "结束", selection: $end, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
      Text("选择 1 分钟至 30 天的时间范围。").font(.callout)
        .foregroundStyle(available == nil ? Color.airWarning : Color.quiet)
      HStack {
        Button("最近一小时") {
          onChange(.current)
          dismiss()
        }
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("查看") {
          if let available {
            onChange(available)
            dismiss()
          }
        }
        .keyboardShortcut(.defaultAction).disabled(available == nil)
      }
    }.padding(20).frame(width: 340)
      .environment(\.locale, Locale(identifier: "zh_CN"))
  }
}

private struct PlotHelp: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      Text("查看历史").font(.headline)
      helper("cursorarrow", "悬停或拖动查看测量时间和数值。")
      helper("pin", "单击锁定读数，左右键逐点查看，按 Esc 解除。")
      helper("plus.magnifyingglass", "双击或捏合缩放，按住 Shift 拖选一段时间。")
      helper("calendar", "点击日期选时段，或在曲线上横向滑动。")
      Text("近 24 小时优先看直连细节，空缺分钟用云端读数补齐。更早每分钟保留一条，有云端读数时优先采用。没有读数的分钟留空。")
        .font(.callout).lineSpacing(3).foregroundStyle(Color.quiet)
      Text("长时段绘图保留高低点。混合两种频率时，先算每分钟均值，再对有读数的分钟取平均。")
        .font(.callout).lineSpacing(3).foregroundStyle(Color.quiet)
    }.frame(width: 293, alignment: .leading).padding(19)
  }
  private func helper(_ icon: String, _ text: String) -> some View {
    HStack(alignment: .top, spacing: 9) {
      Image(systemName: icon).frame(width: 17).foregroundStyle(Color.lake)
      Text(text).fixedSize(horizontal: false, vertical: true)
    }
  }
}

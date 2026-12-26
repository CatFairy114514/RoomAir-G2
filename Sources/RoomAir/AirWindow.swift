import AirCore
import SwiftUI

struct Dashboard: View {
  @ObservedObject var model: DashboardModel
  @StateObject private var timeline: AirTimeline
  @Environment(\.airReduceMotion) private var reduce
  @LocalState private var calendarOpen = false
  @LocalState private var infoOpen = false
  @Namespace private var selection
  init(model: DashboardModel, timeline: AirTimeline? = nil) {
    self.model = model
    _timeline = StateObject(
      wrappedValue: timeline
        ?? AirTimeline())
  }
  private var metric: Metric { timeline.selected }
  private var device: String? { AirTimeline.device(for: model) }
  private var updateKey: HomeUpdate {
    HomeUpdate(
      device: device, metrics: model.metrics, recorded: model.recordedAt,
      revision: model.archive.revision)
  }
  private var tint: Color { metric.presentation.tint }
  private var connected: Bool { device != nil && model.observation != nil && !model.offline }

  var body: some View {
    GeometryReader { box in
      let small = box.size.width < 830
      let low = box.size.height < 635
      let rail =
        small
        ? max(165, min(213, box.size.width * 0.28)) : min(297, max(236, box.size.width * 0.265))
      let margin: CGFloat = small ? 14 : box.size.width < 960 ? 21 : 29
      let mainWidth = box.size.width - rail - margin * 2
      HStack(spacing: 0) {
        sidebar(width: rail, height: box.size.height)
          .frame(width: rail)
          .frame(maxHeight: .infinity)
          .background(Color.airSidebar)
        Rectangle().fill(Color.airDivider).frame(width: 0.7)
        VStack(spacing: 0) {
          hero(width: mainWidth + margin * 2 - 0.7, compact: small, low: low)
            .frame(height: heroHeight(box.size.height, low: low))
          if model.offline { alert.padding(.bottom, 10).padding(.horizontal, margin) }
          HistoryView(
            timeline: timeline, device: device, compact: mainWidth < 566,
            low: low || model.offline, calendarOpen: $calendarOpen,
            revision: model.archive.revision,
            lastCloud: model.offline ? model.archive.sync?.latestSample : nil
          )
          .padding(.horizontal, margin)
          footer(compact: mainWidth < 490, low: low)
            .padding(.horizontal, margin + 4)
            .frame(height: low ? 38 : 53)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.airBase)
      }
      .foregroundStyle(Color.ink)
    }
    .ignoresSafeArea(.container, edges: .top)
    .background(Color.airBase.ignoresSafeArea())
    .onReceive(NotificationCenter.default.publisher(for: .airHistoryAction)) { event in
      guard model.sheet == nil, let choice = event.object as? Int else { return }
      if choice == -1 && device != nil { calendarOpen.toggle() }
      if choice == 0 { timeline.range = .current }
      if model.metrics.indices.contains(choice - 1) { select(model.metrics[choice - 1]) }
    }
    .sheet(item: $model.sheet) { sheet in
      if sheet == .settings {
        SettingsView(model: model)
      } else if sheet == .health {
        CloudHealthView(model: model)
      } else {
        ConnectView(model: model)
      }
    }
    .task(id: updateKey) { await timeline.reloadHour(updateKey) }
    .onChange(of: model.deviceID) { _, _ in timeline.resetDevice() }
    .onChange(of: model.metrics) { _, metrics in
      if !metrics.contains(metric) { timeline.selected = .co2 }
    }
  }

  private func heroHeight(_ height: CGFloat, low: Bool) -> CGFloat {
    if model.offline { return low ? 139 : min(185, height * 0.245) }
    return max(155, min(242, height * 0.294))
  }

  private func select(_ m: Metric) {
    guard timeline.selected != m else { return }
    infoOpen = false
    withAnimation(reduce ? nil : .smooth(duration: 0.29)) { timeline.selected = m }
  }

  private func sidebar(width: CGFloat, height: CGFloat) -> some View {
    let narrow = width < 218
    let short = height < 635
    let sidePad: CGFloat = narrow ? 9 : 14
    let count = CGFloat(model.metrics.count)
    let spacing: CGFloat = short ? 3 : 5
    let titleHeight: CGFloat = short ? 101 : 128
    let baseHeight: CGFloat = short ? 62 : 77
    let available = height - titleHeight - baseHeight - (count - 1) * spacing - 6
    let row = max(short ? 56 : 62, min(96, floor(available / count)))
    return VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: short ? 6 : 9) {
        HStack(alignment: .center, spacing: 7) {
          Text("我的房间").font(.system(size: narrow ? 19 : 23, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.75)
          Spacer(minLength: 0)
          connection(narrow: narrow)
        }
        if !short {
          HStack(spacing: 5) {
            if model.showingCloud, let date = model.archive.sync?.latestSample {
              Text("云端采样 " + ArchiveStatus.time(date)).monospacedDigit()
            } else if let date = model.observation?.requestDate {
              Text("最后读取")
              Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                .monospacedDigit()
            } else {
              Text(device == nil ? "等待连接大金 G2" : "等待有效读数")
            }
          }.font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(1)
        }
        Spacer(minLength: 1)
        HStack {
          Text(model.offline ? "上次读数" : "实时读数")
          Spacer()
          if !narrow { Text("近 1 小时") }
        }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.quiet)
      }.padding(.horizontal, sidePad + 6)
        .padding(.top, short ? 34 : 40).padding(.bottom, 9).frame(height: titleHeight)
      let list = VStack(spacing: spacing) {
        ForEach(model.metrics, id: \.self) { m in
          let active = m == metric
          Button {
            select(m)
          } label: {
            MetricLine(
              model: model, metric: m, series: timeline.hour(for: m, device: device),
              width: width - 2 * sidePad, height: row, active: active
            )
            .frame(height: row)
            .background {
              if active {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                  .fill(Color.airSurface)
                  .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                      .stroke(m.presentation.tint.opacity(0.17), lineWidth: 0.85)
                  )
                  .shadow(color: .black.opacity(0.05), radius: 5, y: 2)
                  .matchedGeometryEffect(id: "highlight", in: selection)
              }
            }
            .contentShape(Rectangle())
          }.buttonStyle(AirButtonStyle(radius: 15))
            .accessibilityAddTraits(active ? .isSelected : [])
            .help("查看\(m.presentation.name)历史曲线")
        }
      }.padding(.horizontal, sidePad).padding(.vertical, 3)
      if available < row * count {
        ScrollView { list }
      } else {
        list
      }
      Spacer(minLength: 0)
      settingsRow(narrow: narrow)
        .padding(.horizontal, sidePad).frame(height: baseHeight)
    }
  }

  private func connection(narrow: Bool) -> some View {
    let color = model.offline ? Color.airWarning : connected ? Color.lake : Color.quiet
    return HStack(spacing: 5) {
      Circle().fill(color).frame(width: 6, height: 6)
      Text(model.status).font(.system(size: narrow ? 11 : 12, weight: .medium)).lineLimit(1)
    }
    .padding(.horizontal, narrow ? 6 : 9).padding(.vertical, 5)
    .foregroundStyle(color).background(color.opacity(0.1), in: Capsule()).fixedSize()
  }

  private func settingsRow(narrow: Bool) -> some View {
    Button {
      model.sheet = .settings
    } label: {
      HStack(spacing: narrow ? 7 : 10) {
        if !narrow {
          Image(systemName: "gearshape").font(.system(size: 18, weight: .medium))
            .foregroundStyle(Color.quiet).frame(width: 34, height: 34)
            .background(Color.airSurface.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
        }
        VStack(alignment: .leading, spacing: 3) {
          Text("设置")
            .font(.system(size: 14, weight: .semibold))
          Text(device == nil ? "连接大金 G2" : narrow ? "同步与设备" : "外观、同步与设备")
            .font(.system(size: 11.5)).foregroundStyle(Color.quiet)
        }.lineLimit(1)
        Spacer(minLength: 2)
        Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium))
          .foregroundStyle(Color.quiet)
      }.padding(.horizontal, 10).padding(.vertical, 9)
        .contentShape(Rectangle())
    }.buttonStyle(AirButtonStyle(radius: 12))
      .accessibilityLabel("设置").help("设置   ⌘,")
  }

  private func hero(width: CGFloat, compact: Bool, low: Bool) -> some View {
    let style = metric.presentation
    let pad: CGFloat = compact ? 18 : 34
    let panel = min(430, max(258, width * (compact ? 0.54 : 0.48)))
    let tight = panel < 315
    let artWidth = width - panel - pad
    return ZStack(alignment: .leading) {
      LinearGradient(
        colors: [tint.opacity(0.065), Color.airBase.opacity(0)],
        startPoint: .top, endPoint: .bottom)
      TimelineView(.periodic(from: .now, by: 1)) { clock in
        let tile = model.tile(for: metric, at: clock.date)
        let capped = metric == .co2 && tile.number == "3000" && !tile.stale
        ZStack(alignment: .leading) {
          Group {
            if let rating = tile.rating {
              MetricArtwork(metric: metric, value: rating.value)
            } else {
              Image(systemName: style.icon)
                .font(.system(size: compact ? 54 : 75, weight: .light))
                .foregroundStyle(Color.quiet.opacity(0.24))
                .frame(maxHeight: .infinity)
            }
          }
          .frame(width: artWidth, alignment: .center)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
          .allowsHitTesting(false).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: low ? 3 : 7) {
            HStack(spacing: tight ? 5 : 7) {
              Image(systemName: style.icon)
                .font(.system(size: low || tight ? 16 : 19, weight: .medium))
                .foregroundStyle(tint).frame(width: tight ? 20 : 24)
              Text(style.name).font(.system(size: low || tight ? 17 : 20, weight: .semibold))
                .contentTransition(.opacity).fixedSize()
              Button {
                infoOpen.toggle()
              } label: {
                Image(systemName: "info.circle").font(.system(size: 14))
                  .foregroundStyle(Color.quiet).frame(width: 21, height: 23)
              }.buttonStyle(AirButtonStyle()).help("读数与分档说明").accessibilityLabel("读数说明")
              Spacer(minLength: 0)
              HStack(spacing: 5) {
                if !capped || !tight {
                  Image(systemName: tile.stale ? "clock.badge.exclamationmark" : "clock")
                  Text(tile.note).monospacedDigit()
                }
                if capped {
                  Text(tight ? "已达发布上限" : "· 已达发布上限").foregroundStyle(Color.airWarning)
                }
              }.foregroundStyle(tile.stale && device != nil ? Color.airWarning : Color.quiet)
                .font(.system(size: tight || low ? 11.5 : 12.5)).lineLimit(1).minimumScaleFactor(
                  0.83
                )
                .help(tile.note)
            }
            ReadingGuide(metric: metric, tile: tile, compact: tight, low: low, infoOpen: $infoOpen)
              .popover(isPresented: $infoOpen) {
                ReadingDetails(model: model, metric: metric)
              }
          }.frame(width: panel, alignment: .leading)
            .padding(.leading, pad).padding(.top, low ? 17 : 22)
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .clipped()
  }

  private var alert: some View {
    HStack(spacing: 10) {
      Image(systemName: model.paused ? "lock.fill" : "wifi.slash")
      Text(model.showingCloud ? "未能直连，显示上次同步的云端读数。" : model.failure ?? "连接已中断，保留上次读数。").lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 2)
      Button("重新连接") {
        model.sheet = .setup
      }.buttonStyle(.plain).fontWeight(.semibold).fixedSize()
    }.font(.system(size: 12.5)).foregroundStyle(Color.airWarning)
      .padding(.horizontal, 12).padding(.vertical, 9)
      .background(Color.airWarning.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
  }

  @ViewBuilder private func footer(compact: Bool, low: Bool) -> some View {
    HStack(spacing: 6) {
      if model.storageProblem {
        Label("本机写入失败，请检查磁盘和权限", systemImage: "exclamationmark.triangle")
          .foregroundStyle(Color.airWarning)
      } else if device == nil {
        Button("连接设备") { model.sheet = .setup }.foregroundStyle(Color.lake)
      } else if model.archive.maintenanceFailed {
        Label("历史整理失败，原始读数已保留", systemImage: "exclamationmark.triangle")
          .foregroundStyle(Color.airWarning)
      } else if !connected || model.recordedAt == nil {
        Label(model.showingCloud ? "云端快照" : "本机历史可查", systemImage: "clock")
      } else {
        Label("局域网直连", systemImage: "network")
        if !compact { Text("·  每 5 秒读取") }
      }
      Spacer(minLength: 2)
      if device != nil && model.health.cloudIssue != .unconfigured {
        Button {
          model.sheet = .health
        } label: {
          Label(model.health.finding.kind.title, systemImage: model.health.finding.symbol)
            .foregroundStyle(model.health.finding.alert ? Color.airWarning : Color.lake)
            .padding(.vertical, 5).padding(.horizontal, 4)
        }.buttonStyle(AirButtonStyle()).help(model.health.finding.detail + "\n查看云端健康")
      }
      if device != nil && (!compact || model.health.cloudIssue == .unconfigured) {
        Button {
          model.sheet = .settings
        } label: {
          Label(
            model.archive.summary,
            systemImage: model.archive.needsAttention
              ? "exclamationmark.icloud" : "icloud.and.arrow.down"
          )
          .foregroundStyle(model.archive.needsAttention ? Color.airWarning : Color.lake)
          .padding(.vertical, 5).padding(.horizontal, 6)
        }.buttonStyle(AirButtonStyle()).help(
          [model.archive.detail, model.archive.coverageNote, "打开同步设置"]
            .compactMap { $0 }.joined(separator: "\n"))
      }
      if low, !compact, !model.showingCloud, let d = model.observation?.requestDate {
        Text(d, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
          .monospacedDigit().help("最后成功读取")
      }
      if let signal = model.observation?.snapshot.rssi, connected, !compact {
        Image(systemName: "wifi")
        Text("\(signal) dBm").monospacedDigit()
      } else if device != nil && !compact && !connected {
        Image(systemName: "wifi.slash")
        Text("未直连")
      }
    }.font(.system(size: 12, weight: .medium)).foregroundStyle(Color.quiet)
      .lineLimit(1).minimumScaleFactor(0.8)
  }
}

private struct MetricLine: View {
  @ObservedObject var model: DashboardModel
  let metric: Metric
  let series: PlotSeries?
  let width: CGFloat
  let height: CGFloat
  let active: Bool
  var body: some View {
    let style = metric.presentation
    let narrow = width < 200
    let dense = width < 244
    // Keep the complete label (particularly TVOC) even at the narrowest width.
    let sparkWidth = min(width * 0.29, width - (dense ? 162 : 190))
    TimelineView(.periodic(from: .now, by: 1)) { clock in
      let tile = model.tile(for: metric, at: clock.date)
      HStack(spacing: dense ? 4 : 8) {
        VStack(alignment: .leading, spacing: height < 68 ? 2 : 6) {
          HStack(spacing: dense ? 4 : 6) {
            Image(systemName: style.icon).font(.system(size: 14, weight: .semibold))
              .frame(width: dense ? 15 : 17).foregroundStyle(style.tint)
            Text(style.name).font(.system(size: dense ? 12 : 13, weight: .medium))
              .foregroundStyle(active ? Color.ink : Color.quiet)
              .lineLimit(1).fixedSize()
            if let rating = tile.rating {
              LevelBadge(band: rating.band, narrow: dense)
                .help(
                  "\(rating.band.label) · \(metric.interval(rating.band)) \(metric.unit)"
                )
            } else if tile.number != nil {
              Text(tile.stale ? "上次" : "未评估").font(.system(size: 11)).foregroundStyle(Color.quiet)
            }
          }.frame(height: 19)
          HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let number = tile.number {
              ReadingNumber(number)
                .font(
                  .system(
                    size: narrow || height < 65 ? 21 : 24, weight: .semibold, design: .rounded)
                )
              Text(metric.unit).font(.system(size: 11.5, weight: .medium)).foregroundStyle(
                Color.quiet)
            } else {
              Text(tile.note).font(.system(size: 12.5)).frame(height: 23)
            }
          }.foregroundStyle(tile.stale ? Color.quiet : Color.ink)
            .lineLimit(1).minimumScaleFactor(0.75)
            .help(tile.note).accessibilityHint(tile.note)
        }
        Spacer(minLength: 0)
        if !narrow, let series, !series.points.isEmpty {
          Sparkline(series: series).equatable()
            .frame(
              width: sparkWidth,
              height: height < 65 ? 24 : 31
            )
            .opacity(model.offline ? 0.46 : 1)
        }
      }
    }.padding(.horizontal, narrow ? 10 : dense ? 12 : 15)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct Sparkline: View, Equatable {
  let series: PlotSeries
  static func == (lhs: Self, rhs: Self) -> Bool { lhs.series.id == rhs.series.id }
  var body: some View {
    let color = series.metric.presentation.tint
    Canvas { canvas, size in
      let low = series.samples.min
      let high = series.samples.max
      let values = series.points
      guard !values.isEmpty else { return }
      let scale = max(0.0001, high - low)
      func position(_ point: HistoryPoint) -> CGPoint {
        let x = point.date.timeIntervalSince(series.start) / series.duration * (size.width - 4) + 2
        let y =
          high == low ? size.height * 0.5 : (size.height - 6) * (high - point.value) / scale + 3
        return CGPoint(x: x, y: y)
      }
      var path = Path()
      let interval = max(1, Int((size.width - 4) * 1.2))
      var lastColumn = -1
      var minY = CGFloat.infinity
      var maxY = -CGFloat.infinity
      var last: CGPoint?
      var began: CGPoint?
      func flush() {
        guard let first = began, let end = last else { return }
        let middle = CGPoint(x: (first.x + end.x) / 2, y: (minY + maxY) / 2)
        path.addLine(to: middle)
        began = nil
        minY = .infinity
        maxY = -.infinity
      }
      for i in values.indices {
        let point = values[i]
        let pt = position(point)
        let column = Int((pt.x / size.width) * CGFloat(interval))
        let newRun = i == 0 || values[i - 1].segment != point.segment
        if newRun || lastColumn != column { flush() }
        if newRun {
          path.move(to: pt)
          if i == values.count - 1 || values[i + 1].segment != point.segment {
            canvas.fill(
              Path(ellipseIn: CGRect(x: pt.x - 1, y: pt.y - 1, width: 2, height: 2)),
              with: .color(color))
          }
        }
        if began == nil { began = pt }
        minY = min(minY, pt.y)
        maxY = max(maxY, pt.y)
        lastColumn = column
        last = pt
      }
      flush()
      canvas.stroke(
        path, with: .color(color),
        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
      if let last {
        canvas.fill(
          Path(ellipseIn: CGRect(x: last.x - 2.15, y: last.y - 2.15, width: 4.3, height: 4.3)),
          with: .color(color))
      }
    }.accessibilityHidden(true)
  }
}

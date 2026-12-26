import AirCore
import SwiftUI

/// A read-only view of the application-owned recorder. The only async I/O
/// here is the small local history chart, and only while the panel is open.
struct StatusSummary: View {
  @ObservedObject var model: DashboardModel
  var open: (Metric?) -> Void
  var quit: () -> Void
  var health: () -> Void = {}
  @LocalState private var reader = HistoryReader()
  @LocalState private var history: PlotSeries?
  @LocalState private var historyDevice: String?
  private var device: String? { AirTimeline.device(for: model) }
  private var key: HomeUpdate {
    HomeUpdate(
      device: device, metrics: [.co2], recorded: model.recordedAt,
      revision: model.archive.revision)
  }
  static func durationText(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds))
    switch s {
    case ..<60: return "\(s) 秒"
    case ..<3600: return "\(s / 60) 分"
    case ..<86400: return "\(s / 3600) 小时 \(s / 60 % 60) 分"
    default: return "\(s / 86400) 天 \(s / 3600 % 24) 小时"
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      TimelineView(.periodic(from: .now, by: 1)) { frame in
        VStack(spacing: 0) {
          title(frame.date)
          hero(model.tile(for: .co2, at: frame.date))
            .padding(.horizontal, 12).padding(.bottom, 6)
          ForEach(model.metrics.filter { $0 != .co2 }, id: \.self) { metric in
            reading(metric, model.tile(for: metric, at: frame.date))
          }
        }
      }
      if model.deviceID != nil && model.health.cloudIssue != .unconfigured {
        HealthSummary(model: model, open: health)
          .padding(.horizontal, 12).padding(.top, 8)
      }
      Divider().padding(.horizontal, 18).padding(.top, 9)
      HStack(spacing: 10) {
        Button {
          open(nil)
        } label: {
          Label("打开主窗口", systemImage: "macwindow")
            .font(.system(size: 13, weight: .medium))
            .frame(maxWidth: .infinity, minHeight: 33)
            .foregroundStyle(Color.airSurface)
            .background(Color.ink, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }.buttonStyle(.plain)
        Button(action: quit) {
          Label("退出", systemImage: "power").font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 11).frame(height: 33)
            .foregroundStyle(Color.quiet)
            .background(
              Color.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }.buttonStyle(AirButtonStyle(radius: 10)).help("退出室内空气并停止采集")
      }.padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 15)
    }
    .frame(width: 340)
    .fixedSize(horizontal: true, vertical: true)
    .foregroundStyle(Color.ink)
    .background(Color.airBase)
    .task(id: key) { await loadChart(key) }
  }

  private func title(_ now: Date) -> some View {
    let stale = model.observation.map { now.timeIntervalSince($0.baseDate) >= 20 } ?? true
    let running =
      !model.offline && !model.paused && !model.storageProblem && !stale
      && model.recording?.isCurrent(at: now) == true
    let elapsed = model.recording?.duration ?? 0
    let status =
      model.storageProblem
      ? "保存异常"
      : running
        ? "已连续记录 " + Self.durationText(elapsed)
        : model.status == "在线" ? "等待读数" : model.status
    return HStack(spacing: 7) {
      Text("室内空气").font(.system(size: 16, weight: .semibold))
      Spacer()
      Circle().fill(running ? Color.lake : Color.airWarning).frame(width: 6, height: 6)
      Text(status).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.82)
        .foregroundStyle(running ? Color.lake : Color.airWarning)
    }
    .frame(height: 47).padding(.horizontal, 18)
  }

  private func hero(_ tile: TileState) -> some View {
    Button {
      open(.co2)
    } label: {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 7) {
            Text("二氧化碳").font(.system(size: 12.5, weight: .medium))
            if let rating = tile.rating { LevelBadge(band: rating.band, narrow: true) }
          }
          HStack(alignment: .firstTextBaseline, spacing: 5) {
            number(tile, size: 33)
            if tile.number != nil {
              Text("ppm").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.quiet)
            }
          }
        }
        Spacer(minLength: 0)
        if let plot = shownChart, !plot.points.isEmpty {
          VStack(alignment: .trailing, spacing: 6) {
            Sparkline(series: plot).equatable().frame(width: 111, height: 36)
            Text("近 1 小时").font(.system(size: 10.5)).foregroundStyle(Color.quiet)
          }
        } else {
          Image(systemName: "wind").font(.system(size: 28, weight: .medium))
            .foregroundStyle(Color.lake.opacity(0.55)).padding(.trailing, 8)
        }
      }
      .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 87)
      .background(
        LinearGradient(
          colors: [Color.lake.opacity(0.095), Color.lake.opacity(0.025)],
          startPoint: .topLeading, endPoint: .bottomTrailing),
        in: RoundedRectangle(cornerRadius: 15, style: .continuous)
      )
      .background(Color.airSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 15, style: .continuous)
          .stroke(Color.lake.opacity(0.11), lineWidth: 0.8))
    }.buttonStyle(AirButtonStyle(radius: 15)).help("查看二氧化碳历史曲线")
  }

  private var shownChart: PlotSeries? {
    return device == historyDevice ? history : nil
  }

  private func reading(_ m: Metric, _ tile: TileState) -> some View {
    let info = m.presentation
    return Button {
      open(m)
    } label: {
      HStack(spacing: 7) {
        Image(systemName: info.icon).font(.system(size: 14, weight: .medium))
          .foregroundStyle(info.tint).frame(width: 20)
        Text(info.name).font(.system(size: 13, weight: .medium))
        Spacer(minLength: 1)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          number(tile, size: 16)
          if tile.number != nil {
            Text(m.unit).font(.system(size: 11)).foregroundStyle(Color.quiet)
          }
        }
        Group {
          if let rating = tile.rating {
            LevelBadge(band: rating.band, narrow: true)
          } else {
            Text(tile.stale && tile.number != nil ? "上次读数" : tile.note)
              .font(.system(size: 10.5)).foregroundStyle(Color.quiet)
              .lineLimit(1).minimumScaleFactor(0.8)
          }
        }.frame(width: 74, alignment: .trailing)
      }
      .padding(.horizontal, 9).frame(height: 34).contentShape(Rectangle())
    }.buttonStyle(AirButtonStyle(radius: 8))
      .help("查看\(info.name)历史曲线").padding(.horizontal, 10)
  }

  private func number(_ tile: TileState, size: CGFloat) -> some View {
    ReadingNumber(tile.number ?? "—")
      .font(.system(size: size, weight: .semibold, design: .rounded))
      .lineLimit(1).minimumScaleFactor(0.78)
      .foregroundStyle(tile.stale ? Color.quiet : Color.ink)
  }

  @MainActor private func loadChart(_ request: HomeUpdate) async {
    guard let id = request.device else { return }
    let end = Date()
    let start = end.addingTimeInterval(-3600)
    let s = try? await reader.window(deviceID: id, metric: .co2, from: start, to: end)
    guard !Task.isCancelled, device == id else { return }
    historyDevice = id
    history = s.map { PlotSeries(metric: .co2, start: start, end: end, samples: $0) }
  }
}

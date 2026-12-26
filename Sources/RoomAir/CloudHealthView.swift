import AirPrivacy
import AppKit
import SwiftUI

private func stamp(_ date: Date?) -> String {
  guard let date else { return "—" }
  return ArchiveStatus.time(date)
}

extension CloudHealth {
  fileprivate var tint: Color {
    if finding.alert { return .airWarning }
    switch finding.kind {
    case .current, .cloudOnly, .pending, .catchingUp: return .lake
    default: return .quiet
    }
  }

  fileprivate var queueLabel: String {
    guard let d = recentDevice(at: .now) else { return "待发未知" }
    return "待发 \(d.queued)/60"
  }
}

struct HealthSummary: View {
  @ObservedObject var model: DashboardModel
  let open: () -> Void
  private var state: CloudHealth { model.health }
  private var lastDownload: Date? {
    model.archive.sync?.followUp?.finished ?? model.archive.sync?.completed
  }

  var body: some View {
    Button(action: open) {
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 6) {
          Label(state.finding.kind.title, systemImage: state.finding.symbol)
            .font(.system(size: 13, weight: .semibold))
          Spacer(minLength: 3)
          if state.finding.alert {
            Text(state.queueLabel).font(.system(size: 11.5, weight: .medium))
          }
          Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(state.tint)
        Grid(horizontalSpacing: 18, verticalSpacing: 4) {
          GridRow {
            cell("直连读取", model.observation?.requestDate)
            cell("设备确认", state.device?.ack)
          }
          GridRow {
            cell("云端采样", state.cloudSample)
            cell("本机下载", lastDownload)
          }
        }
        if state.finding.alert {
          Text(state.finding.detail).font(.system(size: 11.5))
            .foregroundStyle(Color.airWarning).fixedSize(horizontal: false, vertical: true)
        }
      }
      .lineLimit(nil).monospacedDigit()
      .padding(.vertical, 10).padding(.horizontal, 12).frame(maxWidth: .infinity)
      .background(state.tint.opacity(0.078), in: RoundedRectangle(cornerRadius: 12))
      .contentShape(Rectangle())
    }.buttonStyle(AirButtonStyle(radius: 12)).help("查看上报队列、最近检查和异常提醒")
  }

  private func cell(_ title: String, _ date: Date?) -> some View {
    HStack(spacing: 3) {
      Text(title).foregroundStyle(Color.quiet)
      Spacer(minLength: 1)
      Text(stamp(date)).foregroundStyle(Color.ink)
    }
    .font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.8)
  }
}

struct CloudHealthView: View {
  @ObservedObject var model: DashboardModel
  @ObservedObject private var alerts: CloudAlerts
  @Environment(\.dismiss) private var dismiss
  @LocalState private var showDiagnostics = false
  private var state: CloudHealth { model.health }
  private var lastDownload: Date? {
    model.archive.sync?.followUp?.finished ?? model.archive.sync?.completed
  }

  init(model: DashboardModel) {
    self.model = model
    alerts = model.alerts
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        Text("云端健康").font(.system(size: 23, weight: .semibold))
        Spacer()
        if state.checking { ProgressView().controlSize(.small) }
        Button("刷新状态") { model.healthService.refresh() }
          .disabled(model.deviceID == nil || state.checking)
          .help("读取最新状态，不下载历史记录")
        Button("完成") { dismiss() }.buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
      }.controlSize(.large)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          overview
          timestamps
          notifications
          if let d = state.device { counters(d) }
          Text("Mac 休眠或应用退出时暂停检查。G2 仍会独立上云，Mac 恢复运行后自动核对。")
            .font(.system(size: 11.5)).foregroundStyle(Color.quiet)
            .fixedSize(horizontal: false, vertical: true)
        }.padding(.trailing, 5)
      }.scrollBounceBehavior(.basedOnSize)
    }
    .padding(22).frame(width: 504, height: 596)
    .background(Color.airBase).foregroundStyle(Color.ink).tint(.lake)
    .onExitCommand { dismiss() }
    .task { await alerts.refresh() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      Task { await alerts.refresh() }
    }
  }

  private var overview: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label(state.finding.kind.title, systemImage: state.finding.symbol)
          .font(.system(size: 16, weight: .semibold)).foregroundStyle(state.tint)
        Spacer()
        if state.configured {
          Text(state.queueLabel).font(.system(size: 13, weight: .medium)).monospacedDigit()
        }
      }
      if let d = state.recentDevice(at: .now) {
        GeometryReader { size in
          Capsule().fill(state.tint.opacity(0.14))
            .overlay(alignment: .leading) {
              Capsule().fill(state.tint).frame(width: size.size.width * CGFloat(d.queued) / 60)
            }
        }
        .frame(height: 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("上报队列").accessibilityValue("待发 \(d.queued) 条，容量 60 条")
      }
      Text(state.finding.detail)
        .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
      if state.configured && !state.finding.alert {
        Text("G2 每分钟采样，网络恢复后自动补发。Mac 关机也能上云。")
          .font(.system(size: 11.5)).foregroundStyle(Color.quiet)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let notice = state.notice {
        Text("最近提醒  ·  " + stamp(notice.date) + "  " + notice.kind.title)
          .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.quiet)
      }
    }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
      .background(state.tint.opacity(0.085), in: RoundedRectangle(cornerRadius: 14))
  }

  private var timestamps: some View {
    VStack(alignment: .leading, spacing: 10) {
      Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
        GridRow {
          time("直连读取", model.observation?.requestDate)
          time("设备采样", state.device?.sampled)
        }
        GridRow {
          time("设备确认", state.device?.ack)
          time("云端采样", state.cloudSample)
        }
        GridRow {
          time("云端核对", state.cloudAt)
          time("本机下载", lastDownload)
        }
      }
      Divider()
      Text("设备确认显示已收到回执的样本时间。通常每两分钟核对云端，每天下载历史。")
        .font(.system(size: 11.5)).foregroundStyle(Color.quiet).fixedSize(
          horizontal: false, vertical: true)
    }.padding(15).background(Color.airSurface, in: RoundedRectangle(cornerRadius: 14))
  }

  private func time(_ name: String, _ date: Date?) -> some View {
    HStack(spacing: 4) {
      Text(name).foregroundStyle(Color.quiet)
      Spacer(minLength: 0)
      Text(stamp(date)).monospacedDigit()
    }.font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
  }

  private func counters(_ d: Uplink) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text("本次开机").font(.system(size: 13.5, weight: .semibold))
        Spacer()
        Text((state.recentDevice(at: .now) == nil ? "上次读取 " : "设备核对 ") + stamp(state.deviceAt))
          .font(.system(size: 11.5)).foregroundStyle(Color.quiet)
      }
      HStack(spacing: 8) {
        counter("已确认", d.sent)
        counter("失败尝试", d.failed)
        counter("内存跳过", d.lowMemory)
        counter("满队丢弃", d.lost)
        counter("拒收", d.rejected)
      }
      if state.deviceIssue != nil || state.recentDevice(at: .now) == nil {
        Text(state.deviceIssue == .busy ? "设备正忙，暂时显示上次读数。" : "尚未更新队列，以上为上次读取的状态。")
          .foregroundStyle(Color.airWarning)
      }
      DisclosureGroup(isExpanded: $showDiagnostics) {
        diagnostics(d)
      } label: {
        HStack {
          Text("上报诊断")
          if let batch = d.batches, batch.rows > 0 {
            Spacer()
            Text("其中 \(batch.rows) 条通过批量补发确认")
              .font(.system(size: 11.5))
          }
        }
      }.font(.system(size: 12.5, weight: .medium))
    }
    .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Color.quiet)
    .padding(15).background(Color.airSurface, in: RoundedRectangle(cornerRadius: 14))
  }

  private func diagnostics(_ d: Uplink) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Text("同一条记录可能重试多次。失败次数按请求计算，补发成功后仍会保留。")
        .fixedSize(horizontal: false, vertical: true)
      if let batch = d.batches, batch.requests > 0 {
        HStack {
          Text("批量确认 \(batch.rows) 条  ·  成功 \(batch.confirmed)/\(batch.requests) 次")
          Spacer()
          Text("转为单条 \(batch.fallbacks) 次")
        }
        .help("有积压时每批最多 10 条，整批核对成功后才出队。接收端不支持或需单条核对时会自动切换。")
      }
      HStack {
        Text(
          d.sending ? "正在发送" : d.http == 0 ? "上次连接未完成" : d.http < 0 ? "尚未发送" : "上次响应 HTTP \(d.http)"
        )
        Spacer()
        if let reused = d.reused { Text("复用连接补发 \(reused) 条") }
      }
      if let connections = d.connectionErrors, let replies = d.replyErrors,
        let elapsed = d.elapsedMS,
        d.attempts > 0
      {
        HStack {
          Text("连接失败 \(connections) 次  ·  回执中断 \(replies) 次")
          Spacer()
          Text("上次耗时 \(Double(elapsed) / 1000, specifier: "%.1f") 秒")
        }
      }
      if let free = d.freeBytes, let block = d.blockBytes {
        HStack {
          Text("可用内存 \(free) B")
          Spacer()
          Text("最大连续块 \(block) B")
        }
      }
      if let split = d.splitSent, let low = d.lowBlock, let allocation = d.allocationFailures {
        Text("分块检查后已发 \(split) 条  ·  连续块不足 \(low) 次  ·  分配失败 \(allocation) 次")
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .font(.system(size: 11.5)).padding(.top, 6)
  }

  private func counter(_ label: String, _ value: Int) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text("\(value)").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.ink)
      Text(label)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private var notifications: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Label("故障提醒", systemImage: "bell").font(.system(size: 13.5, weight: .semibold))
        Spacer()
        switch alerts.permission {
        case .allowed:
          Toggle("系统通知", isOn: Binding(get: { alerts.enabled }, set: alerts.setEnabled))
            .toggleStyle(.switch).controlSize(.small)
        case .unknown:
          Button("开启系统通知") { alerts.setEnabled(true) }.disabled(alerts.requesting)
        case .denied: Text("系统通知未获允许").foregroundStyle(Color.airWarning)
        case .unavailable: Text("系统通知暂不可用").foregroundStyle(Color.quiet)
        }
      }
      Text("普通重试和补发保持静默。待发达到 45/60 条、持续停发或需要处理设备和权限问题时才提醒。系统通知可选。")
        .fixedSize(horizontal: false, vertical: true)
      if alerts.permission == .denied {
        Text("可在「系统设置 → 通知 → 室内空气」中允许通知。")
      } else if alerts.deliveryFailed {
        Text("上次系统通知未能送达，菜单栏提醒仍有效。").foregroundStyle(Color.airWarning)
      }
    }.font(.system(size: 12)).padding(15)
      .background(Color.airSurface, in: RoundedRectangle(cornerRadius: 14))
  }
}

import AppKit
import SwiftUI

struct SettingsView: View {
  @ObservedObject var model: DashboardModel
  @ObservedObject var preferences: AirPreferences
  @ObservedObject private var login: LoginItem
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var systemReduce
  @LocalState private var deviceOpen = false
  @LocalState private var healthOpen = false

  init(model: DashboardModel) {
    self.model = model
    preferences = model.preferences
    login = model.preferences.login
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        Text("设置").font(.system(size: 23, weight: .semibold))
        Spacer()
        Button("完成") { dismiss() }
          .buttonStyle(.borderedProminent).controlSize(.large)
          .keyboardShortcut(.defaultAction)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 13) {
          VStack(alignment: .leading, spacing: 9) {
            Text("外观").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.quiet)
            HStack(spacing: 12) {
              ForEach(AirAppearance.allCases) { item in
                appearanceCard(item)
              }
            }
          }
          VStack(spacing: 0) {
            row("sparkles", "界面动效", "数值、页面和曲线量程的过渡") {
              toggle("界面动效", $preferences.motion).disabled(systemReduce)
            }
            separator
            row("wind", "动态背景", "随实时读数变化的场景动画") {
              toggle("动态背景", $preferences.artwork).disabled(systemReduce)
            }
            if systemReduce {
              Text("系统已开启「减弱动态效果」，当前显示静态画面。")
                .font(.system(size: 12)).foregroundStyle(Color.quiet)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 45).padding(
                  .bottom, 10)
            }
            separator
            row("chart.xyaxis.line", "默认历史时段", "下次启动时使用") {
              Picker("默认历史时段", selection: $preferences.period) {
                ForEach(AirPeriod.allCases) { period in
                  Text(period == .half ? "30 分钟" : period.title).tag(period)
                }
              }.labelsHidden().frame(width: 106)
            }
          }.groupPanel()
          VStack(alignment: .leading, spacing: 0) {
            row(
              model.archive.needsAttention ? "exclamationmark.icloud" : "icloud.and.arrow.down",
              model.archive.localOnly ? "云端同步（可选）" : "每天同步一次", syncDetail
            ) {
              Button {
                model.historyService.requestSync(manual: true)
              } label: {
                HStack(spacing: 5) {
                  if model.archive.syncing { ProgressView().controlSize(.small) }
                  Text(model.archive.syncing ? "同步中" : model.archive.localOnly ? "检查配置" : "立即同步")
                }.frame(minWidth: 68)
              }.disabled(model.deviceID == nil || model.archive.syncing)
                .help("只下载新记录。上报有延迟时，稍后自动补读一次。")
            }
            if model.deviceID != nil {
              separator
              row(model.health.finding.symbol, "云端健康与提醒", model.health.finding.kind.title) {
                Button("查看详情") { healthOpen = true }.frame(minWidth: 68)
              }
            }
            if let note = model.archive.coverageNote {
              Label {
                VStack(alignment: .leading, spacing: 3) {
                  Text("截至最后一条云端记录，向前 24 小时").foregroundStyle(Color.quiet)
                  Text(note).foregroundStyle(Color.ink)
                }.fixedSize(horizontal: false, vertical: true)
              } icon: {
                Image(systemName: "chart.bar.xaxis").foregroundStyle(Color.lake)
              }
              .font(.system(size: 11.5))
              .padding(.horizontal, 21).padding(.bottom, 9)
            }
            separator
            Label(
              model.archive.maintenanceFailed
                ? "历史整理失败，已保留原始读数。请检查可用空间。"
                : "近 24 小时保留直连细节，更早每分钟留一条。",
              systemImage: model.archive.maintenanceFailed ? "exclamationmark.triangle" : "clock"
            )
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(model.archive.maintenanceFailed ? Color.airWarning : Color.quiet)
            .padding(.horizontal, 21).padding(.vertical, 8)
          }.groupPanel()
          VStack(spacing: 0) {
            row("power", "登录时自动启动", loginHint) {
              if login.state == .needsApproval || login.message != nil
                || login.state == .unavailable
              {
                Button("系统设置…") { login.openSettings() }
                  .help("打开系统设置里的登录项")
              } else {
                toggle("登录时自动启动", Binding(get: { login.state == .enabled }, set: login.setEnabled))
              }
            }
            separator
            Button {
              deviceOpen = true
            } label: {
              row(
                "sensor.fill", model.deviceID == nil ? "连接大金 G2" : "设备设置",
                "大金 G2  ·  " + model.status
              ) {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium))
                  .foregroundStyle(Color.quiet).padding(.trailing, 5)
              }.contentShape(Rectangle())
            }.buttonStyle(AirButtonStyle(radius: 12))
          }.groupPanel()
          Label("关窗后继续记录。休眠或退出期间漏掉的同步，下次运行时补上。", systemImage: "menubar.rectangle")
            .font(.system(size: 12)).foregroundStyle(Color.quiet)
        }.padding(.trailing, 5)
      }.scrollBounceBehavior(.basedOnSize)
    }
    .padding(.horizontal, 24).padding(.vertical, 20).frame(width: 484, height: 600)
    .background(Color.airBase).foregroundStyle(Color.ink).tint(.lake)
    .onExitCommand { dismiss() }
    .onAppear { login.refresh() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      login.refresh()
    }
    .sheet(isPresented: $healthOpen) { CloudHealthView(model: model) }
    .sheet(isPresented: $deviceOpen) {
      ConnectView(model: model)
    }
  }

  private var syncDetail: String {
    if model.deviceID == nil { return "连接设备后检查云端来源" }
    return model.archive.detail
  }

  private var loginHint: String {
    if let message = login.message { return message }
    switch login.state {
    case .needsApproval: return "请在系统登录项中允许「室内空气」"
    case .unavailable: return "系统尚未识别这份应用"
    case .off, .enabled: return "登录 Mac 后在菜单栏启动"
    }
  }

  private var separator: some View { Divider().padding(.leading, 56) }

  private func toggle(_ label: String, _ value: Binding<Bool>) -> some View {
    Toggle(label, isOn: value).labelsHidden().toggleStyle(.switch)
      .controlSize(.small).accessibilityLabel(label)
  }

  private func row<T: View>(
    _ symbol: String, _ title: String, _ detail: String, @ViewBuilder trailing: () -> T
  ) -> some View {
    HStack(spacing: 11) {
      Image(systemName: symbol).font(.system(size: 16, weight: .medium))
        .frame(width: 29, height: 29)
        .foregroundStyle(Color.lake)
        .background(
          Color.lake.opacity(0.085), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 13.5, weight: .medium))
        Text(detail).font(.system(size: 11.5)).foregroundStyle(Color.quiet)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 2)
      trailing()
    }.padding(.horizontal, 15).padding(.vertical, 9)
  }

  private func appearanceCard(_ choice: AirAppearance) -> some View {
    let active = preferences.appearance == choice
    return Button {
      preferences.appearance = choice
    } label: {
      VStack(spacing: 7) {
        ZStack {
          if choice == .system {
            sample(false)
            sample(true).mask(
              GeometryReader { geo in
                Rectangle().offset(x: geo.size.width * 0.5)
              })
          } else {
            sample(choice == .dark)
          }
        }.frame(height: 58).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.ink.opacity(0.12))
          )
          .padding(3)
          .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .stroke(active ? Color.lake : Color.clear, lineWidth: 2))
        HStack(spacing: 4) {
          if active { Image(systemName: "checkmark.circle.fill") }
          Text(choice.label)
        }.font(.system(size: 12.5, weight: active ? .semibold : .regular))
          .foregroundStyle(active ? Color.lake : Color.ink)
      }.frame(maxWidth: .infinity).contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(choice.label).accessibilityAddTraits(active ? .isSelected : [])
  }

  private func sample(_ dark: Bool) -> some View {
    Canvas { ctx, size in
      let w = size.width
      let h = size.height
      func box(
        _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ r: CGFloat, _ rgb: UInt
      ) {
        ctx.fill(
          Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: r),
          with: .color(Color(nsColor: NSColor(rgb: rgb))))
      }
      box(0, 0, w, h, 0, dark ? 0x181E26 : 0xFFFFFF)
      box(0, 0, w * 0.3, h, 0, dark ? 0x2B3340 : 0xE5EBF1)
      for i in 0...2 { box(7 + CGFloat(i) * 6, 7, 3.6, 3.6, 1.8, dark ? 0x65707F : 0xB1BECA) }
      for i in 0...2 {
        box(
          6, 17 + CGFloat(i) * 12, w * 0.30 - 12, 7, 3,
          dark ? (i == 0 ? 0x538682 : 0x414C5B) : (i == 0 ? 0xA0DCD3 : 0xCFD9E4))
      }
      box(w * 0.38, 10, w * 0.31, 5, 2.5, dark ? 0xDBE7F1 : 0x415265)
      box(w * 0.38, 20, w * 0.20, 3, 1.5, dark ? 0x687788 : 0xB1BECA)
      var path = Path()
      path.move(to: CGPoint(x: w * 0.38, y: 46))
      path.addCurve(
        to: CGPoint(x: w * 0.68, y: 37), control1: CGPoint(x: w * 0.55, y: 46),
        control2: CGPoint(x: w * 0.53, y: 24))
      path.addCurve(
        to: CGPoint(x: w * 0.93, y: 26), control1: CGPoint(x: w * 0.81, y: 48),
        control2: CGPoint(x: w * 0.80, y: 29))
      ctx.stroke(
        path, with: .color(Color(nsColor: NSColor(rgb: dark ? 0x68DBBF : 0x17897E))),
        style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
    }
  }
}

extension View {
  fileprivate func groupPanel() -> some View {
    background(Color.airSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(
          Color.airDivider.opacity(0.75), lineWidth: 0.7))
  }
}

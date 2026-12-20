import AirCore
import AirPrivacy
import SwiftUI

struct ConnectView: View {
  @ObservedObject var model: DashboardModel
  @Environment(\.dismiss) private var dismiss
  @LocalState private var input = ""
  @LocalState private var password = ""
  @LocalState private var identity: DeviceInfo?
  @LocalState private var pending: Task<Void, Never>?
  @LocalState private var message: String?
  @LocalState private var forgetting = false

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text(model.deviceID == nil ? "连接大金 G2" : "设备设置").font(.system(size: 23, weight: .semibold))
        Spacer()
        Button("取消") { cancel() }.buttonStyle(.plain).foregroundStyle(Color.quiet)
          .keyboardShortcut(.cancelAction)
      }
      if model.deviceID != nil, identity == nil {
        HStack(spacing: 14) {
          Image(systemName: "sensor.fill").font(.system(size: 20)).foregroundStyle(Color.lake)
            .frame(width: 44, height: 44).background(
              Color.lake.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
          VStack(alignment: .leading, spacing: 5) {
            HStack {
              Text("大金 G2").font(.headline)
              if let firmware = model.observation?.snapshot.version {
                Text("OpenIoT " + firmware).font(.callout).foregroundStyle(Color.quiet)
              }
            }
            Text(
              model.observation == nil
                ? "等待读取设备信息"
                : (model.observation?.snapshot.formaldehydePresent == true
                  ? "已识别甲醛扩展" : "当前未检出甲醛扩展")
            )
            .font(.callout).foregroundStyle(Color.quiet)
          }
          Spacer()
          Text(model.status).foregroundStyle(model.offline ? Color.airWarning : Color.lake)
        }.padding(14).background(Color.airSurface, in: RoundedRectangle(cornerRadius: 15))
      }
      VStack(alignment: .leading, spacing: 8) {
        Text("设备局域网地址").fontWeight(.medium)
        HStack {
          TextField("传感器的局域网 IPv4 地址", text: $input)
            .textFieldStyle(.roundedBorder).controlSize(.large)
            .disabled(identity != nil || pending != nil)
          if identity != nil {
            Button("修改") {
              identity = nil
              message = nil
              password = ""
            }
            .disabled(pending != nil)
          }
        }
        Text("完成 OpenIoT 配网后，从家庭路由器中找到设备的 IPv4 地址。")
          .font(.callout).foregroundStyle(Color.quiet)
      }
      if let identity {
        VStack(alignment: .leading, spacing: 8) {
          Label(
            "\(identity.hardwareModel)  ·  \(identity.variant)  ·  \(identity.version)",
            systemImage: "sensor.fill"
          ).foregroundStyle(Color.lake).font(.headline)
          Text("请在设备页面核对编号末六位  \(identity.deviceID.suffix(6).uppercased())")
            .monospacedDigit()
          if let id = model.deviceID, id != identity.deviceID {
            Text("将切换到另一台设备。原设备的密码会移除，历史会保留。")
              .foregroundStyle(Color.airWarning).font(.callout)
          }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.airSurface, in: RoundedRectangle(cornerRadius: 12))
        if identity.authRequired {
          SecureField("OpenIoT 管理密码", text: $password)
            .textFieldStyle(.roundedBorder).controlSize(.large).disabled(pending != nil)
        }
      }
      Label(
        "仅在可信家庭网络使用，设备使用明文 HTTP。连接成功后本机会记住地址。启用认证时，管理密码保存在钥匙串。",
        systemImage: "lock.shield"
      )
      .foregroundStyle(Color.quiet).font(.callout).lineSpacing(3).fixedSize(
        horizontal: false, vertical: true)
      if let message {
        Text(message).font(.callout).foregroundStyle(Color.airWarning)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        if model.deviceID != nil {
          Button("忘记设备", role: .destructive) { forgetting = true }
            .confirmationDialog(
              "移除设备地址和钥匙串中的密码？", isPresented: $forgetting, titleVisibility: .visible
            ) {
              Button("确认移除", role: .destructive) {
                do {
                  try model.forget()
                  dismiss()
                } catch { message = error.localizedDescription }
              }
              Button("取消", role: .cancel) {}
            } message: {
              Text("历史保留在这台 Mac，重新连接同一设备可继续查看。")
            }
        }
        Spacer()
        if pending != nil { ProgressView().controlSize(.small) }
        Button(identity == nil ? "读取设备信息" : "确认并连接", action: submit)
          .buttonStyle(.borderedProminent).tint(Color.lake).keyboardShortcut(.defaultAction)
          .disabled(input.isEmpty || (identity?.authRequired == true && password.isEmpty))
      }.controlSize(.large).disabled(pending != nil)
    }.padding(28).frame(width: 474)
      .background(Color.airBase).foregroundStyle(Color.ink)
      .onAppear { input = model.address }
      .onDisappear {
        pending?.cancel()
        password = ""
      }
  }

  private func cancel() {
    pending?.cancel()
    password = ""
    dismiss()
  }

  private func submit() {
    guard pending == nil else { return }
    guard let target = try? DeviceAddress(input) else {
      message = "请输入家庭局域网 IPv4 地址，传感器的局域网 IPv4 地址。"
      return
    }
    message = nil
    pending = Task { @MainActor in
      defer { pending = nil }
      do {
        if let identity {
          try await model.connect(target, info: identity, password: password)
          password = ""
          if !Task.isCancelled { dismiss() }
        } else {
          let info = try await model.identify(target)
          try Task.checkCancellation()
          identity = info
        }
      } catch is CancellationError {
        if !Task.isCancelled { message = "连接已中止，请重新核对设备。" }
      } catch {
        password = ""
        if error as? ConnectionIssue == .identityChanged { identity = nil }
        message = error.localizedDescription
      }
    }
  }
}

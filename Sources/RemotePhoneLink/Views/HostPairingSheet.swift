import SwiftUI

struct HostPairingSheet: View {
    @Bindable var model: AppModel

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(YQColor.primary)
                    .frame(width: 42, height: 42)
                    .background(
                        YQColor.primary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 4) {
                    Text("添加手机")
                        .font(.title2.weight(.bold))
                    Text("扫码确认一次，以后按设备身份自动恢复")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 18, height: 18)
                }
                    .buttonStyle(LinkDockIconButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .help("关闭")
            }
            .padding(24)
            .background(YQColor.canvas)

            Divider().overlay(YQColor.border)

            Group {
                switch model.hostPairingState {
                case .idle, .preparing:
                    preparingView
                case let .ready(invitation):
                    readyView(invitation)
                case let .paired(deviceName):
                    successView(deviceName: deviceName)
                case let .failed(message):
                    failureView(message: message)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
        }
        .frame(width: 690, height: 590)
        .background(YQColor.canvas)
        .task {
            if case .idle = model.hostPairingState {
                await model.beginHostPairing()
            } else if case .failed = model.hostPairingState {
                await model.beginHostPairing()
            }
        }
        .onDisappear {
            if !ProcessInfo.processInfo.arguments.contains("--pair-host") {
                model.cancelHostPairing()
            }
        }
    }

    private var preparingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
                .tint(YQColor.primary)
            Text("正在创建安全配对二维码…")
                .font(.headline)
            Text("Mac 正在局域网中启动一次性配对通道。")
                .foregroundStyle(.secondary)
        }
    }

    private func readyView(_ invitation: HostPairingInvitation) -> some View {
        HStack(alignment: .center, spacing: 36) {
            VStack(spacing: 12) {
                if let url = invitation.url,
                   let image = QRCodeRenderer.image(for: url.absoluteString) {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 238, height: 238)
                        .padding(15)
                        .background(
                            .white,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(YQColor.primary.opacity(0.28))
                        }
                        .shadow(color: .black.opacity(0.22), radius: 20, y: 7)
                        .accessibilityLabel("用于添加这台 Mac 的配对二维码")
                } else {
                    ContentUnavailableView("二维码生成失败", systemImage: "qrcode")
                        .frame(width: 268, height: 268)
                }

                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = max(0, Int(invitation.expiresAt.timeIntervalSince(context.date)))
                    Text("二维码将在 \(remaining) 秒后失效")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(remaining <= 20 ? Color.orange : Color.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 18) {
                Text("在手机上完成")
                    .font(.title3.weight(.semibold))
                pairingStep(number: 1, title: "打开手机端", detail: "先安装并打开“LinkDock”。")
                pairingStep(number: 2, title: "用系统相机扫码", detail: "LinkDock手机端无需相机权限，点击系统扫码结果即可。")
                pairingStep(number: 3, title: "核对并确认", detail: "手机会显示这台 Mac 的名称；确认后双方保存长期密钥。")

                Label("二维码含两分钟有效的一次性密钥，请勿转发。", systemImage: "lock.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("重新生成二维码") {
                    model.cancelHostPairing()
                    Task { await model.beginHostPairing() }
                }
                .buttonStyle(LinkDockIconButtonStyle())
            }
        }
    }

    private func successView(deviceName: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.green)
            Text("设备已安全添加")
                .font(.title.bold())
            Text("\(deviceName) 已记住这台 Mac。今后在同一局域网内会按设备身份发现，不依赖固定 IP 或动态端口。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            Button("完成") { dismiss() }
                .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
                .controlSize(.large)
        }
    }

    private func failureView(message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 54))
                .foregroundStyle(.orange)
            Text("暂时无法配对")
                .font(.title2.bold())
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 430)
            Button("重新生成") {
                Task { await model.beginHostPairing() }
            }
            .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
        }
    }

    private func pairingStep(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(number))
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(YQColor.primary, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

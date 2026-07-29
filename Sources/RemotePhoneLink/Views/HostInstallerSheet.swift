import SwiftUI

struct HostInstallerSheet: View {
    @Bindable var model: AppModel

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.app.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(YQColor.primary)
                    .frame(width: 42, height: 42)
                    .background(
                        YQColor.primary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 4) {
                    Text("获取LinkDock手机端")
                        .font(.title2.weight(.bold))
                    Text("通过当前局域网安全下载，无需重新插 USB")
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
                switch model.hostInstallerState {
                case .idle, .preparing:
                    preparingView
                case let .ready(invitation):
                    readyView(invitation)
                case let .failed(message):
                    failureView(message: message)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
        }
        .frame(width: 700, height: 600)
        .background(YQColor.canvas)
        .task {
            if case .idle = model.hostInstallerState {
                await model.beginHostInstallation()
            } else if case .failed = model.hostInstallerState {
                await model.beginHostInstallation()
            }
        }
        .onDisappear {
            model.cancelHostInstallation()
        }
    }

    private var preparingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
                .tint(YQColor.primary)
            Text("正在创建本地安装二维码…")
                .font(.headline)
            Text("Mac 只会在当前局域网开放一个短时、随机地址。")
                .foregroundStyle(.secondary)
        }
    }

    private func readyView(_ invitation: HostInstallerInvitation) -> some View {
        HStack(alignment: .center, spacing: 36) {
            VStack(spacing: 12) {
                if let image = QRCodeRenderer.image(for: invitation.url.absoluteString) {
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
                        .accessibilityLabel("用于安装手机端的本地二维码")
                } else {
                    ContentUnavailableView("二维码生成失败", systemImage: "qrcode")
                        .frame(width: 268, height: 268)
                }

                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = max(0, Int(invitation.expiresAt.timeIntervalSince(context.date)))
                    Text("本地下载链接将在 \(remaining) 秒后失效")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(remaining <= 60 ? Color.orange : Color.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 18) {
                Text("在手机上完成")
                    .font(.title3.weight(.semibold))
                installStep(number: 1, title: "用手机系统相机扫码", detail: "手机必须和 Mac 在同一 Wi-Fi；二维码不经过互联网。")
                installStep(number: 2, title: "下载并确认安装", detail: "Android 会显示系统安装确认。若提示未知来源，请只为当前浏览器临时允许。")
                installStep(number: 3, title: "打开LinkDock并完成配对", detail: "安装后回到 Mac 点击“添加手机”，确认这台 Mac 即可长期记住。")

                Label("下载链接只含随机令牌，不含设备身份或配对密钥。", systemImage: "lock.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Label("安装包大小：\(ByteCountFormatter.string(fromByteCount: Int64(invitation.packageSize), countStyle: .file))", systemImage: "shippingbox.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("重新生成二维码") {
                    Task { await model.beginHostInstallation() }
                }
                .buttonStyle(LinkDockIconButtonStyle())
            }
        }
    }

    private func failureView(message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 54))
                .foregroundStyle(.orange)
            Text("暂时无法准备手机端")
                .font(.title2.bold())
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 440)
            Button("重新准备") {
                Task { await model.beginHostInstallation() }
            }
            .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
        }
    }

    private func installStep(number: Int, title: String, detail: String) -> some View {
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

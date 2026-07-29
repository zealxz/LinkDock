import SwiftUI

struct RenameDeviceSheet: View {
    let currentName: String
    let modelName: String?
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool
    @State private var name: String

    init(
        currentName: String,
        modelName: String?,
        onSave: @escaping (String) -> Void
    ) {
        self.currentName = currentName
        self.modelName = modelName
        self.onSave = onSave
        _name = State(initialValue: currentName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("重命名设备", systemImage: "pencil")
                .font(.title2.bold())

            Text("给手机设置一个只在这台 Mac 上显示的名称。")
                .foregroundStyle(.secondary)

            TextField("设备名称", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(save)
                .onChange(of: name) { _, newValue in
                    if newValue.count > 32 { name = String(newValue.prefix(32)) }
                }

            if let modelName {
                Text("设备型号：\(modelName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("恢复默认名称") {
                    onSave("")
                    dismiss()
                }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                Button("保存") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 420)
        .onAppear { isFocused = true }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}

struct UnlockPhoneSheet: View {
    @Bindable var model: AppModel
    let serial: String
    var deviceName: String? = nil
    var connectionDescription: String? = nil
    var onUnlockSucceeded: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isCredentialFocused: Bool
    @State private var credential = ""
    @State private var preparationFeedback: String?
    @State private var submissionFeedback: String?
    @State private var isPreparingUnlock = false

    var body: some View {
        ZStack {
            LinkDockPalette.window
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(LinkDockPalette.accent)
                        .frame(width: 46, height: 46)
                        .background(
                            LinkDockPalette.accent.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )

                    VStack(alignment: .leading, spacing: 4) {
                        Text("输入锁屏密码解锁")
                            .font(.title2.weight(.bold))
                        Text("支持任意非空长度的英文字母和数字；安全画面黑屏不代表连接中断。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                if let deviceName {
                    HStack(spacing: 11) {
                        Image(systemName: "iphone.gen3")
                            .foregroundStyle(LinkDockPalette.accent)
                            .frame(width: 28, height: 34)
                            .background(
                                LinkDockPalette.accent.opacity(0.1),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(deviceName)
                                .font(.callout.weight(.semibold))
                            Text(connectionDescription ?? "已信任的本机解锁通道")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Label("本地安全", systemImage: "checkmark.shield.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LinkDockPalette.success)
                    }
                    .padding(12)
                    .background(
                        LinkDockPalette.panel,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(LinkDockPalette.border, lineWidth: 1)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("手机锁屏密码")
                        .font(.subheadline.weight(.semibold))

                    SecureField("英文字母或数字", text: $credential)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3.monospaced())
                        .focused($isCredentialFocused)
                        .privacySensitive()
                        .submitLabel(.done)
                        .accessibilityLabel("手机锁屏密码")
                        .accessibilityHint("输入英文字母或数字组成的锁屏密码后按回车解锁")
                        .accessibilityIdentifier("unlock-phone-credential")
                        .onSubmit(submit)
                        .onChange(of: credential) { _, newValue in
                            let sanitized = PINInputEncoder.sanitizedCredentialInput(newValue)
                            if sanitized != newValue { credential = sanitized }
                        }
                        .disabled(isPreparingUnlock || preparationFeedback != nil || model.isUnlocking)

                    Text("逐字符发送 Android 按键代码；提交后立即清空，不保存、不写日志。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if isPreparingUnlock {
                    feedbackRow(
                        "正在让手机显示锁屏密码输入界面…",
                        systemImage: "arrow.triangle.2.circlepath",
                        color: .secondary
                    )
                }

                if let preparationFeedback {
                    VStack(alignment: .leading, spacing: 10) {
                        feedbackRow(
                            preparationFeedback,
                            systemImage: "exclamationmark.triangle.fill",
                            color: LinkDockPalette.warning
                        )

                        Button("重新准备解锁界面") {
                            prepareUnlockSurface()
                        }
                        .buttonStyle(LinkDockIconButtonStyle())
                        .disabled(isPreparingUnlock)
                    }
                }

                if let submissionFeedback {
                    feedbackRow(
                        submissionFeedback,
                        systemImage: "exclamationmark.triangle.fill",
                        color: LinkDockPalette.warning
                    )
                }

                HStack(spacing: 10) {
                    Button("取消", role: .cancel) {
                        credential.removeAll(keepingCapacity: false)
                        dismiss()
                    }
                    .buttonStyle(LinkDockIconButtonStyle())

                    Spacer()

                    Button(unlockButtonTitle) {
                        submit()
                    }
                    .buttonStyle(LinkDockIconButtonStyle(isProminent: true))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("unlock-phone-submit")
                    .disabled(
                        isPreparingUnlock
                            || preparationFeedback != nil
                            || model.isUnlocking
                            || credential.isEmpty
                    )
                }
            }
            .padding(26)
        }
        .frame(width: 510)
        .task {
            prepareUnlockSurface()
        }
        .onDisappear {
            credential.removeAll(keepingCapacity: false)
        }
    }

    private var unlockButtonTitle: String {
        if isPreparingUnlock { return "正在准备…" }
        if model.isUnlocking { return "正在解锁…" }
        return "解锁"
    }

    private func feedbackRow(
        _ text: String,
        systemImage: String,
        color: Color
    ) -> some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
        }
        .font(.callout)
        .foregroundStyle(color)
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            color.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private func prepareUnlockSurface() {
        guard !isPreparingUnlock else { return }
        isPreparingUnlock = true
        preparationFeedback = nil
        submissionFeedback = nil

        Task {
            let message = await model.prepareUnlock(on: serial)
            guard !Task.isCancelled else { return }
            isPreparingUnlock = false
            preparationFeedback = message
            if message == nil {
                isCredentialFocused = true
            }
        }
    }

    private func submit() {
        guard !model.isUnlocking,
              !isPreparingUnlock,
              preparationFeedback == nil,
              PINInputEncoder.keyStrokes(for: credential) != nil
        else { return }

        let submittedCredential = credential
        credential.removeAll(keepingCapacity: false)
        submissionFeedback = nil
        Task {
            if let message = await model.unlockPhone(
                withCredential: submittedCredential,
                on: serial
            ) {
                submissionFeedback = message
                isCredentialFocused = true
            } else {
                onUnlockSucceeded?()
                dismiss()
            }
        }
    }
}

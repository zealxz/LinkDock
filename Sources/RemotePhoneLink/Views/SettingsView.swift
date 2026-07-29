import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @AppStorage(PreferenceKeys.streamProfile) private var streamProfile = StreamProfile.balanced.rawValue
    @AppStorage(PreferenceKeys.controlInputMode) private var controlInputMode = ControlInputMode.automatic.rawValue
    @AppStorage(PreferenceKeys.audioEnabled) private var audioEnabled = false
    @AppStorage(PreferenceKeys.clipboardSyncEnabled) private var clipboardSyncEnabled = false
    @AppStorage(PreferenceKeys.virtualDisplayEnabled) private var virtualDisplayEnabled = false
    @AppStorage(PreferenceKeys.uhidKeyboardEnabled) private var uhidKeyboardEnabled = false
    @AppStorage(PreferenceKeys.keepScreenAwake) private var keepScreenAwake = true
    @AppStorage(PreferenceKeys.appearanceMode) private var appearanceModeRawValue
        = AppearanceMode.system.rawValue

    var body: some View {
        TabView {
            ZStack {
                YQColor.canvas.ignoresSafeArea()

                Form {
                    Section {
                        Picker("外观主题", selection: $appearanceModeRawValue) {
                            ForEach(AppearanceMode.allCases) { mode in
                                Label(mode.title, systemImage: mode.systemImage)
                                    .tag(mode.rawValue)
                            }
                        }
                        .onChange(of: appearanceModeRawValue) { _, newValue in
                            (AppearanceMode(rawValue: newValue) ?? .system)
                                .applyToApplication()
                        }
                        Text("选择“跟随系统”时，LinkDock会在 macOS 切换明暗时自动同步。")
                            .font(YQFont.caption)
                            .foregroundStyle(YQColor.textSecondary)
                    } header: {
                        Label("外观", systemImage: "circle.lefthalf.filled")
                    }

                    Section {
                        Picker("默认画质", selection: $streamProfile) {
                            ForEach(StreamProfile.allCases) { profile in
                                Text("\(profile.title)（\(profile.summary)）")
                                    .tag(profile.rawValue)
                            }
                        }
                        Toggle("投屏期间保持手机亮屏", isOn: $keepScreenAwake)

                        Picker("默认点击方式", selection: $controlInputMode) {
                            ForEach(ControlInputMode.allCases) { mode in
                                Text(mode.title).tag(mode.rawValue)
                            }
                        }
                        Text("自动模式优先使用直接点按；仅在手机明确拒绝注入时，才为该设备切换兼容鼠标。")
                            .font(YQFont.caption)
                            .foregroundStyle(YQColor.textSecondary)
                    } header: {
                        Label("画面与会话", systemImage: "display")
                    }

                    Section {
                        Toggle("默认转发音频", isOn: $audioEnabled)
                            .help("音频仅适用于 Android 11 或更高版本")
                        Toggle("默认同步剪贴板", isOn: $clipboardSyncEnabled)
                            .help("开启后，手机应用可能读取 Mac 剪贴板内容")
                        Toggle("独立虚拟屏幕模式", isOn: $virtualDisplayEnabled)
                            .help("在手机上创建独立虚拟显示屏，手机屏幕可保持熄屏；需要 Android 10 或更高版本，仅对 USB/ADB 兼容模式生效")
                        Toggle("UHID 硬件级键盘", isOn: $uhidKeyboardEnabled)
                            .help("以内核虚拟键盘注入输入，支持完整键盘布局；个别机型不兼容时可关闭回退到兼容模式，仅对 USB/ADB 兼容模式生效")

                        Text(privacyAndCompatibilitySummary)
                            .font(YQFont.caption)
                            .foregroundStyle(YQColor.textSecondary)
                    } header: {
                        Label("隐私与兼容", systemImage: "hand.raised.fill")
                    }

                    Section {
                        LabeledContent("设备数量", value: "\(model.rememberedDeviceCount) 台")
                        Text("每台手机会分别保存名称、连接策略和画质。关闭主窗口后，LinkDock仍会驻留菜单栏并自动恢复已信任设备。")
                            .font(YQFont.caption)
                            .foregroundStyle(YQColor.textSecondary)
                    } header: {
                        Label("已记住的设备", systemImage: "iphone.gen3")
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            }
            .tabItem {
                Label("体验", systemImage: "slider.horizontal.3")
            }

            ZStack {
                YQColor.canvas.ignoresSafeArea()

                VStack(spacing: 18) {
                    if let appIcon = LinkDockBrand.appIcon {
                        Image(nsImage: appIcon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 86, height: 86)
                            .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                    }

                    VStack(spacing: 6) {
                        Text(LinkDockBrand.name)
                            .font(.system(size: 27, weight: .bold, design: .rounded))
                            .foregroundStyle(YQColor.textPrimary)
                        Text("版本 \(appVersion)")
                            .font(YQFont.micro.monospacedDigit())
                            .foregroundStyle(YQColor.textSecondary)
                    }

                    Text(L10n.appTagline)
                        .font(YQFont.body)
                        .foregroundStyle(YQColor.textSecondary)

                    HStack(spacing: 8) {
                        Label(L10n.secureLocal, systemImage: "lock.shield.fill")
                        Text("·").foregroundStyle(.tertiary)
                        Label(L10n.privateByDesign, systemImage: "eye.slash.fill")
                    }
                    .font(YQFont.captionMedium)
                    .foregroundStyle(YQColor.success)

                    Link(
                        "查看 scrcpy 开源项目",
                        destination: URL(string: "https://github.com/Genymobile/scrcpy")!
                    )
                    .font(.callout)
                }
                .padding(32)
            }
            .tabItem {
                Label("关于", systemImage: "info.circle")
            }
        }
        .frame(width: 600, height: 460)
        .tint(YQColor.primary)
    }

    private var privacyAndCompatibilitySummary: String {
        SettingsPrivacySummary.text(
            audioEnabled: audioEnabled,
            clipboardSyncEnabled: clipboardSyncEnabled
        )
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? AppVersion.current
    }
}

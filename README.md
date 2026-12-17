# LinkDock

面向 Apple 芯片 Mac 的原生 Android 投屏与远程控制工具。提供双通道架构：推荐的局域网 **Android Host** 支持长期可信设备、自动发现与端到端加密画面/控制；内置校验版 **scrcpy / ADB** 通道支持 USB 即插即用与旧版系统兼容。

## 特性亮点（v0.9.15 / Android Host 0.4.0）

- **协商式二进制视频流**：加密视频帧带宽降低约 42%，自动兼容旧版 Host。
- **自适应网络与旋转恢复**：弱网下自动 AIMD 码率调节与按需关键帧恢复；手机横竖屏切换自动重建画面，无需重新授权。
- **局域网零配置重连**：支持 Bonjour / mDNS 与 UDP 广播兜底，更换 IP 或端口后按设备独立身份自动重连。
- **完整手势与安全解锁**：支持原生视图点击、拖动、四向滑动、导航键、剪贴板推送、按包名启动应用，以及锁屏状态下的可信本地通道 PIN 解锁。
- **一键诊断导出**：内置诊断页，支持导出脱敏诊断报告。

## 系统要求

- **Mac**：Apple 芯片，macOS 14 或更高版本
- **手机**：Android 7.0+（推荐长期连接 Host）；Android 5.0–6.x（ADB / scrcpy 兼容模式）
- **数据线**：支持数据传输的 USB 线（首次安装 Host、ADB 授权或兼容模式使用）

## 构建与运行

### 开发运行

```bash
./script/build_and_run.sh
```

脚本会自动下载并校验固定版本的 `scrcpy 4.1` 与 `Platform-Tools 37.0.0`（按 SHA-256 校验），编译 Swift 工程并启动 `dist/LinkDock.app`。

### 生成 Release App Bundle

```bash
./script/build_and_run.sh --package
```

### 安装到本机并生成桌面启动器

```bash
./script/install_local_app.sh
```

部署 Release App Bundle 与已校验运行时，并在桌面创建 `启动LinkDock.command`（双击自动发现上次配对设备并投屏；关于本地签名、macOS 26 提示与预编译二进制恢复参数详见 [`docs/DEV_NOTES.md`](docs/DEV_NOTES.md)）。

### 运行测试

```bash
# Mac 端测试
swift test
./script/run_self_tests.sh

# Android Host 协议、冒烟与单元测试
./script/run_android_host_protocol_test.sh
./script/run_android_host_compile_smoke_test.sh
cd AndroidHost && ./gradlew testDebugUnitTest assembleDebug
```

## 首次连接

### 推荐：长期可信设备（Android Host）

1. 打开 Mac 端 LinkDock，进入“长期无线连接” → “安装 / 更新手机端”，用手机扫码下载并安装 APK（或直接安装 `AndroidHost/app/build/outputs/apk/debug/app-debug.apk`）。
2. 在 Mac 端点击“显示配对二维码”，用手机扫码核对 Mac 名称后完成双向确认配对。
3. 在手机端开启“开机后自动恢复在线”；按 Mac 引导在系统辅助功能中开启“远程手机控制”。
4. 在 Mac 端点击“在手机开始屏幕共享”，于手机端确认系统录屏授权，即可进入实时控制工作台。

### 兼容：USB / ADB 即时控制

1. 在手机“关于手机”连续点击版本号 7 次，启用开发者选项与 USB 调试。
2. 用 USB 线连接 Mac，解锁手机并允许调试 RSA 指纹。
3. 在 Mac 端选择设备与画质后点击“开始投屏”（Android 11+ 支持通过 Bonjour 自动发现系统无线调试）。

## 设备管理与使用体验

- **本地可信身份**：设备配对凭据保存于 Android Keystore 与 macOS Keychain，基于独立设备身份识别，不随动态 IP 或端口失效。
- **按设备独立配置**：支持独立重命名、连接偏好（自动 / 优先 Wi-Fi / 优先 USB）、画质档位与上线自动控制。
- **菜单栏常驻与亮屏保活**：关闭管理窗口保持控制会话与菜单栏快捷入口；投屏期间默认每 20 秒发送低频唤醒心跳，点击“锁屏”自动停止。
- **长期 ADB 授权引导**：设备主页提供“长期信任这台 Mac”引导，支持读取系统值验证 ADB 授权超时开关。

## 安全机制

- **全本地通信**：所有设备配对、发现与画面控制均在可信局域网或 USB 本机完成，数据仅保存在双方设备本地。
- **端到端加密**：会话先完成双向 HMAC 认证，再以派生密钥和 AES-GCM 加密全部控制与视频帧，并校验序号防重放。
- **隔离端口与最小默认权限**：内置 ADB 使用独立端口 `5038`（不干扰 Android Studio 默认 ADB），退出时自动清理托管子进程；音频与剪贴板同步默认关闭，诊断日志自动脱敏硬件标识与 IP。

## Android Host 构建环境

`AndroidHost/` 为 Android 24+ 原生伴侣应用。检查或初始化本机 Android SDK 构建环境：

```bash
./script/bootstrap_android_host.sh --check
```

首次完整构建在终端运行 `./script/bootstrap_android_host.sh` 并确认 Android SDK 许可，协议与架构说明见 [`docs/android-host-architecture.md`](docs/android-host-architecture.md)。

## 更多文档

- 更新日志：[`CHANGELOG.md`](CHANGELOG.md)
- 开发、签名与系统边界说明：[`docs/DEV_NOTES.md`](docs/DEV_NOTES.md)
- 故障排查：[`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md)
- Android Host 架构：[`docs/android-host-architecture.md`](docs/android-host-architecture.md)
- UI / UX 升级方案：[`docs/UI_UX_UPGRADE_PLAN.md`](docs/UI_UX_UPGRADE_PLAN.md)
- 安全策略：[`SECURITY.md`](SECURITY.md) · 贡献指南：[`CONTRIBUTING.md`](CONTRIBUTING.md)

## 许可与第三方组件

本项目基于 [Apache License 2.0](LICENSE) 发布。内置集成以下组件（完整声明随应用打包于 `ThirdPartyNotices.txt`）：

- [scrcpy](https://github.com/Genymobile/scrcpy)（Apache License 2.0）
- [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools)

# 开发、打包与系统边界说明

## 本机安装、签名与 macOS 兼容说明

- **安装路径与旧配置兼容**：`./script/install_local_app.sh` 将 Release App Bundle 与已校验运行资源部署至 `~/Library/Application Support/远程手机连接/App/LinkDock.app`，沿用旧目录名以保留已有配对记录、钥匙串凭据与运行组件，并在桌面生成 `启动LinkDock.command`。
- **桌面启动器行为**：`启动LinkDock.command` 使用 `--start` 参数，自动发现上次配对设备后立即开始投屏（普通启动仅打开管理界面）。双击会短暂拉起 macOS Terminal 随即启动主程序，管理窗口出现后可直接关闭 Terminal；应用已在运行时再次双击仅唤醒管理窗口。重复运行安装脚本会先结束旧会话再启动新版本。
- **签名与公证**：未配置 Apple Developer ID 时，本机安装器默认通过桌面 `.command` 启动，不会安装会被 Gatekeeper 拦截的未签名 `.app`，也不会关闭 Gatekeeper 或修改系统安全策略；提供 `REMOTE_PHONE_CODESIGN_IDENTITY` 后可生成签名 App（同时写入 `/Applications/LinkDock.app`），公开发行需完成 Apple 公证。不要使用 `codesign -s -` 做二次临时签名。
- **macOS 26 提示**：macOS 26 会拒绝由 LaunchServices 启动 ad-hoc `.app`；未配置证书时 `./script/build_and_run.sh` 的运行模式直接启动 Swift 本地构建产物。
- **预编译二进制恢复通道**：若本机 Swift Package 构建服务卡住，可先完成同版本本地编译并通过 `REMOTE_PHONE_PREBUILT_BINARY=/绝对路径` 传给构建或安装脚本，脚本仍会校验可执行性并重新打包运行时与 Host APK。
- **Android 独立冒烟验证**：在安装完整 Android SDK 前，可通过 `./script/run_android_host_compile_smoke_test.sh` 使用 SHA-256 校验的 Android 13 API stub 对全部 Host Java 源码做编译冒烟测试（该 stub 仅用于本地验证，不会打入 APK）。

## Android 平台与功能边界

- **无云服务与公网中继**：LinkDock 仅服务本机与同一可信局域网内设备，不包含云账户、公网中继、多端同步或遥测。
- **Android 系统授权边界**：`MediaProjection` 屏幕共享授权、无障碍控制权限与系统安全锁屏均受 Android 隐私机制保护，系统回收录屏服务或重启后可能要求在手机端重新确认；应用不绕过系统确认，也不承诺“重启后完全无人值守查看锁屏密码层”。
- **厂商安全图层与 PIN 解锁**：部分厂商将系统 PIN 页面标记为安全图层，进入密码页时画面可能短暂黑屏（非息屏）。锁屏状态下可复用已授权本地 ADB 通道输入数字 PIN；PIN 不保存、不写日志，密码校验仍由 Android 系统完成。
- **特定机型设置**：小米、Redmi、POCO 等机型使用 ADB 控制时可能需额外开启“USB 调试（安全设置）”并重启手机。
- **查看窗口差异**：长期 Host 通道使用 Mac 原生查看窗口解码渲染；ADB 兼容模式使用应用托管的专用 `scrcpy` 窗口。Android 11+ 若被厂商系统关闭无线调试，USB 仍可自动回退；Android 10 及以下无线模式回退至 USB 初始化的临时 TCP/IP，重启后可能失效。

## 界面演进与公开仓库约定

- UI / UX 演进方案见 [`UI_UX_UPGRADE_PLAN.md`](UI_UX_UPGRADE_PLAN.md)。
- 视觉参考原图、本机验收截图、真实密钥、证书、签名材料、本机配置、第三方二进制（`scrcpy` / Platform-Tools）、APK、日志与构建缓存均不纳入公开仓库。
- 界面迭代以保障实时画面、点击、滑动、PIN 解锁与长期局域网连接稳定性为先，不在界面中预置尚未实现的云账户或公网入口。

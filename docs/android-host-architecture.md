# Android Host 架构与安全边界

## 为什么需要 Host

ADB 无线调试适合开发和临时控制，但设备号本身不能让 Android 在系统关闭无线调试后继续监听。长期连接由手机端 Host 承担：它保存独立设备身份，开机恢复局域网发现，并把画面和触控权限继续交给 Android 系统管理。

Mac 0.9.15 保留两条链路：

- **Host（推荐）**：Android 7.0+，扫码一次后按设备身份自动发现，不依赖 ADB、固定 IP 或动态端口。
- **ADB/scrcpy（兼容）**：Android 5.0+，用于首次安装、USB 即插即用和旧系统回退。

## 用户流程

1. 首次通过 Mac 的十分钟本地下载二维码、USB 或本地文件安装 Android Host。
2. Mac 生成两分钟有效的二维码；手机扫码后显示 Mac 名称和局域网地址。
3. 用户在手机上确认添加，双方保存长期配对密钥。
4. Host 开启“手机开机后自动恢复在线”，通过 DNS-SD `_remotephonelink._tcp.` 广播随机端口。
5. Mac 发现服务后先做双向认证，成功后才允许查询状态、发送控制或订阅画面。
6. 控制权限只需首次在系统无障碍设置中开启；屏幕共享仍遵守 MediaProjection 的系统确认。

## 身份、配对与加密

- 手机首次运行生成随机设备 ID 和 32 字节设备秘密；秘密由 Android Keystore 的 AES-GCM 密钥加密保存。
- Mac 生成本机 UUID，长期手机密钥保存在 macOS Keychain；公开设备列表只存名称、公开标识和时间。
- 二维码包含邀请 UUID、Mac UUID、名称、私网 IPv4、随机监听端口、32 字节一次性密钥和到期时间。
- 手机确认后发送带随机 nonce 的 HMAC-SHA256 请求，Mac 返回绑定双方身份的 HMAC-SHA256 响应；任一证明不匹配都不会落库。
- 每次连接重新交换随机数并派生会话密钥及两个方向的独立密钥。
- 控制、状态、视频格式和 H.264 帧都用 AES-GCM 逐帧加密；方向和递增计数器进入 nonce/附加认证数据，重复计数器会被拒绝。
- Host 0.4.0 起，Mac 可在握手时协商 `binaryVideo` 能力：视频帧改为二进制信封（标记字节 + 长度 + 计数器 + AES-GCM 密文）直接携带原始 H.264 数据，免除双重 base64 开销；密钥与计数器序列与 JSON 帧完全共用，任一端不支持则自动回落 JSON 路径。
- Mac 端根据帧传输延迟梯度做 AIMD 动态码率调节（800 kbps–8 Mbps），并可按需请求关键帧；旧 Host 对未知命令回应 ack=false，不影响会话。
- 除 DNS-SD 广播外，Host 同时监听 UDP 38474 的发现探测；应答只包含与 mDNS TXT 记录一致的公开字段，Mac 仅在 mDNS 零结果时使用该兜底，且结果仍须通过双向认证。
- 服务端限制请求大小、视频帧上限、并发客户端和待发送视频队列；慢客户端只丢弃旧帧，不拖死编码器。

当前实现没有云账户、遥测或公网中继。“设备账户”是手机与这台 Mac 的本地可信关系。桌面端的安装二维码仅提供随机路径、十分钟有效的 LAN APK 下载，链接不含设备标识或配对密钥；以后若增加云账户，它只能同步设备归属，不能替代端到端密钥和手机端授权。

## 画面链路

- 手机使用 `MediaProjection` 创建虚拟显示，以 `MediaCodec` Surface 编码 H.264。
- 当前默认最大边 1280、30 FPS、4 Mbps、CBR、2 秒关键帧间隔。
- 编码格式和帧通过认证后的长期 Socket 推送；发送队列上限为 4，优先保留最新格式和关键帧。新订阅者会立即收到当前格式和最新关键帧，静态画面也不会等待下一次刷新才显示。
- Mac 使用 `AVSampleBufferDisplayLayer`/VideoToolbox 解码，兼容 Annex-B、AVCC 和 avcC 参数集。重复 H.264 参数集不会重置当前画面；主线程忙时只保留最新一帧，避免旧帧堆积和显示层闪烁。
- 查看窗口把点击和拖动映射为归一化坐标，再通过加密命令发送给手机；左侧快捷栏还提供固定的左滑、右滑、返回、主页和常用全局动作。
- 视频帧携带最小化的实时状态（锁屏与控制开关，不包含任何窗口文字或密码内容），所以在手机完成系统解锁或开启辅助功能后，Mac 会立即撤除过期遮罩并恢复可点击状态。

## 控制权限

- `AccessibilityService` 只启用全局动作和 `dispatchGesture()`，支持返回、主页、最近任务、锁屏、通知栏、点击和上下左右滑动。
- 服务配置明确不检索窗口内容，不读取控件文字，不读取或记录密码框。
- 未开启无障碍服务时，手机仍可被发现和查看画面，但 Mac 会明确显示“请在手机开启控制权限”。

## Android 无法绕过的边界

- 手机重启后不需要重新打开无线调试、扫码或插 USB；但采用文件加密和安全锁屏的手机会在首次本机系统解锁前保护配对密钥。首次解锁后 Host 会自动恢复“在线和可认证”。
- MediaProjection 授权在服务被系统回收、主动停止或手机重启后可能需要重新确认；Android 14+ 明确禁止重复使用同一捕获令牌。
- 安全锁屏、密码输入和应用设置的安全窗口可能显示为黑色。Host 不保存、不代填、不绕过 PIN、密码或生物识别。
- `BOOT_COMPLETED` 只启动设备发现服务，绝不在后台静默启动录屏。

## 发现与兼容

- Android 使用 `NsdManager` 发布 `_remotephonelink._tcp.`，TXT 记录只含公开设备标识和配对状态。
- Mac 先通过系统 DNS-SD 发现服务，再使用有超时和受限行长的原生 TCP socket 建立认证通道；这兼容当前本机的本地启动器运行方式。
- 旧系统持有低功耗 MulticastLock 以接收 mDNS；服务端使用系统分配的随机 TCP 端口。
- Android 最低版本 24、targetSdk 35、compileSdk 36；Mac 最低 macOS 14、arm64。
- Realme/ColorOS 可能要求把 Host 加入“允许自启动”或关闭激进省电；应用不能替用户绕过厂商安全页。

## 验证入口

```bash
./script/run_android_host_protocol_test.sh
./script/run_android_host_compile_smoke_test.sh
./script/run_self_tests.sh
cd AndroidHost && ./gradlew testDebugUnitTest assembleDebug
```

纯 Java 协议测试与 Swift 自检共享固定 HMAC、会话派生和 AES-GCM 向量，用于发现跨语言编码差异。完整 APK 构建仍要求用户本人阅读并接受 Google Android SDK 许可。

# 安全策略

## 支持范围

仅维护最新主分支。安全修复可能同时更新 macOS 客户端、Android Host 和跨语言协议测试。

## 报告漏洞

请通过代码托管平台的私密安全报告功能联系维护者，不要在公开 Issue、日志或截图中粘贴：

- 配对二维码或其中的一次性密钥；
- Android 调试 RSA 材料、KeyStore/Keychain 导出；
- IP、设备序列号、PIN、剪贴板内容；
- 可复现未授权控制的完整利用代码。

报告应包含受影响版本、平台、最小复现步骤和预期影响。维护者确认前请勿公开披露。

## 安全边界

- 项目只支持用户拥有或明确获授权的设备。
- 长期 Host 通道限可信局域网使用，无公网中继。
- 配对密钥保存在 Android Keystore 与 macOS Keychain；会话使用双向认证和 AES-GCM 加密。
- MediaProjection、无障碍控制和安全锁屏均由 Android 最终授权；项目不会静默绕过系统确认。
- “远程解锁”只是把所有者输入的数字 PIN 转换成受控按键或触点，不读取、不保存、不记录 PIN，也不能绕过生物识别或凭据校验。
- 应用启动只接受规范 Android 包名，并仅打开系统解析到的 Launcher Activity；不接受 URI、任意 Intent、组件名或 Shell。

## 发布前检查

1. 运行敏感信息扫描和全部测试入口。
2. 确认仓库不含 `.env`、证书、密钥库、本地配置、日志、APK 和构建缓存。
3. 使用 Developer ID 签名并完成 Apple 公证；Android 发布包必须使用维护者自己的安全签名流程。
4. 核对 `Sources/RemotePhoneLink/Resources/ThirdPartyNotices.txt`。

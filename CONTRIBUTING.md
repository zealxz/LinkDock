# 贡献指南

## 开发原则

- 仅面向用户自有或明确授权的 Android 设备。
- 不添加云端遥测、默认公网监听、静默权限绕过或凭据采集。
- 所有网络控制命令必须经过已配对会话的认证与加密。
- 新输入必须在 Mac 与 Android 两端验证；禁止将远端字符串交给 Shell。
- 日志和诊断必须经过脱敏，不记录 PIN、Token、剪贴板或完整设备标识。

## 构建与测试

```bash
./script/run_self_tests.sh
./script/run_android_host_protocol_test.sh
./script/run_android_host_compile_smoke_test.sh
swift test --jobs 1
cd AndroidHost && ./gradlew testDebugUnitTest assembleDebug
```

Android SDK/JDK/Gradle 可由 `script/bootstrap_android_host.sh` 准备；第三方工具和构建产物不应提交。

## 提交前清单

- [ ] 没有密钥、Token、证书、本机绝对路径或真实设备信息。
- [ ] `.gitignore` 覆盖新增的本地配置和生成物。
- [ ] 新协议字段保持向后兼容，未知命令会安全拒绝。
- [ ] 权限被撤销、锁屏、断网和超时都有明确失败路径。
- [ ] 更新对应测试与安全文档。

## 代码风格

Swift 保持 Swift 6 并发约束和现有 feature-first 目录；Android Host 使用 Java 17。业务命令与 UI、传输、平台权限实现分离，不在 View 中拼装任意协议数据。

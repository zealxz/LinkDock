import CoreGraphics
import Foundation

@main
struct SelfTestMain {
    static func main() async throws {
        var checks = 0

        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            guard condition() else {
                fatalError("自检失败：\(message)")
            }
            checks += 1
        }

        let deviceOutput = """
        List of devices attached
        R58M123456A device product:a52 model:SM_A525F device:a52q transport_id:1
        ABCDEF012345 unauthorized usb:1-1 transport_id:2
        192.168.1.44:5555 device product:foo model:Pixel_4 transport_id:3
        """
        let devices = ADBOutputParser.devices(from: deviceOutput)
        expect(devices.count == 3, "设备数量解析")
        expect(devices[0].model == "SM_A525F", "设备型号解析")
        expect(devices[1].availability == .unauthorized, "未授权状态解析")
        expect(devices[2].connectionMode == .wifi, "Wi-Fi 传输类型解析")
        let realmeDevice = DeviceDescriptor(
            serial: "Android.local.:39093",
            availability: .device,
            model: "RMX3370"
        )
        expect(realmeDevice.prefersCompatibilityMouse, "Realme 兼容鼠标候选识别")
        expect(
            ControlInputMode.automatic.resolved(for: realmeDevice) == .directTouch,
            "自动模式优先直接触控"
        )
        let genericDevice = DeviceDescriptor(
            serial: "emulator-5554",
            availability: .device,
            model: "Pixel 8"
        )
        expect(
            ControlInputMode.automatic.resolved(for: genericDevice) == .directTouch,
            "普通设备保留直接触控"
        )
        expect(
            ControlInputRecoveryPolicy.shouldFallbackToCompatibilityMouse(
                userPreference: .automatic,
                activeMode: .directTouch,
                processOutput: "ERROR: Injecting input events requires the INJECT_EVENTS permission"
            ),
            "明确注入拒绝会回退兼容鼠标"
        )
        expect(
            !ControlInputRecoveryPolicy.shouldFallbackToCompatibilityMouse(
                userPreference: .directTouch,
                activeMode: .directTouch,
                processOutput: "ERROR: Injecting input events requires the INJECT_EVENTS permission"
            ),
            "手动普通直点不被自动改写"
        )

        let route = "192.168.1.0/24 dev wlan0 proto kernel scope link src 192.168.1.44"
        expect(ADBOutputParser.wifiAddress(from: route) == "192.168.1.44", "IP 地址解析")
        expect(ADBOutputParser.wifiAddress(from: "src 999.1.1.1") == nil, "无效 IP 拒绝")

        expect(StreamProfile.smooth.maxSize == 1024, "流畅档分辨率")
        expect(StreamProfile.balanced.bitRate == "4M", "均衡档码率")
        expect(StreamProfile.clear.fallback == .balanced, "清晰档降级")
        expect(StreamProfile.balanced.fallback == .smooth, "均衡档降级")
        expect(RemoteControlAction.wake.keyCode == 224, "唤醒屏幕按键")
        expect(RemoteControlAction.swipeLeft.keyCode == nil, "左滑使用坐标手势")
        let hostLeftSwipe = HostRemoteCommand.shortcut(for: .swipeLeft)
        expect(hostLeftSwipe.action == "swipe", "Host 左滑兼容指令类型")
        expect(
            hostLeftSwipe.x == 0.76 && hostLeftSwipe.endX == 0.24 && hostLeftSwipe.y == 0.5,
            "Host 左滑兼容手势方向"
        )
        let hostRightSwipe = HostRemoteCommand.shortcut(for: .swipeRight)
        expect(hostRightSwipe.action == "swipe", "Host 右滑兼容指令类型")
        expect(
            hostRightSwipe.x == 0.24 && hostRightSwipe.endX == 0.76 && hostRightSwipe.y == 0.5,
            "Host 右滑兼容手势方向"
        )
        let hostUpSwipe = HostRemoteCommand.shortcut(for: .swipeUp)
        expect(hostUpSwipe.action == "swipe", "Host 上滑兼容指令类型")
        expect(
            hostUpSwipe.x == 0.5 && hostUpSwipe.y == 0.76
                && hostUpSwipe.endX == 0.5 && hostUpSwipe.endY == 0.24,
            "Host 上滑兼容手势方向"
        )
        let hostDownSwipe = HostRemoteCommand.shortcut(for: .swipeDown)
        expect(hostDownSwipe.action == "swipe", "Host 下滑兼容指令类型")
        expect(
            hostDownSwipe.x == 0.5 && hostDownSwipe.y == 0.24
                && hostDownSwipe.endX == 0.5 && hostDownSwipe.endY == 0.76,
            "Host 下滑兼容手势方向"
        )
        expect(
            HostControlRailLayout.primaryActions.contains(.swipeLeft)
                && HostControlRailLayout.primaryActions.contains(.swipeRight)
                && HostControlRailLayout.primaryActions.contains(.swipeUp)
                && HostControlRailLayout.primaryActions.contains(.swipeDown),
            "主控制栏保留四向滑动"
        )
        expect(
            Set(HostControlRailLayout.allActions) == Set(HostRemoteAction.allCases),
            "精简控制栏后所有手机动作仍可到达"
        )
        expect(
            HostControlPresentation.statusText(
                isConnecting: false,
                hasFirstFrame: true,
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: true,
                isRecoveringUnlockChannel: false,
                hasFailure: false
            ) == "等待安全解锁",
            "锁屏不会误报为正在控制"
        )
        expect(
            HostControlPresentation.connectionHint(
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: true,
                isRecoveringUnlockChannel: false
            ).contains("输入 PIN"),
            "锁屏底栏给出 PIN 解锁路径"
        )
        expect(
            HostControlPresentation.allows(
                .wake,
                hasActiveSession: true,
                commandsEnabled: true,
                screenLocked: true
            ),
            "锁屏保留唤醒操作"
        )
        expect(
            !HostControlPresentation.allows(
                .home,
                hasActiveSession: true,
                commandsEnabled: true,
                screenLocked: true
            ),
            "锁屏禁止普通导航操作"
        )
        expect(
            !HostControlPresentation.allowsDirectManipulation(
                hasActiveSession: true,
                commandsEnabled: true,
                screenLocked: true
            ),
            "锁屏禁止画面点击和拖动"
        )
        expect(
            !HostControlPresentation.allowsDirectManipulation(
                hasActiveSession: true,
                commandsEnabled: true,
                gesturesEnabled: false,
                screenLocked: false
            ),
            "未获得 Android 手势能力时不暴露无效画面点击"
        )
        expect(
            HostControlPresentation.statusText(
                isConnecting: false,
                hasFirstFrame: true,
                screenSharingEnabled: true,
                commandsEnabled: true,
                gesturesEnabled: false,
                screenLocked: false,
                isRecoveringUnlockChannel: false,
                hasFailure: false
            ) == "快捷控制",
            "手势不可用时不误报为完整控制"
        )
        expect(
            HostControlPresentation.phase(
                isConnecting: false,
                hasFirstFrame: false,
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: true,
                isRecoveringUnlockChannel: false,
                hasFailure: false
            ) == .secureUnlock(isRecoveringChannel: false),
            "锁屏在首帧前仍优先显示安全解锁"
        )
        expect(
            HostControlPresentation.phase(
                isConnecting: true,
                hasFirstFrame: true,
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: true,
                isRecoveringUnlockChannel: true,
                hasFailure: true
            ) == .secureUnlock(isRecoveringChannel: true),
            "锁屏解锁路线不会被重连或画面错误覆盖"
        )
        expect(
            HostControlPresentation.phase(
                isConnecting: true,
                hasFirstFrame: true,
                screenSharingEnabled: true,
                commandsEnabled: true,
                screenLocked: false,
                isRecoveringUnlockChannel: false,
                hasFailure: false
            ) == .connecting,
            "重连中的旧画面不再误报为可控制"
        )
        expect(
            HostControlPresentation.isRecoverableControlError(
                HostDiscoveryError.commandRejected
            ),
            "输入拒绝保留画面并进入控制恢复路径"
        )
        expect(
            !HostControlPresentation.isRecoverableControlError(
                HostDiscoveryError.connectionFailed("同一局域网暂不可达")
            ),
            "连接故障仍走画面重连路径"
        )
        expect(
            !HostWorkspaceSelectionPolicy.shouldPromoteDiscoveredADBTransport(
                autoStartPending: false,
                isHostWorkspaceSelected: true,
                hasSelectedADBDevice: false
            ),
            "后台 ADB 恢复不抢走 Host 工作台"
        )
        expect(
            HostWorkspaceSelectionPolicy.shouldPromoteDiscoveredADBTransport(
                autoStartPending: false,
                isHostWorkspaceSelected: false,
                hasSelectedADBDevice: false
            ),
            "首次发现兼容设备可进入设备页"
        )
        expect(
            HostWorkspaceSelectionPolicy.shouldPreferADBForAutoStart(
                autoStartPending: true,
                hasAvailableADBTransport: true
            ),
            "桌面自动启动优先选择在线 ADB 通道"
        )
        expect(PINInputEncoder.keyCodes(for: "0129") == ["7", "8", "9", "16"], "Host 数字 PIN 按键编码")
        expect(PINInputEncoder.keyCodes(for: "12a4") == nil, "Host 数字键盘拒绝字母")
        expect(
            PINInputEncoder.keyStrokes(for: "aB90") == [
                AndroidCredentialKeyStroke(keyCode: "29"),
                AndroidCredentialKeyStroke(keyCode: "30", modifiers: ["59"]),
                AndroidCredentialKeyStroke(keyCode: "16"),
                AndroidCredentialKeyStroke(keyCode: "7"),
            ],
            "ADB 字母数字凭据按键编码"
        )
        expect(
            PINInputEncoder.sanitizedCredentialInput("A1-密码b2") == "A1b2",
            "ADB 凭据输入过滤"
        )
        expect(
            SettingsPrivacySummary.text(audioEnabled: false, clipboardSyncEnabled: false)
                .contains("均已关闭"),
            "隐私说明反映双关闭状态"
        )
        expect(
            SettingsPrivacySummary.text(audioEnabled: true, clipboardSyncEnabled: false)
                .contains("音频转发已开启"),
            "隐私说明反映音频状态"
        )
        expect(
            SettingsPrivacySummary.text(audioEnabled: false, clipboardSyncEnabled: true)
                .contains("剪贴板同步已开启"),
            "隐私说明反映剪贴板状态"
        )
        expect(
            SettingsPrivacySummary.text(audioEnabled: true, clipboardSyncEnabled: true)
                .contains("均已开启"),
            "隐私说明反映双开启状态"
        )

        let pairingSecret = Data((0...31).map(UInt8.init))
        let pairingNonce = "AAECAwQFBgcICQoLDA0ODw"
        let requestProof = HostPairingCrypto.authenticationCode(
            for: HostPairingCrypto.requestCanonicalData(
                invitationID: "11111111-2222-3333-4444-555555555555",
                phoneID: "a1b2c3d4e5f6",
                nonce: pairingNonce
            ),
            secret: pairingSecret
        )
        expect(
            requestProof.base64URLString == "R93oRaas3pq76yirnmatYe4EjlfSfWetV0XNs-ZwifY",
            "Mac/Android 配对请求 HMAC 固定向量"
        )
        let responseProof = HostPairingCrypto.authenticationCode(
            for: HostPairingCrypto.responseCanonicalData(
                invitationID: "11111111-2222-3333-4444-555555555555",
                phoneID: "a1b2c3d4e5f6",
                nonce: pairingNonce,
                macID: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
            ),
            secret: pairingSecret
        )
        expect(
            responseProof.base64URLString == "x-IF0lGOPRD_g0sq-34x8Z53zyoC5SxzVEJc_CzahEk",
            "Mac/Android 配对响应 HMAC 固定向量"
        )
        let hostPhoneID = "a1b2c3d4e5f6"
        let hostMacID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let hostServerNonce = "EBESExQVFhcYGRobHB0eHw"
        let hostSessionKey = HostSessionCrypto.sessionKey(
            pairingSecret: pairingSecret,
            phoneID: hostPhoneID,
            macID: hostMacID,
            clientNonce: pairingNonce,
            serverNonce: hostServerNonce
        )
        expect(
            hostSessionKey.base64URLString == "vHbHeiu80ygVyBHCa4lYxJY0beohTzBVfFRujonSirs",
            "长期连接会话密钥固定向量"
        )
        let hostC2PKey = HostSessionCrypto.directionKey(
            sessionKey: hostSessionKey,
            direction: .clientToPhone
        )
        expect(
            hostC2PKey.base64URLString == "DJeKfOJiVTFioUqOU4t78RkB0QyaMKvojho6jFL5OvQ",
            "客户端到手机方向密钥隔离"
        )
        let hostP2CKey = HostSessionCrypto.directionKey(
            sessionKey: hostSessionKey,
            direction: .phoneToClient
        )
        expect(
            hostP2CKey.base64URLString == "r-RQzO93LFgTuivT1LEScKFR20C3Y_o20V5nBYd9qm8",
            "手机到客户端方向密钥隔离"
        )
        let pingPlaintext = Data(#"{"type":"ping"}"#.utf8)
        let encryptedPing = try HostSessionCrypto.encrypt(
            pingPlaintext,
            key: hostC2PKey,
            direction: .clientToPhone,
            counter: 0
        )
        expect(
            encryptedPing.base64URLString == "0-g8qIjAlZvr27ANNLcB5PkYs6w9wXAe4Cop-dX7_w",
            "AES-GCM 加密帧固定向量"
        )
        let decryptedPing = try HostSessionCrypto.decrypt(
            encryptedPing,
            key: hostC2PKey,
            direction: .clientToPhone,
            counter: 0
        )
        expect(decryptedPing == pingPlaintext, "AES-GCM 加密帧解密")

        let browseOutput = "20:12:30.651  Add  2  12 local. _adb-tls-connect._tcp. adb-25630a21-eR6wZt"
        let serviceNames = WirelessADBDiscoveryParser.serviceNames(from: browseOutput)
        expect(serviceNames == ["adb-25630a21-eR6wZt"], "无线调试服务发现解析")

        let resolveOutput = "adb-25630a21-eR6wZt._adb-tls-connect._tcp.local. can be reached at Android.local.:37225 (interface 12)"
        let wirelessEndpoint = WirelessADBDiscoveryParser.endpoint(
            from: resolveOutput,
            serviceName: "adb-25630a21-eR6wZt"
        )
        expect(wirelessEndpoint?.address == "Android.local.:37225", "无线调试动态端口解析")

        let hostBrowseOutput = "13:10:00.100  Add  2  12 local. _remotephonelink._tcp. RemotePhone-RMX3370-a1b2c3"
        let hostServiceNames = HostLocalDiscoveryParser.serviceNames(from: hostBrowseOutput)
        expect(hostServiceNames == ["RemotePhone-RMX3370-a1b2c3"], "手机 Host 服务发现解析")
        let hostResolveOutput = "RemotePhone-RMX3370-a1b2c3._remotephonelink._tcp.local. can be reached at Android.local.:45123 (interface 12)"
        let hostEndpoint = HostLocalDiscoveryParser.endpoint(
            from: hostResolveOutput,
            serviceName: "RemotePhone-RMX3370-a1b2c3"
        )
        expect(hostEndpoint?.host == "Android.local.", "手机 Host 动态主机名解析")
        expect(hostEndpoint?.port == 45_123, "手机 Host 动态端口解析")

        let fittedHostVideo = HostVideoGeometry.fittedVideoRect(
            source: CGSize(width: 576, height: 1_280),
            in: CGSize(width: 728, height: 590)
        )
        expect(fittedHostVideo?.minY == HostVideoGeometry.stageInset, "投屏画面保留安全边距")
        let normalizedHostCenter = HostVideoGeometry.normalized(
            CGPoint(x: fittedHostVideo!.midX, y: fittedHostVideo!.midY),
            in: fittedHostVideo!
        )
        expect(
            abs((normalizedHostCenter?.x ?? 0) - 0.5) < 0.000_001
                && abs((normalizedHostCenter?.y ?? 0) - 0.5) < 0.000_001,
            "投屏中心点击映射到手机中心"
        )
        expect(
            HostVideoGeometry.normalized(CGPoint(x: 23, y: 300), in: fittedHostVideo!) == nil,
            "黑边区域不注入手机点击"
        )

        let healthMonitor = HostVideoHealthMonitor()
        let healthStart = Date(timeIntervalSinceReferenceDate: 50_000)
        healthMonitor.beginSession(resetRetries: true, now: healthStart)
        expect(
            healthMonitor.nextRecovery(now: healthStart.addingTimeInterval(6))
                == .retry(attempt: 1, delay: 0.5),
            "Host 画面首帧超时触发第一次有限恢复"
        )
        healthMonitor.beginSession(resetRetries: false, now: healthStart.addingTimeInterval(7))
        healthMonitor.recordFrame(now: healthStart.addingTimeInterval(7.2))
        expect(
            healthMonitor.nextRecovery(now: healthStart.addingTimeInterval(11.2)) == .none,
            "恢复冷却期内不重复触发重连"
        )
        expect(
            healthMonitor.nextRecovery(now: healthStart.addingTimeInterval(16.1))
                == .retry(attempt: 1, delay: 0.5),
            "收到画面后新的停帧事件重置恢复预算"
        )

        let h264CSD0 = Data([0, 0, 0, 1, 0x67, 0x64, 0, 0x1F])
        let h264CSD1 = Data([0, 0, 0, 1, 0x68, 0xEE, 0x3C, 0x80])
        let parameterSets = H264Bitstream.parameterSets(first: h264CSD0, second: h264CSD1)
        expect(parameterSets?.sps == Data([0x67, 0x64, 0, 0x1F]), "H.264 SPS 提取")
        expect(parameterSets?.pps == Data([0x68, 0xEE, 0x3C, 0x80]), "H.264 PPS 提取")
        let annexBFrame = Data([
            0, 0, 0, 1, 0x65, 1, 2,
            0, 0, 1, 0x41, 3,
        ])
        let avccFrame = try H264Bitstream.lengthPrefixedAccessUnit(annexBFrame)
        expect(avccFrame == Data([
            0, 0, 0, 3, 0x65, 1, 2,
            0, 0, 0, 2, 0x41, 3,
        ]), "H.264 Annex-B 转 AVCC")

        // 二进制视频帧明文布局与 Android 端 BinaryVideoProtocol 逐字节对应。
        var binaryPlaintext = Data([0x01, 0x05])
        binaryPlaintext.append(contentsOf: [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
        binaryPlaintext.append(contentsOf: [0x11, 0x22, 0x33])
        let decodedBinaryFrame = HostBinaryVideoProtocol.decodeFrame(binaryPlaintext)
        expect(
            decodedBinaryFrame?.key == true && decodedBinaryFrame?.config == false,
            "二进制帧标志解析"
        )
        expect(
            decodedBinaryFrame?.commands == true
                && decodedBinaryFrame?.gestures == false
                && decodedBinaryFrame?.screenLocked == true,
            "二进制帧状态标志解析"
        )
        expect(decodedBinaryFrame?.ptsUs == 0x0102030405060708, "二进制帧时间戳解析")
        expect(decodedBinaryFrame?.videoData == Data([0x11, 0x22, 0x33]), "二进制帧视频数据解析")
        expect(HostBinaryVideoProtocol.decodeFrame(Data(count: 10)) == nil, "过短二进制帧被拒绝")
        let binaryKey = Data(repeating: 7, count: 32)
        let binaryEncrypted = try HostSessionCrypto.encrypt(
            binaryPlaintext,
            key: binaryKey,
            direction: .phoneToClient,
            counter: 7
        )
        let binaryDecrypted = try HostSessionCrypto.decrypt(
            binaryEncrypted,
            key: binaryKey,
            direction: .phoneToClient,
            counter: 7
        )
        expect(
            HostBinaryVideoProtocol.decodeFrame(binaryDecrypted)?.videoData
                == Data([0x11, 0x22, 0x33]),
            "二进制帧经会话加密往返"
        )

        // AIMD 码率调控：健康链路加性升、拥塞延迟梯度乘性降、静态画面不决策。
        let bitrateController = HostVideoBitrateController()
        let bitrateBase = Date(timeIntervalSinceReferenceDate: 60_000)
        expect(bitrateController.evaluate(now: bitrateBase) == .none, "无帧时码率不决策")
        bitrateController.recordFrame(ptsUs: 0, now: bitrateBase)
        bitrateController.recordFrame(
            ptsUs: 1_000_000,
            now: bitrateBase.addingTimeInterval(1)
        )
        expect(
            bitrateController.evaluate(now: bitrateBase.addingTimeInterval(2)) == .none,
            "首个周期只建立基线"
        )
        bitrateController.recordFrame(
            ptsUs: 3_000_000,
            now: bitrateBase.addingTimeInterval(3)
        )
        expect(
            bitrateController.evaluate(now: bitrateBase.addingTimeInterval(4))
                == .adjust(bitsPerSecond: 4_500_000),
            "健康链路加性升码率"
        )
        bitrateController.recordFrame(
            ptsUs: 5_000_000,
            now: bitrateBase.addingTimeInterval(5.6)
        )
        expect(
            bitrateController.evaluate(now: bitrateBase.addingTimeInterval(10))
                == .adjust(bitsPerSecond: 2_700_000),
            "拥塞延迟梯度乘性降码率"
        )

        // UDP 发现回退：应答解析与 Android 端 UdpDiscoveryResponder 对应。
        let udpResponse = Data(
            #"{"proto":1,"id":"a1b2c3d4e5f6","name":"RemotePhone-Pixel-d4e5f6","port":38473,"state":"paired-ready"}"#
                .utf8
        )
        let udpEndpoint = HostUDPDiscoveryParser.endpoint(
            fromResponse: udpResponse,
            host: "192.168.1.23"
        )
        expect(
            udpEndpoint?.serviceName == "RemotePhone-Pixel-d4e5f6"
                && udpEndpoint?.host == "192.168.1.23"
                && udpEndpoint?.port == 38473,
            "UDP 发现应答解析"
        )
        expect(
            HostUDPDiscoveryParser.endpoint(
                fromResponse: Data("bad".utf8),
                host: "192.168.1.23"
            ) == nil,
            "无效 UDP 应答被拒绝"
        )
        expect(
            HostUDPDiscoveryParser.endpoint(fromResponse: udpResponse, host: "") == nil,
            "空主机名 UDP 应答被拒绝"
        )

        // 诊断报告组装：三段结构与空态占位。
        let diagnosticReport = DiagnosticReportBuilder.reportText(
            environment: ["macOS": "26.4", "架构": "arm64"],
            entries: [DiagnosticEntry(
                level: .warning,
                message: "投屏进程中断",
                date: Date(timeIntervalSinceReferenceDate: 700_000)
            )],
            osLogLines: ["line-1"],
            generatedAt: Date(timeIntervalSinceReferenceDate: 700_100)
        )
        expect(
            diagnosticReport.contains("== 运行环境 ==")
                && diagnosticReport.contains("macOS: 26.4"),
            "诊断报告环境快照"
        )
        expect(
            diagnosticReport.contains("[warning]")
                && diagnosticReport.contains("投屏进程中断")
                && diagnosticReport.contains("line-1"),
            "诊断报告日志段落"
        )
        let emptyDiagnosticReport = DiagnosticReportBuilder.reportText(
            environment: [:],
            entries: [],
            osLogLines: []
        )
        expect(
            emptyDiagnosticReport.contains("（暂无记录）")
                && emptyDiagnosticReport.contains("（本进程没有可导出的统一日志）"),
            "诊断报告空态占位"
        )

        // 剪贴板推送命令：截断按加密封装后的线路字节预算，确保不超过
        // 已安装手机 Host 的 16384 字符会话行上限。
        let clipboardCommand = HostRemoteCommand(
            clipboardText: String(repeating: "剪", count: 20_000)
        )
        expect(clipboardCommand.action == "setClipboard", "剪贴板命令动作")
        let clipboardInner = try JSONEncoder().encode(clipboardCommand)
        let clipboardLineLength = ((clipboardInner.count + 16 + 2) / 3) * 4 + 96
        expect(
            !(clipboardCommand.text ?? "").isEmpty
                && clipboardLineLength <= 16_384,
            "剪贴板文本截断后封装仍在手机行上限内"
        )
        let clipboardJSON = String(
            data: try JSONEncoder().encode(HostRemoteCommand(clipboardText: "你好")),
            encoding: .utf8
        ) ?? ""
        expect(
            clipboardJSON.contains("\"action\":\"setClipboard\"")
                && clipboardJSON.contains("你好"),
            "剪贴板命令编码"
        )
        let launchCommand = HostRemoteCommand(packageName: "com.example.notes")
        expect(
            launchCommand?.action == "launchApp"
                && launchCommand?.packageName == "com.example.notes",
            "应用启动命令编码"
        )
        expect(
            HostRemoteCommand(packageName: "https://example.com") == nil
                && HostRemoteCommand(packageName: "com.example.notes;whoami") == nil,
            "应用包名拒绝 URI 和命令注入"
        )
        let tapJSON = String(
            data: try JSONEncoder().encode(HostRemoteCommand(tapX: 0.5, y: 0.5)),
            encoding: .utf8
        ) ?? ""
        expect(
            !tapJSON.contains("\"text\"") && !tapJSON.contains("\"packageName\""),
            "普通输入命令不带文本或包名字段"
        )

        // 帧合并器：delta 帧可被最新帧覆盖，但配置帧与关键帧必达且按序交付，
        // 新关键帧可取代排队中的旧关键帧与旧 delta 帧。
        func decodedFrame(
            _ pts: Int64,
            key: Bool = false,
            config: Bool = false
        ) -> HostDecodedVideoFrame {
            HostDecodedVideoFrame(
                frame: HostVideoFrame(
                    type: "videoFrame",
                    ptsUs: pts,
                    key: key,
                    config: config,
                    data: "",
                    commands: nil,
                    gestures: nil,
                    screenLocked: nil
                ),
                encodedData: Data()
            )
        }
        let coalescer = HostVideoFrameCoalescer()
        let deliveredBox = DeliveredFrameBox()
        let record: @MainActor @Sendable (HostDecodedVideoFrame) -> Void = { delivered in
            deliveredBox.append(delivered.frame.ptsUs)
        }
        // 在 MainActor 上连续提交，确保交付任务不会插入提交之间，结果确定。
        await MainActor.run {
            coalescer.submit(decodedFrame(0, config: true), deliver: record)
            coalescer.submit(decodedFrame(1, key: true), deliver: record)
            coalescer.submit(decodedFrame(2), deliver: record)
            coalescer.submit(decodedFrame(3), deliver: record)
        }
        try await Task.sleep(for: .milliseconds(200))
        expect(
            deliveredBox.snapshot() == [0, 1, 3],
            "帧合并器配置/关键帧必达且 delta 被合并"
        )
        deliveredBox.clear()
        await MainActor.run {
            coalescer.submit(decodedFrame(4, key: true), deliver: record)
            coalescer.submit(decodedFrame(5), deliver: record)
            coalescer.submit(decodedFrame(6, key: true), deliver: record)
        }
        try await Task.sleep(for: .milliseconds(200))
        expect(
            deliveredBox.snapshot() == [6],
            "新关键帧取代排队中的旧关键帧与旧 delta"
        )

        // scrcpy 启动参数组装：虚拟屏与 UHID 键盘开关映射。
        let scrcpyDevice = DeviceDescriptor(
            serial: "R58M123456A",
            availability: .device,
            model: "SM_A525F"
        )
        let defaultArguments = MirrorService.launchArguments(
            device: scrcpyDevice,
            configuration: MirrorConfiguration(
                profile: .balanced,
                controlInputMode: .directTouch,
                audioEnabled: false,
                clipboardSyncEnabled: false
            )
        )
        expect(
            defaultArguments.contains("--keyboard=sdk")
                && defaultArguments.contains("--no-audio")
                && !defaultArguments.contains("--new-display"),
            "scrcpy 默认参数组装"
        )
        let extendedArguments = MirrorService.launchArguments(
            device: scrcpyDevice,
            configuration: MirrorConfiguration(
                profile: .balanced,
                controlInputMode: .directTouch,
                audioEnabled: true,
                clipboardSyncEnabled: true,
                virtualDisplayEnabled: true,
                uhidKeyboardEnabled: true
            )
        )
        expect(
            extendedArguments.contains("--new-display")
                && extendedArguments.contains("--keyboard=uhid")
                && !extendedArguments.contains("--no-audio"),
            "scrcpy 虚拟屏与 UHID 参数组装"
        )

        var usbDevice = devices[0]
        usbDevice.hardwareSerial = "R58M123456A"
        var wifiDevice = devices[2]
        wifiDevice.hardwareSerial = "R58M123456A"
        let knownDevices = KnownDeviceLibrary.merging(
            knownDevices: [],
            liveDevices: [usbDevice, wifiDevice]
        )
        let managedDevices = KnownDeviceLibrary.managedDevices(
            knownDevices: knownDevices,
            liveDevices: [usbDevice, wifiDevice]
        )
        expect(knownDevices.count == 1, "USB 与 Wi-Fi 合并设备身份")
        expect(managedDevices[0].hasAuthorizedUSB, "合并设备保留 USB 通道")
        expect(managedDevices[0].hasAuthorizedWiFi, "合并设备保留 Wi-Fi 通道")
        expect(managedDevices[0].preferredTransport?.connectionMode == .wifi, "优先无线通道")
        let offlineDevices = KnownDeviceLibrary.managedDevices(
            knownDevices: knownDevices,
            liveDevices: []
        )
        expect(offlineDevices.count == 1 && !offlineDevices[0].isOnline, "离线设备记录保留")

        let aliasRecord = KnownDevice(
            id: wifiDevice.serial,
            model: "SM_A525F",
            firstSeenAt: .now.addingTimeInterval(-20),
            lastSeenAt: .now.addingTimeInterval(-10),
            lastWiFiAddress: wifiDevice.serial,
            permanentlyTrustsThisMac: false,
            connectionPreference: .usb,
            automaticallyStartsControl: false
        )
        let migratedDevices = KnownDeviceLibrary.merging(
            knownDevices: knownDevices + [aliasRecord],
            liveDevices: [usbDevice, wifiDevice]
        )
        expect(migratedDevices.count == 1, "临时 Wi-Fi 端点身份迁移去重")
        expect(migratedDevices[0].effectiveConnectionPreference == .usb, "迁移保留连接策略")
        expect(!migratedDevices[0].effectiveAutomaticallyStartsControl, "迁移保留自动控制偏好")
        let policyDevice = KnownDeviceLibrary.managedDevices(
            knownDevices: migratedDevices,
            liveDevices: [usbDevice, wifiDevice]
        )[0]
        expect(policyDevice.preferredTransport?.connectionMode == .usb, "USB 优先策略生效")

        let developerOptionsHierarchy = """
        <node text="停用 adb 授权超时功能" />
        <node resource-id="android:id/switch_widget" checked="false" bounds="[876,469][984,535]" />
        """
        let trustSwitch = DeveloperOptionsUIParser.authorizationTimeoutSwitchCenter(
            from: developerOptionsHierarchy
        )
        expect(trustSwitch?.x == 930 && trustSwitch?.y == 502, "长期信任开关定位")

        let sanitized = PrivacySanitizer.log("ABCDEF012345 at 192.168.1.44")
        expect(!sanitized.contains("ABCDEF012345"), "设备标识脱敏")
        expect(!sanitized.contains("192.168.1.44"), "IP 脱敏")

        if let runtime = try? ToolRuntime.discover() {
            expect(runtime.adbURL.deletingLastPathComponent().lastPathComponent == "platform-tools", "ADB 路径优先级")
            expect(runtime.scrcpyURL.deletingLastPathComponent().lastPathComponent == "scrcpy", "scrcpy 路径")
            expect(runtime.environment["ADB"] == runtime.adbURL.path, "scrcpy 固定使用 Platform-Tools ADB")
            expect(runtime.environment["ANDROID_ADB_SERVER_PORT"] == "5038", "独立 ADB 端口")
        } else {
            // 开源源码树不提交约 66 MB 的第三方二进制。运行时工具的
            // 集成断言在 bootstrap_tools.sh 完成后执行，核心自检不应
            // 因有意清理的本地缓存而失败。
            expect(true, "未下载运行工具时跳过工具路径集成检查")
        }

        let processResult = try await ProcessRunner().run(
            executable: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%s", "literal $(uname)"],
            environment: ProcessInfo.processInfo.environment,
            timeout: 2
        )
        expect(processResult.output == "literal $(uname)", "进程参数不经过 shell")

        print("自检通过：\(checks) 项")
    }
}

/// 帧合并器自检用的线程安全交付记录器。
private final class DeliveredFrameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Int64] = []

    func append(_ value: Int64) {
        lock.withLock { storage.append(value) }
    }

    func snapshot() -> [Int64] {
        lock.withLock { storage }
    }

    func clear() {
        lock.withLock { storage.removeAll() }
    }
}

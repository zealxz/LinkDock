import Foundation

/// Central product copy gateway. SwiftUI resolves these keys through the
/// package's default localization automatically; keep user-facing additions
/// in one place so brand voice and release review remain consistent.
enum L10n {
    static let appName = String(localized: "LinkDock", comment: "Product name")
    static let appTagline = String(
        localized: "本地安全连接 Android 的原生 macOS 控制台",
        comment: "Product tagline in settings/about page"
    )
    static let secureLocal = String(localized: "本地加密", comment: "Security claim badge")
    static let privateByDesign = String(
        localized: "无账户遥测",
        comment: "Privacy claim badge"
    )
    static let addDevice = String(localized: "添加设备", comment: "Sidebar action")
    static let myDevices = String(localized: "我的设备", comment: "Sidebar section")
    static let settings = String(localized: "设置", comment: "Settings action")
    static let diagnostics = String(localized: "诊断与日志", comment: "Diagnostics action")
    static let localSecurityMode = String(
        localized: "局域网安全模式",
        comment: "Connection security summary"
    )
    static let identityLocalOnly = String(
        localized: "身份与配对凭据仅保存在本机",
        comment: "Privacy summary"
    )
}

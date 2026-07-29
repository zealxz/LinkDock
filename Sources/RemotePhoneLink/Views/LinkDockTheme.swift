import AppKit
import SwiftUI

enum LinkDockBrand {
    static let name = L10n.appName
    static let subtitle = String(localized: "桌面端", comment: "Desktop product subtitle")

    static let appIcon: NSImage? = {
        var candidates: [URL] = []
        if let bundled = Bundle.main.url(forResource: "AppIcon", withExtension: "png") {
            candidates.append(bundled)
        }
        if let resourceDirectory = ProcessInfo.processInfo.environment[
            "REMOTE_PHONE_BUNDLE_RESOURCES_DIR"
        ] {
            candidates.append(
                URL(fileURLWithPath: resourceDirectory, isDirectory: true)
                    .appendingPathComponent("AppIcon.png")
            )
        }
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
                .appendingPathComponent(
                    "Sources/RemotePhoneLink/Resources/AppIcon.png"
                )
        )
        return candidates.lazy.compactMap(NSImage.init(contentsOf:)).first
    }()
}

// Local adaptive helper mirroring the one in LinkDockTokens.swift so the
// legacy palette gains Dark Mode support without touching call sites.
private func adaptive(
    light: (red: Double, green: Double, blue: Double, alpha: Double),
    dark: (red: Double, green: Double, blue: Double, alpha: Double)
) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let value = isDark ? dark : light
        return NSColor(
            srgbRed: value.red,
            green: value.green,
            blue: value.blue,
            alpha: value.alpha
        )
    })
}

enum LinkDockPalette {
    // The supplied visual system uses a warm, paper-like canvas instead of a
    // cold system white. All surfaces adapt automatically to Dark Mode while
    // keeping the same warm ramp so the product still reads as one piece.
    static let window = adaptive(
        light: (0.976, 0.966, 0.951, 1),
        dark: (0.113, 0.113, 0.125, 1)
    )
    static let chrome = adaptive(
        light: (0.992, 0.987, 0.979, 1),
        dark: (0.145, 0.145, 0.157, 1)
    )
    static let sidebar = adaptive(
        light: (0.985, 0.978, 0.966, 1),
        dark: (0.129, 0.129, 0.141, 1)
    )
    static let stage = adaptive(
        light: (0.957, 0.948, 0.934, 1),
        dark: (0.090, 0.090, 0.101, 1)
    )
    static let panel = adaptive(
        light: (0.989, 0.984, 0.975, 1),
        dark: (0.157, 0.157, 0.171, 1)
    )
    static let surface = adaptive(
        light: (1, 1, 1, 0.82),
        dark: (0.196, 0.196, 0.212, 0.86)
    )
    static let raised = adaptive(
        light: (1, 1, 1, 0.92),
        dark: (0.235, 0.235, 0.251, 0.95)
    )
    static let selected = adaptive(
        light: (0.910, 0.936, 1.0, 1),
        dark: (0.318, 0.573, 1.0, 0.18)
    )
    static let border = adaptive(
        light: (0, 0, 0, 0.075),
        dark: (1, 1, 1, 0.10)
    )
    static let strongBorder = adaptive(
        light: (0, 0, 0, 0.13),
        dark: (1, 1, 1, 0.18)
    )
    static let accent = adaptive(
        light: (0.145, 0.455, 0.973, 1),
        dark: (0.318, 0.573, 1.0, 1)
    )
    static let accentPressed = adaptive(
        light: (0.105, 0.367, 0.890, 1),
        dark: (0.235, 0.478, 0.929, 1)
    )
    static let accentViolet = adaptive(
        light: (0.365, 0.365, 0.922, 1),
        dark: (0.478, 0.522, 1.0, 1)
    )
    static let success = adaptive(
        light: (0.133, 0.773, 0.369, 1),
        dark: (0.235, 0.831, 0.459, 1)
    )
    static let warning = adaptive(
        light: (0.957, 0.600, 0.090, 1),
        dark: (0.980, 0.686, 0.192, 1)
    )
    static let danger = adaptive(
        light: (0.937, 0.267, 0.267, 1),
        dark: (0.973, 0.396, 0.396, 1)
    )
    static let shadow = adaptive(
        light: (0.267, 0.226, 0.176, 0.11),
        dark: (0, 0, 0, 0.45)
    )

    static let stageBackground = LinearGradient(
        colors: [
            adaptive(
                light: (0.970, 0.963, 0.951, 1),
                dark: (0.101, 0.101, 0.113, 1)
            ),
            adaptive(
                light: (0.940, 0.946, 0.952, 1),
                dark: (0.078, 0.086, 0.101, 1)
            ),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

enum LinkDockSpacing {
    static let xSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let regular: CGFloat = 16
    static let large: CGFloat = 20
    static let xLarge: CGFloat = 24
    static let section: CGFloat = 32
}

enum LinkDockRadius {
    static let control: CGFloat = 10
    static let card: CGFloat = 16
    static let panel: CGFloat = 20
}

struct LinkDockBrandLockup: View {
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 7 : 11) {
            if let appIcon = LinkDockBrand.appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: compact ? 6 : 9,
                            style: .continuous
                        )
                    )
                    .frame(
                        width: compact ? 24 : 34,
                        height: compact ? 24 : 34
                    )
                    .shadow(color: LinkDockPalette.accent.opacity(0.18), radius: 5, y: 2)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(LinkDockBrand.name)
                    .font(compact ? .headline : .title3.weight(.semibold))
                    .tracking(0.25)

                if !compact {
                    Text(LinkDockBrand.subtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(LinkDockBrand.name)
    }
}

struct LinkDockIconButtonStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isProminent ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(
                isProminent
                    ? (configuration.isPressed
                        ? LinkDockPalette.accentPressed
                        : LinkDockPalette.accent)
                    : (configuration.isPressed
                        ? LinkDockPalette.selected
                        : LinkDockPalette.surface),
                in: RoundedRectangle(cornerRadius: LinkDockRadius.control, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: LinkDockRadius.control, style: .continuous)
                    .stroke(
                        isProminent
                            ? LinkDockPalette.accent.opacity(0.42)
                            : LinkDockPalette.border,
                        lineWidth: 1
                    )
            }
            .shadow(
                color: isProminent
                    ? LinkDockPalette.accent.opacity(0.18)
                    : LinkDockPalette.shadow,
                radius: configuration.isPressed ? 2 : 7,
                y: configuration.isPressed ? 1 : 3
            )
    }
}

struct LinkDockPanel<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .background(
                LinkDockPalette.surface,
                in: RoundedRectangle(cornerRadius: LinkDockRadius.card, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: LinkDockRadius.card, style: .continuous)
                    .stroke(LinkDockPalette.border, lineWidth: 1)
            }
            .shadow(color: LinkDockPalette.shadow, radius: 12, y: 5)
    }
}

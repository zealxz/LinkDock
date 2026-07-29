import AppKit
import SwiftUI

// MARK: - Dynamic Color Helper

/// Creates a Color that adapts between light and dark appearances using
/// an NSColor dynamic provider (macOS-native adaptive behaviour).
private func dynamicColor(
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

// MARK: - Color Tokens

/// Semantic color tokens for LinkDock's adaptive visual system.
/// Business code must use these names; raw RGB is not allowed in views.
/// All surface/text/border tokens adapt automatically to Dark Mode.
enum YQColor {
    // Surfaces
    static let canvas = dynamicColor(
        light: (0.973, 0.961, 0.937, 1),      // #F8F5EF warm paper
        dark: (0.113, 0.113, 0.125, 1)        // #1D1D20 warm graphite
    )
    static let surface = dynamicColor(
        light: (1, 1, 1, 0.90),
        dark: (0.176, 0.176, 0.192, 0.92)     // #2D2D31
    )
    static let surfaceRaised = dynamicColor(
        light: (1, 1, 1, 1),
        dark: (0.216, 0.216, 0.235, 1)        // #37373C
    )
    static let stage = dynamicColor(
        light: (0.945, 0.941, 0.929, 1),
        dark: (0.090, 0.090, 0.101, 1)
    )
    static let stageGradient = LinearGradient(
        colors: [
            dynamicColor(
                light: (0.945, 0.941, 0.929, 1),   // #F1F0ED
                dark: (0.101, 0.101, 0.113, 1)
            ),
            dynamicColor(
                light: (0.933, 0.945, 0.961, 1),   // #EEF1F5
                dark: (0.078, 0.086, 0.101, 1)
            ),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    // Text
    static let textPrimary = dynamicColor(
        light: (0.090, 0.098, 0.122, 1),      // #17191F
        dark: (0.933, 0.933, 0.945, 1)        // #EEEEF1
    )
    static let textSecondary = dynamicColor(
        light: (0.427, 0.451, 0.486, 1),      // #6D737C
        dark: (0.627, 0.647, 0.678, 1)        // #A0A5AD
    )

    // Borders
    static let border = dynamicColor(
        light: (0.090, 0.098, 0.122, 0.08),
        dark: (1, 1, 1, 0.10)
    )
    static let borderStrong = dynamicColor(
        light: (0.090, 0.098, 0.122, 0.14),
        dark: (1, 1, 1, 0.18)
    )

    // Brand / Action — brand blue stays consistent in both appearances,
    // slightly brighter in dark mode for contrast on graphite surfaces.
    static let primary = dynamicColor(
        light: (0.173, 0.490, 0.996, 1),      // #2C7DFE
        dark: (0.318, 0.573, 1.0, 1)          // #5192FF
    )
    static let primaryPressed = dynamicColor(
        light: (0.106, 0.384, 0.878, 1),      // #1B62E0
        dark: (0.235, 0.478, 0.929, 1)
    )
    static let info = dynamicColor(
        light: (0.345, 0.396, 0.949, 1),      // #5865F2
        dark: (0.478, 0.522, 1.0, 1)
    )

    // Semantic status
    static let success = dynamicColor(
        light: (0.133, 0.773, 0.369, 1),      // #22C55E
        dark: (0.235, 0.831, 0.459, 1)
    )
    static let warning = dynamicColor(
        light: (0.961, 0.620, 0.043, 1),      // #F59E0B
        dark: (0.980, 0.686, 0.192, 1)
    )
    static let error = dynamicColor(
        light: (0.937, 0.267, 0.267, 1),      // #EF4444
        dark: (0.973, 0.396, 0.396, 1)
    )

    // Component
    static let selected = dynamicColor(
        light: (0.173, 0.490, 0.996, 0.08),
        dark: (0.318, 0.573, 1.0, 0.16)
    )
    static let hover = dynamicColor(
        light: (0, 0, 0, 0.04),
        dark: (1, 1, 1, 0.06)
    )
}

// MARK: - Typography Tokens

/// Font tokens matching the design system specification (Section 3.2).
/// Uses SF Pro / PingFang SC system fallback on macOS.
enum YQFont {
    static let h1 = Font.system(size: 28, weight: .semibold)
    static let h2 = Font.system(size: 22, weight: .semibold)
    static let h3 = Font.system(size: 18, weight: .semibold)
    static let body = Font.system(size: 14, weight: .regular)
    static let bodyEmphasis = Font.system(size: 14, weight: .medium)
    static let caption = Font.system(size: 12, weight: .regular)
    static let captionMedium = Font.system(size: 12, weight: .medium)
    static let micro = Font.system(size: 11, weight: .regular)
    static let microMedium = Font.system(size: 11, weight: .medium)
}

// MARK: - Spacing Tokens

/// Spacing scale (Section 3.3): 4/8/12/16/20/24/32/40/48/64.
enum YQSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 40
    static let section: CGFloat = 48
    static let page: CGFloat = 64
}

// MARK: - Radius Tokens

/// Corner radius scale (Section 3.3).
enum YQRadius {
    static let control: CGFloat = 10
    static let smallCard: CGFloat = 12
    static let card: CGFloat = 16
    static let panel: CGFloat = 20
    static let window: CGFloat = 24
}

// MARK: - Shadow Tokens

/// Shadow presets for elevation hierarchy (Section 3.3).
enum YQShadow {
    static let card = ShadowStyle(color: .black.opacity(0.09), radius: 12, y: 4)
    static let cardHover = ShadowStyle(color: .black.opacity(0.13), radius: 16, y: 6)
    static let phone = ShadowStyle(color: .black.opacity(0.19), radius: 26, y: 12)
}

struct ShadowStyle {
    let color: Color
    let radius: CGFloat
    let y: CGFloat
}

extension View {
    func yqShadow(_ style: ShadowStyle) -> some View {
        shadow(color: style.color, radius: style.radius, y: style.y)
    }
}

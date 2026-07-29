import SwiftUI

// MARK: - Button Variant

enum YQButtonVariant {
    case primary    // Blue background, white text
    case secondary  // White background, gray border
    case danger     // Red background, white text
    case ghost      // Transparent, text-only
}

enum YQButtonSize {
    case small      // 32pt height
    case medium     // 36pt height
    case large      // 40pt height

    var height: CGFloat {
        switch self {
        case .small: 32
        case .medium: 36
        case .large: 40
        }
    }

    var font: Font {
        switch self {
        case .small: .system(size: 12, weight: .semibold)
        case .medium: .system(size: 13, weight: .semibold)
        case .large: .system(size: 14, weight: .semibold)
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .small: 10
        case .medium: 14
        case .large: 18
        }
    }
}

// MARK: - LinkDock Button

struct YQButton: View {
    let title: String
    var icon: String?
    var variant: YQButtonVariant = .primary
    var size: YQButtonSize = .medium
    var isLoading: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.8)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: size == .small ? 12 : 14))
                }
                Text(title)
            }
        }
        .buttonStyle(YQButtonStyle(variant: variant, size: size))
        .disabled(isLoading)
    }
}

// MARK: - Button Style

struct YQButtonStyle: ButtonStyle {
    let variant: YQButtonVariant
    let size: YQButtonSize

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(size.font)
            .foregroundStyle(foregroundColor(pressed: configuration.isPressed))
            .padding(.horizontal, size.horizontalPadding)
            .frame(minHeight: size.height)
            .background(
                background(pressed: configuration.isPressed),
                in: RoundedRectangle(cornerRadius: YQRadius.control, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: YQRadius.control, style: .continuous)
                    .stroke(borderColor(pressed: configuration.isPressed), lineWidth: 1)
            }
            .shadow(
                color: shadowColor,
                radius: configuration.isPressed ? 2 : 6,
                y: configuration.isPressed ? 1 : 3
            )
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.easeInOut(duration: 0.12), value: configuration.isPressed)
    }

    private func foregroundColor(pressed: Bool) -> Color {
        switch variant {
        case .primary, .danger:
            .white
        case .secondary:
            pressed ? YQColor.textPrimary : YQColor.textPrimary
        case .ghost:
            YQColor.primary
        }
    }

    private func background(pressed: Bool) -> Color {
        switch variant {
        case .primary:
            pressed ? YQColor.primaryPressed : YQColor.primary
        case .secondary:
            pressed ? YQColor.selected : YQColor.surfaceRaised
        case .danger:
            pressed ? YQColor.error.opacity(0.85) : YQColor.error
        case .ghost:
            pressed ? YQColor.selected : .clear
        }
    }

    private func borderColor(pressed: Bool) -> Color {
        switch variant {
        case .primary:
            YQColor.primary.opacity(0.4)
        case .secondary:
            YQColor.border
        case .danger:
            YQColor.error.opacity(0.4)
        case .ghost:
            .clear
        }
    }

    private var shadowColor: Color {
        switch variant {
        case .primary:
            YQColor.primary.opacity(0.18)
        case .danger:
            YQColor.error.opacity(0.18)
        case .secondary, .ghost:
            .black.opacity(0.06)
        }
    }
}

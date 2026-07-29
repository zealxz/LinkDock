import SwiftUI

// MARK: - Directional Pad

/// A directional control pad with 4 swipe directions + center Home button.
/// Below the pad: Back, Recents, and Lock/Wake quick-access buttons.
/// Designed to wrap the phone screen or sit inside the inspector card.
struct YQDirectionalPad: View {
    let onDirection: (PadDirection) -> Void
    let onAction: (PadAction) -> Void
    var disabledDirections: Set<PadDirection> = []
    var disabledActions: Set<PadAction> = []

    var body: some View {
        VStack(spacing: YQSpacing.md) {
            // Main directional grid
            VStack(spacing: 2) {
                // Up
                padButton(direction: .up, icon: "chevron.up")

                HStack(spacing: 2) {
                    // Left
                    padButton(direction: .left, icon: "chevron.left")

                    // Center = Home
                    Button {
                        onAction(.home)
                    } label: {
                        Text("主页")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(PadCenterButtonStyle())
                    .disabled(disabledActions.contains(.home))

                    // Right
                    padButton(direction: .right, icon: "chevron.right")
                }

                // Down
                padButton(direction: .down, icon: "chevron.down")
            }

            // Quick action row
            HStack(spacing: YQSpacing.xs) {
                quickAction(.back, icon: "arrow.uturn.backward", label: "返回")
                quickAction(.recents, icon: "square.on.square", label: "最近")
                quickAction(.lockWake, icon: "lock.fill", label: "锁屏")
            }
        }
    }

    // MARK: - Sub-views

    private func padButton(direction: PadDirection, icon: String) -> some View {
        Button {
            onDirection(direction)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(PadDirectionButtonStyle())
        .disabled(disabledDirections.contains(direction))
    }

    private func quickAction(_ action: PadAction, icon: String, label: String) -> some View {
        Button {
            onAction(action)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                Text(label)
                    .font(.system(size: 9, weight: .medium))
            }
            .frame(width: 52, height: 40)
        }
        .buttonStyle(PadQuickActionStyle())
        .disabled(disabledActions.contains(action))
    }
}

// MARK: - Pad Types

enum PadDirection: Hashable {
    case up, down, left, right
}

enum PadAction: Hashable {
    case home, back, recents, lockWake
}

// MARK: - Pad Button Styles

private struct PadDirectionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? YQColor.textPrimary : YQColor.textSecondary.opacity(0.5))
            .background(
                configuration.isPressed ? YQColor.selected : YQColor.surface,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(YQColor.border, lineWidth: 1)
            }
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct PadCenterButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? YQColor.primary : YQColor.textSecondary.opacity(0.5))
            .background(
                configuration.isPressed
                    ? YQColor.primary.opacity(0.15)
                    : YQColor.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(YQColor.primary.opacity(0.25), lineWidth: 1)
            }
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct PadQuickActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? YQColor.textPrimary : YQColor.textSecondary.opacity(0.5))
            .background(
                configuration.isPressed ? YQColor.selected : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

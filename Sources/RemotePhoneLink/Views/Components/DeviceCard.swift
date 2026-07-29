import SwiftUI

// MARK: - Device Card

/// A device card component for the device library/sidebar.
/// Shows device name, status, connection type, and metadata.
/// Tapping enters the control workspace.
struct YQDeviceCard: View {
    let name: String
    let status: YQDeviceStatus
    var connectionType: String?  // "局域网" / "USB"
    var subtitle: String?        // Model, android version, etc.
    var isSelected: Bool = false
    var onTap: (() -> Void)?

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: YQSpacing.sm) {
            // Status indicator dot
            Circle()
                .fill(status.color)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(YQFont.bodyEmphasis)
                    .foregroundStyle(YQColor.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(status.title)
                        .font(YQFont.caption)
                        .foregroundStyle(status.color)

                    if let connectionType {
                        Text("·")
                            .font(YQFont.caption)
                            .foregroundStyle(YQColor.textSecondary)
                        Text(connectionType)
                            .font(YQFont.caption)
                            .foregroundStyle(YQColor.textSecondary)
                    }
                }
            }

            Spacer(minLength: 0)

            if let subtitle {
                Text(subtitle)
                    .font(YQFont.micro)
                    .foregroundStyle(YQColor.textSecondary)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(YQColor.textSecondary.opacity(0.6))
        }
        .padding(.horizontal, YQSpacing.md)
        .padding(.vertical, YQSpacing.sm)
        .background(
            isSelected
                ? YQColor.selected
                : (isHovered ? YQColor.hover : Color.clear),
            in: RoundedRectangle(cornerRadius: YQRadius.control, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: YQRadius.control, style: .continuous))
        .onTapGesture { onTap?() }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Add Device Card

/// A dashed-border card for the "Add Device" action in the device list.
struct YQAddDeviceCard: View {
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: YQSpacing.xs) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(YQColor.primary)
                Text("添加设备")
                    .font(YQFont.bodyEmphasis)
                    .foregroundStyle(YQColor.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, YQSpacing.sm)
        }
        .buttonStyle(.plain)
        .background(
            isHovered ? YQColor.primary.opacity(0.04) : Color.clear,
            in: RoundedRectangle(cornerRadius: YQRadius.control, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: YQRadius.control, style: .continuous)
                .strokeBorder(
                    YQColor.primary.opacity(0.3),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

import SwiftUI

// MARK: - LinkDock Card

/// A versatile card container that replaces both SectionCard and LinkDockPanel.
/// Supports optional title area, hover elevation, and border emphasis.
struct YQCard<Content: View>: View {
    var title: String?
    var icon: String?
    var emphasized: Bool = false
    @ViewBuilder let content: Content

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: YQSpacing.sm) {
            if let title {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 14, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(YQColor.primary)
                    }
                    Text(title)
                        .font(YQFont.bodyEmphasis)
                        .foregroundStyle(YQColor.textPrimary)
                }
            }
            content
        }
        .padding(YQSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isHovered ? YQColor.surfaceRaised : YQColor.surface,
            in: RoundedRectangle(cornerRadius: YQRadius.card, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: YQRadius.card, style: .continuous)
                .stroke(
                    emphasized ? YQColor.borderStrong : YQColor.border,
                    lineWidth: 1
                )
        }
        .shadow(
            color: (isHovered ? YQShadow.cardHover : YQShadow.card).color,
            radius: (isHovered ? YQShadow.cardHover : YQShadow.card).radius,
            y: (isHovered ? YQShadow.cardHover : YQShadow.card).y
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}

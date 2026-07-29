import SwiftUI

// MARK: - Feedback Level

enum YQFeedbackLevel {
    case success
    case info
    case warning
    case error

    var color: Color {
        switch self {
        case .success: YQColor.success
        case .info: YQColor.info
        case .warning: YQColor.warning
        case .error: YQColor.error
        }
    }

    var icon: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.circle.fill"
        }
    }
}

// MARK: - Feedback Banner

/// A non-intrusive feedback banner for Toast, persistent Banner, and InlineError.
/// Positioned in the workspace bottom bar or top chrome — never over the phone screen.
struct YQFeedbackBanner: View {
    let message: String
    let level: YQFeedbackLevel
    var actionTitle: String?
    var action: (() -> Void)?
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: YQSpacing.xs) {
            Image(systemName: level.icon)
                .font(.system(size: 14))
                .foregroundStyle(level.color)

            Text(message)
                .font(YQFont.caption)
                .foregroundStyle(YQColor.textPrimary)
                .lineLimit(2)

            Spacer(minLength: 4)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(YQFont.captionMedium)
                    .foregroundStyle(level.color)
                    .buttonStyle(.plain)
            }

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(YQColor.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, YQSpacing.md)
        .padding(.vertical, YQSpacing.xs)
        .background(
            level.color.opacity(0.08),
            in: RoundedRectangle(cornerRadius: YQRadius.control, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: YQRadius.control, style: .continuous)
                .stroke(level.color.opacity(0.20), lineWidth: 1)
        }
    }
}

// MARK: - Toast Modifier

/// Auto-dismissing toast overlay. Use via `.yqToast(...)` modifier.
struct YQToastModifier: ViewModifier {
    @Binding var isPresented: Bool
    let message: String
    let level: YQFeedbackLevel
    var duration: TimeInterval = 1.6

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if isPresented {
                YQFeedbackBanner(message: message, level: level)
                    .padding(.horizontal, YQSpacing.xl)
                    .padding(.bottom, YQSpacing.md)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onAppear {
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(duration))
                            withAnimation(.easeOut(duration: 0.3)) {
                                isPresented = false
                            }
                        }
                    }
            }
        }
        .animation(.spring(duration: 0.35), value: isPresented)
    }
}

extension View {
    func yqToast(
        isPresented: Binding<Bool>,
        message: String,
        level: YQFeedbackLevel = .success,
        duration: TimeInterval = 1.6
    ) -> some View {
        modifier(YQToastModifier(
            isPresented: isPresented,
            message: message,
            level: level,
            duration: duration
        ))
    }
}

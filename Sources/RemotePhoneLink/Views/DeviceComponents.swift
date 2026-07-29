import SwiftUI

struct StatusPill: View {
    let title: String
    let color: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct ConnectionBadge: View {
    let title: String
    let systemImage: String
    let isActive: Bool

    var body: some View {
        Label(isActive ? "\(title) 已连接" : "\(title) 未连接", systemImage: systemImage)
            .font(.caption.weight(.medium))
            .foregroundStyle(isActive ? Color.green : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                (isActive ? Color.green : Color.secondary).opacity(0.1),
                in: Capsule()
            )
    }
}

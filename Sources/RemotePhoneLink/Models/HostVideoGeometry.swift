import CoreGraphics

/// The video renderer uses `resizeAspect` inside the padded stage. Keep all
/// pointer injection math in the same coordinate system so a click on the Mac
/// lands on the pixel the owner actually sees on the phone.
enum HostVideoGeometry {
    static let stageInset: CGFloat = 22

    static func fittedVideoRect(
        source: CGSize,
        in container: CGSize,
        inset: CGFloat = stageInset
    ) -> CGRect? {
        guard source.width > 0,
              source.height > 0,
              container.width > inset * 2,
              container.height > inset * 2
        else { return nil }

        let available = CGRect(
            x: inset,
            y: inset,
            width: container.width - inset * 2,
            height: container.height - inset * 2
        )
        let scale = min(available.width / source.width, available.height / source.height)
        guard scale.isFinite, scale > 0 else { return nil }

        let fittedSize = CGSize(
            width: source.width * scale,
            height: source.height * scale
        )
        return CGRect(
            x: available.midX - fittedSize.width / 2,
            y: available.midY - fittedSize.height / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }

    static func normalized(_ point: CGPoint, in videoRect: CGRect) -> CGPoint? {
        guard videoRect.width > 0,
              videoRect.height > 0,
              videoRect.contains(point)
        else { return nil }

        return CGPoint(
            x: min(max((point.x - videoRect.minX) / videoRect.width, 0), 1),
            y: min(max((point.y - videoRect.minY) / videoRect.height, 0), 1)
        )
    }
}

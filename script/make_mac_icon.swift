import AppKit
import CoreGraphics

// Generates a macOS-standard app icon: 1024x1024 canvas with the artwork
// scaled to 824x824, centered, clipped to the Big Sur squircle-like rounded
// rect (radius ~185pt) with fully transparent corners and margins.
// Usage: swift make_mac_icon.swift <input.png> <output.png>

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write("usage: make_mac_icon <input.png> <output.png>\n".data(using: .utf8)!)
    exit(1)
}

guard let source = NSImage(contentsOfFile: arguments[1]),
      let sourceRep = source.representations.first else {
    FileHandle.standardError.write("cannot load input image\n".data(using: .utf8)!)
    exit(1)
}

let canvasSize = 1024
let shapeSize: CGFloat = 824
let cornerRadius: CGFloat = 185
let inset = (CGFloat(canvasSize) - shapeSize) / 2

guard let context = CGContext(
    data: nil,
    width: canvasSize,
    height: canvasSize,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    FileHandle.standardError.write("cannot create context\n".data(using: .utf8)!)
    exit(1)
}

let shapeRect = CGRect(x: inset, y: inset, width: shapeSize, height: shapeSize)
let clipPath = CGPath(
    roundedRect: shapeRect,
    cornerWidth: cornerRadius,
    cornerHeight: cornerRadius,
    transform: nil
)
context.addPath(clipPath)
context.clip()

var proposedRect = CGRect(x: 0, y: 0, width: sourceRep.pixelsWide, height: sourceRep.pixelsHigh)
guard let cgImage = source.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
    FileHandle.standardError.write("cannot get CGImage\n".data(using: .utf8)!)
    exit(1)
}

// Slightly overscan the source so its own baked-in rounded corners (with
// white behind them) fall outside the clip path and are cropped away.
let overscan: CGFloat = 1.06
let drawSize = shapeSize * overscan
let drawOrigin = (CGFloat(canvasSize) - drawSize) / 2
context.interpolationQuality = .high
context.draw(cgImage, in: CGRect(x: drawOrigin, y: drawOrigin, width: drawSize, height: drawSize))

guard let output = context.makeImage() else {
    FileHandle.standardError.write("cannot render output\n".data(using: .utf8)!)
    exit(1)
}

let outputRep = NSBitmapImageRep(cgImage: output)
guard let pngData = outputRep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("cannot encode png\n".data(using: .utf8)!)
    exit(1)
}

do {
    try pngData.write(to: URL(fileURLWithPath: arguments[2]))
    print("written: \(arguments[2])")
} catch {
    FileHandle.standardError.write("write failed: \(error)\n".data(using: .utf8)!)
    exit(1)
}

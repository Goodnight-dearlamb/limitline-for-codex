#!/usr/bin/env swift

import AppKit
import Foundation

let outputURL: URL
if CommandLine.arguments.count > 1 {
    outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
} else {
    outputURL = URL(fileURLWithPath: "Resources/AppIcon-1024.png")
}
let icnsURL: URL
if CommandLine.arguments.count > 2 {
    icnsURL = URL(fileURLWithPath: CommandLine.arguments[2])
} else {
    icnsURL = outputURL.deletingLastPathComponent().appendingPathComponent("AppIcon.icns")
}

let size = 1024
guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fatalError("Unable to create icon canvas")
}

bitmap.size = NSSize(width: size, height: size)
NSGraphicsContext.saveGraphicsState()
guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fatalError("Unable to create graphics context")
}
NSGraphicsContext.current = context
context.shouldAntialias = true
context.imageInterpolation = .high

NSColor.clear.setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()

let paper = NSColor(srgbRed: 231 / 255, green: 230 / 255, blue: 223 / 255, alpha: 1)
let ink = NSColor(srgbRed: 21 / 255, green: 21 / 255, blue: 19 / 255, alpha: 1)
let blue = NSColor(srgbRed: 23 / 255, green: 51 / 255, blue: 209 / 255, alpha: 1)
let vermilion = NSColor(srgbRed: 234 / 255, green: 63 / 255, blue: 40 / 255, alpha: 1)

let tile = NSBezierPath(
    roundedRect: NSRect(x: 42, y: 42, width: 940, height: 940),
    xRadius: 205,
    yRadius: 205
)
paper.setFill()
tile.fill()

func strokeArc(radius: CGFloat, start: CGFloat, end: CGFloat, width: CGFloat) {
    let path = NSBezierPath()
    path.lineWidth = width
    path.lineCapStyle = .butt
    path.appendArc(
        withCenter: NSPoint(x: 512, y: 512),
        radius: radius,
        startAngle: start,
        endAngle: end
    )
    ink.setStroke()
    path.stroke()
}

// Broken outer measurement ring, leaving deliberate registration gaps.
for segment in [(7.0, 83.0), (97.0, 173.0), (187.0, 263.0), (277.0, 353.0)] {
    strokeArc(radius: 326, start: segment.0, end: segment.1, width: 34)
}

// Partial inner ring: the unfilled side leaves visual room for the quota hand.
strokeArc(radius: 220, start: 136, end: 314, width: 34)

// Cardinal registration marks.
for rect in [
    NSRect(x: 494, y: 808, width: 36, height: 104),
    NSRect(x: 494, y: 112, width: 36, height: 104),
    NSRect(x: 112, y: 494, width: 104, height: 36),
    NSRect(x: 808, y: 494, width: 104, height: 36),
] {
    ink.setFill()
    rect.fill()
}

// The blue hand reads as both a gauge and a literal limit line.
let hand = NSBezierPath()
hand.move(to: NSPoint(x: 264, y: 264))
hand.line(to: NSPoint(x: 746, y: 746))
hand.lineWidth = 42
hand.lineCapStyle = .butt
blue.setStroke()
hand.stroke()

ink.setFill()
NSBezierPath(ovalIn: NSRect(x: 456, y: 456, width: 112, height: 112)).fill()

vermilion.setFill()
NSBezierPath(ovalIn: NSRect(x: 728, y: 728, width: 76, height: 76)).fill()

NSGraphicsContext.restoreGraphicsState()

guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Unable to encode icon PNG")
}
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
try png.write(to: outputURL)

guard let masterImage = NSImage(data: png) else {
    fatalError("Unable to read rendered icon")
}

func resizedPNG(size: Int) -> Data {
    guard let representation = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Unable to create \(size)-point icon")
    }

    representation.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    guard let resizeContext = NSGraphicsContext(bitmapImageRep: representation) else {
        fatalError("Unable to resize icon")
    }
    NSGraphicsContext.current = resizeContext
    resizeContext.shouldAntialias = true
    resizeContext.imageInterpolation = .high
    masterImage.draw(
        in: NSRect(x: 0, y: 0, width: size, height: size),
        from: NSRect(x: 0, y: 0, width: 1024, height: 1024),
        operation: .copy,
        fraction: 1
    )
    NSGraphicsContext.restoreGraphicsState()

    guard let data = representation.representation(using: .png, properties: [:]) else {
        fatalError("Unable to encode \(size)-point icon")
    }
    return data
}

func appendBigEndian(_ value: UInt32, to data: inout Data) {
    var bigEndian = value.bigEndian
    withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
}

let iconChunks: [(type: String, size: Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
]
let encodedChunks = iconChunks.map { chunk in
    (chunk.type, resizedPNG(size: chunk.size))
}

var icns = Data("icns".utf8)
let totalLength = 8 + encodedChunks.reduce(0) { $0 + 8 + $1.1.count }
appendBigEndian(UInt32(totalLength), to: &icns)
for (type, data) in encodedChunks {
    icns.append(Data(type.utf8))
    appendBigEndian(UInt32(data.count + 8), to: &icns)
    icns.append(data)
}
try icns.write(to: icnsURL)

print(outputURL.path)
print(icnsURL.path)

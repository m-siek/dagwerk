// Renders the Checklists app icon at all required sizes and writes them
// into Checklists/Assets.xcassets/AppIcon.appiconset/, updating the
// catalog's Contents.json to reference each file.
//
// Run from the project root:
//   swift tools/GenerateAppIcon.swift

import AppKit
import CoreGraphics
import Foundation

// MARK: - Variant configuration

enum Variant {
    case light
    case dark
    case tinted

    var bgGradient: (CGColor, CGColor) {
        switch self {
        case .light:
            return (NSColor(red: 0.30, green: 0.55, blue: 0.96, alpha: 1).cgColor,
                    NSColor(red: 0.20, green: 0.78, blue: 0.78, alpha: 1).cgColor)
        case .dark:
            return (NSColor(red: 0.10, green: 0.20, blue: 0.45, alpha: 1).cgColor,
                    NSColor(red: 0.04, green: 0.10, blue: 0.20, alpha: 1).cgColor)
        case .tinted:
            // Apple recommends grayscale for tinted; the user's wallpaper
            // colors it at runtime.
            return (NSColor(white: 0.18, alpha: 1).cgColor,
                    NSColor(white: 0.06, alpha: 1).cgColor)
        }
    }

    var cardColor: NSColor {
        switch self {
        case .light:  return .white
        case .dark:   return NSColor(white: 0.96, alpha: 1)
        case .tinted: return NSColor(white: 0.92, alpha: 1)
        }
    }

    var checkedFill: NSColor {
        switch self {
        case .light:  return NSColor(red: 0.20, green: 0.62, blue: 0.96, alpha: 1)
        case .dark:   return NSColor(red: 0.30, green: 0.70, blue: 1.00, alpha: 1)
        case .tinted: return NSColor(white: 0.30, alpha: 1)
        }
    }

    var pillColor: NSColor {
        switch self {
        case .light:  return NSColor(white: 0.85, alpha: 1)
        case .dark:   return NSColor(white: 0.78, alpha: 1)
        case .tinted: return NSColor(white: 0.78, alpha: 1)
        }
    }
}

// MARK: - Drawing

func drawIcon(size: CGFloat, variant: Variant) -> Data? {
    let pixelSize = NSSize(width: size, height: size)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                     pixelsWide: Int(size),
                                     pixelsHigh: Int(size),
                                     bitsPerSample: 8,
                                     samplesPerPixel: 4,
                                     hasAlpha: true,
                                     isPlanar: false,
                                     colorSpaceName: .deviceRGB,
                                     bitmapFormat: [],
                                     bytesPerRow: 0,
                                     bitsPerPixel: 32) else { return nil }
    rep.size = pixelSize

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { return nil }

    // 1) Squircle background
    let cornerRadius = size * 0.225  // matches modern iOS continuous corner
    let bgRect = CGRect(x: 0, y: 0, width: size, height: size)
    let bgPath = CGPath(roundedRect: bgRect,
                        cornerWidth: cornerRadius,
                        cornerHeight: cornerRadius,
                        transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    let (a, b) = variant.bgGradient
    let cg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [a, b] as CFArray,
                        locations: [0, 1])!
    ctx.drawLinearGradient(cg,
                           start: CGPoint(x: 0, y: size),
                           end: CGPoint(x: size, y: 0),
                           options: [])
    ctx.restoreGState()

    // 2) White card
    let inset = size * 0.18
    let cardRect = CGRect(x: inset, y: inset,
                          width: size - 2 * inset,
                          height: size - 2 * inset)
    let cardRadius = cornerRadius * 0.55

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.012),
                  blur: size * 0.04,
                  color: NSColor.black.withAlphaComponent(0.20).cgColor)
    variant.cardColor.setFill()
    NSBezierPath(roundedRect: cardRect,
                 xRadius: cardRadius,
                 yRadius: cardRadius).fill()
    ctx.restoreGState()

    // 3) Three rows of (checkbox + pill)
    let leftInset = cardRect.width * 0.12
    let rightInset = cardRect.width * 0.10
    let checkboxSize = cardRect.width * 0.16
    let checkboxRadius = checkboxSize * 0.24
    let pillStartX = cardRect.minX + leftInset + checkboxSize + cardRect.width * 0.06
    let pillEndX = cardRect.maxX - rightInset
    let pillHeight = checkboxSize * 0.42

    let rows: [(checked: Bool, pillFrac: CGFloat)] = [
        (true,  0.95),
        (true,  0.78),
        (false, 0.60)
    ]
    let totalRowHeight = checkboxSize
    let rowGap = (cardRect.height - 2 * cardRect.height * 0.18 - totalRowHeight * CGFloat(rows.count))
                 / CGFloat(rows.count - 1)
    let topY = cardRect.maxY - cardRect.height * 0.18 - totalRowHeight

    for (i, row) in rows.enumerated() {
        let y = topY - CGFloat(i) * (totalRowHeight + rowGap)
        let centerY = y + totalRowHeight / 2

        // Checkbox
        let cbRect = CGRect(x: cardRect.minX + leftInset,
                            y: centerY - checkboxSize / 2,
                            width: checkboxSize,
                            height: checkboxSize)
        let cbPath = NSBezierPath(roundedRect: cbRect,
                                  xRadius: checkboxRadius,
                                  yRadius: checkboxRadius)
        if row.checked {
            variant.checkedFill.setFill()
            cbPath.fill()
            // Checkmark
            let inset = checkboxSize * 0.22
            let chk = NSBezierPath()
            chk.move(to: NSPoint(x: cbRect.minX + inset,
                                 y: cbRect.minY + checkboxSize * 0.50))
            chk.line(to: NSPoint(x: cbRect.minX + checkboxSize * 0.42,
                                 y: cbRect.minY + inset))
            chk.line(to: NSPoint(x: cbRect.maxX - inset * 0.9,
                                 y: cbRect.maxY - inset))
            chk.lineWidth = checkboxSize * 0.16
            chk.lineCapStyle = .round
            chk.lineJoinStyle = .round
            NSColor.white.setStroke()
            chk.stroke()
        } else {
            // Empty: stroked outline
            variant.pillColor.setStroke()
            cbPath.lineWidth = checkboxSize * 0.10
            cbPath.stroke()
        }

        // Pill
        let pillWidth = (pillEndX - pillStartX) * row.pillFrac
        let pillRect = CGRect(x: pillStartX,
                              y: centerY - pillHeight / 2,
                              width: pillWidth,
                              height: pillHeight)
        let color: NSColor = row.checked
            ? variant.checkedFill.withAlphaComponent(0.55)
            : variant.pillColor
        color.setFill()
        NSBezierPath(roundedRect: pillRect,
                     xRadius: pillHeight / 2,
                     yRadius: pillHeight / 2).fill()
    }

    return rep.representation(using: .png, properties: [:])
}

// MARK: - Output

let fm = FileManager.default
let cwd = fm.currentDirectoryPath
let iconsetURL = URL(fileURLWithPath: cwd)
    .appendingPathComponent("Checklists/Assets.xcassets/AppIcon.appiconset")

guard fm.fileExists(atPath: iconsetURL.path) else {
    fputs("AppIcon.appiconset not found at \(iconsetURL.path). Run from project root.\n", stderr)
    exit(1)
}

func write(_ data: Data, name: String) {
    let url = iconsetURL.appendingPathComponent(name)
    do {
        try data.write(to: url)
        print("✓ \(name)")
    } catch {
        fputs("✗ \(name): \(error)\n", stderr)
        exit(1)
    }
}

// 1) iOS — three 1024×1024 variants
for (variant, file) in [
    (Variant.light,  "iOS-light-1024.png"),
    (Variant.dark,   "iOS-dark-1024.png"),
    (Variant.tinted, "iOS-tinted-1024.png")
] {
    if let data = drawIcon(size: 1024, variant: variant) {
        write(data, name: file)
    }
}

// 2) macOS — render every unique pixel size with a fresh draw call (sharp
// at small sizes; 16x16 looks rough if downsampled from 1024).
let macSizes: [(pixels: Int, fileName: String, contents: (Int, String))] = [
    (16,   "mac-16.png",      (16,  "1x")),
    (32,   "mac-16@2x.png",   (16,  "2x")),
    (32,   "mac-32.png",      (32,  "1x")),
    (64,   "mac-32@2x.png",   (32,  "2x")),
    (128,  "mac-128.png",     (128, "1x")),
    (256,  "mac-128@2x.png",  (128, "2x")),
    (256,  "mac-256.png",     (256, "1x")),
    (512,  "mac-256@2x.png",  (256, "2x")),
    (512,  "mac-512.png",     (512, "1x")),
    (1024, "mac-512@2x.png",  (512, "2x"))
]
// Cache rendered pixels: same size → same image.
var rendered: [Int: Data] = [:]
for entry in macSizes {
    if rendered[entry.pixels] == nil,
       let data = drawIcon(size: CGFloat(entry.pixels), variant: .light) {
        rendered[entry.pixels] = data
    }
    if let data = rendered[entry.pixels] {
        write(data, name: entry.fileName)
    }
}

// 3) Contents.json wiring
struct Image: Codable {
    var idiom: String
    var size: String
    var platform: String?
    var scale: String?
    var filename: String?
    var appearances: [Appearance]?
}
struct Appearance: Codable {
    var appearance: String
    var value: String
}
struct Catalog: Codable {
    var images: [Image]
    var info: Info
}
struct Info: Codable {
    var author: String
    var version: Int
}

let images: [Image] = [
    // iOS — 1024 light
    Image(idiom: "universal", size: "1024x1024", platform: "ios",
          scale: nil, filename: "iOS-light-1024.png", appearances: nil),
    // iOS — 1024 dark
    Image(idiom: "universal", size: "1024x1024", platform: "ios",
          scale: nil, filename: "iOS-dark-1024.png",
          appearances: [Appearance(appearance: "luminosity", value: "dark")]),
    // iOS — 1024 tinted
    Image(idiom: "universal", size: "1024x1024", platform: "ios",
          scale: nil, filename: "iOS-tinted-1024.png",
          appearances: [Appearance(appearance: "luminosity", value: "tinted")]),
    // macOS sizes
    Image(idiom: "mac", size: "16x16",   platform: nil, scale: "1x", filename: "mac-16.png",     appearances: nil),
    Image(idiom: "mac", size: "16x16",   platform: nil, scale: "2x", filename: "mac-16@2x.png",  appearances: nil),
    Image(idiom: "mac", size: "32x32",   platform: nil, scale: "1x", filename: "mac-32.png",     appearances: nil),
    Image(idiom: "mac", size: "32x32",   platform: nil, scale: "2x", filename: "mac-32@2x.png",  appearances: nil),
    Image(idiom: "mac", size: "128x128", platform: nil, scale: "1x", filename: "mac-128.png",    appearances: nil),
    Image(idiom: "mac", size: "128x128", platform: nil, scale: "2x", filename: "mac-128@2x.png", appearances: nil),
    Image(idiom: "mac", size: "256x256", platform: nil, scale: "1x", filename: "mac-256.png",    appearances: nil),
    Image(idiom: "mac", size: "256x256", platform: nil, scale: "2x", filename: "mac-256@2x.png", appearances: nil),
    Image(idiom: "mac", size: "512x512", platform: nil, scale: "1x", filename: "mac-512.png",    appearances: nil),
    Image(idiom: "mac", size: "512x512", platform: nil, scale: "2x", filename: "mac-512@2x.png", appearances: nil)
]

let catalog = Catalog(images: images, info: Info(author: "xcode", version: 1))
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
let json = try encoder.encode(catalog)
let contentsURL = iconsetURL.appendingPathComponent("Contents.json")
try json.write(to: contentsURL)
print("✓ Contents.json")
print("Done.")

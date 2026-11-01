//
//  LabelDesign.swift
//  Checklists
//

import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Shared constants and conversions for the label designer. Geometry is stored
/// in millimetres (the label's real-world size); rendering and printing convert
/// to PostScript points (72 pt == 1 inch == 25.4 mm).
enum LabelDesign {
    static let pointsPerMM: CGFloat = 72.0 / 25.4

    /// Dot-grid spacing (mm) that placement and movement snap to.
    static let gridMM: Double = 2

    /// How close (mm) a moving frame's edge must come to a neighbour's edge
    /// before it snaps to it and an alignment guide appears.
    static let snapThresholdMM: Double = 1.2

    static func snapToGrid(_ value: Double) -> Double {
        (value / gridMM).rounded() * gridMM
    }

    /// Typical label dimensions (mm) offered when creating a template.
    static let defaultWidthMM: Double = 100
    static let defaultHeightMM: Double = 60

    /// Font sizes offered in the formatting panel.
    static let fontSizes: [Double] = [6, 7, 8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48]

    /// Installed font families, sorted. The empty string denotes the system font.
    static func fontFamilies() -> [String] {
        #if os(macOS)
        return NSFontManager.shared.availableFontFamilies.sorted()
        #else
        return UIFont.familyNames.sorted()
        #endif
    }
}

/// A temporary alignment guide shown while a frame is dragged into line with a
/// neighbour. `positionMM` is the x coordinate for a vertical guide, the y
/// coordinate for a horizontal one.
struct AlignmentGuide: Identifiable, Equatable {
    enum Axis { case vertical, horizontal }
    let axis: Axis
    let positionMM: Double
    var id: String { "\(axis == .vertical ? "v" : "h")-\(positionMM)" }
}

enum LabelAlignment: String, CaseIterable, Identifiable {
    case leading, center, trailing
    var id: String { rawValue }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var systemImage: String {
        switch self {
        case .leading: "text.alignleft"
        case .center: "text.aligncenter"
        case .trailing: "text.alignright"
        }
    }

    init(raw: String?) {
        self = LabelAlignment(rawValue: raw ?? "") ?? .leading
    }
}

extension Color {
    /// Parses `#RRGGBB` / `#RRGGBBAA` (or without the hash). Returns nil for an
    /// empty or unparseable string — callers treat that as "no color".
    init?(labelHex hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard let value = UInt64(s, radix: 16) else { return nil }

        let r, g, b, a: Double
        switch s.count {
        case 6:
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        case 8:
            r = Double((value >> 24) & 0xFF) / 255
            g = Double((value >> 16) & 0xFF) / 255
            b = Double((value >> 8) & 0xFF) / 255
            a = Double(value & 0xFF) / 255
        default:
            return nil
        }
        self = Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// `#RRGGBB` in the sRGB space, dropping alpha (labels print opaque).
    func labelHexString() -> String {
        let resolved = resolve(in: EnvironmentValues())
        let r = Int((resolved.red * 255).rounded())
        let g = Int((resolved.green * 255).rounded())
        let b = Int((resolved.blue * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

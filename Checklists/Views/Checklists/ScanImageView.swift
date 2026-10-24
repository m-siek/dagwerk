//
//  ScanImageView.swift
//  Checklists
//

import SwiftUI

/// Renders package-scan image data cross-platform (UIKit / AppKit), or a
/// placeholder when the data can't be decoded.
struct ScanImageView: View {
    let data: Data

    var body: some View {
        if let image = Self.platformImage(data) {
            image.resizable().scaledToFit()
        } else {
            Image(systemName: "photo")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
        }
    }

    static func platformImage(_ data: Data) -> Image? {
        #if canImport(UIKit)
        if let ui = UIImage(data: data) { return Image(uiImage: ui) }
        #elseif canImport(AppKit)
        if let ns = NSImage(data: data) { return Image(nsImage: ns) }
        #endif
        return nil
    }
}

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

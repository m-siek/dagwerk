//
//  ZoomableScanImage.swift
//  Checklists
//

import SwiftUI

/// The scan preview in a review sheet: large enough to read a label at a glance,
/// with zoom controls for when it isn't. Small print — a lot code, an MHD, a
/// barcode — is exactly what the user needs to check against the parsed values,
/// and a fit-to-width thumbnail is too small for that.
///
/// Zooming grows the image inside a scroll view rather than scaling the view
/// itself, so the sheet's layout stays put and the enlarged image can be panned.
struct ZoomableScanImage: View {
    let data: Data
    var baseHeight: CGFloat = 320

    @EnvironmentObject private var lang: LanguageManager
    @State private var zoom: CGFloat = 1

    private let minZoom: CGFloat = 1
    private let maxZoom: CGFloat = 5
    private let step: CGFloat = 0.5

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    ScanImageView(data: data)
                        .frame(width: geo.size.width * zoom,
                               height: baseHeight * zoom)
                }
            }
            .frame(height: baseHeight)

            HStack(spacing: 14) {
                zoomButton(L("scan.zoomOut", lang), "minus.magnifyingglass") {
                    zoom = max(minZoom, zoom - step)
                }
                .disabled(zoom <= minZoom)

                Text(verbatim: "\(Int(zoom * 100)) %")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 48)

                zoomButton(L("scan.zoomIn", lang), "plus.magnifyingglass") {
                    zoom = min(maxZoom, zoom + step)
                }
                .disabled(zoom >= maxZoom)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func zoomButton(_ title: String,
                            _ symbol: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .imageScale(.large)
        }
        // Borderless, or the whole Form row reacts to the tap on macOS.
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }
}

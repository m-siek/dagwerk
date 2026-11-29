//
//  ZoomableScanImage.swift
//  Checklists
//

import SwiftUI

/// The scan preview in a review sheet: large enough to read a label at a
/// glance, with zoom and pan for when it isn't. Small print — a lot code, an
/// MHD, a barcode — is exactly what has to be checked against the parsed
/// values, and a fit-to-width thumbnail is too small for that.
///
/// Panning is implemented directly rather than with a `ScrollView`, because a
/// scroll view nested in the sheet's own `Form` swallows drags and gives no way
/// to drag the content itself. Here the image is offset and clipped, so the
/// same offset drives dragging the picture, the scrollbars, and the clamping
/// that keeps the image from being dragged off its own frame.
struct ZoomableScanImage: View {
    let data: Data
    var baseHeight: CGFloat = 320

    @EnvironmentObject private var lang: LanguageManager

    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var livePan: CGSize = .zero
    /// Pan captured when a scrollbar drag begins, so the bar tracks the cursor
    /// from wherever it was grabbed.
    @State private var barAnchor: CGSize = .zero

    private let minZoom: CGFloat = 1
    private let maxZoom: CGFloat = 5
    private let step: CGFloat = 0.5
    private let barThickness: CGFloat = 8

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let viewport = geo.size
                let content = CGSize(width: viewport.width * zoom,
                                     height: baseHeight * zoom)
                let offset = clamped(CGSize(width: pan.width + livePan.width,
                                            height: pan.height + livePan.height),
                                     viewport: viewport, content: content)
                ZStack {
                    ScanImageView(data: data)
                        .frame(width: content.width, height: content.height)
                        .offset(x: offset.width, y: offset.height)
                }
                .frame(width: viewport.width, height: viewport.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .updating($livePan) { value, state, _ in
                            state = value.translation
                        }
                        .onEnded { value in
                            pan = clamped(CGSize(width: pan.width + value.translation.width,
                                                 height: pan.height + value.translation.height),
                                          viewport: viewport, content: content)
                        }
                )
                .overlay(alignment: .bottom) {
                    if content.width > viewport.width + 0.5 {
                        scrollBar(axis: .horizontal, viewport: viewport,
                                  content: content, offset: offset)
                    }
                }
                .overlay(alignment: .trailing) {
                    if content.height > viewport.height + 0.5 {
                        scrollBar(axis: .vertical, viewport: viewport,
                                  content: content, offset: offset)
                    }
                }
                #if os(macOS)
                .onContinuousHover { phase in
                    if case .active = phase, zoom > minZoom { NSCursor.openHand.push() }
                    else { NSCursor.pop() }
                }
                #endif
            }
            .frame(height: baseHeight)

            controls
        }
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 14) {
            zoomButton(L("scan.zoomOut", lang), "minus.magnifyingglass") {
                setZoom(zoom - step)
            }
            .disabled(zoom <= minZoom)

            Text(verbatim: "\(Int(zoom * 100)) %")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 48)

            zoomButton(L("scan.zoomIn", lang), "plus.magnifyingglass") {
                setZoom(zoom + step)
            }
            .disabled(zoom >= maxZoom)
        }
        .frame(maxWidth: .infinity)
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

    private func setZoom(_ new: CGFloat) {
        zoom = min(maxZoom, max(minZoom, new))
        // Back at fit, there is nothing to pan to; anything else would leave
        // the image parked off-centre.
        if zoom == minZoom { pan = .zero }
    }

    // MARK: - Scrollbars

    @ViewBuilder
    private func scrollBar(axis: Axis,
                           viewport: CGSize,
                           content: CGSize,
                           offset: CGSize) -> some View {
        let track = axis == .horizontal ? viewport.width : viewport.height
        let full = axis == .horizontal ? content.width : content.height
        let slack = max(full - track, 0)
        let knob = max(track * (track / full), 28)
        let shown = axis == .horizontal ? offset.width : offset.height
        // offset runs +slack/2 (content pushed right/down) … -slack/2.
        let progress = slack > 0 ? (slack / 2 - shown) / slack : 0
        let travel = max(track - knob, 0)

        Capsule()
            .fill(Color.secondary.opacity(0.55))
            .frame(width: axis == .horizontal ? knob : barThickness,
                   height: axis == .horizontal ? barThickness : knob)
            .offset(x: axis == .horizontal ? -travel / 2 + travel * progress : 0,
                    y: axis == .horizontal ? 0 : -travel / 2 + travel * progress)
            .padding(axis == .horizontal ? .bottom : .trailing, 3)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        if barAnchor == .zero { barAnchor = pan }
                        let moved = axis == .horizontal
                            ? value.translation.width
                            : value.translation.height
                        // Dragging the bar one track-length moves the content
                        // by the whole of its slack.
                        let delta = travel > 0 ? -moved * (slack / travel) : 0
                        let next = axis == .horizontal
                            ? CGSize(width: barAnchor.width + delta, height: pan.height)
                            : CGSize(width: pan.width, height: barAnchor.height + delta)
                        pan = clamped(next, viewport: viewport, content: content)
                    }
                    .onEnded { _ in barAnchor = .zero }
            )
    }

    // MARK: - Clamping

    /// Keeps the image covering its frame: at most half the overflow in each
    /// direction, and pinned at zero on an axis with nothing to spare.
    private func clamped(_ value: CGSize, viewport: CGSize, content: CGSize) -> CGSize {
        let slackX = max((content.width - viewport.width) / 2, 0)
        let slackY = max((content.height - viewport.height) / 2, 0)
        return CGSize(width: min(max(value.width, -slackX), slackX),
                      height: min(max(value.height, -slackY), slackY))
    }
}

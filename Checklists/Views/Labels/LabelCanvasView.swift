//
//  LabelCanvasView.swift
//  Checklists
//

import SwiftUI

/// The design surface: draws the label at its real aspect ratio (scaled to fit),
/// a dot grid, the draggable/resizable element frames, temporary blue alignment
/// guides, and a marquee for multi-selection.
///
/// Dragging a frame follows the cursor freely (so there is no mid-drag grid
/// flicker) and snaps to the dot grid only on release; neighbour edges stay
/// magnetic throughout and raise a guide. Dragging a frame that is part of the
/// current multi-selection moves the whole selection together.
struct LabelCanvasView: View {
    @EnvironmentObject private var lang: LanguageManager

    @Binding var elements: [DraftLabelElement]
    @Binding var selectedIDs: Set<UUID>
    let widthMM: Double
    let heightMM: Double

    @State private var guides: [AlignmentGuide] = []
    /// Start positions (mm) of the frames being moved, captured on drag begin.
    @State private var moveSession: [UUID: CGPoint]?
    /// Start size (mm) of the frame being resized.
    @State private var resizeSession: CGSize?
    @State private var marqueeStart: CGPoint?
    @State private var marqueeCurrent: CGPoint?

    private let padding: CGFloat = 28
    private let minSizeMM: Double = 4
    private static let space = "labelCanvasSurface"

    var body: some View {
        GeometryReader { geo in
            let scale = fittingScale(in: geo.size)
            let w = CGFloat(widthMM) * scale
            let h = CGFloat(heightMM) * scale

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.white)
                    .frame(width: w, height: h)
                    .overlay(Rectangle().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedIDs = [] }
                    .gesture(marqueeGesture(scale: scale))

                dotGrid(scale: scale)
                    .frame(width: w, height: h)
                    .allowsHitTesting(false)

                ForEach($elements) { $element in
                    LabelElementBox(
                        element: $element,
                        scale: scale,
                        isSelected: selectedIDs.contains(element.id),
                        onSelect: { additive in select(element.id, additive: additive) },
                        onMove: { t, phase in handleMove(id: element.id, translation: t, phase: phase, scale: scale) },
                        onResize: { t, phase in handleResize(id: element.id, translation: t, phase: phase, scale: scale) },
                        onDelete: { delete(element.id) }
                    )
                }

                guideLines(scale: scale)
                    .frame(width: w, height: h)
                    .allowsHitTesting(false)

                marqueeRect
                    .frame(width: w, height: h, alignment: .topLeading)
                    .allowsHitTesting(false)
            }
            .frame(width: w, height: h)
            .coordinateSpace(.named(Self.space))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(canvasBackground)
    }

    // MARK: - Selection

    private func select(_ id: UUID, additive: Bool) {
        if additive {
            if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
        } else {
            selectedIDs = [id]
        }
    }

    // MARK: - Move (single or group)

    private func handleMove(id: UUID, translation: CGSize, phase: LabelDragPhase, scale: CGFloat) {
        switch phase {
        case .changed:
            if moveSession == nil {
                // Dragging a frame outside the selection selects just it.
                if !selectedIDs.contains(id) { selectedIDs = [id] }
                let moving = (selectedIDs.contains(id) && selectedIDs.count > 1) ? selectedIDs : [id]
                moveSession = Dictionary(uniqueKeysWithValues:
                    elements.filter { moving.contains($0.id) }.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) })
            }
            guard let session = moveSession,
                  let leadStart = session[id],
                  let lead = elements.first(where: { $0.id == id }) else { return }

            let dxRaw = Double(translation.width) / Double(scale)
            let dyRaw = Double(translation.height) / Double(scale)
            let leadSize = CGSize(width: lead.width, height: lead.height)
            let neighbours = elements.filter { !session.keys.contains($0.id) }

            // Magnetic neighbour snap on the lead frame; grid snap waits for release.
            let snapped = snapLead(rawX: leadStart.x + dxRaw,
                                   rawY: leadStart.y + dyRaw,
                                   size: leadSize,
                                   neighbours: neighbours)
            let delta = clampGroupDelta(session: session,
                                        dx: snapped.x - leadStart.x,
                                        dy: snapped.y - leadStart.y)
            applyFromSession(session, dx: delta.dx, dy: delta.dy)
            guides = snapped.guides

        case .ended:
            if let session = moveSession, let lead = elements.first(where: { $0.id == id }) {
                // Grid-snap the lead on release and shift the whole group with it.
                let delta = clampGroupDeltaCurrent(ids: Set(session.keys),
                                                   dx: LabelDesign.snapToGrid(lead.x) - lead.x,
                                                   dy: LabelDesign.snapToGrid(lead.y) - lead.y)
                applyToCurrent(ids: Set(session.keys), dx: delta.dx, dy: delta.dy)
            }
            moveSession = nil
            guides = []
        }
    }

    /// Positions each moving frame at its start + delta.
    private func applyFromSession(_ session: [UUID: CGPoint], dx: Double, dy: Double) {
        for (id, start) in session {
            guard let idx = elements.firstIndex(where: { $0.id == id }) else { continue }
            elements[idx].x = start.x + dx
            elements[idx].y = start.y + dy
        }
    }

    /// Shifts each listed frame from its current position by delta.
    private func applyToCurrent(ids: Set<UUID>, dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        for idx in elements.indices where ids.contains(elements[idx].id) {
            elements[idx].x += dx
            elements[idx].y += dy
        }
    }

    /// Clamps a group delta (applied to session start positions) so every moving
    /// frame stays inside the label.
    private func clampGroupDelta(session: [UUID: CGPoint], dx: Double, dy: Double) -> (dx: Double, dy: Double) {
        var dx = dx, dy = dy
        for (id, start) in session {
            guard let el = elements.first(where: { $0.id == id }) else { continue }
            dx = max(dx, -start.x)
            dx = min(dx, widthMM - el.width - start.x)
            dy = max(dy, -start.y)
            dy = min(dy, heightMM - el.height - start.y)
        }
        return (dx, dy)
    }

    /// Clamps a group delta applied to the frames' current positions.
    private func clampGroupDeltaCurrent(ids: Set<UUID>, dx: Double, dy: Double) -> (dx: Double, dy: Double) {
        var dx = dx, dy = dy
        for el in elements where ids.contains(el.id) {
            dx = max(dx, -el.x)
            dx = min(dx, widthMM - el.width - el.x)
            dy = max(dy, -el.y)
            dy = min(dy, heightMM - el.height - el.y)
        }
        return (dx, dy)
    }

    // MARK: - Resize (single frame, free during drag, grid snap on release)

    private func handleResize(id: UUID, translation: CGSize, phase: LabelDragPhase, scale: CGFloat) {
        guard let idx = elements.firstIndex(where: { $0.id == id }) else { return }
        switch phase {
        case .changed:
            if resizeSession == nil {
                resizeSession = CGSize(width: elements[idx].width, height: elements[idx].height)
                selectedIDs = [id]
            }
            guard let start = resizeSession else { return }
            let rawW = Double(start.width) + Double(translation.width) / Double(scale)
            let rawH = Double(start.height) + Double(translation.height) / Double(scale)
            elements[idx].width = clamp(rawW, min: minSizeMM, max: widthMM - elements[idx].x)
            elements[idx].height = clamp(rawH, min: minSizeMM, max: heightMM - elements[idx].y)
        case .ended:
            elements[idx].width = clamp(LabelDesign.snapToGrid(elements[idx].width),
                                        min: minSizeMM, max: widthMM - elements[idx].x)
            elements[idx].height = clamp(LabelDesign.snapToGrid(elements[idx].height),
                                         min: minSizeMM, max: heightMM - elements[idx].y)
            resizeSession = nil
        }
    }

    // MARK: - Marquee

    private func marqueeGesture(scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .onChanged { value in
                marqueeStart = value.startLocation
                marqueeCurrent = value.location
            }
            .onEnded { value in
                let rect = CGRect(start: value.startLocation, end: value.location)
                let hits = elements.filter { el in
                    rect.intersects(CGRect(x: CGFloat(el.x) * scale,
                                           y: CGFloat(el.y) * scale,
                                           width: CGFloat(el.width) * scale,
                                           height: CGFloat(el.height) * scale))
                }.map(\.id)
                selectedIDs = Set(hits)
                marqueeStart = nil
                marqueeCurrent = nil
            }
    }

    @ViewBuilder
    private var marqueeRect: some View {
        if let s = marqueeStart, let c = marqueeCurrent {
            let rect = CGRect(start: s, end: c)
            Rectangle()
                .fill(Color.accentColor.opacity(0.12))
                .overlay(Rectangle().strokeBorder(Color.accentColor.opacity(0.7),
                                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
        }
    }

    // MARK: - Grid + guides

    private func dotGrid(scale: CGFloat) -> some View {
        Canvas { ctx, size in
            let step = CGFloat(LabelDesign.gridMM) * scale
            guard step > 2 else { return }
            let r: CGFloat = 0.8
            var x: CGFloat = 0
            while x <= size.width + 0.5 {
                var y: CGFloat = 0
                while y <= size.height + 0.5 {
                    let dot = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    ctx.fill(dot, with: .color(.secondary.opacity(0.35)))
                    y += step
                }
                x += step
            }
        }
    }

    private func guideLines(scale: CGFloat) -> some View {
        Canvas { ctx, size in
            for guide in guides {
                var path = Path()
                switch guide.axis {
                case .vertical:
                    let x = CGFloat(guide.positionMM) * scale
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                case .horizontal:
                    let y = CGFloat(guide.positionMM) * scale
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(path, with: .color(.blue), lineWidth: 1)
            }
        }
    }

    // MARK: - Snapping

    /// Snaps the lead frame to the nearest neighbour edge within threshold
    /// (emitting a guide), independently per axis. Grid snapping is deferred to
    /// drag release, so the frame follows the cursor smoothly in open space.
    private func snapLead(rawX: Double, rawY: Double, size: CGSize,
                          neighbours: [DraftLabelElement]) -> (x: Double, y: Double, guides: [AlignmentGuide]) {
        var guides: [AlignmentGuide] = []
        let thr = LabelDesign.snapThresholdMM

        let movingX = [rawX, rawX + size.width / 2, rawX + size.width]
        var bestX: (delta: Double, coord: Double)?
        for n in neighbours {
            for target in [n.x, n.x + n.width / 2, n.x + n.width] {
                for edge in movingX {
                    let d = target - edge
                    if abs(d) <= thr, bestX == nil || abs(d) < abs(bestX!.delta) { bestX = (d, target) }
                }
            }
        }
        let x: Double
        if let bx = bestX {
            x = rawX + bx.delta
            guides.append(AlignmentGuide(axis: .vertical, positionMM: bx.coord))
        } else {
            x = rawX
        }

        let movingY = [rawY, rawY + size.height / 2, rawY + size.height]
        var bestY: (delta: Double, coord: Double)?
        for n in neighbours {
            for target in [n.y, n.y + n.height / 2, n.y + n.height] {
                for edge in movingY {
                    let d = target - edge
                    if abs(d) <= thr, bestY == nil || abs(d) < abs(bestY!.delta) { bestY = (d, target) }
                }
            }
        }
        let y: Double
        if let by = bestY {
            y = rawY + by.delta
            guides.append(AlignmentGuide(axis: .horizontal, positionMM: by.coord))
        } else {
            y = rawY
        }

        return (x, y, guides)
    }

    // MARK: - Helpers

    private var canvasBackground: some View {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemBackground)
        #endif
    }

    private func fittingScale(in size: CGSize) -> CGFloat {
        guard widthMM > 0, heightMM > 0 else { return 1 }
        let availW = max(1, size.width - padding * 2)
        let availH = max(1, size.height - padding * 2)
        return min(availW / CGFloat(widthMM), availH / CGFloat(heightMM))
    }

    private func delete(_ id: UUID) {
        elements.removeAll { $0.id == id }
        selectedIDs.remove(id)
    }

    private func clamp(_ v: Double, min lo: Double, max hi: Double) -> Double {
        Swift.max(lo, Swift.min(hi, v))
    }
}

private extension CGRect {
    init(start: CGPoint, end: CGPoint) {
        self.init(x: min(start.x, end.x),
                  y: min(start.y, end.y),
                  width: abs(end.x - start.x),
                  height: abs(end.y - start.y))
    }
}

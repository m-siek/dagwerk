//
//  LabelElementBox.swift
//  Checklists
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Phase of a drag reported up to the canvas, which owns the geometry so a
/// single drag can move a whole multi-selection together.
enum LabelDragPhase { case changed, ended }

/// A single label frame rendered on the design canvas. It renders itself and
/// reports interaction (select / move / resize / delete / drop) up to the
/// canvas; the canvas does the snapping and group maths. All stored geometry is
/// in millimetres; `scale` is screen points per millimetre.
struct LabelElementBox: View {
    @EnvironmentObject private var lang: LanguageManager

    @Binding var element: DraftLabelElement
    let scale: CGFloat
    let isSelected: Bool
    /// `additive` is true when a modifier (⇧/⌘) was held — add to the selection
    /// rather than replace it.
    let onSelect: (_ additive: Bool) -> Void
    let onMove: (_ translation: CGSize, _ phase: LabelDragPhase) -> Void
    let onResize: (_ translation: CGSize, _ phase: LabelDragPhase) -> Void
    let onDelete: () -> Void

    @State private var editingText = false
    @State private var isDropTargeted = false

    var body: some View {
        let w = CGFloat(element.width) * scale
        let h = CGFloat(element.height) * scale

        // Interaction (gestures + drop) is attached to the *sized* frame; only
        // then is `.position` applied as the outermost modifier. A `.position`ed
        // view fills all available space for hit-testing, so attaching the drop
        // target or gestures after it would make every frame span the whole
        // canvas — which is what sent drops to the wrong frame.
        content
            .frame(width: w, height: h, alignment: element.alignment.frameAlignment)
            .background(background)
            .overlay(printBorder)
            .overlay(editorOutline)
            .overlay(dropHighlight)
            .overlay(selectionOutline)
            .overlay(alignment: .topTrailing) { if isSelected { deleteButton.padding(1) } }
            .overlay(alignment: .bottomTrailing) { if isSelected { resizeHandle.padding(1) } }
            .contentShape(Rectangle())
            .gesture(moveGesture)
            .onTapGesture(count: 2) { beginTextEdit() }
            .onTapGesture { onSelect(modifierHeld) }
            .dropDestination(for: String.self) { items, _ in
                guard let key = items.first else { return false }
                element.fieldKey = key
                onSelect(false)
                if LabelDataSources.isFreeText(key) { beginTextEdit() }
                return true
            } isTargeted: { isDropTargeted = $0 }
            .alert(L("labels.editText", lang), isPresented: $editingText) {
                TextField(L("labels.text", lang), text: $element.customText)
                Button(L("common.save", lang)) { }
                Button(L("common.cancel", lang), role: .cancel) { }
            }
            .position(x: (CGFloat(element.x) + CGFloat(element.width) / 2) * scale,
                      y: (CGFloat(element.y) + CGFloat(element.height) / 2) * scale)
    }

    /// Whether a selection modifier is currently down (macOS only — iOS has none).
    private var modifierHeld: Bool {
        #if os(macOS)
        let flags = NSEvent.modifierFlags
        return flags.contains(.shift) || flags.contains(.command)
        #else
        return false
        #endif
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        let inset = CGFloat(element.inset) * scale
        let fontPx = CGFloat(element.fontSize) / LabelDesign.pointsPerMM * scale
        Text(displayText)
            .font(resolvedFont(sizePx: fontPx))
            .bold(element.bold)
            .italic(element.italic)
            .underline(element.underline)
            .multilineTextAlignment(element.alignment.textAlignment)
            .foregroundStyle(isPlaceholder ? Color.secondary : (Color(labelHex: element.textColorHex) ?? .primary))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: element.alignment.frameAlignment)
            .padding(inset)
            .lineLimit(nil)
            .minimumScaleFactor(0.5)
    }

    private var displayText: String {
        if LabelDataSources.isFreeText(element.fieldKey) {
            return element.customText.isEmpty ? L("labels.freeText.placeholder", lang) : element.customText
        }
        if let source = LabelDataSources.source(forKey: element.fieldKey) {
            return L(source.labelKey, lang)
        }
        return L("labels.frame.empty", lang)
    }

    /// True when the frame shows placeholder chrome rather than real content
    /// (so it renders dimmed, and the editor outline is dashed).
    private var isPlaceholder: Bool {
        if LabelDataSources.isFreeText(element.fieldKey) { return element.customText.isEmpty }
        return LabelDataSources.source(forKey: element.fieldKey) == nil
    }

    private func resolvedFont(sizePx: CGFloat) -> Font {
        element.fontName.isEmpty ? .system(size: sizePx) : .custom(element.fontName, fixedSize: sizePx)
    }

    // MARK: - Chrome

    @ViewBuilder
    private var background: some View {
        if let bg = Color(labelHex: element.backgroundColorHex) { bg } else { Color.clear }
    }

    /// The user-configured border that also prints.
    @ViewBuilder
    private var printBorder: some View {
        if element.borderWidth > 0, let c = Color(labelHex: element.borderColorHex) {
            Rectangle().strokeBorder(c, lineWidth: max(0.5, CGFloat(element.borderWidth) * scale))
        }
    }

    /// Always-visible editor-only outline so every placed frame is discernible
    /// on the canvas. Solid once the frame has content, dashed while empty.
    @ViewBuilder
    private var editorOutline: some View {
        if element.borderWidth <= 0 {
            Rectangle().strokeBorder(
                Color.secondary.opacity(isPlaceholder ? 0.5 : 0.35),
                style: StrokeStyle(lineWidth: 1, dash: isPlaceholder ? [4, 3] : [])
            )
        }
    }

    @ViewBuilder
    private var selectionOutline: some View {
        if isSelected { Rectangle().strokeBorder(Color.accentColor, lineWidth: 2) }
    }

    /// Highlights the frame the dragged data source will land on.
    @ViewBuilder
    private var dropHighlight: some View {
        if isDropTargeted {
            Rectangle()
                .fill(Color.accentColor.opacity(0.18))
                .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: 2))
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive, action: onDelete) {
            Image(systemName: "xmark.circle.fill")
                .font(.body)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
        }
        .buttonStyle(.plain)
        .help(L("common.delete", lang))
    }

    private var resizeHandle: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.accentColor)
            .frame(width: 14, height: 14)
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.white, lineWidth: 1.5))
            .contentShape(Rectangle())
            .highPriorityGesture(resizeGesture)
    }

    // MARK: - Gestures

    // The gestures measure translation in `.global` (a *stable* space). Measuring
    // in the default `.local` space is wrong here: the frame moves as it is
    // dragged, so its local space moves under the cursor and the reported
    // translation feeds back on itself — that was the flicker and the drift to a
    // grid cell under neither the frame nor the cursor.
    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { onMove($0.translation, .changed) }
            .onEnded { onMove($0.translation, .ended) }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { onResize($0.translation, .changed) }
            .onEnded { onResize($0.translation, .ended) }
    }

    private func beginTextEdit() {
        onSelect(false)
        guard LabelDataSources.isFreeText(element.fieldKey) else { return }
        editingText = true
    }
}

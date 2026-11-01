//
//  LabelRenderView.swift
//  Checklists
//

import SwiftUI

/// Chrome-free rendering of a label at its real physical size, used for PDF
/// output. Mirrors `LabelElementBox`'s content styling but resolves each frame's
/// data source against a concrete `Product` (free-text frames show their text;
/// unbound frames render empty). `scale` is PDF points per millimetre, so the
/// page is 1:1 with the physical label.
struct LabelRenderView: View {
    let elements: [DraftLabelElement]
    let widthMM: Double
    let heightMM: Double
    let product: Product?

    private var scale: CGFloat { LabelDesign.pointsPerMM }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white
            ForEach(elements) { element in
                frame(element)
                    .frame(width: CGFloat(element.width) * scale,
                           height: CGFloat(element.height) * scale,
                           alignment: element.alignment.frameAlignment)
                    .position(x: (CGFloat(element.x) + CGFloat(element.width) / 2) * scale,
                              y: (CGFloat(element.y) + CGFloat(element.height) / 2) * scale)
            }
        }
        .frame(width: CGFloat(widthMM) * scale, height: CGFloat(heightMM) * scale)
    }

    @ViewBuilder
    private func frame(_ element: DraftLabelElement) -> some View {
        let inset = CGFloat(element.inset) * scale
        let fontPx = CGFloat(element.fontSize) / LabelDesign.pointsPerMM * scale
        Text(text(for: element))
            .font(element.fontName.isEmpty ? .system(size: fontPx) : .custom(element.fontName, fixedSize: fontPx))
            .bold(element.bold)
            .italic(element.italic)
            .underline(element.underline)
            .multilineTextAlignment(element.alignment.textAlignment)
            .foregroundStyle(Color(labelHex: element.textColorHex) ?? .black)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: element.alignment.frameAlignment)
            .padding(inset)
            .lineLimit(nil)
            .minimumScaleFactor(0.5)
            .background(Color(labelHex: element.backgroundColorHex) ?? .clear)
            .overlay {
                if element.borderWidth > 0, let c = Color(labelHex: element.borderColorHex) {
                    Rectangle().strokeBorder(c, lineWidth: max(0.3, CGFloat(element.borderWidth) * scale))
                }
            }
    }

    private func text(for element: DraftLabelElement) -> String {
        if LabelDataSources.isFreeText(element.fieldKey) { return element.customText }
        guard let source = LabelDataSources.source(forKey: element.fieldKey),
              let product else { return "" }
        return source.value(product)
    }
}

//
//  LabelSheetPDFView.swift
//  Checklists
//

import SwiftUI

/// One A4 page of label-template renders tiled in a grid, for batch printing a
/// template across several products on office paper. Each cell is a real-size
/// `LabelRenderView` with a thin cut guide. Geometry is in millimetres scaled to
/// PostScript points.
struct LabelSheetPDFView: View {
    let products: [Product]           // labels on THIS page (≤ columns × rows)
    let elements: [DraftLabelElement]
    let widthMM: Double
    let heightMM: Double
    let columns: Int
    let marginMM: Double
    let gapMM: Double

    static let pageWidthMM: Double = 210
    static let pageHeightMM: Double = 297
    static var pageSize: CGSize {
        CGSize(width: pageWidthMM * LabelDesign.pointsPerMM,
               height: pageHeightMM * LabelDesign.pointsPerMM)
    }

    private var ppm: CGFloat { LabelDesign.pointsPerMM }

    private var rows: [[Product]] {
        let step = max(1, columns)
        return stride(from: 0, to: products.count, by: step).map {
            Array(products[$0 ..< min($0 + step, products.count)])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CGFloat(gapMM) * ppm) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, rowProducts in
                HStack(alignment: .top, spacing: CGFloat(gapMM) * ppm) {
                    ForEach(rowProducts) { product in
                        LabelRenderView(elements: elements,
                                        widthMM: widthMM,
                                        heightMM: heightMM,
                                        product: product)
                            .frame(width: CGFloat(widthMM) * ppm, height: CGFloat(heightMM) * ppm)
                            .overlay(Rectangle().strokeBorder(Color.gray.opacity(0.35), lineWidth: 0.5))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(CGFloat(marginMM) * ppm)
        .frame(width: Self.pageSize.width, height: Self.pageSize.height, alignment: .topLeading)
        .background(Color.white)
    }
}

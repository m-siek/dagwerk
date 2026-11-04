//
//  LabelSheetPDFRenderer.swift
//  Checklists
//

import SwiftUI
import CoreGraphics
import Foundation

/// Batch-renders a label template across several products, tiled onto A4 pages,
/// to in-memory PDF data. One label per product; the grid is computed from the
/// label's mm size with fixed margins/gaps, paginating as needed. (Distinct from
/// `LabelTemplatePDFRenderer`, which emits a single label at its own page size.)
@MainActor
enum LabelSheetPDFRenderer {
    private static let marginMM: Double = 8
    private static let gapMM: Double = 3

    /// Labels that fit on one A4 page for the given label size.
    static func perPage(widthMM: Double, heightMM: Double) -> Int {
        guard widthMM > 0, heightMM > 0 else { return 1 }
        let usableW = LabelSheetPDFView.pageWidthMM - 2 * marginMM
        let usableH = LabelSheetPDFView.pageHeightMM - 2 * marginMM
        let cols = max(1, Int((usableW + gapMM) / (widthMM + gapMM)))
        let rows = max(1, Int((usableH + gapMM) / (heightMM + gapMM)))
        return max(1, cols * rows)
    }

    static func render(elements: [DraftLabelElement],
                       widthMM: Double,
                       heightMM: Double,
                       products: [Product]) -> Data? {
        guard widthMM > 0, heightMM > 0, !products.isEmpty else { return nil }

        let usableW = LabelSheetPDFView.pageWidthMM - 2 * marginMM
        let usableH = LabelSheetPDFView.pageHeightMM - 2 * marginMM
        let cols = max(1, Int((usableW + gapMM) / (widthMM + gapMM)))
        let rows = max(1, Int((usableH + gapMM) / (heightMM + gapMM)))
        let perPage = max(1, cols * rows)

        let pages = stride(from: 0, to: products.count, by: perPage).map {
            Array(products[$0 ..< min($0 + perPage, products.count)])
        }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var box = CGRect(origin: .zero, size: LabelSheetPDFView.pageSize)
        guard let pdfContext = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }

        for pageProducts in pages {
            let view = LabelSheetPDFView(products: pageProducts,
                                        elements: elements,
                                        widthMM: widthMM,
                                        heightMM: heightMM,
                                        columns: cols,
                                        marginMM: marginMM,
                                        gapMM: gapMM)
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(LabelSheetPDFView.pageSize)
            renderer.render { _, draw in
                pdfContext.beginPDFPage(nil)
                draw(pdfContext)
                pdfContext.endPDFPage()
            }
        }
        pdfContext.closePDF()

        return data as Data
    }
}

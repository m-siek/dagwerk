//
//  LabelTemplatePDFRenderer.swift
//  Checklists
//

import SwiftUI
import CoreGraphics
import Foundation

/// Renders a single label-*template* (the designer's current draft frames) to
/// in-memory PDF data via SwiftUI's `ImageRenderer`, at the label's exact
/// physical size. One page; the media box is the label's mm dimensions in
/// PostScript points, so output is 1:1 and prints correctly to a label printer
/// whose media matches. (Distinct from `LabelPDFRenderer`, which lays out
/// order-line product labels several to an A4 sheet.)
@MainActor
enum LabelTemplatePDFRenderer {
    static func render(elements: [DraftLabelElement],
                       widthMM: Double,
                       heightMM: Double,
                       product: Product?) -> Data? {
        guard widthMM > 0, heightMM > 0 else { return nil }

        let view = LabelRenderView(elements: elements,
                                   widthMM: widthMM,
                                   heightMM: heightMM,
                                   product: product)
        let pageSize = CGSize(width: CGFloat(widthMM) * LabelDesign.pointsPerMM,
                              height: CGFloat(heightMM) * LabelDesign.pointsPerMM)

        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(pageSize)

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var box = CGRect(origin: .zero, size: pageSize)
        guard let pdfContext = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }

        renderer.render { _, draw in
            pdfContext.beginPDFPage(nil)
            draw(pdfContext)
            pdfContext.endPDFPage()
        }
        pdfContext.closePDF()

        return data as Data
    }
}

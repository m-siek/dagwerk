//
//  LabelPDFRenderer.swift
//  Checklists
//

import SwiftUI
import CoreGraphics
import Foundation

/// Renders product labels (one A4 page per 3 lines) to in-memory PDF
/// data via SwiftUI `ImageRenderer`. Mirrors `OrderPDFRenderer`'s
/// CGContext-based approach but emits one PDF page per chunk of lines.
@MainActor
enum LabelPDFRenderer {
    static func render(order: Order,
                       lines: [OrderLine],
                       lang: LanguageManager) -> Data? {
        guard !lines.isEmpty else { return nil }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else {
            return nil
        }
        var box = CGRect(origin: .zero, size: LabelPDFView.pageSize)
        guard let pdfContext = CGContext(consumer: consumer,
                                         mediaBox: &box,
                                         nil) else {
            return nil
        }

        let perPage = LabelPDFView.labelsPerPage
        let pages = stride(from: 0, to: lines.count, by: perPage).map {
            Array(lines[$0..<min($0 + perPage, lines.count)])
        }

        for pageLines in pages {
            let view = LabelPDFView(order: order, lines: pageLines, lang: lang)
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(LabelPDFView.pageSize)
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

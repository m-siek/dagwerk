//
//  OrderPDFRenderer.swift
//  Checklists
//

import SwiftUI
import CoreGraphics
import Foundation

/// Renders an `OrderPDFView` to in-memory PDF data via SwiftUI's
/// `ImageRenderer`. Single A4 page; multi-page pagination is a follow-up.
@MainActor
enum OrderPDFRenderer {
    static func render(order: Order,
                       signer: String,
                       lang: LanguageManager) -> Data? {
        let view = OrderPDFView(order: order, signer: signer, lang: lang)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(OrderPDFView.pageSize)

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else {
            return nil
        }
        var box = CGRect(origin: .zero, size: OrderPDFView.pageSize)
        guard let pdfContext = CGContext(consumer: consumer,
                                         mediaBox: &box,
                                         nil) else {
            return nil
        }

        renderer.render { _, draw in
            pdfContext.beginPDFPage(nil)
            draw(pdfContext)
            pdfContext.endPDFPage()
        }
        pdfContext.closePDF()

        return data as Data
    }
}

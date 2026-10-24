//
//  PDFOCRFallback.swift
//  Checklists
//

import Foundation
import PDFKit
import Vision
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// On-device OCR for PDFs that have no extractable text layer (i.e. scanned
/// or image-only PDFs). Uses Apple's Vision framework with German + English
/// language models. Renders each `PDFPage` to a CGImage at a print-ish DPI,
/// runs `VNRecognizeTextRequest` over it, then sorts the observations into
/// reading order and concatenates them as a single string suitable for
/// `PDFOrderExtractor.extractFromText(_:vendor:)`.
enum PDFOCRFallback {

    /// Returns recognized text concatenated with newlines between visual
    /// lines, or nil if nothing could be recognized.
    static func recognize(document: PDFDocument) async -> String? {
        var allLines: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let lines = await recognize(page: page)
            allLines.append(contentsOf: lines)
        }
        let joined = allLines.joined(separator: "\n")
        return joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : joined
    }

    private static func recognize(page: PDFPage) async -> [String] {
        guard let image = renderImage(for: page) else { return [] }
        return await ImageTextRecognizer.recognizeLines(in: image)
    }

    /// Renders a page to a CGImage at ~200 DPI for OCR.
    private static func renderImage(for page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        // ~200 DPI vs PDF's 72 DPI default
        let scale: CGFloat = 200.0 / 72.0
        let pixelSize = CGSize(width: bounds.width * scale,
                               height: bounds.height * scale)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: Int(pixelSize.width),
                height: Int(pixelSize.height),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: pixelSize))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }
}

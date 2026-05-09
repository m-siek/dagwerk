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
        return await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                continuation.resume(returning: groupObservationsIntoLines(observations))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["de-DE", "en-US"]
            do {
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                try handler.perform([request])
            } catch {
                continuation.resume(returning: [])
            }
        }
    }

    /// Vision returns one observation per word/region. Group them into
    /// visually-aligned lines using a Y-tolerance, then sort each line
    /// left-to-right.
    private static func groupObservationsIntoLines(
        _ observations: [VNRecognizedTextObservation]
    ) -> [String] {
        // Each observation is converted to (text, midY, minX). Vision uses
        // a normalized coordinate system where Y=0 is the bottom — we flip
        // so larger Y means visually higher.
        struct Item {
            let text: String
            let midY: CGFloat
            let minX: CGFloat
        }
        let items: [Item] = observations.compactMap { obs in
            guard let candidate = obs.topCandidates(1).first else { return nil }
            let box = obs.boundingBox
            return Item(text: candidate.string,
                        midY: box.midY,
                        minX: box.minX)
        }
        guard !items.isEmpty else { return [] }

        // Tolerance: roughly half the median text height in normalized
        // coordinates. Vision-default text is ~0.02 of page height; pick
        // 0.012 as the line-grouping threshold (forgiving for slight skew).
        let tolerance: CGFloat = 0.012

        // Bucket items by midY (top-down).
        let sortedByY = items.sorted { $0.midY > $1.midY }
        var lines: [[Item]] = []
        for item in sortedByY {
            if let last = lines.last,
               let first = last.first,
               abs(first.midY - item.midY) < tolerance {
                lines[lines.count - 1].append(item)
            } else {
                lines.append([item])
            }
        }
        return lines.map { row in
            row.sorted { $0.minX < $1.minX }
                .map { $0.text }
                .joined(separator: " ")
        }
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

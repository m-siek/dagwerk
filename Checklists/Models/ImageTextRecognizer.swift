//
//  ImageTextRecognizer.swift
//  Checklists
//

import Foundation
import Vision
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// On-device OCR for a single image, using Apple's Vision framework with
/// German + English models. Shared by the scanned-PDF fallback
/// (`PDFOCRFallback`) and by package-label scanning. Observations are sorted
/// into reading-order lines, left-to-right within each visual row.
enum ImageTextRecognizer {

    /// One recognized piece of text and where it sits on the image, in Vision's
    /// normalized coordinates (origin bottom-left, 0…1). Reading order throws
    /// the geometry away — it glues a shop label's PLU to the product name
    /// beside it — so rules that need position or size take these instead.
    struct RecognizedText: Equatable {
        let text: String
        let rect: CGRect

        var height: CGFloat { rect.height }
    }

    /// Recognized text with its geometry, in no particular order.
    static func recognize(in image: CGImage) async -> [RecognizedText] {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                continuation.resume(returning: observations.compactMap { obs in
                    guard let candidate = obs.topCandidates(1).first else { return nil }
                    return RecognizedText(text: candidate.string, rect: obs.boundingBox)
                })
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

    /// Recognized text as visual lines, top-to-bottom, left-to-right.
    static func recognizeLines(in image: CGImage) async -> [String] {
        linesInReadingOrder(await recognize(in: image))
    }

    /// Convenience: recognized lines joined with newlines.
    static func recognizeText(in image: CGImage) async -> String {
        await recognizeLines(in: image).joined(separator: "\n")
    }

    /// Vision returns one observation per word/region. Group them into
    /// visually-aligned lines using a Y-tolerance, then sort each line
    /// left-to-right.
    static func linesInReadingOrder(_ texts: [RecognizedText]) -> [String] {
        struct Item {
            let text: String
            let midY: CGFloat
            let minX: CGFloat
        }
        let items: [Item] = texts.map {
            Item(text: $0.text, midY: $0.rect.midY, minX: $0.rect.minX)
        }
        guard !items.isEmpty else { return [] }

        // ~half the median text height in normalized coordinates; forgiving of
        // slight skew.
        let tolerance: CGFloat = 0.012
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

    /// Decodes image data into a CGImage for recognition, cross-platform.
    static func cgImage(from data: Data) -> CGImage? {
        #if canImport(UIKit)
        return UIImage(data: data)?.cgImage
        #elseif canImport(AppKit)
        guard let image = NSImage(data: data) else { return nil }
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #else
        return nil
        #endif
    }
}

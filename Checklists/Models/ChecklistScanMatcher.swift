//
//  ChecklistScanMatcher.swift
//  Checklists
//

import Foundation
import CoreData

/// Picks the checklist item a scanned package label most likely belongs to, by
/// looking for the item's identifiers in the OCR text: EAN and article numbers
/// (matched against a punctuation-stripped form of the text, so OCR spacing
/// doesn't matter) and significant words of the product designation.
enum ChecklistScanMatcher {

    struct Match {
        let item: ChecklistItem
        let score: Int
    }

    /// The best-scoring item, or nil when nothing in the text resembles any
    /// item. The review screen still lets the user pick manually.
    static func bestMatch(for text: String, in checklist: Checklist) -> Match? {
        let items = (checklist.items as? Set<ChecklistItem>) ?? []
        guard !items.isEmpty else { return nil }

        let compact = compacted(text)
        let lowered = text.lowercased()

        var best: Match?
        for item in items {
            let s = score(item, compact: compact, lowered: lowered)
            if s > 0, s > (best?.score ?? 0) {
                best = Match(item: item, score: s)
            }
        }
        return best
    }

    private static func score(_ item: ChecklistItem, compact: String, lowered: String) -> Int {
        var score = 0
        let product = item.product

        if let ean = product?.ean, ean.count >= 8,
           compact.contains(compacted(ean)) {
            score += 100
        }
        if let article = product?.articleNumber, article.count >= 3,
           compact.contains(compacted(article)) {
            score += 60
        }
        if let mfg = product?.manufacturerArticleNumber, mfg.count >= 3,
           compact.contains(compacted(mfg)) {
            score += 50
        }

        let designation = product?.designation ?? item.itemDescription ?? ""
        for word in significantWords(designation) where lowered.contains(word) {
            score += 10
        }
        return score
    }

    /// Lowercased, with everything except letters and digits removed — so
    /// "UA 211 225" and "UA2112251103" compare equal on the shared prefix.
    private static func compacted(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }

    /// Designation words worth matching on — four letters or longer, lowercased.
    private static func significantWords(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 }
    }
}

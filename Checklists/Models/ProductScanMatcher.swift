//
//  ProductScanMatcher.swift
//  Checklists
//

import Foundation
import CoreData

/// Picks the catalogue product a scanned label most likely belongs to, by
/// looking for the product's identifiers in the OCR text: EAN, article /
/// manufacturer / warehouse numbers (matched against a punctuation-stripped form
/// of the text so OCR spacing doesn't matter) and significant designation words.
/// The standalone counterpart of `ChecklistScanMatcher`, scored over the whole
/// (non-archived) catalogue instead of one checklist's items.
enum ProductScanMatcher {

    struct Match {
        let product: Product
        let score: Int
    }

    /// `plu` comes from the shop's own shelf label, where it is printed large
    /// and alone. It identifies an article as surely as an EAN does — but only
    /// as an exact match: three digits found anywhere in the text would hit
    /// inside every EAN, date and nutrition figure, which is why the scanned
    /// PLU is passed separately instead of being looked for in the prose.
    static func bestMatch(for text: String,
                          plu: String? = nil,
                          in context: NSManagedObjectContext) -> Match? {
        let request = Product.fetchRequest()
        request.predicate = NSPredicate(format: "isArchived == NO")
        guard let products = try? context.fetch(request), !products.isEmpty else { return nil }

        let compact = compacted(text)
        // Folded, not merely lowercased: OCR mangles umlauts freely
        // ("Kreuzkümmel" → "Kreuzkummel"), and the project's search convention
        // is case- and diacritic-insensitive throughout.
        let folded = folded(text)

        var best: Match?
        for product in products {
            let s = score(product, compact: compact, lowered: folded, plu: plu)
            if s > 0, s > (best?.score ?? 0) {
                best = Match(product: product, score: s)
            }
        }
        return best
    }

    private static func score(_ product: Product,
                              compact: String,
                              lowered: String,
                              plu: String?) -> Int {
        var score = 0
        if let plu, !plu.isEmpty,
           let stored = product.plu?.trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty,
           stored.compare(plu, options: .caseInsensitive) == .orderedSame {
            score += 100
        }
        if let ean = product.ean, ean.count >= 8, compact.contains(compacted(ean)) {
            score += 100
        }
        for (number, weight) in [(product.articleNumber, 60),
                                 (product.manufacturerArticleNumber, 50),
                                 (product.warehouseArticleNumber, 50)] {
            // Four characters minimum: `compact` has had all punctuation and
            // spacing stripped, so a three-digit number matches inside any EAN,
            // date or nutrition figure on the label and outscores a real hit.
            if let n = number, compacted(n).count >= 4, compact.contains(compacted(n)) {
                score += weight
            }
        }
        for word in significantWords(product.designation ?? "") where lowered.contains(word) {
            score += 10
        }
        return score
    }

    private static func compacted(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }

    private static func significantWords(_ s: String) -> [String] {
        folded(s)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 }
    }

    private static func folded(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

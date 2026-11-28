//
//  VendorScanMatcher.swift
//  Checklists
//

import Foundation
import CoreData

/// Picks the vendor a scanned label most likely belongs to, by looking for the
/// vendor's name words (and external number) in the OCR text. Used so a scan can
/// fill the vendor on a matched product, or seed the vendor when creating a new
/// product for an unmatched label.
enum VendorScanMatcher {

    struct Match {
        let vendor: Vendor
        let score: Int
        /// True when the only evidence was the vendor's *name* appearing in the
        /// OCR text. Packaging carries the manufacturer's brand, and for a
        /// wholesaler (Kornkraft delivering Bode, Lebensbaum, Sonett goods) that
        /// is never the supplying vendor — so a name-only hit is a guess for the
        /// user to confirm, not a fact to act on. A hit on the vendor's own
        /// external number is hard evidence and clears this.
        let brandNameOnly: Bool
    }

    static func bestMatch(for text: String, in context: NSManagedObjectContext) -> Match? {
        let request = Vendor.fetchRequest()
        guard let vendors = try? context.fetch(request), !vendors.isEmpty else { return nil }

        let compact = compacted(text)
        // Text words to fuzzy-match vendor name words against — OCR routinely
        // mangles printed names ("Flensburger" → "Flenburger"/"Flansburger").
        let textWords = significantWords(text)

        var best: Match?
        for vendor in vendors {
            var score = 0
            var numberHit = false
            for word in significantWords("\(vendor.companyName ?? "") \(vendor.displayName ?? "")") {
                if textWords.contains(word) {
                    score += 10
                } else if textWords.contains(where: { within(editThreshold(word), word, $0) }) {
                    score += 6
                }
            }
            if let ext = vendor.externalNumber, ext.count >= 3, compact.contains(compacted(ext)) {
                score += 20
                numberHit = true
            }
            if score > 0, score > (best?.score ?? 0) {
                best = Match(vendor: vendor, score: score, brandNameOnly: !numberHit)
            }
        }
        return best
    }

    private static func significantWords(_ s: String) -> Set<String> {
        Set(s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 5 })
    }

    private static func compacted(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }

    /// Allowed edit distance for a name word: more slack for longer words.
    private static func editThreshold(_ word: String) -> Int {
        word.count >= 9 ? 2 : 1
    }

    /// True when `a` and `b` are within `max` edits (Levenshtein), short-circuiting
    /// on a length gap that already exceeds the budget.
    private static func within(_ max: Int, _ a: String, _ b: String) -> Bool {
        if abs(a.count - b.count) > max { return false }
        let x = Array(a), y = Array(b)
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            var rowMin = cur[0]
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                cur[j] = Swift.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
                rowMin = Swift.min(rowMin, cur[j])
            }
            if rowMin > max { return false }
            swap(&prev, &cur)
        }
        return prev[y.count] <= max
    }
}

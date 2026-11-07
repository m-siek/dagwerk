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
    }

    static func bestMatch(for text: String, in context: NSManagedObjectContext) -> Match? {
        let request = Vendor.fetchRequest()
        guard let vendors = try? context.fetch(request), !vendors.isEmpty else { return nil }

        let lowered = text.lowercased()
        let compact = compacted(text)

        var best: Match?
        for vendor in vendors {
            var score = 0
            for word in significantWords("\(vendor.companyName ?? "") \(vendor.displayName ?? "")")
            where lowered.contains(word) {
                score += 10
            }
            if let ext = vendor.externalNumber, ext.count >= 3, compact.contains(compacted(ext)) {
                score += 20
            }
            if score > 0, score > (best?.score ?? 0) {
                best = Match(vendor: vendor, score: score)
            }
        }
        return best
    }

    private static func significantWords(_ s: String) -> [String] {
        var seen = Set<String>()
        return s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 && seen.insert($0).inserted }
    }

    private static func compacted(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }
}

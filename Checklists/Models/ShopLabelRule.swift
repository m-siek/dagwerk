//
//  ShopLabelRule.swift
//  Checklists
//

import Foundation
import CoreGraphics

/// Reads the shop's own shelf label — the richest source the shop has, because
/// it was printed from the shop's data rather than a producer's packaging.
///
/// Three of its fields cannot be found in reading order, because reading order
/// glues neighbours together: on a real scan the PLU arrives as
/// "656 Würziger Reistaler" and the price as
/// "konventionell nicht EU- 6.56 €/ 100 g". They are read from the geometry
/// instead — the PLU by being far the tallest text on the label, the price by
/// carrying a € sign.
enum ShopLabelRule {

    enum PriceBasis: String, Equatable {
        case kilogram, hundredGrams, gram, litre, piece, unknown

        /// How many of the basis go into one kilogram / litre / piece, so a
        /// printed price can be restated in the catalogue's own Einheit.
        var perCatalogueUnit: Decimal? {
            switch self {
            case .kilogram, .litre, .piece: return 1
            case .hundredGrams: return 10
            case .gram: return 1000
            case .unknown: return nil
            }
        }
    }

    struct Price: Equatable {
        let amount: Decimal
        let basis: PriceBasis
    }

    struct Reading: Equatable {
        var plu: String?
        var price: Price?
        var originClassification: String?
    }

    /// A PLU has to stand out: the label prints it far larger than anything
    /// else, which is the only thing that separates it from the percentages,
    /// E-numbers and prices also made of digits.
    static let pluHeightFactor: CGFloat = 1.3

    static func read(_ texts: [ImageTextRecognizer.RecognizedText]) -> Reading {
        Reading(plu: plu(in: texts),
                price: price(in: texts),
                originClassification: originClassification(in: texts))
    }

    static func plu(in texts: [ImageTextRecognizer.RecognizedText]) -> String? {
        let heights = texts.map(\.height).sorted()
        guard !heights.isEmpty else { return nil }
        let median = heights[heights.count / 2]
        let candidates = texts.filter { candidate in
            let digits = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard digits.count >= 2, digits.count <= 5,
                  digits.allSatisfy(\.isNumber) else { return false }
            return candidate.height >= median * pluHeightFactor
        }
        return candidates.max { $0.height < $1.height }?
            .text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The € sign is what makes a price a price: the same label carries "83,39
    /// %" and "E306 0,18 %", which read exactly like money otherwise.
    static func price(in texts: [ImageTextRecognizer.RecognizedText]) -> Price? {
        let found = texts.compactMap { candidate -> (Price, CGRect)? in
            guard let price = price(in: candidate.text) else { return nil }
            return (price, candidate.rect)
        }
        // The shop prints it in the bottom-right corner; if several amounts
        // appear, that is the one meant for the customer.
        return found.max { left, right in
            (left.1.maxX - left.1.minY) < (right.1.maxX - right.1.minY)
        }?.0
    }

    static func price(in text: String) -> Price? {
        let pattern = "(?:€\\s*)?([0-9]{1,4})[.,]([0-9]{2})\\s*(?:€|EUR)?\\s*(?:/|je |pro )?\\s*([0-9]{0,4}\\s*(?:kg|g|ml|l|stk\\.?|stück)\\b)?"
        guard text.contains("€") || text.lowercased().contains("eur"),
              let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let whole = Range(match.range(at: 1), in: text),
              let cents = Range(match.range(at: 2), in: text),
              let amount = Decimal(string: "\(text[whole]).\(text[cents])")
        else { return nil }

        var basis = PriceBasis.unknown
        if let unit = Range(match.range(at: 3), in: text) {
            basis = self.basis(of: String(text[unit]))
        }
        return Price(amount: amount, basis: basis)
    }

    static func basis(of text: String) -> PriceBasis {
        let compact = text.lowercased().replacingOccurrences(of: " ", with: "")
        switch compact {
        case "kg", "1kg", "1000g": return .kilogram
        case "100g": return .hundredGrams
        case "g", "1g": return .gram
        case "l", "1l", "1000ml": return .litre
        case "stk", "stk.", "stück", "1stk", "1stück": return .piece
        default: return .unknown
        }
    }

    /// German origin labelling: "EU-Landwirtschaft", "Nicht-EU-Landwirtschaft"
    /// or, as here, "konventionell nicht EU-Landwirtschaft". The caption above
    /// it ("Anbauart") is printed small and is often not recognized at all, so
    /// the value has to be found by what it says.
    static func originClassification(in texts: [ImageTextRecognizer.RecognizedText]) -> String? {
        let cues = ["landwirtschaft", "konventionell", "ökologisch", "biologisch",
                    "nicht eu", "nicht-eu", "eu-landwirtschaft"]
        let matches = texts.filter { candidate in
            let lower = candidate.text.lowercased()
            return cues.contains { lower.contains($0) }
        }
        guard !matches.isEmpty else { return nil }
        // A wrapped value continues on the line below, in the same column.
        let joined = matches
            .sorted { $0.rect.midY > $1.rect.midY }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .joined(separator: " ")
        return joined.replacingOccurrences(of: "- ", with: "-")
    }
}

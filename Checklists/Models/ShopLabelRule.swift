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

        /// Spelled the way the catalogue's Einheit is spelled, so one table
        /// converts both sides.
        var unitText: String? {
            switch self {
            case .kilogram:     "kg"
            case .hundredGrams: "100g"
            case .gram:         "g"
            case .litre:        "l"
            case .piece:        "stk"
            case .unknown:      nil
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
        var bestBefore: Date?
        var lotCode: String?
    }

    /// A PLU has to stand out: the label prints it far larger than anything
    /// else, which is the only thing that separates it from the percentages,
    /// E-numbers and prices also made of digits.
    static let pluHeightFactor: CGFloat = 1.3

    static func read(_ texts: [ImageTextRecognizer.RecognizedText]) -> Reading {
        let label = subject(in: texts)
        let columns = captionValues(in: label)
        return Reading(
            plu: plu(in: label),
            price: price(in: label),
            originClassification: columns[.origin] ?? originClassification(in: label),
            bestBefore: columns[.bestBefore].flatMap(LabelDateParser.firstDate(in:)),
            lotCode: columns[.lot])
    }

    /// A shelf photo catches the neighbouring labels too, and their text reads
    /// exactly like the subject's — same captions, same shape of price, a PLU
    /// that is often *larger* because that dispenser stands nearer the camera.
    /// Read the wrong one and a neighbour's price is written onto this product,
    /// which no later check can catch. So the observations are grouped into
    /// labels first and only one group is read.
    /// Horizontally, the width of the white gutter between two labels; the
    /// narrowest real gap measured over the sample is 0.10. Vertically, the
    /// space a label leaves between its own lines, which never exceeded 0.066
    /// there, while the nearest unrelated text — a sign on the shelf below —
    /// sat 0.15 away.
    static let horizontalGap: CGFloat = 0.06
    static let verticalGap: CGFloat = 0.10
    static let frameEdge: CGFloat = 0.01

    /// Gaps alone are not enough to tell labels apart: a stray scrap of a sign
    /// elsewhere in the frame lines up horizontally with the gutter and welds
    /// two labels into one. Growing each group in both directions keeps that
    /// scrap out, because it is nowhere near the label's own rows.
    static func clusters(in texts: [ImageTextRecognizer.RecognizedText]) -> [[ImageTextRecognizer.RecognizedText]] {
        var unvisited = Set(texts.indices)
        var out: [[ImageTextRecognizer.RecognizedText]] = []
        while let seed = unvisited.popFirst() {
            var group = [seed]
            var frontier = [seed]
            while let current = frontier.popLast() {
                let near = unvisited.filter { adjoins(texts[$0].rect, texts[current].rect) }
                unvisited.subtract(near)
                group.append(contentsOf: near)
                frontier.append(contentsOf: near)
            }
            out.append(group.map { texts[$0] })
        }
        return out
    }

    static func adjoins(_ one: CGRect, _ other: CGRect) -> Bool {
        let dx = max(0, max(one.minX - other.maxX, other.minX - one.maxX))
        let dy = max(0, max(one.minY - other.maxY, other.minY - one.maxY))
        return dx <= horizontalGap && dy <= verticalGap
    }

    /// The label the photo is about. A neighbour is cut off by the frame edge
    /// where the subject was framed whole; when that leaves several, the one
    /// nearest the middle is the one the camera was aimed at.
    static func subject(in texts: [ImageTextRecognizer.RecognizedText]) -> [ImageTextRecognizer.RecognizedText] {
        let groups = clusters(in: texts)
        guard groups.count > 1 else { return texts }
        let labels = groups.filter(looksLikeALabel)
        guard !labels.isEmpty else { return texts }
        let whole = labels.filter { !isClipped($0) }
        let candidates = whole.isEmpty ? labels : whole
        return candidates.min { offCentre($0) < offCentre($1) } ?? texts
    }

    static func looksLikeALabel(_ cluster: [ImageTextRecognizer.RecognizedText]) -> Bool {
        plu(in: cluster) != nil || cluster.contains { price(in: $0.text) != nil }
    }

    static func isClipped(_ cluster: [ImageTextRecognizer.RecognizedText]) -> Bool {
        span(cluster).lowerBound <= frameEdge || span(cluster).upperBound >= 1 - frameEdge
    }

    static func offCentre(_ cluster: [ImageTextRecognizer.RecognizedText]) -> CGFloat {
        let bounds = span(cluster)
        return abs((bounds.lowerBound + bounds.upperBound) / 2 - 0.5)
    }

    private static func span(_ cluster: [ImageTextRecognizer.RecognizedText]) -> ClosedRange<CGFloat> {
        let lo = cluster.map(\.rect.minX).min() ?? 0
        let hi = cluster.map(\.rect.maxX).max() ?? 1
        return lo...max(lo, hi)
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

    /// The shop sets its prices in a font whose decimal point sits raised, and
    /// Vision reads that as a bullet — "5•42 €/ 1 kg". Reject it and that
    /// label’s price is simply lost.
    static let decimalPoints = ".,•·∙"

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
        let pattern = "(?:€\\s*)?([0-9]{1,4})[\(decimalPoints)]([0-9]{2})\\s*(?:€|EUR)?\\s*(?:/|je |pro )?\\s*([0-9]{0,4}\\s*(?:kg|g|ml|l|stk\\.?|stück)\\b)?"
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

    /// What a unit of measure is worth in a common base — grams for mass,
    /// millilitres for volume, one for a count — so a printed price can be
    /// restated. The catalogue's Einheit is free text typed by people, hence
    /// the spelling variants.
    enum Dimension { case mass, volume, count }

    static func unitSize(_ text: String?) -> (dimension: Dimension, size: Decimal)? {
        let compact = (text ?? "")
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ".", with: "")
        switch compact {
        case "kg", "kilo", "kilogramm":      return (.mass, 1000)
        case "100g":                         return (.mass, 100)
        case "g", "gr", "gramm":             return (.mass, 1)
        case "l", "ltr", "liter":            return (.volume, 1000)
        case "ml":                           return (.volume, 1)
        case "stk", "stck", "stück", "st",
             "pkg", "packung":               return (.count, 1)
        default:                             return nil
        }
    }

    /// The printed price restated in the catalogue's own Einheit: 6,56 € per
    /// 100 g becomes 65,60 for an article sold by the kilo, so prices stay
    /// comparable across the catalogue. A label that prints no basis at all
    /// means the obvious one — the unit the article is sold in — and is taken
    /// as printed. Across dimensions (a price per litre onto an article sold by
    /// weight) nothing is proposed: that is a data error, not a conversion.
    static func amount(_ price: Price, inCatalogueUnit unit: String?) -> Decimal? {
        guard let basis = unitSize(price.basis.unitText) else {
            return price.basis == .unknown ? price.amount : nil
        }
        guard let target = unitSize(unit), target.dimension == basis.dimension else { return nil }
        return price.amount * target.size / basis.size
    }

    /// The shelf label prints "MHD", "Charge" and "Anbauart" as one row of
    /// captions with each value directly beneath its own caption. Reading order
    /// glues that into "27.02.2027 327640/51 EU-Landwirtschaft", so the three
    /// are told apart by the one thing the layout guarantees: a value starts at
    /// the same x as its caption.
    enum Caption: Hashable { case bestBefore, lot, origin }

    static let captionColumnTolerance: CGFloat = 0.03
    static let captionColumnDepth: CGFloat = 0.08

    /// Vision reads the small, letter-spaced "MHD" as "MHID" on a real scan,
    /// so the captions are matched loosely rather than compared.
    static func caption(of text: String) -> Caption? {
        let letters = text
            .folding(options: .diacriticInsensitive, locale: nil)
            .lowercased()
            .filter(\.isLetter)
        guard letters.count <= 12 else { return nil }
        if letters.hasPrefix("charg") { return .lot }
        if letters.hasPrefix("anbau") { return .origin }
        if letters.hasPrefix("mh"), letters.hasSuffix("d"), letters.count <= 4 { return .bestBefore }
        return nil
    }

    static func captionValues(in texts: [ImageTextRecognizer.RecognizedText]) -> [Caption: String] {
        var out: [Caption: String] = [:]
        for header in texts {
            guard let caption = caption(of: header.text), out[caption] == nil else { continue }
            let value = texts
                .filter { candidate in
                    candidate.rect.midY < header.rect.minY
                        && candidate.rect.midY > header.rect.minY - captionColumnDepth
                        && abs(candidate.rect.minX - header.rect.minX) <= captionColumnTolerance
                }
                .sorted { $0.rect.midY > $1.rect.midY }
                .map { withoutPrice($0.text) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !value.isEmpty { out[caption] = joinWrapped(value) }
        }
        return out
    }

    /// A value wrapped onto the next line breaks at the hyphen it already
    /// carries: "Konventionell EU-/Nicht" + "-EU-Landwirtschaft".
    static func joinWrapped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "- ", with: "-")
            .replacingOccurrences(of: " -", with: "-")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Vision merges the Anbauart with the price beside it into a single
    /// observation ("Konventionell EU-/Nicht 17.00 €/ 1 kg"), so the column
    /// alone cannot keep them apart.
    static func withoutPrice(_ text: String) -> String {
        let pattern = "(?:€\\s*)?[0-9]{1,4}[\(decimalPoints)][0-9]{2}\\s*(?:€|EUR)\\s*(?:/|je |pro )?\\s*(?:[0-9]{0,4}\\s*(?:kg|g|ml|l|stk\\.?|stück)\\b)?"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let stripped = regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        return joinWrapped(stripped.replacingOccurrences(of: "  ", with: " "))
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

//
//  LabelFieldParser.swift
//  Checklists
//

import Foundation

/// Batch/origin fields pulled from the OCR text of a package label. Everything
/// is optional — a label may print only some of it, and OCR may miss the rest.
/// The review screen lets the user correct before anything is written.
struct LabelFields: Equatable {
    var lotCode: String?
    var bestBefore: Date?
    var originCountry: String?
    var originClassification: String?
}

/// Extracts batch/origin fields from a package label's recognized text. Looks
/// for the keyword that introduces each value (reusing `OrderFieldNeedles`) and
/// reads the value that follows, so random dates/codes elsewhere on the label
/// aren't mistaken for the best-before or lot.
enum LabelFieldParser {

    static func parse(_ text: String) -> LabelFields {
        var out = LabelFields()
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        for line in lines {
            if out.lotCode == nil,
               OrderFieldNeedles.matches(line, OrderFieldNeedles.lot),
               let value = capture("(?i)(?:lot|chargennr\\.?|charge\\w*|ch\\.?-?nr\\.?|ch\\.?)[:.\\s]*([A-Za-z0-9][A-Za-z0-9\\-./]{1,})", line) {
                out.lotCode = value
            }
            if out.bestBefore == nil,
               OrderFieldNeedles.matches(line, OrderFieldNeedles.bestBefore),
               let date = LabelDateParser.firstDate(in: line) {
                out.bestBefore = date
            }
            if out.originCountry == nil,
               isOriginLine(line),
               let value = capture("(?i)(?:herkunftsland|herkunft|ursprungsland|ursprung|origin|hergestellt in|produziert in|erzeugt in|made in|product of|produce of)[:.\\s]*([A-Za-z\\u00c4\\u00d6\\u00dc\\u00e4\\u00f6\\u00fc][A-Za-z\\u00c4\\u00d6\\u00dc\\u00e4\\u00f6\\u00fc \\-]{1,})", line) {
                out.originCountry = value.trimmingCharacters(in: .whitespaces)
            }
            if out.originClassification == nil,
               OrderFieldNeedles.matches(line, OrderFieldNeedles.originClassification),
               let classification = classification(from: line) {
                out.originClassification = classification
            }
        }

        // No explicit classification but a country code (e.g. "DE", "UA")?
        // Derive EU / non-EU from it.
        if out.originClassification == nil,
           let country = out.originCountry,
           let derived = OriginClassifier.classification(forCountry: country) {
            out.originClassification = derived
        }
        return out
    }

    /// Phrases besides the Herkunft/Ursprung keywords that introduce a country
    /// of origin on real labels.
    private static let madeInCues = [
        "hergestellt in", "produziert in", "erzeugt in", "made in",
        "product of", "produce of"
    ]

    private static func isOriginLine(_ line: String) -> Bool {
        if OrderFieldNeedles.matches(line, OrderFieldNeedles.originCountry) { return true }
        let l = line.lowercased()
        return madeInCues.contains { l.contains($0) }
    }

    private static func classification(from line: String) -> String? {
        let l = line.lowercased()
        if l.contains("eu/nicht") || l.contains("eu-/nicht") || l.contains("eu/ nicht") || l.contains("eu-/ nicht") {
            return OriginClassifier.mixedAgri
        }
        if l.contains("nicht eu") || l.contains("nicht-eu") || l.contains("non eu") || l.contains("non-eu") {
            return OriginClassifier.nonEuAgri
        }
        if l.contains("eu") {
            return OriginClassifier.euAgri
        }
        return nil
    }

    private static func capture(_ pattern: String, _ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range),
              m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}

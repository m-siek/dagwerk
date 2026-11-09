//
//  FlensburgerScanRule.swift
//  Checklists
//

import Foundation

/// Vendor-specific scan rule for Flensburger Dragee-Fabrik. On their packaging
/// label the batch/LOT number is printed with no "LOT" caption — it's the number
/// immediately to the left of the MHD (best-before). The generic parser can't
/// find it (no keyword), so when a scanned label matches a Flensburger product
/// we derive the LOT with this rule.
enum FlensburgerScanRule {

    /// Matches the order-importer profile these vendors carry; falls back to the
    /// company name.
    static let vendorProfileID = "FlensburgerDragee"

    static func applies(to vendor: Vendor?) -> Bool {
        guard let vendor else { return false }
        if vendor.orderImportProfile == vendorProfileID || vendor.importProfile == vendorProfileID {
            return true
        }
        let name = "\(vendor.displayName ?? "") \(vendor.companyName ?? "")"
        return name.range(of: "flensburger dragee",
                          options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The LOT for a Flensburger label. Prefers the GS1 Application Identifier
    /// (10) batch printed under the barcode ("(10)4012168(15)…") — present and
    /// reliable on every carton — then falls back to the number left of the MHD.
    static func lot(fromLines lines: [String]) -> String? {
        if let gs1 = gs1Batch(fromLines: lines) { return gs1 }
        return lotLeftOfMHD(fromLines: lines)
    }

    /// Strips the pack size from a Flensburger designation line: everything from
    /// the first digit on ("PUNSCH KRITZ 2,5 KG" → "PUNSCH KRITZ"). The real
    /// quantity is read from its own line, so the designation keeps just the
    /// product name. Names without a digit are returned unchanged; a name that
    /// would strip to nothing is kept whole.
    static func strippedDesignation(_ name: String) -> String {
        guard let digit = name.firstIndex(where: { $0.isNumber }) else { return name }
        let head = name[..<digit]
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t-–,."))
        return head.isEmpty ? name : head
    }

    /// The best-before for a Flensburger label. Prefers the GS1 Application
    /// Identifier (15) date printed under the barcode ("(15)271130" = YYMMDD),
    /// present and reliable on every carton and immune to how OCR groups the
    /// human-readable "MHD:" line.
    static func bestBefore(fromLines lines: [String]) -> Date? {
        guard let regex = try? NSRegularExpression(pattern: "\\(15\\)\\s*([0-9]{6})") else { return nil }
        for line in lines {
            let range = NSRange(line.startIndex..., in: line)
            guard let m = regex.firstMatch(in: line, range: range),
                  let r = Range(m.range(at: 1), in: line) else { continue }
            let digits = Array(String(line[r]))
            guard let yy = Int(String(digits[0...1])),
                  let mm = Int(String(digits[2...3])),
                  let dd = Int(String(digits[4...5])),
                  (1...12).contains(mm), (1...31).contains(dd) else { continue }
            var c = DateComponents()
            c.year = 2000 + yy; c.month = mm; c.day = dd
            return Calendar(identifier: .gregorian).date(from: c)
        }
        return nil
    }

    /// The (10) batch from the human-readable GS1 string, if present.
    private static func gs1Batch(fromLines lines: [String]) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "\\(10\\)\\s*([0-9]{3,})") else { return nil }
        for line in lines {
            let range = NSRange(line.startIndex..., in: line)
            if let m = regex.firstMatch(in: line, range: range),
               let r = Range(m.range(at: 1), in: line) {
                return String(line[r])
            }
        }
        return nil
    }

    private static func lotLeftOfMHD(fromLines lines: [String]) -> String? {
        for line in lines {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let marker = mhdMarkerIndex(in: tokens), marker > 0 else { continue }
            for j in stride(from: marker - 1, through: 0, by: -1) {
                if let candidate = lotCandidate(tokens[j]) { return candidate }
            }
        }
        return nil
    }

    /// The article number printed on the line directly above the product name,
    /// or nil. Finds the OCR line that best matches the product designation, then
    /// reads the first number on the line above it.
    static func articleNumber(fromLines lines: [String], designation: String?) -> String? {
        let words = significantWords(designation ?? "")
        guard !words.isEmpty else { return nil }

        var bestIndex: Int?
        var bestScore = 0
        for (i, line) in lines.enumerated() {
            let lower = line.lowercased()
            let score = words.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) }
            if score > bestScore { bestScore = score; bestIndex = i }
        }
        guard let nameIndex = bestIndex, nameIndex > 0 else { return nil }

        let above = lines[nameIndex - 1].split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        for token in above {
            if let candidate = numberToken(token, minDigits: 3) { return candidate }
        }
        return nil
    }

    private static func significantWords(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 }
    }

    /// Index of the token that begins the MHD part: the best-before keyword if
    /// present, otherwise the first date-looking token.
    private static func mhdMarkerIndex(in tokens: [String]) -> Int? {
        var dateIndex: Int?
        for (i, token) in tokens.enumerated() {
            if OrderFieldNeedles.matches(token, OrderFieldNeedles.bestBefore) { return i }
            if dateIndex == nil, LabelDateParser.firstDate(in: token) != nil { dateIndex = i }
        }
        return dateIndex
    }

    /// A plausible batch number: ≥4 digits after stripping surrounding
    /// punctuation, and not itself a date.
    private static func lotCandidate(_ raw: String) -> String? {
        numberToken(raw, minDigits: 4)
    }

    /// A token holding at least `minDigits` digits (after stripping surrounding
    /// punctuation) that isn't a date.
    private static func numberToken(_ raw: String, minDigits: Int) -> String? {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: ":.,;()[]{}#"))
        guard !trimmed.isEmpty,
              trimmed.filter(\.isNumber).count >= minDigits,
              LabelDateParser.firstDate(in: trimmed) == nil else { return nil }
        return trimmed
    }
}

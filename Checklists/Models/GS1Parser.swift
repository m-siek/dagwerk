//
//  GS1Parser.swift
//  Checklists
//

import Foundation

/// Reads the human-readable GS1 element string printed under a DataMatrix or
/// barcode, e.g. `(01)04012346168098(15)280531(10)104230`.
///
/// This is by far the most reliable field source on a package label: the values
/// are machine-printed in a fixed grammar, so there is no heuristic to get
/// wrong, and it survives however OCR happens to group the surrounding
/// human-readable lines. Where it is present it should win over anything parsed
/// out of prose.
///
/// Application Identifiers understood here:
///   * `(01)` GTIN — also the product's EAN once leading zeros are dropped
///   * `(15)` best before, `(17)` expiry — both `YYMMDD`
///   * `(10)` batch / lot — alphanumeric
enum GS1Parser {

    struct Fields: Equatable {
        var gtin: String?
        var bestBefore: Date?
        var lot: String?

        var isEmpty: Bool { gtin == nil && bestBefore == nil && lot == nil }
    }

    static func parse(_ lines: [String]) -> Fields {
        var out = Fields()
        for raw in lines {
            guard let line = elementString(in: raw) else { continue }
            if out.gtin == nil, let raw = capture("\\(01\\)\\s*([0-9]{8,14})", in: line),
               isValidGTIN(raw) {
                out.gtin = raw
            }
            if out.bestBefore == nil {
                // (15) is "best before", (17) "expiry"; food labels use either.
                for ai in ["15", "17"] {
                    if let raw = capture("\\(\(ai)\\)\\s*([0-9]{6})", in: line),
                       let date = date(fromYYMMDD: raw) {
                        out.bestBefore = date
                        break
                    }
                }
            }
            if out.lot == nil,
               let raw = capture("\\(10\\)\\s*([A-Za-z0-9][A-Za-z0-9\\-/]{1,})", in: line) {
                out.lot = raw
            }
        }
        return out
    }

    /// An element string is a run of `(ai)value` groups, so the groups after
    /// the first are preceded by the previous value \u2014 a digit or a letter. That
    /// makes "preceded by a letter" useless as a test on its own, and matching
    /// `(10)` wherever it appears let a shop label's own Charge, printed
    /// "327640/51 P(10)NL", be read as the lot code "NL": two letters replacing
    /// the real code, and GS1 outranks everything else. So the run has to begin
    /// somewhere: at the start of the line, or after something that is not
    /// itself part of a value.
    static func elementString(in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "\\([0-9]{2,4}\\)") else { return nil }
        let ns = line as NSString
        for match in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let start = match.range.location
            guard start > 0 else { return ns.substring(from: start) }
            let before = ns.substring(with: NSRange(location: start - 1, length: 1))
            if before.rangeOfCharacter(from: .alphanumerics) == nil {
                return ns.substring(from: start)
            }
        }
        return nil
    }

    /// `YYMMDD`. GS1 allows a day of `00`, meaning "end of that month", which is
    /// how a month-only best-before is encoded.
    static func date(fromYYMMDD raw: String) -> Date? {
        let d = Array(raw)
        guard d.count == 6,
              let yy = Int(String(d[0...1])),
              let mm = Int(String(d[2...3])),
              let dd = Int(String(d[4...5])),
              (1...12).contains(mm), (0...31).contains(dd) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        var c = DateComponents()
        c.year = 2000 + yy
        c.month = mm
        if dd == 0 {
            guard let first = calendar.date(from: c),
                  let range = calendar.range(of: .day, in: .month, for: first) else { return nil }
            c.day = range.count
        } else {
            c.day = dd
        }
        return calendar.date(from: c)
    }

    /// GS1 mod-10: weights alternate 3 and 1 from the right, excluding the check
    /// digit itself. Worth enforcing — OCR readily drops or invents a digit, and
    /// a truncated code would otherwise be stored as a perfectly plausible EAN.
    static func isValidGTIN(_ digits: String) -> Bool {
        guard digits.count >= 8, digits.allSatisfy(\.isNumber) else { return false }
        let all = digits.compactMap { $0.wholeNumberValue }
        guard let check = all.last else { return false }
        let total = all.dropLast().reversed().enumerated()
            .reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return (10 - total % 10) % 10 == check
    }

    private static func capture(_ pattern: String, in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}

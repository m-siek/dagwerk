//
//  LabelDateParser.swift
//  Checklists
//

import Foundation

/// Finds a calendar date inside free OCR text from a package label. Tolerant of
/// the common German/English printed forms: `TT.MM.JJJJ`, `TT.MM.JJ`,
/// `TT.Mon.JJJJ` (abbreviated month, incl. the German `Mrz`), and
/// `TT Monat JJJJ`. Day-first is assumed (German convention).
enum LabelDateParser {

    /// Month name / abbreviation → number. Lowercased, matched on the first
    /// three letters, so both abbreviations and full names resolve.
    static let months: [String: Int] = [
        "jan": 1, "feb": 2, "mrz": 3, "mär": 3, "mar": 3, "apr": 4, "mai": 5,
        "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "okt": 10, "oct": 10,
        "nov": 11, "dez": 12, "dec": 12
    ]

    /// The first date found in `text`, or nil. Tries a numeric form first, then
    /// a named-month form.
    static func firstDate(in text: String) -> Date? {
        if let g = capture("([0-9]{1,2})[.\\-/]([0-9]{1,2})[.\\-/]([0-9]{2,4})", text),
           let d = date(day: g[0], month: g[1], year: g[2]) {
            return d
        }
        if let g = capture("([0-9]{1,2})[.\\s]+([A-Za-z\\u00c4\\u00d6\\u00dc\\u00e4\\u00f6\\u00fc]{3,})[.\\s]+([0-9]{2,4})", text),
           let m = months[String(g[1].lowercased().prefix(3))],
           let d = date(day: g[0], month: String(m), year: g[2]) {
            return d
        }
        // Month/year only ("MHD 01/2027") — best-before through end of month.
        if let g = capture("([0-9]{1,2})[./]([0-9]{4})", text),
           let d = endOfMonth(month: g[0], year: g[1]) {
            return d
        }
        return nil
    }

    private static func endOfMonth(month: String, year: String) -> Date? {
        guard let m = Int(month), let y = Int(year), (1...12).contains(m) else { return nil }
        let cal = Calendar(identifier: .gregorian)
        var c = DateComponents()
        c.year = y; c.month = m; c.day = 1
        guard let first = cal.date(from: c),
              let range = cal.range(of: .day, in: .month, for: first) else { return nil }
        c.day = range.count
        return cal.date(from: c)
    }

    private static func date(day: String, month: String, year: String) -> Date? {
        guard let d = Int(day), let m = Int(month), var y = Int(year),
              (1...31).contains(d), (1...12).contains(m) else { return nil }
        if y < 100 { y += 2000 }
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d
        return Calendar(identifier: .gregorian).date(from: c)
    }

    private static func capture(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range) else { return nil }
        var groups: [String] = []
        for i in 1..<m.numberOfRanges {
            if let r = Range(m.range(at: i), in: text) {
                groups.append(String(text[r]))
            } else {
                groups.append("")
            }
        }
        return groups
    }
}

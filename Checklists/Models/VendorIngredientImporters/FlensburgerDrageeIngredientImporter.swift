//
//  FlensburgerDrageeIngredientImporter.swift
//  Checklists
//

import Foundation

/// Parses a Flensburger Dragee-Fabrik (agilus) product "Spezifikation" sheet —
/// one PDF per product — into ingredients, a concise allergen summary and the
/// origin country. These PDFs carry a clean embedded text layer, so no OCR is
/// needed.
///
/// Matching: the product is found by its vendor article number, which appears in
/// several places that can diverge (e.g. article 550's `Grundartikel` is CA552
/// while its `Fertigware`/filename is 550; N589's filename is N589 but its
/// `Grundartikel` is 589). So this offers several candidates in priority order —
/// filename first — and the caller takes the first that hits the catalog.
///
/// Allergens: the sheet has a free "Kann Spuren von … enthalten." sentence and a
/// 14-row EU-1169/2011 table (contains / traces / none, per substance). The table
/// is the authoritative source for *contains*; traces are the union of the
/// table's trace rows and the free sentence (the sentence occasionally warns of a
/// trace the table omits, e.g. 245's "Ei"), minus anything already contained.
/// Output is a concise German summary: `Enthält: … Kann Spuren enthalten: …`.
enum FlensburgerDrageeIngredientImporter: VendorIngredientImporter {
    static let profileID = "FlensburgerDrageeIngredients"
    static let displayName = "Flensburger Dragee-Fabrik"

    /// The 14 EU-regulated allergens in canonical order, each with the keywords
    /// that identify its table row (Bezeichnung) — diacritic/case handled by the
    /// caller lowercasing.
    private static let canonical: [(name: String, keywords: [String])] = [
        ("Gluten", ["gluten", "getreide"]),
        ("Krebstiere", ["krebs"]),
        ("Eier", ["eier", "eies"]),
        ("Fisch", ["fisch"]),
        ("Erdnüsse", ["erdnuss", "erdnüss"]),
        ("Soja", ["soja"]),
        ("Milch", ["milch", "lakto", "lacto"]),
        ("Schalenfrüchte", ["schalenfr", "schalenfrüchte"]),
        ("Sellerie", ["sellerie"]),
        ("Senf", ["senf"]),
        ("Sesam", ["sesam"]),
        ("Schwefeldioxid/Sulfite", ["schwefel", "sulfit"]),
        ("Lupinen", ["lupin"]),
        ("Weichtiere", ["weichtier"])
    ]

    static func parse(text: String, fileName: String) -> ParsedIngredientSpec? {
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.contains(where: { $0.lowercased().contains("lebensmittelallergene") })
            || lines.contains(where: { $0.lowercased().hasPrefix("zutaten:") }) else {
            return nil
        }

        return ParsedIngredientSpec(
            articleCandidates: articleCandidates(fileName: fileName, text: text),
            productName: nil,
            ingredients: ingredients(lines: lines),
            allergens: allergens(lines: lines, text: text),
            originCountry: originCountry(lines: lines))
    }

    // MARK: - Article candidates

    private static func articleCandidates(fileName: String, text: String) -> [String] {
        var out: [String] = []
        if let token = fileName.split(separator: " ").first { out.append(String(token)) }
        for pattern in ["FDF Art\\.-Nr\\. Fertigware:[ \\t]*(\\S+)",
                        "D Art\\. Nr\\.[ \\t]*(\\S+)",
                        "FDF-Art\\.-Nr\\. Grundartikel:[ \\t]*(\\S+)"] {
            if let v = capture(pattern, in: text)?.first, !v.isEmpty { out.append(v) }
        }
        var seen = Set<String>()
        return out.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // MARK: - Ingredients

    private static let ingredientStops =
        ["kann spuren", "durchschnittliche", "nährwert", "kakao:", "sensorik",
         "mikrobiolog", "mhd", "lagerbed", "ursprung", "lebensmittelallergene"]

    private static func ingredients(lines: [String]) -> String {
        var parts: [String] = []
        var collecting = false
        for line in lines {
            let lower = line.lowercased()
            if !collecting {
                if lower.hasPrefix("zutaten:") {
                    collecting = true
                    let rest = String(line.dropFirst("Zutaten:".count))
                        .trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { parts.append(rest) }
                }
                continue
            }
            if ingredientStops.contains(where: { lower.contains($0) }) { break }
            parts.append(line)
        }
        return joinWrapped(parts)
    }

    /// Rejoins wrapped text: a fragment ending in a hyphen is a mid-word break
    /// ("Ammoniak-" + "Zuckerkulör"); otherwise fragments join with a space.
    private static func joinWrapped(_ parts: [String]) -> String {
        var result = ""
        for raw in parts {
            let part = raw.trimmingCharacters(in: .whitespaces)
            guard !part.isEmpty else { continue }
            if result.isEmpty { result = part }
            else if result.hasSuffix("-") { result += part }
            else { result += " " + part }
        }
        return result
    }

    // MARK: - Allergens

    private static func allergens(lines: [String], text: String) -> String {
        var contains: [String] = []
        var traces: [String] = []
        var inTable = false
        var buffer = ""

        for line in lines {
            let lower = line.lowercased()
            if lower.contains("lebensmittelallergene") { inTable = true; continue }
            guard inTable else { continue }
            if lower.contains("deklarationspflichtig") || lower.contains("bestätigung") { break }

            if isVerdict(line) {
                if let status = statusBeforeJa(line) {
                    let name = canonicalName(in: line) ?? canonicalName(in: buffer)
                    if let name {
                        if status == "x", !contains.contains(name) { contains.append(name) }
                        else if status == "o", !traces.contains(name) { traces.append(name) }
                    }
                }
                buffer = ""
            } else if line.range(of: "^[0-9]{1,2}\\s", options: .regularExpression) != nil {
                buffer = line           // new row — discard any bled-over substance text
            } else {
                buffer += " " + line
            }
        }

        // Union in the free "Kann Spuren von … enthalten." traces (safety), minus
        // anything already declared as contained.
        for name in sentenceTraces(text) where !contains.contains(name) && !traces.contains(name) {
            traces.append(name)
        }

        let order = canonical.map(\.name)
        let containsOrdered = order.filter(contains.contains)
        let tracesOrdered = order.filter(traces.contains)

        var summary = ""
        if !containsOrdered.isEmpty {
            summary += "Enthält: " + containsOrdered.joined(separator: ", ") + "."
        }
        if !tracesOrdered.isEmpty {
            if !summary.isEmpty { summary += " " }
            summary += "Kann Spuren enthalten: " + tracesOrdered.joined(separator: ", ") + "."
        }
        return summary
    }

    /// A table row carrying a verdict: it has both a standalone "ja" and "nein".
    private static func isVerdict(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.range(of: "\\bja\\b", options: .regularExpression) != nil
            && lower.contains("nein")
    }

    /// The marker token immediately before the last "… ja" on a verdict line:
    /// `x` (contained), `o` (traces), or `nein` (not present).
    private static func statusBeforeJa(_ line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "(x|o|nein)\\s+ja\\b",
                                                   options: [.caseInsensitive]) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        let matches = regex.matches(in: line, range: range)
        guard let last = matches.last, let r = Range(last.range(at: 1), in: line) else { return nil }
        return String(line[r]).lowercased()
    }

    private static func canonicalName(in text: String) -> String? {
        let lower = text.lowercased()
        for entry in canonical where entry.keywords.contains(where: lower.contains) {
            return entry.name
        }
        return nil
    }

    /// Canonical allergens named in the free "Kann Spuren von … enthalten."
    /// sentence. "Ei" is matched on a word boundary so it doesn't catch unrelated
    /// substrings.
    private static func sentenceTraces(_ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: "Kann Spuren von (.+?) enthalten",
            options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return [] }
        let s = String(text[r]).lowercased()
        var out: [String] = []
        func add(_ n: String) { if !out.contains(n) { out.append(n) } }
        if s.contains("erdnuss") || s.contains("erdnüss") { add("Erdnüsse") }
        if s.contains("schalenfr") || s.contains("nüss") || s.contains("mandel") { add("Schalenfrüchte") }
        if s.contains("milch") { add("Milch") }
        if s.contains("soja") { add("Soja") }
        if s.contains("gluten") || s.contains("weizen") || s.contains("getreide") { add("Gluten") }
        if s.contains("sesam") { add("Sesam") }
        if s.range(of: "\\bei(er|ern)?\\b", options: .regularExpression) != nil { add("Eier") }
        return out
    }

    // MARK: - Origin

    private static func originCountry(lines: [String]) -> String {
        for (i, line) in lines.enumerated() where line.lowercased().hasPrefix("ursprungsland") {
            let inline = line
                .replacingOccurrences(of: "Ursprungsland", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: CharacterSet(charactersIn: ": \t"))
            if !inline.isEmpty { return inline }
            if i + 1 < lines.count { return lines[i + 1] }
        }
        return ""
    }

    // MARK: - Regex

    private static func capture(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range) else { return nil }
        var groups: [String] = []
        for i in 1..<m.numberOfRanges {
            if let r = Range(m.range(at: i), in: text) { groups.append(String(text[r])) }
            else { groups.append("") }
        }
        return groups
    }
}

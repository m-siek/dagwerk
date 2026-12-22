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
    /// The label defers a value to a second sticker ("Mindestens haltbar bis:
    /// siehe Zusatzetikett"). Nothing is missing from the scan — the other
    /// sticker simply has to be photographed too.
    var refersToAdditionalLabel = false
    /// EAN / GTIN read from the label — the only identifier that reliably ties
    /// a manufacturer's packaging back to the catalog, because the article
    /// numbers printed there are the manufacturer's, not the supplying vendor's.
    var ean: String?
    var bestBefore: Date?
    var originCountry: String?
    var originClassification: String?
    var ingredients: String? = nil
    var allergens: String? = nil
    /// Only set by vendor-specific rules (e.g. Flensburger) — the generic parser
    /// leaves it nil.
    var articleNumber: String? = nil
    /// Only the shop's own shelf label carries these, and only a scan that kept
    /// its geometry can tell them from the other numbers on the label.
    var plu: String? = nil
    var price: ShopLabelRule.Price? = nil
}

/// Extracts batch/origin fields from a package label's recognized text. Looks
/// for the keyword that introduces each value (reusing `OrderFieldNeedles`) and
/// reads the value that follows, so random dates/codes elsewhere on the label
/// aren't mistaken for the best-before or lot.
enum LabelFieldParser {

    /// `texts` is the same scan with its geometry intact. Pass it where it is
    /// available: the shop's own shelf label keeps its PLU, price and Anbauart
    /// in positions that reading order destroys.
    static func parse(_ text: String,
                      texts: [ImageTextRecognizer.RecognizedText] = []) -> LabelFields {
        var out = LabelFields()
        let lines = text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        // The GS1 element string is machine-printed in a fixed grammar, so it
        // wins over anything scraped out of prose below.
        let gs1 = GS1Parser.parse(lines)
        out.ean = gs1.gtin
        out.bestBefore = gs1.bestBefore
        out.lotCode = gs1.lot

        if !texts.isEmpty {
            let shelf = ShopLabelRule.read(texts)
            out.plu = shelf.plu
            out.price = shelf.price
            out.originClassification = shelf.originClassification
            out.bestBefore = out.bestBefore ?? shelf.bestBefore
            out.lotCode = out.lotCode ?? shelf.lotCode
        }

        for (i, line) in lines.enumerated() {
            if out.lotCode == nil, let value = lotCode(in: line) {
                out.lotCode = value
            }
            if out.ean == nil, let value = ean(in: line) {
                out.ean = value
            }
            if defersToAdditionalLabel(line) {
                out.refersToAdditionalLabel = true
            }
            if out.bestBefore == nil,
               OrderFieldNeedles.matches(line, OrderFieldNeedles.bestBefore) {
                // The date usually sits on the keyword line, but OCR can split it
                // onto the next line ("MHD:" then "30.11.27") — so fall through.
                // Not, though, when the line says the date is on another sticker:
                // the next line then belongs to something else entirely, and
                // falling through would adopt an unrelated date as the MHD.
                if let date = LabelDateParser.firstDate(in: line) {
                    out.bestBefore = date
                } else if !defersToAdditionalLabel(line),
                          i + 1 < lines.count,
                          let date = LabelDateParser.firstDate(in: lines[i + 1]) {
                    out.bestBefore = date
                }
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

        let (ingredients, allergens) = extractIngredientsAndAllergens(lines)
        out.ingredients = ingredients
        out.allergens = allergens
        return out
    }

    /// Lines (lowercased contains) that end any free-text block on a label: the
    /// next section's heading, the storage advice, the producer's address. The
    /// address words matter because a German label often names the producer
    /// without a "Hersteller:" cue, and that is where a long ingredients list
    /// would otherwise run on.
    private static let blockStops: [String] =
        ["nährwert", "nutrition", "brennwert", "energie", "hersteller", "vertrieb",
         "hergestellt", "produziert", "mindestens haltbar", "netto", "füllmenge",
         "kühl", "trocken lagern", "aufbewahren", "ungeöffnet",
         "gmbh", "e.k.", "straße", "strasse", "www.", "tel."]

    /// Lines that end an ingredients block. The allergen note starts one of its
    /// own, so it ends this one.
    private static let ingredientStops: [String] =
        OrderFieldNeedles.bestBefore + OrderFieldNeedles.lot + OrderFieldNeedles.allergens +
        blockStops + ["enthält", "kann spuren"]

    /// Lines that end an allergen note. The ingredients cue belongs here: on
    /// many labels the note sits above the list rather than below it.
    private static let allergenStops: [String] =
        OrderFieldNeedles.bestBefore + OrderFieldNeedles.lot + OrderFieldNeedles.ingredients +
        blockStops

    /// A label's free-text block can be long — a bio ingredients list in small
    /// print comes back from OCR as twenty-odd short lines. The stop words end
    /// the block; this is only a guard against running off a label that has
    /// none of them.
    private static let blockLineLimit = 40

    /// Pulls the ingredients list (from the "Zutaten"/"Ingredients" cue up to the
    /// next section) and any allergen note. Heuristic and OCR-dependent — the
    /// review screen lets the user correct both before anything is written.
    static func extractIngredientsAndAllergens(_ lines: [String]) -> (ingredients: String?, allergens: String?) {
        var ingredients: String?
        if let start = lines.firstIndex(where: { OrderFieldNeedles.matches($0, OrderFieldNeedles.ingredients) }) {
            var collected: [String] = []
            if let head = capture("(?i)(?:zutatenliste|zutaten|ingrédients|ingredients)[:.\\s]*(.+)", lines[start]),
               !head.isEmpty {
                collected.append(head)
            }
            collected.append(contentsOf: block(of: lines, from: start + 1, until: ingredientStops))
            let joined = cleanup(collected.joined(separator: " "))
            if joined.count >= 3 { ingredients = joined }
        }

        var allergens: String?
        if let start = lines.firstIndex(where: {
            let l = $0.lowercased()
            return l.contains("allergen") || l.contains("enthält") || l.contains("kann spuren")
        }) {
            // The note carries on over as many lines as the print needs; only
            // the first one names it.
            var collected = [capture("(?i)(?:allergene?|enthält)[:.\\s]*(.+)", lines[start]) ?? lines[start]]
            collected.append(contentsOf: block(of: lines, from: start + 1, until: allergenStops))
            let cleaned = cleanup(collected.joined(separator: " "))
            if cleaned.count >= 2 { allergens = cleaned }
        }

        return (ingredients, allergens)
    }

    /// Best guess at the product name for a label that didn't match any catalogue
    /// product: the top-most line that reads like a name — mostly letters, a
    /// sensible length, not a date / batch / origin / ingredients line, and not
    /// the vendor's own name. Used to pre-fill the designation when creating a
    /// product from a scan; the user can correct it.
    static func productNameGuess(_ lines: [String], vendorName: String?) -> String? {
        let vendorWords = Set(significantWords(vendorName ?? ""))
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.count >= 3, line.count <= 50 else { continue }
            let letters = line.filter(\.isLetter).count
            let digits = line.filter(\.isNumber).count
            guard letters >= 3, letters >= digits else { continue }
            if LabelDateParser.firstDate(in: line) != nil { continue }
            if OrderFieldNeedles.matches(line, OrderFieldNeedles.ingredients)
                || OrderFieldNeedles.matches(line, OrderFieldNeedles.bestBefore)
                || OrderFieldNeedles.matches(line, OrderFieldNeedles.lot)
                || OrderFieldNeedles.matches(line, OrderFieldNeedles.originCountry)
                || OrderFieldNeedles.matches(line, OrderFieldNeedles.originClassification) {
                continue
            }
            if !vendorWords.isEmpty, !Set(significantWords(line)).isDisjoint(with: vendorWords) {
                continue
            }
            if isCompanyLine(line) { continue }
            return line
        }
        return nil
    }

    private static func significantWords(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 }
    }

    /// Lines that are a company / address footer rather than a product name, so
    /// the name guess skips them even when the vendor wasn't matched.
    private static func isCompanyLine(_ line: String) -> Bool {
        let l = line.lowercased()
        return ["gmbh", "fabrik", "co. kg", "co.kg", "+ co", "vertrieb", "produziert", "hergestellt"]
            .contains { l.contains($0) }
    }

    /// Trims, collapses runs of whitespace, and drops a trailing period.
    /// The run of lines starting at `start` up to the first one that reads like
    /// the beginning of another block.
    private static func block(of lines: [String],
                              from start: Int,
                              until stops: [String]) -> [String] {
        var collected: [String] = []
        var i = start
        while i < lines.count, collected.count < blockLineLimit {
            let lower = lines[i].lowercased()
            if stops.contains(where: { lower.contains($0) }) { break }
            collected.append(lines[i])
            i += 1
        }
        return collected
    }

    private static func cleanup(_ s: String) -> String {
        var out = s.trimmingCharacters(in: .whitespacesAndNewlines)
        out = out.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        if out.hasSuffix(".") { out.removeLast() }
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

    /// "siehe Zusatzetikett" / "s. Etikett" and friends — the value is printed
    /// on a second sticker. OCR mangles the word freely ("slehe"), so the match
    /// is on the distinctive noun rather than the whole phrase.
    static func defersToAdditionalLabel(_ line: String) -> Bool {
        let key = line.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        guard key.contains("etikett") else { return false }
        return key.range(of: "s\\.?\\s*etikett|s[il]ehe|siehe|zusatzetikett|zweitetikett",
                         options: .regularExpression) != nil
    }

    /// A lot / batch code. The keyword may be followed by filler words before
    /// the value ("LOT Nr:", "Chargen-Nr.", "Charge / Lot / Parti:"), which the
    /// previous pattern captured *as* the value — storing "Nr" or "arge" as a
    /// lot. Failing that, a bare EU lot marking ("L105673") is accepted.
    static func lotCode(in line: String) -> String? {
        let keyed = "(?i)\\b(?:lot|charge|chargen|ch)[a-zäöü]*\\.?"
            + "(?:\\s*[-/.:]?\\s*(?:nr|no|num|parti|lot|charge)[a-zäöü]*\\.?)*"
            + "\\s*[:.\\-]?\\s*([A-Za-z0-9][A-Za-z0-9\\-./]{2,})"
        if let value = capture(keyed, line) {
            let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: " .:-"))
            let filler = ["nr", "no", "num", "parti", "lot", "charge"]
            if trimmed.count >= 3,
               trimmed.contains(where: \.isNumber),
               !filler.contains(trimmed.lowercased()) {
                return trimmed
            }
        }
        return capture("(?<![A-Za-z0-9])(L[0-9]{5,8})(?![0-9])", line)
    }

    /// A printed EAN / GTIN, tolerating the spacing barcodes are set with
    /// ("4 012346 163703"). The GS1 check digit is enforced: OCR drops and
    /// invents digits, and an unchecked near-miss would be stored as a
    /// plausible but wrong EAN.
    static func ean(in line: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: "(?<![0-9])([0-9](?:[0-9 ]{6,16})[0-9])(?![0-9])") else { return nil }
        let ns = line as NSString
        for m in regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
        where m.numberOfRanges > 1 {
            let digits = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: " ", with: "")
            if [8, 12, 13, 14].contains(digits.count), GS1Parser.isValidGTIN(digits) {
                return digits
            }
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

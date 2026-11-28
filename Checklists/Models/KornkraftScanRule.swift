//
//  KornkraftScanRule.swift
//  Checklists
//

import Foundation

/// Reads the overlay sticker Kornkraft puts on repacked goods.
///
/// Kornkraft is a wholesaler, so the packaging in a delivery is the
/// *manufacturer's* — Davert, Lebensbaum, Sonett, Byodo. The one artefact that
/// is genuinely Kornkraft's is a small boxed sticker applied over it:
///
///     Nettoeinwaage:   Papiersäcke: 5kg
///     Chargenummer:    91045001
///     MHD:             05.2030
///     LOT Nr:          0000679-2525
///
/// Its values sit in ruled boxes, so Vision reads it **column first**: every
/// caption, then every value, in the same order. No line ever contains both, so
/// the generic line-by-line parser cannot pair them — hence this rule, which
/// pairs them positionally.
///
/// The sticker carries two lot identifiers. `Chargennummer` is preferred as the
/// lot code: it is the batch that traces back to the producer, whereas `LOT Nr`
/// is Kornkraft's own repack reference. Both are returned so the caller can show
/// the other.
enum KornkraftScanRule {

    struct Overlay: Equatable {
        var netWeight: String?
        var chargeNumber: String?
        var lotNumber: String?
        var bestBefore: Date?

        /// The batch that traces to the producer, falling back to Kornkraft's
        /// own repack reference.
        var preferredLot: String? { chargeNumber ?? lotNumber }
    }

    private enum Caption {
        case netWeight, charge, bestBefore, lot
    }

    static func applies(to vendor: Vendor?) -> Bool {
        guard let vendor else { return false }
        let profiles = [vendor.orderImportProfile, vendor.importProfile, vendor.ingredientImportProfile]
        if profiles.contains(where: { ($0 ?? "").hasPrefix("Kornkraft") }) { return true }
        let name = "\(vendor.displayName ?? "") \(vendor.companyName ?? "")"
        return name.range(of: "kornkraft",
                          options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Pairs the sticker's caption run with the value run that follows it.
    /// Returns nil when no such block is present, so a label without the
    /// sticker falls through to the generic parser untouched.
    static func overlay(fromLines lines: [String]) -> Overlay? {
        guard let start = lines.indices.first(where: { caption(lines[$0]) != nil }) else { return nil }

        var captions: [Caption] = []
        var index = start
        while index < lines.count, let kind = caption(lines[index]) {
            captions.append(kind)
            index += 1
        }
        // A single caption is just an ordinary labelled line; the sticker always
        // prints several, and pairing is only meaningful for a run.
        guard captions.count >= 2, index + captions.count <= lines.count else { return nil }

        var out = Overlay()
        for (offset, kind) in captions.enumerated() {
            let value = cleaned(lines[index + offset])
            guard !value.isEmpty else { continue }
            switch kind {
            case .netWeight:  out.netWeight = value
            case .charge:     out.chargeNumber = digitsOnlyIfNumberLike(value)
            case .lot:        out.lotNumber = value
            case .bestBefore: out.bestBefore = LabelDateParser.firstDate(in: value)
            }
        }
        return out == Overlay() ? nil : out
    }

    /// A caption cell: a short line ending in a colon whose text names one of
    /// the sticker's four fields. Matched on letters only, because OCR drops
    /// characters out of them ("Nettoeinwage:" for "Nettoeinwaage:").
    private static func caption(_ line: String) -> Caption? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix(":") else { return nil }
        let key = trimmed.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .filter { $0.isLetter }
        if key.hasPrefix("netto") || key.hasPrefix("nettoein") { return .netWeight }
        if key.hasPrefix("charge") { return .charge }
        if key == "mhd" || key.hasPrefix("mindestenshaltbar") { return .bestBefore }
        if key.hasPrefix("lot") { return .lot }
        return nil
    }

    /// Trims trailing punctuation off a boxed value. Field-specific noise is
    /// left to each field: the date is handed to `LabelDateParser`, which finds
    /// "05.2030" inside "05.2030šŚ" without help.
    private static func cleaned(_ value: String) -> String {
        var out = value.trimmingCharacters(in: .whitespaces)
        while let last = out.last, !last.isNumber, !last.isLetter { out.removeLast() }
        return out
    }

    /// A Chargennummer is numeric; if OCR left letters attached, keep the digits.
    private static func digitsOnlyIfNumberLike(_ value: String) -> String {
        let digits = value.filter(\.isNumber)
        return digits.count >= 5 && digits.count >= value.count - 2 ? digits : value
    }
}

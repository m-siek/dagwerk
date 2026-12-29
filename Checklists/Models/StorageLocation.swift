//
//  StorageLocation.swift
//  Checklists
//

import Foundation
import CoreData

/// Where a product physically sits in the shop. A product can occupy several
/// places at once — a pallet in the cellar, a case in the storage room and
/// singles on the shop floor are one article in three locations.
enum StorageLocation: String, CaseIterable, Identifiable {
    case shop
    case shopStorage
    case cellar

    var id: String { rawValue }
    var localizationKey: String { "storageLocation.\(rawValue)" }

    /// Declaration order, so a set always reads and sorts the same way
    /// regardless of the order the places were ticked.
    static func ordered(_ locations: Set<StorageLocation>) -> [StorageLocation] {
        allCases.filter(locations.contains)
    }

    /// How an amount is written into the record: a plain decimal point, never
    /// the device's separator, or a German device would store "3,5" into a
    /// comma-separated list and split one place into two. Trailing zeros are
    /// dropped so opening and saving the editor does not rewrite the value.
    static func encoded(_ amount: Double) -> String? {
        guard amount.isFinite else { return nil }
        var text = String(format: "%.4f", amount)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// The reverse, for what a person types: German enters "3,5" and English
    /// "3.5", and both have to be read whatever the app language is set to.
    ///
    /// Anything after the number is ignored, because people restate the unit
    /// printed beside the field. "25 kg" used to parse as nothing at all and
    /// the count was dropped on save without a word - a real inventory entry
    /// was lost that way. The trailing text is not interpreted: the amount is
    /// always in the article's own unit, so "25 g" on an article sold by the
    /// kilo is 25, exactly as the field's own label says.
    static func amount(from text: String) -> Double? {
        let compact = text.filter { !$0.isWhitespace }
        let numeric = compact.prefix { $0.isNumber || $0 == "," || $0 == "." }
        guard numeric.contains(where: \.isNumber) else { return nil }
        let normalized = numeric.contains(",") && numeric.contains(".")
            ? numeric.replacingOccurrences(of: ".", with: "")
                     .replacingOccurrences(of: ",", with: ".")
            : numeric.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized.hasSuffix(".")
                                    ? String(normalized.dropLast())
                                    : normalized),
              value.isFinite else { return nil }
        return value
    }

    /// An amount for display and for the editor field. Grouping separators are
    /// off: "1.234,5" would otherwise come back as an unreadable entry.
    static func text(_ amount: Double, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 4
        formatter.usesGroupingSeparator = false
        return formatter.string(from: NSNumber(value: amount)) ?? encoded(amount) ?? ""
    }
}

extension Product {
    /// Typed view of `storageLocation`, which persists the places as a
    /// comma-separated list of raw values, each optionally carrying the amount
    /// held there after a colon: `shop:3.5,cellar:12`.
    ///
    /// The list lives in the existing single-value String attribute on purpose:
    /// a to-many relationship or a second attribute would mean a Core Data
    /// change and the CloudKit schema deploy that goes with it, while a value
    /// written by the single-location build is already a valid one-item list.
    /// Unknown tokens are dropped, so a place added by a newer build degrades
    /// to "not stored there" rather than corrupting the record.
    var storageLocations: Set<StorageLocation> {
        get { Set(storageEntries.map(\.location)) }
        set { writeStorage(newValue, amounts: storedAmounts) }
    }

    /// How much sits in each place, counted in the product's own `unit`.
    ///
    /// A ticked place with no entry here is stored-but-uncounted, which is not
    /// the same as holding zero — every place recorded before amounts existed
    /// is in that state, and writing 0 for them would claim the shelf is empty.
    /// Setting this keeps only the places currently ticked, so an amount can
    /// never outlive the place it was counted at; assign `storageLocations`
    /// first when writing both.
    var storedAmounts: [StorageLocation: Double] {
        get {
            storageEntries.reduce(into: [:]) { amounts, entry in
                if let amount = entry.amount { amounts[entry.location] = amount }
            }
        }
        set { writeStorage(storageLocations, amounts: newValue) }
    }

    private var storageEntries: [(location: StorageLocation, amount: Double?)] {
        (storageLocation ?? "").split(separator: ",").compactMap { token in
            let parts = token.split(separator: ":", maxSplits: 1)
            guard let first = parts.first,
                  let location = StorageLocation(rawValue: first.trimmingCharacters(in: .whitespaces))
            else { return nil }
            guard parts.count == 2 else { return (location: location, amount: nil) }
            return (location: location,
                    amount: Double(parts[1].trimmingCharacters(in: .whitespaces)))
        }
    }

    private func writeStorage(_ locations: Set<StorageLocation>,
                              amounts: [StorageLocation: Double]) {
        storageLocation = StorageLocation.ordered(locations)
            .map { location in
                guard let amount = amounts[location],
                      let encoded = StorageLocation.encoded(amount)
                else { return location.rawValue }
                return "\(location.rawValue):\(encoded)"
            }
            .joined(separator: ",")
    }
}

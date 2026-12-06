//
//  TextSearch.swift
//  Checklists
//

import Foundation

/// The one free-text search rule every searchable list in the app follows, so
/// typing behaves the same whichever list is on screen.
///
/// Matching is case- AND diacritic-insensitive by folding both sides once and
/// testing containment. `range(of:options:)` returns identical results but runs
/// a locale-aware search per call, which froze the UI on the products list at
/// ~1500 rows across six fields per keystroke.
enum TextSearch {
    /// Queries shorter than this are not searched at all: they match nearly
    /// every row while still costing a full scan of the list. Three rather
    /// than four so a PLU, which is always three characters, stays typeable.
    static let minimumQueryLength = 3

    /// The folded query, or nil when it is too short to search — callers then
    /// leave their list unfiltered rather than showing an empty result.
    ///
    /// `minimumLength` is for the rare list short enough that scanning it is
    /// free, where the minimum only costs the user a usable short query. Pass
    /// it deliberately; the default is what every catalogue-sized list uses.
    static func needle(from query: String,
                       minimumLength: Int = minimumQueryLength) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count >= minimumLength else { return nil }
        return folded(trimmed)
    }

    static func folded(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// True when any value contains the already-folded needle. Folding stops at
    /// the first hit, so put the field that usually matches first.
    static func matches(_ needle: String, anyOf values: [String?]) -> Bool {
        values.contains { contains($0, needle) }
    }

    static func contains(_ value: String?, _ needle: String) -> Bool {
        guard let value, !value.isEmpty else { return false }
        return folded(value).contains(needle)
    }
}

//
//  ProductSearch.swift
//  Checklists
//

import Foundation

/// Free-text product lookup shared by the products list and the stock table.
///
/// Every keystroke scans the whole catalogue, so the per-product test has to be
/// cheap: `range(of:options:)` runs a locale-aware search per field, which at
/// ~1500 products across six fields froze the UI while typing. Folding both
/// sides once and testing containment is the same case- and
/// diacritic-insensitive comparison for a fraction of the work.
enum ProductSearch {
    /// Shorter queries are not searched at all. They match nearly every row
    /// while costing a full scan, which is what made typing unresponsive.
    /// Three rather than four so every PLU stays searchable — they are all
    /// exactly three characters.
    static let minimumQueryLength = 3

    /// `products` unchanged when the query is too short to search.
    static func filter(_ products: [Product], query: String) -> [Product] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumQueryLength else { return products }
        let needle = folded(trimmed)
        return products.filter { matches($0, foldedQuery: needle) }
    }

    /// Fields are ordered by how often they carry the match, so the common
    /// case short-circuits before folding the rest.
    static func matches(_ product: Product, foldedQuery needle: String) -> Bool {
        contains(product.designation, needle)
            || contains(product.articleNumber, needle)
            || contains(product.manufacturerArticleNumber, needle)
            || contains(product.warehouseArticleNumber, needle)
            || contains(product.ean, needle)
            || contains(product.plu, needle)
            || contains(product.manufacturer, needle)
    }

    static func folded(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func contains(_ value: String?, _ needle: String) -> Bool {
        guard let value, !value.isEmpty else { return false }
        return folded(value).contains(needle)
    }
}

//
//  ProductSearch.swift
//  Checklists
//

import Foundation

/// Product lookup, shared by every list that searches the catalogue: the
/// products list, the stock table, the product picker and the label sheet.
/// One definition means an article found in one of them is found in all.
///
/// The rule itself — folding, and the minimum query length — lives in
/// [`TextSearch`](x-source-tag://TextSearch); this adds the fields to look in.
enum ProductSearch {
    static var minimumQueryLength: Int { TextSearch.minimumQueryLength }

    /// `products` unchanged when the query is too short to search.
    static func filter(_ products: [Product], query: String) -> [Product] {
        guard let needle = TextSearch.needle(from: query) else { return products }
        return products.filter { matches($0, foldedQuery: needle) }
    }

    /// Spelled out rather than built as an array per product: this runs once
    /// per catalogue row on every keystroke, and the `||` chain short-circuits
    /// without allocating. Fields are ordered by how often they carry the hit.
    static func matches(_ product: Product, foldedQuery needle: String) -> Bool {
        TextSearch.contains(product.designation, needle)
            || TextSearch.contains(product.articleNumber, needle)
            || TextSearch.contains(product.manufacturerArticleNumber, needle)
            || TextSearch.contains(product.warehouseArticleNumber, needle)
            || TextSearch.contains(product.ean, needle)
            || TextSearch.contains(product.plu, needle)
            || TextSearch.contains(product.manufacturer, needle)
    }
}

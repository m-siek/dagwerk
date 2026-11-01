//
//  LabelDataSource.swift
//  Checklists
//

import Foundation

/// A product field that can be dropped onto a label frame. `key` is the stable
/// identifier persisted on `LabelElement.fieldKey`; `labelKey` localizes the
/// name shown in the editor's data-source list and (as a placeholder) inside an
/// unbound frame; `value(for:)` produces the printed string for a real product.
struct LabelDataSource: Identifiable, Hashable {
    let key: String
    let labelKey: String
    let value: (Product) -> String

    var id: String { key }

    static func == (lhs: LabelDataSource, rhs: LabelDataSource) -> Bool {
        lhs.key == rhs.key
    }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

enum LabelDataSources {
    /// Sentinel `fieldKey` marking a frame whose content is user-typed free
    /// text (stored in `LabelElement.customText`) rather than a product field.
    static let freeTextKey = "__freeText__"

    static func isFreeText(_ key: String?) -> Bool { key == freeTextKey }

    /// Product attributes exposed as label data sources, in display order.
    static let all: [LabelDataSource] = [
        LabelDataSource(key: "designation", labelKey: "labelField.designation") { $0.designation ?? "" },
        LabelDataSource(key: "articleNumber", labelKey: "labelField.articleNumber") { $0.articleNumber ?? "" },
        LabelDataSource(key: "manufacturerArticleNumber", labelKey: "labelField.manufacturerArticleNumber") { $0.manufacturerArticleNumber ?? "" },
        LabelDataSource(key: "warehouseArticleNumber", labelKey: "labelField.warehouseArticleNumber") { $0.warehouseArticleNumber ?? "" },
        LabelDataSource(key: "ean", labelKey: "labelField.ean") { $0.ean ?? "" },
        LabelDataSource(key: "plu", labelKey: "labelField.plu") { $0.plu ?? "" },
        LabelDataSource(key: "manufacturer", labelKey: "labelField.manufacturer") { $0.manufacturer ?? "" },
        LabelDataSource(key: "productGroup", labelKey: "labelField.productGroup") { $0.productGroup ?? "" },
        LabelDataSource(key: "measure", labelKey: "labelField.measure") { $0.measure ?? "" },
        LabelDataSource(key: "unit", labelKey: "labelField.unit") { $0.unit ?? "" },
        LabelDataSource(key: "carton", labelKey: "labelField.carton") { $0.carton ?? "" },
        LabelDataSource(key: "originCountry", labelKey: "labelField.originCountry") { $0.originCountry ?? "" },
        LabelDataSource(key: "allergens", labelKey: "labelField.allergens") { $0.allergens ?? "" },
        LabelDataSource(key: "ingredients", labelKey: "labelField.ingredients") { $0.ingredients ?? "" },
        LabelDataSource(key: "lotCode", labelKey: "labelField.lotCode") { $0.lotCode ?? "" },
        LabelDataSource(key: "depositCode", labelKey: "labelField.depositCode") { $0.depositCode ?? "" },
        LabelDataSource(key: "salesPrice", labelKey: "labelField.salesPrice") { money($0.salesPrice) },
        LabelDataSource(key: "listPrice", labelKey: "labelField.listPrice") { money($0.listPrice) },
        LabelDataSource(key: "purchasePrice", labelKey: "labelField.purchasePrice") { money($0.purchasePrice) },
        LabelDataSource(key: "bestBefore", labelKey: "labelField.bestBefore") { date($0.bestBefore) },
        LabelDataSource(key: "vendor", labelKey: "labelField.vendor") { $0.vendor?.displayLabel ?? "" }
    ]

    static func source(forKey key: String?) -> LabelDataSource? {
        guard let key, !key.isEmpty else { return nil }
        return all.first { $0.key == key }
    }

    private static let currencyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "EUR"
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    private static func money(_ value: Double) -> String {
        currencyFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private static func date(_ value: Date?) -> String {
        guard let value else { return "" }
        return dateFormatter.string(from: value)
    }
}

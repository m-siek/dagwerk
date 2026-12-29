//
//  ReleaseNotes.swift
//  Checklists
//

import Foundation

/// One released version and its user-facing feature notes. `bulletKeys` are
/// `Localizable.xcstrings` keys resolved with `L(_:_:)` at display time.
struct ReleaseNote: Identifiable {
    let version: String
    let date: Date
    let bulletKeys: [String]

    var id: String { version }
}

/// The version history, newest first. Adding a release = add its bullet keys to
/// the catalog and prepend an entry here. `current` drives the "new version"
/// login prompt, so it is independent of the bundle version.
enum ReleaseNotes {
    static let all: [ReleaseNote] = [
        ReleaseNote(version: "1.8",
                    date: day(2026, 12, 29),
                    bulletKeys: ["whatsnew.1_8.storageAmounts",
                                 "whatsnew.1_8.stockHistory"]),
        ReleaseNote(version: "1.7",
                    date: day(2026, 12, 22),
                    bulletKeys: ["whatsnew.1_7.wishlist",
                                 "whatsnew.1_7.storageLocations",
                                 "whatsnew.1_7.stockTable",
                                 "whatsnew.1_7.inStockFilter",
                                 "whatsnew.1_7.lotEntries",
                                 "whatsnew.1_7.shelfLabel",
                                 "whatsnew.1_7.shelfLabelNeighbours",
                                 "whatsnew.1_7.labelText",
                                 "whatsnew.1_7.search",
                                 "whatsnew.1_7.articleNumbers",
                                 "whatsnew.1_7.assignChecklist",
                                 "whatsnew.1_7.sidebarTap",
                                 "whatsnew.1_7.passwordReset",
                                 "whatsnew.1_7.repeatingDuplicates",
                                 "whatsnew.1_7.syncMessage"]),
        ReleaseNote(version: "1.6",
                    date: day(2026, 11, 11),
                    bulletKeys: ["whatsnew.1_6.ingredientImport",
                                 "whatsnew.1_6.newImporters",
                                 "whatsnew.1_6.smartMatching",
                                 "whatsnew.1_6.articleNumbers",
                                 "whatsnew.1_6.importDetect"]),
        ReleaseNote(version: "1.5",
                    date: day(2026, 11, 7),
                    bulletKeys: ["whatsnew.1_5.labelDesigner",
                                 "whatsnew.1_5.scanner",
                                 "whatsnew.1_5.priceImport",
                                 "whatsnew.1_5.somaTofu",
                                 "whatsnew.1_5.checklistSearch"]),
        ReleaseNote(version: "1.4",
                    date: day(2026, 10, 30),
                    bulletKeys: ["whatsnew.1_4.sevenTea",
                                 "whatsnew.1_4.heyho"]),
        ReleaseNote(version: "1.3",
                    date: day(2026, 10, 26),
                    bulletKeys: ["whatsnew.1_3.packageScan",
                                 "whatsnew.1_3.lotHistory",
                                 "whatsnew.1_3.orderedAmount",
                                 "whatsnew.1_3.bodeInvoice"]),
        ReleaseNote(version: "1.2",
                    date: day(2026, 9, 28),
                    bulletKeys: ["whatsnew.1_2.orderToChecklist",
                                 "whatsnew.1_2.grDeliveryNote",
                                 "whatsnew.1_2.originDerived",
                                 "whatsnew.1_2.navigation",
                                 "whatsnew.1_2.creationDefaults",
                                 "whatsnew.1_2.inlineDelete",
                                 "whatsnew.1_2.fdfImporter"]),
        ReleaseNote(version: "1.1",
                    date: day(2026, 9, 14),
                    bulletKeys: ["whatsnew.1_1.itemTitle",
                                 "whatsnew.1_1.typedDate"]),
    ]

    /// The newest released version, or "" when the history is empty.
    static var current: String { all.first?.version ?? "" }

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day
        return Calendar(identifier: .gregorian).date(from: c) ?? Date()
    }
}

//
//  StorageLocation.swift
//  Checklists
//

import Foundation
import CoreData

/// Where a product physically sits in the shop. Persisted as the raw string in
/// `Product.storageLocation`, so an unknown value from a newer build degrades to
/// "unassigned" rather than corrupting the record.
enum StorageLocation: String, CaseIterable, Identifiable {
    case shop
    case shopStorage
    case cellar

    var id: String { rawValue }
    var localizationKey: String { "storageLocation.\(rawValue)" }
}

extension Product {
    /// Typed view of `storageLocation`; nil when the product has not been
    /// assigned a location yet (every pre-existing row).
    var storage: StorageLocation? {
        get { StorageLocation(rawValue: storageLocation ?? "") }
        set { storageLocation = newValue?.rawValue ?? "" }
    }
}

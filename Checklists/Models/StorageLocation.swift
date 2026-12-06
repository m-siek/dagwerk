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
}

extension Product {
    /// Typed view of `storageLocation`, which persists the set as a
    /// comma-separated list of raw values.
    ///
    /// The list lives in the existing single-value String attribute on purpose:
    /// a to-many relationship or a second attribute would mean a Core Data
    /// change and the CloudKit schema deploy that goes with it, while a value
    /// written by the single-location build is already a valid one-item list.
    /// Unknown tokens are dropped, so a place added by a newer build degrades
    /// to "not stored there" rather than corrupting the record.
    var storageLocations: Set<StorageLocation> {
        get {
            Set((storageLocation ?? "")
                .split(separator: ",")
                .compactMap { StorageLocation(rawValue: $0.trimmingCharacters(in: .whitespaces)) })
        }
        set {
            storageLocation = StorageLocation.ordered(newValue)
                .map(\.rawValue)
                .joined(separator: ",")
        }
    }
}

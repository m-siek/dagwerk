//
//  StockCount.swift
//  Checklists
//

import Foundation
import CoreData

/// Why a place's amount was written down.
///
/// Both are inventory evidence. A shelf someone looked at and left alone is as
/// much a result as one they corrected, and without the distinction an
/// untouched shelf cannot be told from one nobody has visited since the last
/// change.
enum StockCountKind: String {
    case changed
    case approved
}

extension StockCount {
    var place: StorageLocation? { StorageLocation(rawValue: location ?? "") }

    var countKind: StockCountKind { StockCountKind(rawValue: kind ?? "") ?? .changed }
}

/// The one way a storage amount changes.
///
/// Every write appends an entry carrying the value before and after, so the
/// amount on the product is never more than the latest of a trail that is
/// never rewritten. Append-only is also what makes this safe on a
/// last-writer-wins public database: two devices counting the same shelf each
/// keep their entry, where a shared "lastCountedAt" field would lose one —
/// the same trap that spawned duplicate repeating runs.
enum StockCountRecorder {

    /// Writes down what is at `location` now and brings the product in line.
    ///
    /// An unchanged amount is an approval, the inventory case where someone
    /// checked the shelf and found it already right. The caller decides
    /// whether anything happened at all; this decides what kind of event it
    /// was, so the kind can never contradict the values beside it.
    @discardableResult
    static func record(_ amount: Double?,
                       for location: StorageLocation,
                       of product: Product,
                       by user: AppUser?,
                       at countedAt: Date = Date(),
                       in context: NSManagedObjectContext) -> StockCount {
        let previous = product.storedAmounts[location]

        let entry = StockCount(context: context)
        entry.id = UUID()
        entry.product = product
        entry.location = location.rawValue
        entry.previousAmount = previous.map(NSNumber.init(value:))
        entry.amount = amount.map(NSNumber.init(value:))
        entry.countedAt = countedAt
        entry.kind = (amount == previous ? StockCountKind.approved : .changed).rawValue
        entry.userName = user?.displayName ?? ""

        // Counting something says the article is kept there, so the place is
        // ticked before the amount is written: the amount setter keeps only
        // ticked places, and an unticked one would swallow the count. Writing
        // *no* amount asserts nothing, so clearing a place or emptying one
        // leaves the ticks exactly as the caller set them.
        if amount != nil {
            var places = product.storageLocations
            places.insert(location)
            product.storageLocations = places
        }

        var amounts = product.storedAmounts
        amounts[location] = amount
        product.storedAmounts = amounts
        product.updatedAt = countedAt
        return entry
    }

    /// One entry an editor still owes the history.
    struct PendingCount: Equatable {
        let location: StorageLocation
        let amount: Double?
    }

    /// What has to be written when a product editor is saved.
    ///
    /// Four things interact and the order of the checks is the whole point: a
    /// place whose amount was edited is a change even if its approve tick is
    /// armed, approving is only meaningful when nothing moved, an untouched
    /// place is left alone so saving an unrelated field does not forge a
    /// count, and a place that was unticked gives up its amount — which is a
    /// change, not silence, or stock would vanish with no trace of who
    /// dropped it.
    static func pending(previous: [StorageLocation: Double],
                        ticked: Set<StorageLocation>,
                        entered: [StorageLocation: String],
                        approvals: Set<StorageLocation>) -> [PendingCount] {
        StorageLocation.allCases.compactMap { location in
            let amount = ticked.contains(location)
                ? StorageLocation.amount(from: entered[location] ?? "")
                : nil
            if amount != previous[location] {
                return PendingCount(location: location, amount: amount)
            }
            guard amount != nil, approvals.contains(location) else { return nil }
            return PendingCount(location: location, amount: amount)
        }
    }

    /// When each place was last counted or approved, which is what a report
    /// shows beside the amount. Built by comparing dates rather than trusting
    /// the fetch order, so a late arrival from another device cannot pass
    /// itself off as the newest entry.
    static func lastCounted(
        from counts: some Sequence<StockCount>
    ) -> [NSManagedObjectID: [StorageLocation: Date]] {
        var latest: [NSManagedObjectID: [StorageLocation: Date]] = [:]
        for count in counts {
            guard let product = count.product?.objectID,
                  let place = count.place,
                  let at = count.countedAt else { continue }
            if let known = latest[product]?[place], known >= at { continue }
            latest[product, default: [:]][place] = at
        }
        return latest
    }
}

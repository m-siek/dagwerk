//
//  LegacyMHDMigration.swift
//  Checklists
//

import Foundation
import CoreData

/// One-shot migration that flips legacy "MHD / Haltbarkeitsdatum"
/// template + checklist items from `.text` to `.date`.
///
/// Earlier versions of the app modelled the best-before field as a
/// free-text input. We later switched it to a date, but existing
/// items kept their old `.text` kind with the date as a string in
/// `textValue`. That mismatch broke the label-pulling fallback
/// (which only reads `dateValue` from `.date` items).
///
/// Strategy:
/// 1. TemplateItems with `kind == "text"` whose description matches
///    an MHD-ish pattern are flipped to `kind = "date"`. Newly-spawned
///    checklists from these templates will store dates correctly going
///    forward.
/// 2. ChecklistItems with the same shape are flipped to `kind = "date"`,
///    and their `textValue` is parsed into `dateValue` using the common
///    German formats. Items whose `textValue` can't be parsed are left
///    alone so no data is silently lost.
///
/// Gated by a `UserDefaults` flag so it runs exactly once per install.
enum LegacyMHDMigration {

    private static let flagKey = "LegacyMHDMigration.didRun.v1"

    @MainActor
    static func runIfNeeded(in context: NSManagedObjectContext) {
        guard !UserDefaults.standard.bool(forKey: flagKey) else { return }

        let templatesMigrated = migrateTemplateItems(in: context)
        let (checklistMigrated, unparseable) = migrateChecklistItems(in: context)

        if templatesMigrated > 0 || checklistMigrated > 0 {
            do {
                try context.save()
            } catch {
                context.rollback()
                return  // don't flip the flag — try again next launch
            }
        }

        UserDefaults.standard.set(true, forKey: flagKey)

        if templatesMigrated + checklistMigrated > 0 {
            NSLog("LegacyMHDMigration: \(templatesMigrated) templates + \(checklistMigrated) checklist items converted to .date; \(unparseable) items had unparseable text and were left as .text")
        }
    }

    // MARK: - Steps

    private static func migrateTemplateItems(in context: NSManagedObjectContext) -> Int {
        let request = TemplateItem.fetchRequest()
        request.predicate = NSPredicate(format: "kind == %@", CheckKind.text.rawValue)
        guard let items = try? context.fetch(request) else { return 0 }
        var count = 0
        for item in items where looksLikeMHD(item.itemDescription) {
            item.kind = CheckKind.date.rawValue
            count += 1
        }
        return count
    }

    private static func migrateChecklistItems(in context: NSManagedObjectContext) -> (migrated: Int, skipped: Int) {
        let request = ChecklistItem.fetchRequest()
        request.predicate = NSPredicate(format: "kind == %@", CheckKind.text.rawValue)
        guard let items = try? context.fetch(request) else { return (0, 0) }
        var migrated = 0
        var skipped = 0
        for item in items where looksLikeMHD(item.itemDescription) {
            let raw = (item.textValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty {
                // Empty MHD: still flip kind, just leave dateValue nil.
                item.kind = CheckKind.date.rawValue
                migrated += 1
                continue
            }
            if let date = parseGermanDate(raw) {
                item.kind = CheckKind.date.rawValue
                item.dateValue = date
                item.textValue = nil
                migrated += 1
            } else {
                skipped += 1
            }
        }
        return (migrated, skipped)
    }

    // MARK: - Helpers

    /// Matches descriptions like "MHD", "Haltbarkeitsdatum",
    /// "Best before", "Mindesthaltbarkeit". Case-insensitive.
    private static func looksLikeMHD(_ description: String?) -> Bool {
        guard let raw = description?.lowercased(), !raw.isEmpty else { return false }
        let needles = [
            "mhd",
            "haltbar",        // "Haltbarkeitsdatum", "Mindesthaltbarkeitsdatum"
            "best before",
            "best-before",
            "bestbefore"
        ]
        return needles.contains { raw.contains($0) }
    }

    /// Tries the common German + ISO date formats. Returns nil if none match.
    private static func parseGermanDate(_ s: String) -> Date? {
        for format in dateFormats {
            let f = DateFormatter()
            f.locale = Locale(identifier: "de_DE")
            f.dateFormat = format
            if let date = f.date(from: s) { return date }
        }
        return nil
    }

    private static let dateFormats = [
        "dd.MM.yyyy",
        "dd.MM.yy",
        "d.M.yyyy",
        "d.M.yy",
        "dd/MM/yyyy",
        "dd-MM-yyyy",
        "yyyy-MM-dd"
    ]
}

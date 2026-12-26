//
//  RepeatingRunDuplicateCleanup.swift
//  Checklists
//

import Foundation
import CoreData

/// One-shot removal of the duplicate repeating-task runs that piled up before
/// `RepeatingTaskScheduler` learned to recognize a run it had already made.
/// Two devices sharing one `RepeatingTaskList.lastFiredAt` each fired the same
/// slot; by December 2026 that had left 18 duplicated runs going back to
/// August, almost always one copy carrying the work and one blank.
///
/// **Only a blank copy is ever removed**, and never the last one standing. A
/// group where the work is spread over two copies is left completely alone:
/// merging those is a judgement call, not a migration.
///
/// The keeper is chosen from **synced attributes only** — never from a local
/// object id, which differs per device. Two devices running this before they
/// have seen each other's changes must reach the same verdict, or each would
/// delete the copy the other kept and the run would vanish entirely.
enum RepeatingRunDuplicateCleanup {

    private static let flagKey = "RepeatingRunDuplicateCleanup.didRun.v1"

    static var isPending: Bool { !UserDefaults.standard.bool(forKey: flagKey) }

    @MainActor
    @discardableResult
    static func runIfNeeded(in context: NSManagedObjectContext) -> Int {
        guard isPending else { return 0 }

        let request = Checklist.fetchRequest()
        request.predicate = NSPredicate(format: "repeatingTaskList != nil")
        guard let runs = try? context.fetch(request) else { return 0 }

        var removed = 0
        for (_, copies) in groups(of: runs) {
            for surplus in surplus(among: copies) {
                context.delete(surplus)
                removed += 1
            }
        }

        if removed > 0 {
            try? context.save()
            NSLog("RepeatingRunDuplicateCleanup: removed \(removed) duplicate run(s).")
        }
        UserDefaults.standard.set(true, forKey: flagKey)
        return removed
    }

    /// Runs that claim the same slot: same list, same title. The title is what
    /// `RepeatingTaskScheduler.runTitle` builds from the list name and the fire
    /// date, so two devices firing one slot wrote the same string.
    static func groups(of runs: [Checklist]) -> [String: [Checklist]] {
        let keyed = Dictionary(grouping: runs) { run in
            let list = run.repeatingTaskList?.id?.uuidString ?? "—"
            return "\(list)|\(run.title ?? "")"
        }
        return keyed.filter { $0.value.count > 1 }
    }

    static func surplus(among copies: [Checklist]) -> [Checklist] {
        guard copies.count > 1 else { return [] }
        let blank = copies.filter(isBlank)
        guard blank.count < copies.count else {
            // Nobody ever touched any of them: keep the one every device
            // agrees on, drop the rest.
            return Array(ordered(blank).dropFirst())
        }
        // At least one copy carries work — every blank one is surplus. If the
        // work is split across several, none of them is blank and nothing here
        // is removed.
        return blank
    }

    /// Untouched since it was generated: nothing filled in, nobody assigned,
    /// no note, not done. Deliberately generous about what counts as touched —
    /// a half-finished run is still somebody's work.
    static func isBlank(_ run: Checklist) -> Bool {
        guard !run.isDone,
              run.responsible == nil,
              (run.notes ?? "").isEmpty else { return false }
        let items = (run.items as? Set<ChecklistItem>) ?? []
        return items.allSatisfy(isBlank)
    }

    static func isBlank(_ item: ChecklistItem) -> Bool {
        guard item.resolvedAt == nil else { return false }
        guard !item.boolValue, !item.isAdHoc else { return false }
        guard item.dateValue == nil, item.orderedAmount == 0 else { return false }
        let text = item.textValue ?? ""
        let comment = item.comment ?? ""
        return text.isEmpty && comment.isEmpty
    }

    private static func ordered(_ copies: [Checklist]) -> [Checklist] {
        copies.sorted { left, right in
            let l = left.createdAt ?? .distantPast
            let r = right.createdAt ?? .distantPast
            guard l == r else { return l < r }
            return (left.id?.uuidString ?? "") < (right.id?.uuidString ?? "")
        }
    }
}

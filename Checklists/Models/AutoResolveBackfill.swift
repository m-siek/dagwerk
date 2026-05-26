//
//  AutoResolveBackfill.swift
//  Checklists
//

import Foundation
import CoreData

/// One-shot backfill for Checklists that were filled in fully but never
/// got their `isDone` flag flipped. Before the auto-flip-on-save change
/// landed, you had to tap the "Mark done" banner explicitly — anything
/// you walked away from sat in the active list forever. This migration
/// finds those orphans on first launch and resolves them.
///
/// Gated by a `UserDefaults` flag so it runs exactly once per install.
enum AutoResolveBackfill {

    private static let flagKey = "AutoResolveBackfill.didRun.v1"

    @MainActor
    static func runIfNeeded(in context: NSManagedObjectContext) {
        guard !UserDefaults.standard.bool(forKey: flagKey) else { return }

        let request = Checklist.fetchRequest()
        request.predicate = NSPredicate(format: "isDone == NO")
        guard let checklists = try? context.fetch(request) else { return }

        var flipped = 0
        let now = Date()
        for checklist in checklists where ChecklistDoneEvaluator.allResolved(checklist) {
            checklist.isDone = true
            // Use the most recent item's resolution timestamp when we
            // have it (more faithful to history) — fallback to now.
            let items = (checklist.items as? Set<ChecklistItem>) ?? []
            let latestResolved = items.compactMap { $0.resolvedAt }.max()
            checklist.completedAt = latestResolved ?? now
            checklist.updatedAt = now
            flipped += 1
        }

        if flipped > 0 {
            try? context.save()
            NSLog("AutoResolveBackfill: flipped \(flipped) fully-resolved checklist(s) to done.")
        }

        UserDefaults.standard.set(true, forKey: flagKey)
    }
}

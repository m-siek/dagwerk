//
//  RepeatingTaskResponsibleCleanup.swift
//  Checklists
//

import Foundation
import CoreData

/// One-shot cleanup for the removal of per-list pre-assignment: repeating-task
/// runs used to inherit the list's configured "Responsible" user, which locked
/// them to that person. Now that generated runs are always open, this frees the
/// backlog by clearing `responsible` on every still-open (not-done) run that
/// belongs to a repeating-task list, so any user can claim them.
///
/// Done runs are left untouched — their assignee is historical record. Gated by
/// a `UserDefaults` flag so it runs exactly once per install.
enum RepeatingTaskResponsibleCleanup {

    private static let flagKey = "RepeatingTaskResponsibleCleanup.didRun.v1"

    @MainActor
    static func runIfNeeded(in context: NSManagedObjectContext) {
        guard !UserDefaults.standard.bool(forKey: flagKey) else { return }

        let request = Checklist.fetchRequest()
        request.predicate = NSPredicate(
            format: "repeatingTaskList != nil AND isDone == NO AND responsible != nil")
        guard let runs = try? context.fetch(request) else { return }

        for run in runs { run.responsible = nil }

        if !runs.isEmpty {
            try? context.save()
            NSLog("RepeatingTaskResponsibleCleanup: freed \(runs.count) open repeating-task run(s).")
        }

        UserDefaults.standard.set(true, forKey: flagKey)
    }
}

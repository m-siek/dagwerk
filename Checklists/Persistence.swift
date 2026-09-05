//
//  Persistence.swift
//  Checklists
//
//  Created by Michael Siek on 04.05.26.
//

import CoreData
import CloudKit

struct PersistenceController {
    static let shared = PersistenceController()

    @MainActor
    static let preview: PersistenceController = {
        let result = PersistenceController(inMemory: true)
        PreviewSampleData.populate(result.container.viewContext)
        return result
    }()

    let container: NSPersistentCloudKitContainer

    init(inMemory: Bool = false) {
        container = NSPersistentCloudKitContainer(name: "Checklists")

        if let description = container.persistentStoreDescriptions.first {
            if inMemory {
                description.url = URL(fileURLWithPath: "/dev/null")
            } else {
                // Sync to the CloudKit *public* database so every install —
                // regardless of the signed-in Apple ID — reads/writes the one
                // shared company dataset. Access is gated by the in-app PIN
                // login (AppUser records), not by iCloud identity. Without an
                // explicit options object the container would default to the
                // per-Apple-ID *private* database, which cannot be shared.
                let options = NSPersistentCloudKitContainerOptions(
                    containerIdentifier: "iCloud.AnkerwerkChecklists")
                options.databaseScope = .public
                description.cloudKitContainerOptions = options
            }
            description.setOption(true as NSNumber,
                                  forKey: NSPersistentHistoryTrackingKey)
            description.setOption(true as NSNumber,
                                  forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        }

        container.loadPersistentStores(completionHandler: { (_, error) in
            if let error = error as NSError? {
                fatalError("Unresolved error \(error), \(error.userInfo)")
            }
        })
        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        // One-shot migration: legacy MHD/Haltbarkeit items were stored as
        // free-text; new code expects them as kind=.date. Skipped for the
        // in-memory preview store.
        if !inMemory {
            MainActor.assumeIsolated {
                LegacyMHDMigration.runIfNeeded(in: container.viewContext)
                AutoResolveBackfill.runIfNeeded(in: container.viewContext)
                OrderImportProfileMigration.runIfNeeded(in: container.viewContext)
                RepeatingTaskResponsibleCleanup.runIfNeeded(in: container.viewContext)
            }
        }

        // Run once after schema changes to push the new record types to the
        // CloudKit development environment, then comment out again.
        // (Alternative: deploy via CloudKit Dashboard → Deploy Schema Changes.)
        // #if DEBUG
        // do { try container.initializeCloudKitSchema(options: []) }
        // catch { print("CloudKit schema init failed: \(error)") }
        // #endif
    }
}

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
    let inMemory: Bool

    init(inMemory: Bool = false) {
        self.inMemory = inMemory
        container = NSPersistentCloudKitContainer(name: "Checklists")

        if let description = container.persistentStoreDescriptions.first {
            if inMemory {
                description.url = URL(fileURLWithPath: "/dev/null")
            } else {
                // Public-database store lives in its own file. The pre-public
                // build synced to the per-Apple-ID *private* database in the
                // default `Checklists.sqlite`; an existing store keeps its
                // private binding even after the scope flips, so the cutover
                // uses a distinct filename to guarantee a fresh store that
                // binds to the *public* database. The legacy private store is
                // left orphaned (its data is safe in CloudKit + backups).
                //
                // The filename is also environment-specific: a Development
                // build (Xcode / sideloaded) and a Production build (TestFlight
                // / App Store) on the SAME device must never share one store,
                // or CloudKit merges the two environments' data into duplicates.
                // See `CloudEnvironment`.
                // Refuse to open a store whose environment contradicts the
                // one CloudKit was signed for — crashing here is strictly
                // better than merging the two datasets.
                if let reason = CloudEnvironment.mismatchReason {
                    fatalError(reason)
                }
                let storeName = CloudEnvironment.isDevelopment
                    ? "DagwarkPublic-dev.sqlite"
                    : "DagwarkPublic-prod.sqlite"
                description.url = NSPersistentContainer.defaultDirectoryURL()
                    .appendingPathComponent(storeName)

                // Sync to the CloudKit *public* database so every install —
                // regardless of the signed-in Apple ID — reads/writes the one
                // shared company dataset. Access is gated by the in-app PIN
                // login (AppUser records), not by iCloud identity.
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
                ProductLotBackfill.runIfNeeded(in: container.viewContext)
                ProductPLUBackfill.runIfNeeded(in: container.viewContext)
            }
        }

        // Run once after schema changes to push the new record types to the
        // CloudKit development environment, then comment out again.
        // (Alternative: deploy via CloudKit Dashboard → Deploy Schema Changes.)
        #if DEBUG
        do { try container.initializeCloudKitSchema(options: []) }
        catch { print("CloudKit schema init failed: \(error)") }
        #endif
    }
}

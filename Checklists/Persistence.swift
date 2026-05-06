//
//  Persistence.swift
//  Checklists
//
//  Created by Michael Siek on 04.05.26.
//

import CoreData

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

        // Run once after schema changes to push the new record types to the
        // CloudKit development environment, then comment out again.
        // (Alternative: deploy via CloudKit Dashboard → Deploy Schema Changes.)
        // #if DEBUG
        // do { try container.initializeCloudKitSchema(options: []) }
        // catch { print("CloudKit schema init failed: \(error)") }
        // #endif
    }
}

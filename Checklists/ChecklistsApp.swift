//
//  ChecklistsApp.swift
//  Checklists
//
//  Created by Michael Siek on 04.05.26.
//

import SwiftUI
import CoreData

@main
struct ChecklistsApp: App {
    let persistenceController = PersistenceController.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
        }
    }
}

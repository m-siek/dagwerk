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
    @StateObject private var languageManager = LanguageManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
                .environmentObject(languageManager)
                .environment(\.locale, languageManager.locale)
        }

        #if os(macOS)
        Settings {
            SettingsView()
                .environmentObject(languageManager)
                .environment(\.locale, languageManager.locale)
                .frame(minWidth: 420, minHeight: 200)
        }
        #endif
    }
}

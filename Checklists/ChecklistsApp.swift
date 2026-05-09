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
    @StateObject private var session = Session()

    var body: some Scene {
        WindowGroup {
            AppEntryView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
                .environmentObject(languageManager)
                .environmentObject(session)
                .environment(\.locale, languageManager.locale)
        }

        #if os(macOS)
        Settings {
            SettingsView()
                .environmentObject(languageManager)
                .environmentObject(session)
                .environment(\.locale, languageManager.locale)
                .frame(minWidth: 420, minHeight: 200)
        }
        #endif
    }
}

/// Routes between the login / first-run / authenticated app surface based
/// on session and on whether anyone in the store has a password yet.
struct AppEntryView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    var body: some View {
        Group {
            if session.isLoggedIn {
                RootView()
            } else if session.anyUserHasPassword(in: viewContext) {
                LoginView()
            } else {
                FirstRunSetupView()
            }
        }
        .id(lang.current)
        .task {
            OrphanProductLinker.linkAll(in: viewContext)
        }
    }
}

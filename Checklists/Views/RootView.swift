//
//  RootView.swift
//  Checklists
//

import SwiftUI
import CoreData

enum SidebarSection: Hashable, Identifiable, CaseIterable {
    case templates, users, vendors, checklists, history, settings
    var id: Self { self }

    var titleKey: String {
        switch self {
        case .templates:  "sidebar.templates"
        case .users:      "sidebar.users"
        case .vendors:    "sidebar.vendors"
        case .checklists: "sidebar.checklists"
        case .history:    "sidebar.history"
        case .settings:   "sidebar.settings"
        }
    }

    var systemImage: String {
        switch self {
        case .templates:  "doc.on.doc"
        case .users:      "person.2"
        case .vendors:    "building.2"
        case .checklists: "checklist"
        case .history:    "clock.arrow.circlepath"
        case .settings:   "gear"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var lang: LanguageManager
    @State private var selection: SidebarSection? = .checklists

    var body: some View {
        NavigationSplitView {
            List(SidebarSection.allCases, selection: $selection) { section in
                NavigationLink(value: section) {
                    Label(L(section.titleKey, lang), systemImage: section.systemImage)
                }
            }
            .navigationTitle(L("app.title", lang))
        } detail: {
            NavigationStack {
                switch selection {
                case .templates:  TemplateListView()
                case .users:      UserListView()
                case .vendors:    VendorListView()
                case .checklists: ChecklistListView()
                case .history:    HistoryView()
                case .settings:   SettingsView()
                case .none:
                    ContentUnavailableView(
                        L("placeholder.selectSection", lang),
                        systemImage: "sidebar.left"
                    )
                }
            }
            .id(selection)
        }
        .id(lang.current)
    }
}

#Preview {
    RootView()
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}

//
//  SettingsView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct SettingsView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @State private var showingChangePassword = false

    var body: some View {
        Form {
            Section(L("settings.appearance", lang)) {
                Picker(L("settings.language", lang),
                       selection: Binding(
                            get: { lang.current },
                            set: { lang.set($0) })) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.nativeName).tag(language)
                    }
                }
                #if os(macOS)
                .pickerStyle(.menu)
                #endif
            }

            if let user = session.currentUser(in: viewContext) {
                Section(L("settings.profile", lang)) {
                    LabeledContent(L("auth.signedInAs", lang)) {
                        VStack(alignment: .trailing) {
                            Text(user.displayName ?? "")
                            if user.isAdmin {
                                Text(L("users.admin", lang))
                                    .font(.caption)
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    Button(L("users.password.change", lang)) {
                        showingChangePassword = true
                    }
                    .help(L("users.password.change", lang))
                    Button(role: .destructive) {
                        session.logout()
                    } label: {
                        Label(L("auth.logout", lang),
                              systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .help(L("auth.logout", lang))
                }
                .sheet(isPresented: $showingChangePassword) {
                    ChangePasswordSheet(user: user)
                        .environmentObject(lang)
                        .environmentObject(session)
                }
            }
        }
        .navigationTitle(L("settings.title", lang))
        .formStyle(.grouped)
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .environmentObject(LanguageManager())
        .environmentObject(Session())
}

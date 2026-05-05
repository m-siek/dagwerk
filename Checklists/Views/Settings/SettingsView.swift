//
//  SettingsView.swift
//  Checklists
//

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var lang: LanguageManager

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
        }
        .navigationTitle(L("settings.title", lang))
        .formStyle(.grouped)
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .environmentObject(LanguageManager())
}

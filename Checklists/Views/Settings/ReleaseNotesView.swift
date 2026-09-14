//
//  ReleaseNotesView.swift
//  Checklists
//

import SwiftUI

/// The version history — one section per release, newest on top. Shown both
/// from the post-login "what's new" prompt and the Settings button.
struct ReleaseNotesView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    var body: some View {
        NavigationStack {
            Form {
                ForEach(ReleaseNotes.all) { release in
                    Section {
                        ForEach(release.bulletKeys, id: \.self) { key in
                            Label(L(key, lang), systemImage: "sparkles")
                                .labelStyle(.titleAndIcon)
                        }
                    } header: {
                        Text(header(for: release))
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("whatsnew.title", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.done", lang)) { dismiss() }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 420)
    }

    private func header(for release: ReleaseNote) -> String {
        let version = String(format: L("whatsnew.versionHeader", lang), release.version)
        let date = release.date.formatted(date: .abbreviated, time: .omitted)
        return "\(version) · \(date)"
    }
}

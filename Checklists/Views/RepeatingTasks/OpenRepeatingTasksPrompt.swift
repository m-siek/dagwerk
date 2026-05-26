//
//  OpenRepeatingTasksPrompt.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Modal sheet shown right after login if any repeating-task Checklist
/// is still open. Each row offers an Open button that hands control
/// back to the caller via `onPick` (which then navigates to the
/// Checklist). A single Later button dismisses without picking.
struct OpenRepeatingTasksPrompt: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let openChecklists: [Checklist]
    let onPick: (Checklist) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(openChecklists) { checklist in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(checklist.title?.isEmpty == false
                                 ? (checklist.title ?? "")
                                 : (checklist.repeatingTaskList?.name ?? checklist.templateName ?? ""))
                                .font(.body.bold())
                            if let when = checklist.createdAt {
                                Text(when.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button {
                            onPick(checklist)
                            dismiss()
                        } label: {
                            Text(L("repeating.openTasks.open", lang))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(L("repeating.openTasks.title", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("repeating.openTasks.later", lang)) { dismiss() }
                }
            }
        }
        .frame(minWidth: 480, minHeight: 360)
    }
}

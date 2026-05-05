//
//  UserEditorView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct UserEditorView: View {
    enum Mode {
        case create
        case edit(AppUser)
    }

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let mode: Mode
    private let userID: NSManagedObjectID?

    @State private var displayName: String = ""
    @State private var fullName: String = ""

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .edit(let user): self.userID = user.objectID
        case .create:         self.userID = nil
        }
    }

    var body: some View {
        Form {
            Section {
                TextField(L("users.displayName", lang), text: $displayName)
                TextField(L("users.fullName", lang), text: $fullName)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(navigationTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("common.cancel", lang)) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("common.save", lang)) { save() }
                    .disabled(displayName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear(perform: hydrate)
    }

    private var navigationTitle: String {
        switch mode {
        case .create: L("users.new", lang)
        case .edit:   L("common.edit", lang)
        }
    }

    private func hydrate() {
        guard let id = userID,
              let user = try? viewContext.existingObject(with: id) as? AppUser else { return }
        displayName = user.displayName ?? ""
        fullName    = user.fullName ?? ""
    }

    private func save() {
        let user: AppUser
        if let id = userID,
           let existing = try? viewContext.existingObject(with: id) as? AppUser {
            user = existing
        } else {
            user = AppUser(context: viewContext)
            user.id = UUID()
            user.createdAt = Date()
        }
        user.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        user.fullName    = fullName.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }
}

#Preview {
    NavigationStack { UserEditorView(mode: .create) }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}

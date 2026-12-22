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
    @EnvironmentObject private var session: Session

    let mode: Mode
    private let userID: NSManagedObjectID?

    @State private var displayName: String = ""
    @State private var fullName: String = ""
    @State private var isAdmin: Bool = false
    @State private var hasPassword: Bool = false

    @AppStorage(AuthSettings.passwordRequiredKey) private var passwordRequired = true

    @State private var showingChangePassword = false
    @State private var showingResetPassword = false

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

            if currentUserIsAdmin {
                Section {
                    Toggle(L("users.admin", lang), isOn: $isAdmin)
                        .disabled(isEditingSelf)
                } footer: {
                    Text(L("users.admin.hint", lang))
                }
            }

            if let user = liveUser {
                Section(L("users.password.section", lang)) {
                    LabeledContent {
                        Text(hasPassword
                             ? L("users.password.set", lang)
                             : L("users.password.notSet", lang))
                            .foregroundStyle(.secondary)
                    } label: {
                        Text(L("users.password.section", lang))
                    }
                    if canResetPassword {
                        Button(L("users.password.reset", lang)) {
                            showingResetPassword = true
                        }
                        .help(L("users.password.reset", lang))
                    } else if isEditingSelf {
                        Button(L("users.password.change", lang)) {
                            showingChangePassword = true
                        }
                        .disabled(!hasPassword)
                        .help(L("users.password.change", lang))
                    }
                }
                .sheet(isPresented: $showingChangePassword) {
                    ChangePasswordSheet(user: user)
                        .environmentObject(lang)
                        .environmentObject(session)
                }
                .sheet(isPresented: $showingResetPassword) {
                    ResetPasswordSheet(user: user)
                        .environmentObject(lang)
                        .environmentObject(session)
                }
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

    private var liveUser: AppUser? {
        guard let id = userID else { return nil }
        return try? viewContext.existingObject(with: id) as? AppUser
    }

    private var currentUserIsAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    private var canResetPassword: Bool {
        AuthSettings.canResetPassword(isAdmin: currentUserIsAdmin,
                                      isEditingSelf: isEditingSelf,
                                      passwordRequired: passwordRequired)
    }

    private var isEditingSelf: Bool {
        guard let id = userID else { return false }
        return session.currentUserID == id
    }

    private func hydrate() {
        guard let user = liveUser else { return }
        displayName = user.displayName ?? ""
        fullName    = user.fullName ?? ""
        isAdmin     = user.isAdmin
        hasPassword = user.passwordHash != nil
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
        if currentUserIsAdmin && !isEditingSelf {
            user.isAdmin = isAdmin
        }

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
        .environmentObject(Session())
}

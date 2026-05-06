//
//  PasswordSheets.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Self-service: requires the current password.
struct ChangePasswordSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    let user: AppUser

    @State private var current: String = ""
    @State private var new: String = ""
    @State private var confirm: String = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(L("password.current", lang), text: $current)
                    SecureField(L("password.new", lang), text: $new)
                    SecureField(L("password.confirm", lang), text: $confirm)
                }
                if let error {
                    Section {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("users.password.change", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save", lang)) { save() }
                        .disabled(!canSave)
                }
            }
        }
    }

    private var canSave: Bool {
        !current.isEmpty && new.count >= 4 && new == confirm
    }

    private func save() {
        do {
            guard session.verifyPassword(current, for: user) else {
                error = L("password.wrong", lang)
                return
            }
            guard new == confirm else {
                error = L("password.mismatch", lang)
                return
            }
            try session.setPassword(new, for: user, in: viewContext)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Admin-driven: just enter a new password for another user.
struct ResetPasswordSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    let user: AppUser

    @State private var new: String = ""
    @State private var confirm: String = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(L("auth.login.user", lang)) {
                        Text(user.displayName ?? "")
                            .foregroundStyle(.secondary)
                    }
                    SecureField(L("password.new", lang), text: $new)
                    SecureField(L("password.confirm", lang), text: $confirm)
                }
                if let error {
                    Section {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("users.password.reset", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save", lang)) { save() }
                        .disabled(!canSave)
                }
            }
        }
    }

    private var canSave: Bool {
        new.count >= 4 && new == confirm
    }

    private func save() {
        do {
            guard new == confirm else {
                error = L("password.mismatch", lang)
                return
            }
            try session.setPassword(new, for: user, in: viewContext)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

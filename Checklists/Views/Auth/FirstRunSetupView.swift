//
//  FirstRunSetupView.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Shown once on the very first launch (or after every existing user lost
/// their password somehow): pick or create an initial admin and set a
/// password for them.
struct FirstRunSetupView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \AppUser.displayName, ascending: true)],
        animation: .default)
    private var existingUsers: FetchedResults<AppUser>

    @State private var selection: SetupSelection = .createNew
    @State private var displayName: String = ""
    @State private var fullName: String = ""
    @State private var password: String = ""
    @State private var passwordConfirm: String = ""
    @State private var error: String?

    enum SetupSelection: Hashable {
        case createNew
        case promote(NSManagedObjectID)
    }

    var body: some View {
        Form {
            Section {
                Text(existingUsers.isEmpty
                     ? L("auth.firstRun.intro.empty", lang)
                     : L("auth.firstRun.intro.existing", lang))
                    .font(.callout)
            }

            if !existingUsers.isEmpty {
                Section(L("users.title", lang)) {
                    Picker(L("auth.login.user", lang), selection: $selection) {
                        Text(L("users.new", lang)).tag(SetupSelection.createNew)
                        ForEach(existingUsers) { user in
                            Text(user.displayName ?? "")
                                .tag(SetupSelection.promote(user.objectID))
                        }
                    }
                }
            }

            if case .createNew = selection {
                Section(L("users.title", lang)) {
                    TextField(L("users.displayName", lang), text: $displayName)
                    TextField(L("users.fullName", lang), text: $fullName)
                }
            }

            Section(L("users.password.section", lang)) {
                SecureField(L("password.new", lang), text: $password)
                SecureField(L("password.confirm", lang), text: $passwordConfirm)
            }

            if let error {
                Section {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    setUp()
                } label: {
                    Text(L("auth.firstRun.confirm", lang))
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .disabled(!canSetUp)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L("auth.firstRun.title", lang))
        .frame(maxWidth: 540)
    }

    private var canSetUp: Bool {
        guard password.count >= 4, password == passwordConfirm else { return false }
        switch selection {
        case .createNew:
            return !displayName.trimmingCharacters(in: .whitespaces).isEmpty
        case .promote:
            return true
        }
    }

    private func setUp() {
        do {
            guard password == passwordConfirm else {
                error = L("password.mismatch", lang)
                return
            }
            guard password.count >= 4 else {
                error = L("password.tooShort", lang)
                return
            }

            let user: AppUser
            switch selection {
            case .createNew:
                let new = AppUser(context: viewContext)
                new.id = UUID()
                new.createdAt = Date()
                new.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                new.fullName    = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
                user = new
            case .promote(let id):
                guard let existing = try viewContext.existingObject(with: id) as? AppUser else {
                    error = L("import.error", lang)
                    return
                }
                user = existing
            }
            user.isAdmin = true
            try session.setPassword(password, for: user, in: viewContext)
            _ = session.login(user: user, password: password)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

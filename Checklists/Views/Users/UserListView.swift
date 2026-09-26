//
//  UserListView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct UserListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(keyPath: \AppUser.displayName, ascending: true)
        ],
        animation: .default)
    private var users: FetchedResults<AppUser>

    @State private var editingUser: AppUser?
    @State private var showingNew = false
    @AppStorage(AuthSettings.passwordRequiredKey) private var passwordRequired = true

    var body: some View {
        List {
            Section {
                Toggle(L("users.passwordRequired", lang), isOn: $passwordRequired)
            } footer: {
                Text(L("users.passwordRequired.footer", lang))
            }
            Section {
                if users.isEmpty {
                    Text(L("users.empty", lang))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(users) { user in
                        HStack {
                            Button {
                                editingUser = user
                            } label: {
                                userRow(user)
                            }
                            .buttonStyle(.plain)
                            if isAdmin {
                                DeleteRowButton(
                                    confirmTitle: L("users.delete.confirm", lang)
                                ) { viewContext.deleteAndSave(user) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(L("users.title", lang))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingNew = true
                } label: {
                    Label(L("users.new", lang), systemImage: "plus")
                }
                .help(L("users.new", lang))
            }
        }
        .sheet(isPresented: $showingNew) {
            NavigationStack {
                UserEditorView(mode: .create)
            }
        }
        .sheet(item: $editingUser) { user in
            NavigationStack {
                UserEditorView(mode: .edit(user))
            }
        }
    }

    @ViewBuilder
    private func userRow(_ user: AppUser) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(user.displayName ?? "")
                    .font(.headline)
                // Only meaningful in password mode: this user can't log in yet.
                if passwordRequired && user.passwordHash == nil {
                    Text(L("users.noPin", lang))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.orange.opacity(0.2), in: Capsule())
                        .foregroundStyle(.orange)
                }
            }
            Text(user.fullName ?? "")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }
}

#Preview {
    NavigationStack { UserListView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
        .environmentObject(Session())
}

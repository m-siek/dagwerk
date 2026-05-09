//
//  UserListView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct UserListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(keyPath: \AppUser.displayName, ascending: true)
        ],
        animation: .default)
    private var users: FetchedResults<AppUser>

    @State private var editingUser: AppUser?
    @State private var showingNew = false

    var body: some View {
        Group {
            if users.isEmpty {
                ContentUnavailableView(L("users.empty", lang),
                                       systemImage: "person.2")
            } else {
                List {
                    ForEach(users) { user in
                        Button {
                            editingUser = user
                        } label: {
                            VStack(alignment: .leading) {
                                Text(user.displayName ?? "")
                                    .font(.headline)
                                Text(user.fullName ?? "")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete(perform: delete)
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

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            viewContext.delete(users[index])
        }
        try? viewContext.save()
    }
}

#Preview {
    NavigationStack { UserListView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}

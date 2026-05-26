//
//  ChecklistListView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct ChecklistListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(keyPath: \Checklist.updatedAt, ascending: false)
        ],
        predicate: NSPredicate(format: "isDone == NO"),
        animation: .default)
    private var active: FetchedResults<Checklist>

    @State private var selection: Checklist?
    @State private var showingNew = false
    @State private var pendingDelete: IndexSet?

    var body: some View {
        Group {
            if active.isEmpty {
                ContentUnavailableView(L("checklists.empty", lang),
                                       systemImage: "checklist")
            } else {
                List(selection: $selection) {
                    ForEach(active) { checklist in
                        NavigationLink(value: checklist) {
                            ChecklistRow(checklist: checklist)
                        }
                    }
                    .onDelete(perform: isAdmin ? { offsets in pendingDelete = offsets } : nil)
                }
            }
        }
        .navigationTitle(L("checklists.title", lang))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingNew = true
                } label: {
                    Label(L("checklists.new", lang), systemImage: "plus")
                }
                .help(L("checklists.new", lang))
            }
        }
        .navigationDestination(for: Checklist.self) { checklist in
            ChecklistDetailView(checklist: checklist)
        }
        .sheet(isPresented: $showingNew) {
            NavigationStack {
                NewChecklistSheet()
            }
        }
        .confirmationDialog(L("checklists.delete.confirm", lang),
                            isPresented: Binding(
                                get: { pendingDelete != nil },
                                set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button(L("common.delete", lang), role: .destructive) {
                if let offsets = pendingDelete { performDelete(at: offsets) }
                pendingDelete = nil
            }
            Button(L("common.cancel", lang), role: .cancel) {
                pendingDelete = nil
            }
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    private func performDelete(at offsets: IndexSet) {
        for index in offsets {
            viewContext.delete(active[index])
        }
        try? viewContext.save()
    }
}

struct ChecklistRow: View {
    @EnvironmentObject private var lang: LanguageManager
    let checklist: Checklist

    var body: some View {
        let items = (checklist.items as? Set<ChecklistItem>) ?? []
        let total = items.count
        let resolved = items.filter { $0.resolvedAt != nil }.count

        VStack(alignment: .leading, spacing: 4) {
            Text(checklist.title?.isEmpty == false ? (checklist.title ?? "") : (checklist.templateName ?? ""))
                .font(.headline)
            HStack(spacing: 8) {
                if let name = checklist.responsible?.displayName, !name.isEmpty {
                    Label(name, systemImage: "person")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(String(format: L("checklists.progress", lang), resolved, total))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    NavigationStack { ChecklistListView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}

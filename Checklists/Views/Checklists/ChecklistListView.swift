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
        animation: .default)
    private var checklists: FetchedResults<Checklist>

    @State private var selection: Checklist?
    @State private var showingNew = false
    @State private var showDone = false
    @State private var pendingDelete: Checklist?

    var body: some View {
        Group {
            if displayed.isEmpty {
                ContentUnavailableView(L("checklists.empty", lang),
                                       systemImage: "checklist")
            } else {
                List(selection: $selection) {
                    ForEach(displayed) { checklist in
                        NavigationLink(value: checklist) {
                            ChecklistRow(checklist: checklist)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            // Done checklists are immutable history — no
                            // delete affordance, even for admins.
                            if isAdmin, !checklist.isDone {
                                Button(role: .destructive) {
                                    pendingDelete = checklist
                                } label: {
                                    Label(L("common.delete", lang), systemImage: "trash")
                                }
                            }
                        }
                        .contextMenu {
                            if isAdmin, !checklist.isDone {
                                Button(role: .destructive) {
                                    pendingDelete = checklist
                                } label: {
                                    Label(L("common.delete", lang), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(L("checklists.title", lang))
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                let key = showDone
                    ? "checklists.hideProcessed"
                    : "checklists.showProcessed"
                Button {
                    showDone.toggle()
                } label: {
                    Label(L(key, lang),
                          systemImage: showDone ? "eye.slash" : "eye")
                }
                .help(L(key, lang))
            }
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
                if let target = pendingDelete, !target.isDone {
                    viewContext.delete(target)
                    try? viewContext.save()
                }
                pendingDelete = nil
            }
            Button(L("common.cancel", lang), role: .cancel) {
                pendingDelete = nil
            }
        }
    }

    private var displayed: [Checklist] {
        showDone ? Array(checklists) : checklists.filter { !$0.isDone }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }
}

struct ChecklistRow: View {
    @EnvironmentObject private var lang: LanguageManager
    let checklist: Checklist

    var body: some View {
        let items = (checklist.items as? Set<ChecklistItem>) ?? []
        let total = items.count
        let resolved = items.filter { $0.resolvedAt != nil }.count

        HStack(alignment: .top, spacing: 10) {
            Image(systemName: checklist.isDone
                  ? "checkmark.circle.fill"
                  : "circle.dashed")
                .foregroundStyle(checklist.isDone ? .green : .secondary)
                .font(.title3)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(checklist.title?.isEmpty == false
                     ? (checklist.title ?? "")
                     : (checklist.templateName ?? ""))
                    .font(.headline)
                    .foregroundStyle(checklist.isDone ? .secondary : .primary)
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
                    if checklist.isDone, let completed = checklist.completedAt {
                        Label(completed.formatted(date: .abbreviated, time: .shortened),
                              systemImage: "clock")
                            .labelStyle(.titleAndIcon)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    NavigationStack { ChecklistListView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}

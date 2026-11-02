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

    @State private var showingNew = false
    @State private var showDone = false
    @State private var search = ""

    var body: some View {
        Group {
            if displayed.isEmpty {
                ContentUnavailableView(L("checklists.empty", lang),
                                       systemImage: "checklist")
            } else {
                List {
                    ForEach(displayed) { checklist in
                        HStack {
                            NavigationLink(value: checklist) {
                                ChecklistRow(checklist: checklist)
                            }
                            // Done checklists are immutable history — no
                            // delete affordance, even for admins.
                            if isAdmin, !checklist.isDone {
                                DeleteRowButton(
                                    confirmTitle: L("checklists.delete.confirm", lang)
                                ) { viewContext.deleteAndSave(checklist) }
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: Text(L("checklists.search", lang)))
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
    }

    private var displayed: [Checklist] {
        let base = showDone ? Array(checklists) : checklists.filter { !$0.isDone }
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return base.filter { checklist in
            (checklist.title ?? "").range(of: trimmed, options: opts) != nil
                || (checklist.templateName ?? "").range(of: trimmed, options: opts) != nil
                || (checklist.responsible?.displayName ?? "").range(of: trimmed, options: opts) != nil
        }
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

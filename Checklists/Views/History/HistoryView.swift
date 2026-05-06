//
//  HistoryView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct HistoryView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(keyPath: \Checklist.completedAt, ascending: false)
        ],
        predicate: NSPredicate(format: "isDone == YES"),
        animation: .default)
    private var done: FetchedResults<Checklist>

    var body: some View {
        Group {
            if done.isEmpty {
                ContentUnavailableView(L("history.empty", lang),
                                       systemImage: "clock.arrow.circlepath")
            } else {
                List {
                    if isAdmin {
                        ForEach(done) { checklist in
                            NavigationLink(value: checklist) {
                                HistoryRow(checklist: checklist)
                            }
                        }
                        .onDelete(perform: deleteItems)
                    } else {
                        ForEach(done) { checklist in
                            NavigationLink(value: checklist) {
                                HistoryRow(checklist: checklist)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(L("history.title", lang))
        .navigationDestination(for: Checklist.self) { checklist in
            ChecklistDetailView(checklist: checklist)
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    private func deleteItems(at offsets: IndexSet) {
        for index in offsets {
            viewContext.delete(done[index])
        }
        try? viewContext.save()
    }
}

private struct HistoryRow: View {
    @EnvironmentObject private var lang: LanguageManager
    let checklist: Checklist

    var body: some View {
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
                if let completed = checklist.completedAt {
                    Text(completed.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    NavigationStack { HistoryView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}

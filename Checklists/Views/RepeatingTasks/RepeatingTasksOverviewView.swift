//
//  RepeatingTasksOverviewView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct RepeatingTasksOverviewView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \RepeatingTaskList.name, ascending: true)],
        animation: .default)
    private var lists: FetchedResults<RepeatingTaskList>

    @State private var showingNew = false
    @State private var pendingDelete: IndexSet?
    @State private var showingBulkConfirm = false

    var body: some View {
        Group {
            if lists.isEmpty {
                ContentUnavailableView(L("repeating.empty", lang),
                                       systemImage: "arrow.triangle.2.circlepath")
            } else {
                List {
                    ForEach(lists) { list in
                        NavigationLink(value: list) {
                            RepeatingTaskListRow(list: list)
                        }
                    }
                    .onDelete(perform: isAdmin ? { offsets in pendingDelete = offsets } : nil)
                }
            }
        }
        .navigationTitle(L("sidebar.repeating", lang))
        .toolbar {
            if isAdmin {
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        showingBulkConfirm = true
                    } label: {
                        Label(L("repeating.bulkResolve", lang),
                              systemImage: "checkmark.circle.badge.questionmark")
                    }
                    .help(L("repeating.bulkResolve", lang))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingNew = true
                    } label: {
                        Label(L("repeating.new", lang), systemImage: "plus")
                    }
                    .help(L("repeating.new", lang))
                }
            }
        }
        .sheet(isPresented: $showingNew) {
            NavigationStack {
                RepeatingTaskListEditorView(mode: .create)
                    .environmentObject(lang)
            }
        }
        .navigationDestination(for: RepeatingTaskList.self) { list in
            RepeatingTaskListDetailView(list: list)
        }
        .confirmationDialog(L("repeating.delete.confirm", lang),
                            isPresented: Binding(
                                get: { pendingDelete != nil },
                                set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button(L("common.delete", lang), role: .destructive) {
                if let offsets = pendingDelete {
                    for index in offsets {
                        viewContext.delete(lists[index])
                    }
                    try? viewContext.save()
                }
                pendingDelete = nil
            }
            Button(L("common.cancel", lang), role: .cancel) {
                pendingDelete = nil
            }
        }
        .confirmationDialog(L("repeating.bulkResolve.confirm", lang),
                            isPresented: $showingBulkConfirm,
                            titleVisibility: .visible) {
            Button(L("repeating.bulkResolve.action", lang), role: .destructive) {
                let me = session.currentUser(in: viewContext)
                _ = RepeatingTaskScheduler.bulkResolveOpenRuns(in: viewContext,
                                                                assignTo: me)
            }
            Button(L("common.cancel", lang), role: .cancel) { }
        } message: {
            Text(L("repeating.bulkResolve.hint", lang))
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }
}

// MARK: - Row

private struct RepeatingTaskListRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var list: RepeatingTaskList

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: list.isActive ? "arrow.triangle.2.circlepath" : "pause.circle")
                .foregroundStyle(list.isActive ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(list.name ?? "")
                    .font(.body.bold())
                Text(RepeatingTaskScheduleFormatter.summary(list: list, lang: lang))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let last = list.lastFiredAt {
                    Text(String(format: "%@: %@",
                                L("repeating.lastFired", lang),
                                last.formatted(date: .abbreviated, time: .shortened)))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Schedule formatter

enum RepeatingTaskScheduleFormatter {
    static func summary(list: RepeatingTaskList, lang: LanguageManager) -> String {
        let kind = RepeatingTaskScheduler.Frequency(rawValue: list.frequencyKind ?? "") ?? .daily
        let time = list.timeOfDay ?? "09:00"
        switch kind {
        case .daily:
            return "\(L("repeating.frequency.daily", lang)) · \(time)"
        case .workdays:
            return "\(L("repeating.frequency.workdays", lang)) · \(time)"
        case .weekly:
            return "\(formattedWeekdays(list.weekdayMask, lang: lang)) · \(time)"
        case .monthly:
            return "\(L("repeating.frequency.monthly", lang)) · \(list.monthDay) · \(time)"
        }
    }

    private static func formattedWeekdays(_ mask: Int16, lang: LanguageManager) -> String {
        let order: [(RepeatingTaskScheduler.Weekday, String)] = [
            (.mon, "repeating.weekdays.mon"),
            (.tue, "repeating.weekdays.tue"),
            (.wed, "repeating.weekdays.wed"),
            (.thu, "repeating.weekdays.thu"),
            (.fri, "repeating.weekdays.fri"),
            (.sat, "repeating.weekdays.sat"),
            (.sun, "repeating.weekdays.sun"),
        ]
        let parts = order.compactMap { (day, key) -> String? in
            (mask & day.rawValue) != 0 ? L(key, lang) : nil
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " ")
    }
}

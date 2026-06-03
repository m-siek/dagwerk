//
//  RepeatingTaskListDetailView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct RepeatingTaskListDetailView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @ObservedObject var list: RepeatingTaskList

    @State private var showingEdit = false
    @State private var showingManualAdd = false
    @State private var manualDate: Date = Date()
    @State private var pendingDeleteRun: Checklist?

    var body: some View {
        Form {
            Section {
                LabeledContent(L("repeating.title", lang)) {
                    Text(list.name ?? "").foregroundStyle(.secondary)
                }
                LabeledContent(L("repeating.schedule", lang)) {
                    Text(RepeatingTaskScheduleFormatter.summary(list: list, lang: lang))
                        .foregroundStyle(.secondary)
                }
                LabeledContent(L("repeating.template", lang)) {
                    Text(list.template?.name ?? "—").foregroundStyle(.secondary)
                }
                LabeledContent(L("repeating.responsible", lang)) {
                    Text(list.responsible?.displayName ?? L("user.unassigned", lang))
                        .foregroundStyle(.secondary)
                }
                LabeledContent(L("repeating.active", lang)) {
                    Text(list.isActive ? "✓" : "—").foregroundStyle(.secondary)
                }
                if let last = list.lastFiredAt {
                    LabeledContent(L("repeating.lastFired", lang)) {
                        Text(last.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section(L("repeating.detail.history", lang)) {
                let history = generatedSorted
                if history.isEmpty {
                    Text("—").foregroundStyle(.secondary)
                } else {
                    ForEach(history) { checklist in
                        NavigationLink(value: checklist) {
                            HistoryRow(checklist: checklist)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            // Processed runs are immutable history.
                            if isAdmin, !checklist.isDone {
                                Button(role: .destructive) {
                                    pendingDeleteRun = checklist
                                } label: {
                                    Label(L("common.delete", lang), systemImage: "trash")
                                }
                            }
                        }
                        .contextMenu {
                            if isAdmin, !checklist.isDone {
                                Button(role: .destructive) {
                                    pendingDeleteRun = checklist
                                } label: {
                                    Label(L("common.delete", lang), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
        .navigationTitle(list.name ?? "")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    manualDate = defaultManualDate()
                    showingManualAdd = true
                } label: {
                    Label(L("repeating.addManual", lang), systemImage: "calendar.badge.plus")
                }
                .help(L("repeating.addManual", lang))
            }
            if isAdmin {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingEdit = true
                    } label: {
                        Label(L("repeating.edit", lang), systemImage: "pencil")
                    }
                    .help(L("repeating.edit", lang))
                }
            }
        }
        .sheet(isPresented: $showingEdit) {
            NavigationStack {
                RepeatingTaskListEditorView(mode: .edit(list))
                    .environmentObject(lang)
            }
        }
        .sheet(isPresented: $showingManualAdd) {
            ManualAddSheet(date: $manualDate) {
                _ = RepeatingTaskScheduler.createManual(for: list,
                                                        at: manualDate,
                                                        in: viewContext)
                try? viewContext.save()
            }
            .environmentObject(lang)
        }
        .confirmationDialog(L("checklists.delete.confirm", lang),
                            isPresented: Binding(
                                get: { pendingDeleteRun != nil },
                                set: { if !$0 { pendingDeleteRun = nil } }),
                            titleVisibility: .visible) {
            Button(L("common.delete", lang), role: .destructive) {
                if let target = pendingDeleteRun {
                    viewContext.delete(target)
                    try? viewContext.save()
                }
                pendingDeleteRun = nil
            }
            Button(L("common.cancel", lang), role: .cancel) {
                pendingDeleteRun = nil
            }
        }
        .navigationDestination(for: Checklist.self) { checklist in
            ChecklistDetailView(checklist: checklist)
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    private var generatedSorted: [Checklist] {
        let set = (list.generatedChecklists as? Set<Checklist>) ?? []
        return set.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    /// Default date for the manual-add sheet: today at the schedule's
    /// `timeOfDay`. The user can change it to any past or future date.
    private func defaultManualDate() -> Date {
        let cal = Calendar.current
        guard let raw = list.timeOfDay,
              let colon = raw.firstIndex(of: ":"),
              let h = Int(raw[..<colon]),
              let m = Int(raw[raw.index(after: colon)...]),
              let composed = cal.date(bySettingHour: h, minute: m, second: 0, of: Date()) else {
            return Date()
        }
        return composed
    }
}

// MARK: - Manual-add sheet

private struct ManualAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @Binding var date: Date
    let onCreate: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(L("repeating.addManual.date", lang),
                               selection: $date,
                               displayedComponents: [.date, .hourAndMinute])
                } footer: {
                    Text(L("repeating.addManual.hint", lang))
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("repeating.addManual", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("repeating.addManual.create", lang)) {
                        onCreate()
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 420, minHeight: 220)
    }
}

private struct HistoryRow: View {
    @ObservedObject var checklist: Checklist

    var body: some View {
        HStack {
            Image(systemName: checklist.isDone ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(checklist.isDone ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(checklist.title?.isEmpty == false
                     ? (checklist.title ?? "")
                     : (checklist.templateName ?? ""))
                    .font(.body)
                if let when = checklist.createdAt {
                    Text(when.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

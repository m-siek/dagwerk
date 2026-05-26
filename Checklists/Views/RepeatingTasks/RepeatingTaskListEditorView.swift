//
//  RepeatingTaskListEditorView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct RepeatingTaskListEditorView: View {
    enum Mode {
        case create
        case edit(RepeatingTaskList)
    }

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Template.name, ascending: true)],
        predicate: NSPredicate(format: "isArchived == NO"))
    private var templates: FetchedResults<Template>

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \AppUser.displayName, ascending: true)])
    private var users: FetchedResults<AppUser>

    let mode: Mode
    private let listID: NSManagedObjectID?

    @State private var name: String = ""
    @State private var isActive: Bool = true
    @State private var frequency: RepeatingTaskScheduler.Frequency = .daily
    @State private var weekdayMask: Int16 = 127
    @State private var monthDay: Int = 1
    @State private var timeOfDay: Date = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var selectedTemplate: Template?
    @State private var selectedResponsible: AppUser?
    @State private var didHydrate = false

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .edit(let list): self.listID = list.objectID
        case .create: self.listID = nil
        }
    }

    var body: some View {
        Form {
            Section {
                TextField(L("repeating.title", lang), text: $name)
                Toggle(L("repeating.active", lang), isOn: $isActive)
            }

            Section(L("repeating.template", lang)) {
                Picker(L("repeating.template", lang), selection: $selectedTemplate) {
                    Text("—").tag(Template?.none)
                    ForEach(templates) { template in
                        Text(template.name ?? "").tag(Template?.some(template))
                    }
                }
                Picker(L("repeating.responsible", lang), selection: $selectedResponsible) {
                    Text(L("user.unassigned", lang)).tag(AppUser?.none)
                    ForEach(users) { user in
                        Text(user.displayName ?? "").tag(AppUser?.some(user))
                    }
                }
            }

            Section(L("repeating.schedule", lang)) {
                Picker(L("repeating.schedule", lang), selection: $frequency) {
                    Text(L("repeating.frequency.daily", lang)).tag(RepeatingTaskScheduler.Frequency.daily)
                    Text(L("repeating.frequency.workdays", lang)).tag(RepeatingTaskScheduler.Frequency.workdays)
                    Text(L("repeating.frequency.weekly", lang)).tag(RepeatingTaskScheduler.Frequency.weekly)
                    Text(L("repeating.frequency.monthly", lang)).tag(RepeatingTaskScheduler.Frequency.monthly)
                }

                if frequency == .weekly {
                    weekdaysRow
                }
                if frequency == .monthly {
                    Stepper(value: $monthDay, in: 1...31) {
                        LabeledContent(L("repeating.monthDay", lang)) {
                            Text("\(monthDay)").foregroundStyle(.secondary)
                        }
                    }
                }
                DatePicker(L("repeating.timeOfDay", lang),
                           selection: $timeOfDay,
                           displayedComponents: [.hourAndMinute])
            }
        }
        .formStyle(.grouped)
        .navigationTitle(mode.isCreate ? L("repeating.new", lang) : L("repeating.edit", lang))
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
        .onAppear { hydrate() }
    }

    // MARK: - Weekdays row

    private var weekdaysRow: some View {
        HStack(spacing: 4) {
            weekdayToggle(.mon, key: "repeating.weekdays.mon")
            weekdayToggle(.tue, key: "repeating.weekdays.tue")
            weekdayToggle(.wed, key: "repeating.weekdays.wed")
            weekdayToggle(.thu, key: "repeating.weekdays.thu")
            weekdayToggle(.fri, key: "repeating.weekdays.fri")
            weekdayToggle(.sat, key: "repeating.weekdays.sat")
            weekdayToggle(.sun, key: "repeating.weekdays.sun")
        }
    }

    @ViewBuilder
    private func weekdayToggle(_ day: RepeatingTaskScheduler.Weekday,
                                key: String) -> some View {
        let isOn = (weekdayMask & day.rawValue) != 0
        Button {
            if isOn { weekdayMask &= ~day.rawValue }
            else { weekdayMask |= day.rawValue }
        } label: {
            Text(L(key, lang))
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(isOn ? Color.accentColor : Color.secondary.opacity(0.15),
                            in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .font(.caption)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Hydrate + save

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && selectedTemplate != nil
    }

    private func hydrate() {
        guard !didHydrate else { return }
        didHydrate = true
        guard let id = listID,
              let list = try? viewContext.existingObject(with: id) as? RepeatingTaskList else { return }
        name = list.name ?? ""
        isActive = list.isActive
        frequency = RepeatingTaskScheduler.Frequency(rawValue: list.frequencyKind ?? "") ?? .daily
        weekdayMask = list.weekdayMask
        monthDay = Int(list.monthDay)
        if let raw = list.timeOfDay,
           let colon = raw.firstIndex(of: ":"),
           let h = Int(raw[..<colon]),
           let m = Int(raw[raw.index(after: colon)...]),
           let composed = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) {
            timeOfDay = composed
        }
        selectedTemplate = list.template
        selectedResponsible = list.responsible
    }

    private func save() {
        let list: RepeatingTaskList
        if let id = listID,
           let existing = try? viewContext.existingObject(with: id) as? RepeatingTaskList {
            list = existing
        } else {
            list = RepeatingTaskList(context: viewContext)
            list.id = UUID()
            list.createdAt = Date()
        }
        list.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        list.isActive = isActive
        list.frequencyKind = frequency.rawValue
        list.weekdayMask = weekdayMask
        list.monthDay = Int16(monthDay)
        let comps = Calendar.current.dateComponents([.hour, .minute], from: timeOfDay)
        list.timeOfDay = String(format: "%02d:%02d", comps.hour ?? 9, comps.minute ?? 0)
        list.template = selectedTemplate
        list.responsible = selectedResponsible
        list.updatedAt = Date()

        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }
}

private extension RepeatingTaskListEditorView.Mode {
    var isCreate: Bool {
        if case .create = self { return true }
        return false
    }
}

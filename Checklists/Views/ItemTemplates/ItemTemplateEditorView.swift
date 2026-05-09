//
//  ItemTemplateEditorView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct ItemTemplateEditorView: View {
    enum Mode {
        case create
        case edit(ItemTemplate)
    }

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let mode: Mode
    private let templateID: NSManagedObjectID?

    @State private var name: String = ""
    @State private var draftFields: [DraftField] = []

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .edit(let template):
            self.templateID = template.objectID
        case .create:
            self.templateID = nil
        }
    }

    var body: some View {
        Form {
            Section(L("templates.name", lang)) {
                TextField(L("templates.name", lang), text: $name)
            }

            Section(L("itemTemplates.fields", lang)) {
                ForEach($draftFields) { $field in
                    DraftFieldRow(field: $field) {
                        let id = field.id
                        if let index = draftFields.firstIndex(where: { $0.id == id }) {
                            draftFields.remove(at: index)
                        }
                    }
                }
                .onMove(perform: moveFields)
                .onDelete(perform: deleteFields)

                Button {
                    addField()
                } label: {
                    Label(L("itemTemplates.field.add", lang), systemImage: "plus")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(navigationTitle)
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
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                if !draftFields.isEmpty { EditButton() }
            }
            #endif
        }
        .onAppear(perform: hydrate)
    }

    private var navigationTitle: String {
        switch mode {
        case .create: L("itemTemplates.new", lang)
        case .edit:   L("common.edit", lang)
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !draftFields.isEmpty
    }

    private func hydrate() {
        guard draftFields.isEmpty, name.isEmpty else { return }
        if let id = templateID,
           let template = try? viewContext.existingObject(with: id) as? ItemTemplate {
            name = template.name ?? ""
            let fields = (template.fields as? Set<ItemTemplateField>) ?? []
            draftFields = fields
                .sorted { $0.order < $1.order }
                .map { DraftField(source: $0) }
        }
    }

    private func addField() {
        draftFields.append(DraftField(label: "", kind: .text))
    }

    private func moveFields(from offsets: IndexSet, to destination: Int) {
        draftFields.move(fromOffsets: offsets, toOffset: destination)
    }

    private func deleteFields(at offsets: IndexSet) {
        draftFields.remove(atOffsets: offsets)
    }

    private func save() {
        let template: ItemTemplate
        if let id = templateID,
           let existing = try? viewContext.existingObject(with: id) as? ItemTemplate {
            template = existing
        } else {
            template = ItemTemplate(context: viewContext)
            template.id = UUID()
            template.createdAt = Date()
            template.isArchived = false
        }
        template.name = name.trimmingCharacters(in: .whitespacesAndNewlines)

        let existingByID: [UUID: ItemTemplateField] = {
            var map: [UUID: ItemTemplateField] = [:]
            for entry in (template.fields as? Set<ItemTemplateField>) ?? [] {
                if let id = entry.id { map[id] = entry }
            }
            return map
        }()
        let kept = Set(draftFields.map { $0.id })
        for (id, entry) in existingByID where !kept.contains(id) {
            viewContext.delete(entry)
        }
        for (idx, draft) in draftFields.enumerated() {
            let entry = existingByID[draft.id] ?? ItemTemplateField(context: viewContext)
            if entry.id == nil { entry.id = draft.id }
            entry.label = draft.label.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.kind = draft.kind.rawValue
            entry.order = Int16(idx)
            entry.template = template
        }

        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }
}

private struct DraftField: Identifiable {
    let id: UUID
    var label: String
    var kind: CheckKind

    init(id: UUID = UUID(), label: String, kind: CheckKind) {
        self.id = id
        self.label = label
        self.kind = kind
    }

    init(source: ItemTemplateField) {
        self.id = source.id ?? UUID()
        self.label = source.label ?? ""
        self.kind = CheckKind(raw: source.kind)
    }
}

private struct DraftFieldRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @Binding var field: DraftField
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(L("itemTemplates.field.labelPlaceholder", lang),
                          text: $field.label)
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
                .accessibilityLabel(L("common.delete", lang))
                .help(L("common.delete", lang))
            }

            Picker(L("item.kind", lang), selection: $field.kind) {
                ForEach(CheckKind.selectableCases) { kind in
                    Label(L(kind.localizationKey, lang),
                          systemImage: kind.systemImage)
                        .tag(kind)
                }
            }
            #if os(iOS)
            .pickerStyle(.segmented)
            #else
            .pickerStyle(.menu)
            #endif
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    NavigationStack {
        ItemTemplateEditorView(mode: .create)
    }
    .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
    .environmentObject(LanguageManager())
}

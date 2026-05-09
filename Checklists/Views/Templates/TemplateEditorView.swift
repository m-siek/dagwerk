//
//  TemplateEditorView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct TemplateEditorView: View {
    enum Mode {
        case create
        case edit(Template)
    }

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \ItemTemplate.name, ascending: true)],
        predicate: NSPredicate(format: "isArchived == NO"))
    private var itemTemplates: FetchedResults<ItemTemplate>

    let mode: Mode

    @State private var name: String = ""
    @State private var draftItems: [DraftItem] = []
    @State private var defaultItemTemplate: ItemTemplate?
    private let templateID: NSManagedObjectID?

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

            Section(L("templates.items", lang)) {
                ForEach($draftItems) { $item in
                    DraftItemRow(item: $item) {
                        let id = item.id
                        if let index = draftItems.firstIndex(where: { $0.id == id }) {
                            draftItems.remove(at: index)
                        }
                    }
                }
                .onMove(perform: moveItems)
                .onDelete(perform: deleteItems)

                Button {
                    addItem()
                } label: {
                    Label(L("templates.addItem", lang), systemImage: "plus")
                }
            }

            Section {
                Picker(L("templates.defaultItemTemplate", lang),
                       selection: $defaultItemTemplate) {
                    Text(L("templates.defaultItemTemplate.none", lang))
                        .tag(ItemTemplate?.none)
                    ForEach(itemTemplates) { template in
                        Text(template.name ?? "")
                            .tag(ItemTemplate?.some(template))
                    }
                }
            } footer: {
                Text(L("templates.defaultItemTemplate.hint", lang))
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
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                if !draftItems.isEmpty {
                    EditButton()
                }
            }
            #endif
        }
        .onAppear(perform: hydrate)
    }

    private var navigationTitle: String {
        switch mode {
        case .create: L("templates.new", lang)
        case .edit:   L("common.edit", lang)
        }
    }

    private func hydrate() {
        guard draftItems.isEmpty, name.isEmpty else { return }
        if let id = templateID,
           let template = try? viewContext.existingObject(with: id) as? Template {
            name = template.name ?? ""
            let items = (template.items as? Set<TemplateItem>) ?? []
            draftItems = items
                .sorted { $0.order < $1.order }
                .map { DraftItem(source: $0) }
            defaultItemTemplate = template.defaultItemTemplate
        }
    }

    private func addItem() {
        draftItems.append(DraftItem(description: "",
                                    kind: .toggle))
    }

    private func moveItems(from offsets: IndexSet, to destination: Int) {
        draftItems.move(fromOffsets: offsets, toOffset: destination)
    }

    private func deleteItems(at offsets: IndexSet) {
        draftItems.remove(atOffsets: offsets)
    }

    private func save() {
        let template: Template
        if let id = templateID,
           let existing = try? viewContext.existingObject(with: id) as? Template {
            template = existing
        } else {
            template = Template(context: viewContext)
            template.id = UUID()
            template.createdAt = Date()
            template.isArchived = false
        }
        template.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        template.defaultItemTemplate = defaultItemTemplate

        let existingByID: [UUID: TemplateItem] = {
            let items = (template.items as? Set<TemplateItem>) ?? []
            var map: [UUID: TemplateItem] = [:]
            for item in items {
                if let id = item.id { map[id] = item }
            }
            return map
        }()
        let keptIDs = Set(draftItems.map { $0.id })

        for (existingID, existing) in existingByID where !keptIDs.contains(existingID) {
            viewContext.delete(existing)
        }

        for (index, draft) in draftItems.enumerated() {
            let item = existingByID[draft.id] ?? TemplateItem(context: viewContext)
            if item.id == nil { item.id = draft.id }
            item.order = Int16(index)
            item.itemDescription = draft.itemDescription
            item.kind = draft.kind.rawValue
            item.template = template
        }

        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }
}

private struct DraftItem: Identifiable {
    let id: UUID
    var itemDescription: String
    var kind: CheckKind

    init(id: UUID = UUID(), description: String, kind: CheckKind) {
        self.id = id
        self.itemDescription = description
        self.kind = kind
    }

    init(source: TemplateItem) {
        self.id = source.id ?? UUID()
        self.itemDescription = source.itemDescription ?? ""
        self.kind = CheckKind(raw: source.kind)
    }
}

private struct DraftItemRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @Binding var item: DraftItem
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                TextField(L("item.descriptionPlaceholder", lang),
                          text: $item.itemDescription, axis: .vertical)
                    .lineLimit(3, reservesSpace: false)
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

            Picker(L("item.kind", lang), selection: $item.kind) {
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
        TemplateEditorView(mode: .create)
    }
    .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
    .environmentObject(LanguageManager())
}

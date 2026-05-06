//
//  AddAdHocItemSheet.swift
//  Checklists
//

import SwiftUI
import CoreData

struct AddAdHocItemSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \ItemTemplate.name, ascending: true)],
        predicate: NSPredicate(format: "isArchived == NO"),
        animation: .default)
    private var templates: FetchedResults<ItemTemplate>

    let checklist: Checklist
    /// Called with the freshly-instantiated item so the parent view can open
    /// the editor on it immediately.
    var onItemCreated: (ChecklistItem) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if templates.isEmpty {
                    ContentUnavailableView(L("checklists.addItem.empty", lang),
                                           systemImage: "rectangle.stack")
                } else {
                    List {
                        ForEach(templates) { template in
                            Button {
                                instantiate(template)
                            } label: {
                                HStack {
                                    Image(systemName: "rectangle.stack")
                                        .foregroundStyle(.tint)
                                    VStack(alignment: .leading) {
                                        Text(template.name ?? "")
                                            .font(.headline)
                                        let count = (template.fields as? Set<ItemTemplateField>)?.count ?? 0
                                        Text(String(format: L("itemTemplates.fieldCount", lang), count))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle(L("checklists.addItem", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
            }
        }
    }

    private func instantiate(_ template: ItemTemplate) {
        let item = AdHocItemFactory.append(template,
                                           to: checklist,
                                           in: viewContext)
        do {
            try viewContext.save()
            dismiss()
            onItemCreated(item)
        } catch {
            viewContext.rollback()
        }
    }
}

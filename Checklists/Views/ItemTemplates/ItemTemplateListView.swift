//
//  ItemTemplateListView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct ItemTemplateListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(keyPath: \ItemTemplate.isArchived, ascending: true),
            NSSortDescriptor(keyPath: \ItemTemplate.createdAt, ascending: false)
        ],
        animation: .default)
    private var templates: FetchedResults<ItemTemplate>

    @State private var editingTemplate: ItemTemplate?
    @State private var showingNew = false

    var body: some View {
        Group {
            if templates.isEmpty {
                ContentUnavailableView(L("itemTemplates.empty", lang),
                                       systemImage: "rectangle.stack.badge.plus")
            } else {
                List {
                    ForEach(templates) { template in
                        Button {
                            editingTemplate = template
                        } label: {
                            row(for: template)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete(perform: delete)
                }
            }
        }
        .navigationTitle(L("itemTemplates.title", lang))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingNew = true
                } label: {
                    Label(L("itemTemplates.new", lang), systemImage: "plus")
                }
                .help(L("itemTemplates.new", lang))
            }
        }
        .sheet(isPresented: $showingNew) {
            NavigationStack {
                ItemTemplateEditorView(mode: .create)
            }
        }
        .sheet(item: $editingTemplate) { template in
            NavigationStack {
                ItemTemplateEditorView(mode: .edit(template))
            }
        }
    }

    @ViewBuilder
    private func row(for template: ItemTemplate) -> some View {
        let count = (template.fields as? Set<ItemTemplateField>)?.count ?? 0
        HStack {
            VStack(alignment: .leading) {
                Text(template.name?.isEmpty == false ? (template.name ?? "") : L("itemTemplates.new", lang))
                    .font(.headline)
                Text(String(format: L("itemTemplates.fieldCount", lang), count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if template.isArchived {
                Text(L("templates.archived", lang))
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.secondary.opacity(0.15), in: Capsule())
            }
        }
        .contentShape(Rectangle())
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            viewContext.delete(templates[index])
        }
        try? viewContext.save()
    }
}

#Preview {
    NavigationStack { ItemTemplateListView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}

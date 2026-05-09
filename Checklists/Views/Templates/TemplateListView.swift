//
//  TemplateListView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct TemplateListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(keyPath: \Template.isArchived, ascending: true),
            NSSortDescriptor(keyPath: \Template.createdAt, ascending: false)
        ],
        animation: .default)
    private var templates: FetchedResults<Template>

    @State private var editingTemplate: Template?
    @State private var showingNew = false

    var body: some View {
        Group {
            if templates.isEmpty {
                ContentUnavailableView(L("templates.empty", lang),
                                       systemImage: "doc.on.doc")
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
        .navigationTitle(L("templates.title", lang))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingNew = true
                } label: {
                    Label(L("templates.new", lang), systemImage: "plus")
                }
                .help(L("templates.new", lang))
            }
        }
        .sheet(isPresented: $showingNew) {
            NavigationStack {
                TemplateEditorView(mode: .create)
            }
        }
        .sheet(item: $editingTemplate) { template in
            NavigationStack {
                TemplateEditorView(mode: .edit(template))
            }
        }
    }

    @ViewBuilder
    private func row(for template: Template) -> some View {
        let count = (template.items as? Set<TemplateItem>)?.count ?? 0
        HStack {
            VStack(alignment: .leading) {
                Text(template.name?.isEmpty == false ? (template.name ?? "") : L("templates.new", lang))
                    .font(.headline)
                Text(String(format: L("templates.itemCount", lang), count))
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
    NavigationStack { TemplateListView() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}

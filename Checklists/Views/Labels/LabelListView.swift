//
//  LabelListView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct LabelListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [
            NSSortDescriptor(keyPath: \LabelTemplate.isArchived, ascending: true),
            NSSortDescriptor(keyPath: \LabelTemplate.createdAt, ascending: false)
        ],
        animation: .default)
    private var templates: FetchedResults<LabelTemplate>

    @State private var selection: LabelTemplate.ID?
    @State private var editing: LabelTemplate?
    @State private var showingNew = false
    @State private var confirmingDelete = false
    @State private var showingPrint = false

    private var selectedTemplate: LabelTemplate? {
        templates.first { $0.id == selection }
    }

    var body: some View {
        Group {
            if templates.isEmpty {
                ContentUnavailableView(L("labels.empty", lang), systemImage: "tag")
            } else {
                List(selection: $selection) {
                    ForEach(templates) { template in
                        row(for: template)
                            .tag(template.id)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { if isAdmin { editing = template } }
                    }
                }
            }
        }
        .navigationTitle(L("labels.title", lang))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showingPrint = true } label: {
                    Label(L("labelsPrint.title", lang), systemImage: "printer")
                }
                .help(L("labelsPrint.title", lang))
                .disabled(selectedTemplate == nil)
            }
            if isAdmin {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showingNew = true } label: {
                        Label(L("labels.new", lang), systemImage: "plus")
                    }
                    .help(L("labels.new", lang))

                    Button { if let t = selectedTemplate { editing = t } } label: {
                        Label(L("common.edit", lang), systemImage: "pencil")
                    }
                    .help(L("common.edit", lang))
                    .disabled(selectedTemplate == nil)

                    Button { if let t = selectedTemplate { duplicate(t) } } label: {
                        Label(L("labels.duplicate", lang), systemImage: "plus.square.on.square")
                    }
                    .help(L("labels.duplicate", lang))
                    .disabled(selectedTemplate == nil)

                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Label(L("common.delete", lang), systemImage: "trash")
                    }
                    .help(L("common.delete", lang))
                    .disabled(selectedTemplate == nil)
                }
            }
        }
        .confirmationDialog(L("labels.delete.confirm", lang),
                            isPresented: $confirmingDelete,
                            titleVisibility: .visible) {
            Button(L("common.delete", lang), role: .destructive) {
                if let t = selectedTemplate {
                    selection = nil
                    viewContext.deleteAndSave(t)
                }
            }
            Button(L("common.cancel", lang), role: .cancel) { }
        }
        .sheet(isPresented: $showingNew) {
            NavigationStack { LabelEditorView(mode: .create) }
        }
        .sheet(item: $editing) { template in
            NavigationStack { LabelEditorView(mode: .edit(template)) }
        }
        .sheet(isPresented: $showingPrint) {
            TemplateLabelsPrintSheet(initialTemplate: selectedTemplate)
                .environmentObject(lang)
                .environment(\.managedObjectContext, viewContext)
        }
    }

    @ViewBuilder
    private func row(for template: LabelTemplate) -> some View {
        let count = (template.elements as? Set<LabelElement>)?.count ?? 0
        HStack {
            VStack(alignment: .leading) {
                Text(template.name?.isEmpty == false ? (template.name ?? "") : L("labels.new", lang))
                    .font(.headline)
                Text(String(format: L("labels.summary", lang),
                            template.widthMM, template.heightMM, count))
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
    }

    private func duplicate(_ template: LabelTemplate) {
        let copy = LabelTemplate(context: viewContext)
        copy.id = UUID()
        copy.createdAt = Date()
        copy.isArchived = false
        copy.name = String(format: L("labels.copySuffix", lang),
                           template.name?.isEmpty == false ? (template.name ?? "") : L("labels.new", lang))
        copy.widthMM = template.widthMM
        copy.heightMM = template.heightMM
        for e in (template.elements as? Set<LabelElement>) ?? [] {
            let ce = LabelElement(context: viewContext)
            ce.id = UUID()
            ce.order = e.order
            ce.x = e.x
            ce.y = e.y
            ce.width = e.width
            ce.height = e.height
            ce.fieldKey = e.fieldKey
            ce.customText = e.customText
            ce.fontName = e.fontName
            ce.fontSize = e.fontSize
            ce.inset = e.inset
            ce.bold = e.bold
            ce.italic = e.italic
            ce.underline = e.underline
            ce.alignment = e.alignment
            ce.textColorHex = e.textColorHex
            ce.borderWidth = e.borderWidth
            ce.borderColorHex = e.borderColorHex
            ce.backgroundColorHex = e.backgroundColorHex
            ce.template = copy
        }
        do {
            try viewContext.save()
            selection = copy.id
        } catch {
            viewContext.rollback()
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }
}

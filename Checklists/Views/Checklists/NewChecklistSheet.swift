//
//  NewChecklistSheet.swift
//  Checklists
//

import SwiftUI
import CoreData

struct NewChecklistSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Template.name, ascending: true)],
        predicate: NSPredicate(format: "isArchived == NO"))
    private var templates: FetchedResults<Template>

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \AppUser.displayName, ascending: true)])
    private var users: FetchedResults<AppUser>

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Vendor.companyName, ascending: true)],
        predicate: NSPredicate(format: "isActive == YES"))
    private var vendors: FetchedResults<Vendor>

    @AppStorage(ChecklistTemplateMemory.key) private var lastUsedTemplateID = ""

    @State private var selectedTemplate: Template?
    @State private var selectedUser: AppUser?
    @State private var selectedVendor: Vendor?
    @State private var title: String = ""
    @State private var notes: String = ""

    var body: some View {
        Form {
            Section(L("checklists.template", lang)) {
                Picker(L("checklists.template", lang),
                       selection: $selectedTemplate) {
                    Text(L("placeholder.selectTemplate", lang)).tag(Template?.none)
                    ForEach(templates) { template in
                        Text(template.name ?? "").tag(Template?.some(template))
                    }
                }
            }

            Section(L("checklists.responsible", lang)) {
                Picker(L("checklists.responsible", lang),
                       selection: $selectedUser) {
                    Text(L("placeholder.selectUser", lang)).tag(AppUser?.none)
                    ForEach(users) { user in
                        Text(user.displayName ?? "").tag(AppUser?.some(user))
                    }
                }
            }

            Section(L("checklists.vendor", lang)) {
                Picker(L("checklists.vendor", lang),
                       selection: $selectedVendor) {
                    Text(L("vendor.none", lang)).tag(Vendor?.none)
                    ForEach(vendors) { vendor in
                        Text(vendor.displayLabel).tag(Vendor?.some(vendor))
                    }
                }
            }

            Section {
                TextField(L("checklists.titleField", lang), text: $title)
                TextField(L("checklists.notes", lang), text: $notes, axis: .vertical)
                    .lineLimit(5, reservesSpace: true)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L("checklists.new", lang))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("common.cancel", lang)) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("common.create", lang)) { create() }
                    .disabled(!canCreate)
            }
        }
        .onChange(of: selectedTemplate) { _, template in
            if title.isEmpty, let name = template?.name {
                title = name
            }
        }
        .onAppear {
            preselectTemplate()
            preselectResponsible()
        }
    }

    private func preselectTemplate() {
        guard selectedTemplate == nil,
              let remembered = templates.first(where: { $0.id?.uuidString == lastUsedTemplateID })
        else { return }
        selectedTemplate = remembered
        if title.isEmpty, let name = remembered.name { title = name }
    }

    private func preselectResponsible() {
        guard selectedUser == nil else { return }
        selectedUser = session.currentUser(in: viewContext)
    }

    private var canCreate: Bool {
        guard selectedTemplate != nil, selectedUser != nil else { return false }
        return !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func create() {
        guard let template = selectedTemplate else { return }
        ChecklistFactory.makeChecklist(
            from: template,
            responsible: selectedUser,
            vendor: selectedVendor,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes,
            in: viewContext
        )
        do {
            try viewContext.save()
            lastUsedTemplateID = template.id?.uuidString ?? ""
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }
}

#Preview {
    NavigationStack { NewChecklistSheet() }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
        .environmentObject(Session())
}

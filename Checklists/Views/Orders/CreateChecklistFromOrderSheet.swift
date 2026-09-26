//
//  CreateChecklistFromOrderSheet.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Lets the user create a Checklist from an Order: pick a Template (one
/// that has a default item template set) + responsible user. Each ordered
/// product becomes a composite check item via `OrderChecklistFactory`.
struct CreateChecklistFromOrderSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    let order: Order
    var onCreated: (Checklist) -> Void = { _ in }

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Template.name, ascending: true)],
        predicate: NSPredicate(format: "isArchived == NO AND defaultItemTemplate != nil"))
    private var templates: FetchedResults<Template>

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \AppUser.displayName, ascending: true)])
    private var users: FetchedResults<AppUser>

    @AppStorage(ChecklistTemplateMemory.key) private var lastUsedTemplateID = ""

    @State private var selectedTemplate: Template?
    @State private var selectedUser: AppUser?
    @State private var title: String = ""
    @State private var didHydrateTitle = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if templates.isEmpty {
                    Section {
                        Text(L("orders.createChecklist.requiresDefault", lang))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section(L("checklists.template", lang)) {
                        Picker(L("checklists.template", lang),
                               selection: $selectedTemplate) {
                            Text(L("placeholder.selectTemplate", lang))
                                .tag(Template?.none)
                            ForEach(templates) { t in
                                Text(t.name ?? "").tag(Template?.some(t))
                            }
                        }
                    }
                    Section(L("checklists.responsible", lang)) {
                        Picker(L("checklists.responsible", lang),
                               selection: $selectedUser) {
                            Text(L("placeholder.selectUser", lang))
                                .tag(AppUser?.none)
                            ForEach(users) { u in
                                Text(u.displayName ?? "").tag(AppUser?.some(u))
                            }
                        }
                    }
                    Section {
                        TextField(L("checklists.titleField", lang), text: $title)
                    }
                }

                if let error {
                    Section {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("orders.createChecklist", lang))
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
        }
        .onAppear {
            hydrateTitle()
            preselectTemplate()
            preselectResponsible()
        }
        .frame(minWidth: 480, minHeight: 360)
    }

    private func preselectResponsible() {
        guard selectedUser == nil else { return }
        selectedUser = session.currentUser(in: viewContext)
    }

    private var canCreate: Bool {
        selectedTemplate != nil
            && selectedUser != nil
            && !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func hydrateTitle() {
        guard !didHydrateTitle else { return }
        didHydrateTitle = true
        let vendor = order.vendor?.displayLabel ?? ""
        let date = (order.createdAt ?? Date()).formatted(date: .abbreviated, time: .omitted)
        title = vendor.isEmpty ? date : "\(vendor) · \(date)"
    }

    private func preselectTemplate() {
        guard selectedTemplate == nil else { return }
        selectedTemplate = templates.first { $0.id?.uuidString == lastUsedTemplateID }
    }

    private func create() {
        guard let template = selectedTemplate else { return }
        do {
            let checklist = try OrderChecklistFactory.makeChecklist(
                from: order,
                template: template,
                responsible: selectedUser,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                notes: "",
                in: viewContext
            )
            lastUsedTemplateID = template.id?.uuidString ?? ""
            onCreated(checklist)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

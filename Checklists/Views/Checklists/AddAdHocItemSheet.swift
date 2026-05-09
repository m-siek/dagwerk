//
//  AddAdHocItemSheet.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Two-decision sheet: pick a product (filtered to the checklist's vendor
/// when there is one) and an item template, then create the ad-hoc
/// `ChecklistItem`.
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
    var onItemCreated: (ChecklistItem) -> Void

    @State private var selectedProduct: Product?
    @State private var selectedTemplate: ItemTemplate?
    @State private var creatingTemplate = false

    var body: some View {
        NavigationStack {
            Form {
                productSection
                if checklist.defaultItemTemplate == nil {
                    templateSection
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("checklists.addItem", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("checklists.addItem.create", lang)) { create() }
                        .disabled(!canCreate)
                }
            }
            .sheet(isPresented: $creatingTemplate) {
                NavigationStack {
                    ItemTemplateEditorView(mode: .create)
                }
                .environmentObject(lang)
            }
        }
        .frame(minWidth: 480, minHeight: 420)
    }

    // MARK: - Sections

    @ViewBuilder
    private var productSection: some View {
        Section {
            NavigationLink {
                ProductPicker(vendor: checklist.vendor,
                              selection: $selectedProduct)
                    .environmentObject(lang)
            } label: {
                if let p = selectedProduct {
                    ProductSummaryRow(product: p)
                } else {
                    Text(L("checklists.addItem.product.placeholder", lang))
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(L("checklists.addItem.product", lang))
        } footer: {
            if checklist.vendor == nil {
                Text(L("checklists.addItem.product.empty.noVendor", lang))
                    .font(.caption)
            }
        }
    }

    @ViewBuilder
    private var templateSection: some View {
        Section {
            if templates.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("checklists.addItem.empty", lang))
                        .font(.subheadline)
                    Text(L("checklists.addItem.empty.hint", lang))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        creatingTemplate = true
                    } label: {
                        Label(L("itemTemplates.new", lang),
                              systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .help(L("itemTemplates.new", lang))
                }
                .padding(.vertical, 4)
            } else {
                Picker(L("checklists.addItem.template", lang),
                       selection: $selectedTemplate) {
                    Text(L("checklists.addItem.template.placeholder", lang))
                        .tag(ItemTemplate?.none)
                    ForEach(templates) { template in
                        Text(template.name ?? "")
                            .tag(ItemTemplate?.some(template))
                    }
                }
                Button {
                    creatingTemplate = true
                } label: {
                    Label(L("itemTemplates.new", lang),
                          systemImage: "plus")
                        .font(.caption)
                }
                .help(L("itemTemplates.new", lang))
            }
        } header: {
            Text(L("checklists.addItem.template", lang))
        }
    }

    private var resolvedTemplate: ItemTemplate? {
        checklist.defaultItemTemplate ?? selectedTemplate
    }

    private var canCreate: Bool {
        resolvedTemplate != nil && selectedProduct != nil
    }

    private func create() {
        guard let template = resolvedTemplate else { return }
        let item = AdHocItemFactory.append(template,
                                           product: selectedProduct,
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

// MARK: - Reusable rich row

struct ProductSummaryRow: View {
    @EnvironmentObject private var lang: LanguageManager
    let product: Product

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(product.designation?.isEmpty == false
                 ? (product.designation ?? "")
                 : (product.articleNumber ?? ""))
                .font(.headline)
            HStack(spacing: 12) {
                if let ean = product.ean, !ean.isEmpty {
                    Label(ean, systemImage: "barcode")
                        .labelStyle(.titleAndIcon)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let mfg = product.manufacturerArticleNumber, !mfg.isEmpty {
                    Label(mfg, systemImage: "number")
                        .labelStyle(.titleAndIcon)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

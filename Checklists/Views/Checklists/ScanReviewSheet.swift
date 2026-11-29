//
//  ScanReviewSheet.swift
//  Checklists
//

import SwiftUI
import CoreData

/// A captured, OCR'd package label awaiting the user's review before it's
/// written. Identifiable so it can drive a `.sheet(item:)`.
struct PendingScan: Identifiable {
    let id = UUID()
    let imageData: Data
    let fullText: String
    let fields: LabelFields
    let matchedItemID: NSManagedObjectID?
}

/// Review-then-apply screen for a scanned package. Shows the photo, the matched
/// checklist item (editable), and the extracted lot / best-before / origin
/// (editable), then writes a `PackageScan` and fills the matched item's empty
/// fields via `PackageScanApplier`.
struct ScanReviewSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let checklist: Checklist
    let scan: PendingScan

    @AppStorage("scan.keepImage") private var keepImage = true

    @State private var selectedItemID: NSManagedObjectID?
    @State private var lot: String
    @State private var hasBestBefore: Bool
    @State private var bestBefore: Date
    @State private var country: String
    @State private var classification: String
    @State private var showFullText = false
    @State private var proposals: [ProductFieldProposal] = []

    init(checklist: Checklist, scan: PendingScan) {
        self.checklist = checklist
        self.scan = scan
        _selectedItemID = State(initialValue: scan.matchedItemID)
        _lot = State(initialValue: scan.fields.lotCode ?? "")
        _hasBestBefore = State(initialValue: scan.fields.bestBefore != nil)
        _bestBefore = State(initialValue: scan.fields.bestBefore ?? Date())
        _country = State(initialValue: scan.fields.originCountry ?? "")
        _classification = State(initialValue: scan.fields.originClassification ?? "")
    }

    private var items: [ChecklistItem] {
        ((checklist.items as? Set<ChecklistItem>) ?? [])
            .sorted { ($0.product?.designation ?? $0.itemDescription ?? "")
                .localizedStandardCompare($1.product?.designation ?? $1.itemDescription ?? "")
                == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ZoomableScanImage(data: scan.imageData)
                }

                Section(L("scan.matchedItem", lang)) {
                    Picker(L("scan.matchedItem", lang), selection: $selectedItemID) {
                        Text(L("scan.noMatch", lang)).tag(NSManagedObjectID?.none)
                        ForEach(items, id: \.objectID) { item in
                            Text(itemLabel(item)).tag(Optional(item.objectID))
                        }
                    }
                }

                Section(L("scan.extracted", lang)) {
                    LabeledContent(L("orders.labels.column.lot", lang)) {
                        TextField(L("orders.labels.column.lot", lang), text: $lot)
                            .multilineTextAlignment(.trailing)
                    }
                    Toggle(L("orders.labels.column.mhd", lang), isOn: $hasBestBefore)
                    if hasBestBefore {
                        TypableDateField(title: L("orders.labels.column.mhd", lang),
                                         date: $bestBefore)
                    }
                    LabeledContent(L("scan.country", lang)) {
                        TextField(L("scan.country", lang), text: $country)
                            .multilineTextAlignment(.trailing)
                    }
                    Picker(L("scan.classification", lang), selection: $classification) {
                        Text("—").tag("")
                        Text(OriginClassifier.euAgri).tag(OriginClassifier.euAgri)
                        Text(OriginClassifier.nonEuAgri).tag(OriginClassifier.nonEuAgri)
                        Text(OriginClassifier.mixedAgri).tag(OriginClassifier.mixedAgri)
                    }
                }

                if !proposals.isEmpty {
                    Section {
                        ForEach($proposals) { $proposal in
                            ProductFieldProposalRow(proposal: $proposal)
                        }
                    } header: {
                        Text(L("scanDetails.sectionTitle", lang))
                    } footer: {
                        Text(L("scanDetails.sectionHint", lang))
                            .font(.caption)
                    }
                }

                Section {
                    Toggle(L("scan.keepImage", lang), isOn: $keepImage)
                }

                Section {
                    DisclosureGroup(L("scan.fullText", lang), isExpanded: $showFullText) {
                        Text(scan.fullText.isEmpty ? L("scan.noText", lang) : scan.fullText)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)
            .onAppear { refreshProposals() }
            .onChange(of: selectedItemID) { _, _ in refreshProposals() }
            .navigationTitle(L("scan.review.title", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("scan.apply", lang)) { apply() }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 520)
    }

    private func itemLabel(_ item: ChecklistItem) -> String {
        if let designation = item.product?.designation,
           !designation.trimmingCharacters(in: .whitespaces).isEmpty {
            return designation
        }
        if let article = item.product?.articleNumber,
           !article.trimmingCharacters(in: .whitespaces).isEmpty {
            return article
        }
        return item.itemDescription ?? ""
    }

    /// The product behind the currently matched checklist item, if any.
    private var selectedProduct: Product? {
        selectedItemID
            .flatMap { try? viewContext.existingObject(with: $0) as? ChecklistItem }?
            .product
    }

    /// The label is often a fuller description of the product than anything the
    /// vendor sent, so goods-in is a natural moment to improve the catalog.
    private func refreshProposals() {
        proposals = ProductDetailProposals.make(from: scan.fields, for: selectedProduct)
    }

    private func apply() {
        let item = selectedItemID.flatMap {
            try? viewContext.existingObject(with: $0) as? ChecklistItem
        }
        if let product = item?.product {
            ProductDetailProposals.apply(proposals, to: product)
        }
        let fields = LabelFields(
            lotCode: lot.isEmpty ? nil : lot,
            bestBefore: hasBestBefore ? bestBefore : nil,
            originCountry: country.isEmpty ? nil : country,
            originClassification: classification.isEmpty ? nil : classification)

        PackageScanApplier.apply(
            fields: fields,
            fullText: scan.fullText,
            imageData: keepImage ? scan.imageData : nil,
            articleNumber: item?.product?.articleNumber,
            productName: item?.product?.designation,
            to: item,
            in: checklist,
            context: viewContext)
        try? viewContext.save()
        dismiss()
    }
}

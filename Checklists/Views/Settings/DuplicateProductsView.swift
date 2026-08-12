//
//  DuplicateProductsView.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Admin maintenance: finds products that duplicate each other by vendor +
/// article number and shows, per copy, its article context (article number /
/// manufacturer article number) and how it is referenced (order lines /
/// checklist items).
///
/// Nothing is selected by default. The admin ticks the individual copies to
/// remove and confirms; deletion is per-product, not an automatic policy.
/// Reference counts are shown so referenced copies aren't removed by mistake
/// (deleting one only nullifies the link — order/checklist snapshots survive).
struct DuplicateProductsView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    @State private var groups: [DuplicateGroup] = []
    @State private var selection: Set<NSManagedObjectID> = []
    @State private var showingDeleteConfirm = false
    @State private var errorText: String?

    struct Copy: Identifiable {
        let id: NSManagedObjectID
        let designation: String
        let vendorLabel: String
        let articleNumber: String
        let manufacturerArticleNumber: String
        let orderRefs: Int
        let checklistRefs: Int
        let isArchived: Bool
        var refs: Int { orderRefs + checklistRefs }
    }

    struct DuplicateGroup: Identifiable {
        let id: String
        let vendorLabel: String
        let articleNumber: String
        var copies: [Copy]
    }

    private var selectedReferencedCount: Int {
        groups.flatMap { $0.copies }
            .filter { selection.contains($0.id) && $0.refs > 0 }
            .count
    }

    var body: some View {
        NavigationStack {
            Group {
                if groups.isEmpty {
                    ContentUnavailableView(L("maintenance.duplicates.none", lang),
                                           systemImage: "checkmark.seal")
                } else {
                    List {
                        Section {
                            Text(String(format: L("maintenance.duplicates.summary", lang),
                                        groups.count, selection.count))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.copies) { copy in
                                    row(copy)
                                }
                            } header: {
                                Text("\(group.articleNumber) · \(group.vendorLabel)")
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("maintenance.duplicates", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.done", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .destructive) {
                        showingDeleteConfirm = true
                    } label: {
                        Text(selection.isEmpty
                             ? L("common.delete", lang)
                             : String(format: L("maintenance.duplicates.delete", lang), selection.count))
                    }
                    .disabled(selection.isEmpty)
                }
            }
            .confirmationDialog(L("maintenance.duplicates.delete.confirm", lang),
                                isPresented: $showingDeleteConfirm,
                                titleVisibility: .visible) {
                Button(String(format: L("maintenance.duplicates.delete", lang), selection.count),
                       role: .destructive) { performDeletion() }
                Button(L("common.cancel", lang), role: .cancel) { }
            } message: {
                if selectedReferencedCount > 0 {
                    Text(String(format: L("maintenance.duplicates.delete.refsWarning", lang),
                                selectedReferencedCount))
                } else {
                    Text(L("maintenance.duplicates.delete.hint", lang))
                }
            }
            .alert(L("import.error", lang),
                   isPresented: Binding(get: { errorText != nil },
                                        set: { if !$0 { errorText = nil } })) {
                Button(L("common.done", lang), role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
            .task { recompute() }
        }
        .frame(minWidth: 480, minHeight: 480)
    }

    @ViewBuilder
    private func row(_ copy: Copy) -> some View {
        let isSelected = selection.contains(copy.id)
        Button {
            if isSelected { selection.remove(copy.id) } else { selection.insert(copy.id) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isSelected ? .red : .secondary)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(copy.designation.isEmpty ? "—" : copy.designation)
                        .font(.body)
                        .foregroundStyle(.primary)
                    HStack(spacing: 10) {
                        Text("\(L("product.articleNumber", lang)): \(copy.articleNumber.isEmpty ? "—" : copy.articleNumber)")
                        if copy.manufacturerArticleNumber.isEmpty {
                            Label(L("maintenance.duplicates.noVendorArticle", lang),
                                  systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        } else {
                            Text("\(L("product.manufacturerArticleNumber", lang)): \(copy.manufacturerArticleNumber)")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Text(String(format: L("maintenance.duplicates.refs", lang),
                                    copy.orderRefs, copy.checklistRefs))
                            .foregroundStyle(copy.refs > 0 ? .orange : .secondary)
                        if copy.isArchived {
                            Text(L("maintenance.duplicates.archived", lang))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }

    // MARK: - Compute

    private func recompute() {
        let request = Product.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Product.createdAt, ascending: true)]
        guard let products = try? viewContext.fetch(request) else { groups = []; return }

        var buckets: [String: [Product]] = [:]
        for product in products {
            let article = (product.articleNumber ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !article.isEmpty, let vendor = product.vendor else { continue }
            let key = "\(vendor.objectID.uriRepresentation().absoluteString)::\(article.lowercased())"
            buckets[key, default: []].append(product)
        }

        var result: [DuplicateGroup] = []
        for (key, copies) in buckets where copies.count > 1 {
            let infos = copies.map { product in
                Copy(id: product.objectID,
                     designation: product.designation ?? "",
                     vendorLabel: product.vendor?.displayLabel ?? "—",
                     articleNumber: (product.articleNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                     manufacturerArticleNumber: (product.manufacturerArticleNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                     orderRefs: (product.orderLines as? Set<OrderLine>)?.count ?? 0,
                     checklistRefs: (product.checklistItems as? Set<ChecklistItem>)?.count ?? 0,
                     isArchived: product.isArchived)
            }
            result.append(DuplicateGroup(
                id: key,
                vendorLabel: copies.first?.vendor?.displayLabel ?? "—",
                articleNumber: (copies.first?.articleNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                copies: infos))
        }
        groups = result.sorted {
            ($0.vendorLabel, $0.articleNumber) < ($1.vendorLabel, $1.articleNumber)
        }
        // Drop any selection that no longer exists.
        let present = Set(groups.flatMap { $0.copies.map(\.id) })
        selection = selection.intersection(present)
    }

    // MARK: - Delete

    private func performDeletion() {
        for id in selection {
            if let product = try? viewContext.existingObject(with: id) as? Product {
                viewContext.delete(product)
            }
        }
        do {
            try viewContext.save()
            selection.removeAll()
            recompute()
        } catch {
            viewContext.rollback()
            errorText = error.localizedDescription
        }
    }
}

//
//  ChecklistDetailView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct ChecklistDetailView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @ObservedObject var checklist: Checklist

    @State private var editingItem: ChecklistItem?
    @State private var previewCertificate: VendorCertificate?
    @State private var showingAddAdHoc = false
    @State private var draftTitle: String = ""
    @State private var draftNotes: String = ""
    @State private var didHydrateHeader = false
    @State private var search: String = ""
    @State private var hideCompleted: Bool = false

    var body: some View {
        let allItems = sortedItems
        let visibleItems = filteredItems(from: allItems)
        let total = allItems.count
        let resolved = allItems.filter { $0.resolvedAt != nil }.count
        let allResolved = total > 0 && resolved == total

        Form {
            Section {
                if checklist.isDone {
                    LabeledContent(L("checklists.titleField", lang)) {
                        Text(checklist.title ?? "")
                            .foregroundStyle(.secondary)
                    }
                    if let notes = checklist.notes, !notes.isEmpty {
                        LabeledContent(L("checklists.notes", lang)) {
                            Text(notes)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    TextField(L("checklists.titleField", lang),
                              text: $draftTitle)
                        .onChange(of: draftTitle) { _, newValue in
                            applyTitle(newValue)
                        }
                    TextField(L("checklists.notes", lang),
                              text: $draftNotes,
                              axis: .vertical)
                        .lineLimit(2...5)
                        .onChange(of: draftNotes) { _, newValue in
                            applyNotes(newValue)
                        }
                }
                LabeledContent(L("checklists.template", lang)) {
                    Text(checklist.templateName ?? "")
                        .foregroundStyle(.secondary)
                }
                LabeledContent(L("checklists.responsible", lang)) {
                    Text(checklist.responsible?.displayName ?? L("user.unassigned", lang))
                        .foregroundStyle(.secondary)
                }
                if let vendor = checklist.vendor {
                    LabeledContent(L("checklists.vendor", lang)) {
                        Text(vendor.displayLabel)
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent(L("checklists.title", lang)) {
                    Text(String(format: L("checklists.progress", lang), resolved, total))
                        .foregroundStyle(.secondary)
                }
            }

            if let vendor = checklist.vendor {
                vendorCertificatesSection(for: vendor)
            }

            if !checklist.isDone, allResolved {
                Section {
                    Button {
                        markDone()
                    } label: {
                        HStack {
                            Image(systemName: "checkmark.seal.fill")
                            VStack(alignment: .leading) {
                                Text(L("checklists.allResolved", lang))
                                    .font(.subheadline.bold())
                                Text(L("checklists.markDone", lang))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            }

            Section {
                ForEach(visibleItems) { item in
                    Button {
                        if !checklist.isDone {
                            editingItem = item
                        }
                    } label: {
                        ItemSummaryRow(item: item)
                    }
                    .buttonStyle(.plain)
                    .disabled(checklist.isDone)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !checklist.isDone, isAdmin {
                            Button(role: .destructive) {
                                delete(item)
                            } label: {
                                Label(L("common.delete", lang),
                                      systemImage: "trash")
                            }
                        }
                    }
                }

                if !checklist.isDone {
                    Button {
                        showingAddAdHoc = true
                    } label: {
                        Label(L("checklists.addItem", lang), systemImage: "plus")
                    }
                    .help(L("checklists.addItem", lang))
                }
            }
        }
        .formStyle(.grouped)
        .searchable(text: $search,
                    prompt: Text(L("checklists.searchItems", lang)))
        .navigationTitle(checklist.title ?? "")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                let key = hideCompleted
                    ? "checklists.items.showCompleted"
                    : "checklists.items.hideCompleted"
                Button {
                    hideCompleted.toggle()
                } label: {
                    Label(L(key, lang),
                          systemImage: hideCompleted ? "eye" : "eye.slash")
                }
                .help(L(key, lang))
            }
            if checklist.isDone {
                ToolbarItem(placement: .primaryAction) {
                    Button(L("checklists.reopen", lang)) { reopen() }
                        .help(L("checklists.reopen", lang))
                }
            }
        }
        .sheet(item: $editingItem) { item in
            NavigationStack {
                ChecklistItemEditorView(item: item)
            }
        }
        .sheet(item: $previewCertificate) { cert in
            PDFPreviewView(certificate: cert)
                .environmentObject(lang)
        }
        .sheet(isPresented: $showingAddAdHoc) {
            AddAdHocItemSheet(checklist: checklist) { newItem in
                editingItem = newItem
            }
        }
        .onAppear { hydrateHeader() }
    }

    private func hydrateHeader() {
        guard !didHydrateHeader else { return }
        didHydrateHeader = true
        draftTitle = checklist.title ?? ""
        draftNotes = checklist.notes ?? ""
    }

    private func applyTitle(_ newValue: String) {
        guard !checklist.isDone else { return }
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if (checklist.title ?? "") == trimmed { return }
        checklist.title = trimmed
        checklist.updatedAt = Date()
        try? viewContext.save()
    }

    private func applyNotes(_ newValue: String) {
        guard !checklist.isDone else { return }
        if (checklist.notes ?? "") == newValue { return }
        checklist.notes = newValue
        checklist.updatedAt = Date()
        try? viewContext.save()
    }

    @ViewBuilder
    private func vendorCertificatesSection(for vendor: Vendor) -> some View {
        let certs = ((vendor.certificates as? Set<VendorCertificate>) ?? [])
            .sorted { ($0.addedAt ?? .distantPast) > ($1.addedAt ?? .distantPast) }

        Section(L("vendors.certificates", lang)) {
            if certs.isEmpty {
                Text(L("vendors.certificate.empty", lang))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(certs) { cert in
                    Button {
                        previewCertificate = cert
                    } label: {
                        LiveCertificateRow(cert: cert)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    private var sortedItems: [ChecklistItem] {
        let set = (checklist.items as? Set<ChecklistItem>) ?? []
        return set.sorted { lhs, rhs in
            sortKey(for: lhs).localizedStandardCompare(sortKey(for: rhs)) == .orderedAscending
        }
    }

    private func sortKey(for item: ChecklistItem) -> String {
        if let designation = item.product?.designation,
           !designation.trimmingCharacters(in: .whitespaces).isEmpty {
            return designation
        }
        if let articleNumber = item.product?.articleNumber,
           !articleNumber.trimmingCharacters(in: .whitespaces).isEmpty {
            return articleNumber
        }
        return item.itemDescription ?? ""
    }

    private func filteredItems(from items: [ChecklistItem]) -> [ChecklistItem] {
        var result = items
        if hideCompleted {
            result = result.filter { $0.resolvedAt == nil }
        }
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return result }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return result.filter { item in
            let fields: [String] = [
                item.product?.designation ?? "",
                item.product?.articleNumber ?? "",
                item.product?.ean ?? "",
                item.product?.manufacturerArticleNumber ?? "",
                item.itemDescription ?? "",
                item.comment ?? ""
            ]
            return fields.contains { $0.range(of: trimmed, options: opts) != nil }
        }
    }

    private func markDone() {
        let now = Date()
        checklist.isDone = true
        checklist.completedAt = now
        checklist.updatedAt = now
        try? viewContext.save()
    }

    private func reopen() {
        checklist.isDone = false
        checklist.completedAt = nil
        checklist.updatedAt = Date()
        try? viewContext.save()
    }

    private func delete(_ item: ChecklistItem) {
        guard !checklist.isDone else { return }
        viewContext.delete(item)
        checklist.updatedAt = Date()
        try? viewContext.save()
    }
}

struct ItemSummaryRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var item: ChecklistItem

    var body: some View {
        let kind = CheckKind(raw: item.kind)
        let comment = (item.comment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        HStack(alignment: .top) {
            Image(systemName: item.resolvedAt != nil
                  ? "checkmark.circle.fill"
                  : "circle")
                .foregroundStyle(item.resolvedAt != nil ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(titleText)
                        .font(.body.bold())
                    if item.isAdHoc {
                        Text(L("checklists.adHoc.badge", lang))
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.tint.opacity(0.15), in: Capsule())
                    }
                }
                if let product = item.product {
                    productMetaLine(product)
                }
                Text(answerSummary(kind: kind))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !comment.isEmpty {
                    Label(comment, systemImage: "text.bubble")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .padding(.top, 2)
                }
            }
            Spacer()
            Image(systemName: kind.systemImage)
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private var titleText: String {
        if let designation = item.product?.designation,
           !designation.trimmingCharacters(in: .whitespaces).isEmpty {
            return designation
        }
        if let articleNumber = item.product?.articleNumber,
           !articleNumber.trimmingCharacters(in: .whitespaces).isEmpty {
            return articleNumber
        }
        return item.itemDescription ?? ""
    }

    @ViewBuilder
    private func productMetaLine(_ product: Product) -> some View {
        let ean = product.ean ?? ""
        let mfg = product.manufacturerArticleNumber ?? ""
        if !ean.isEmpty || !mfg.isEmpty {
            HStack(spacing: 10) {
                if !ean.isEmpty {
                    Text(ean)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                if !mfg.isEmpty {
                    Text(mfg)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.top, 1)
        }
    }

    private func answerSummary(kind: CheckKind) -> String {
        switch kind {
        case .composite:
            let total = (item.fields as? Set<ChecklistItemField>)?.count ?? 0
            let filled = CompositeItemEditor.filledFieldCount(item)
            return String(format: L("checklists.composite.progress", lang), filled, total)
        case .toggle, .text, .date:
            guard item.resolvedAt != nil else {
                return L("item.answer.unanswered", lang)
            }
            switch kind {
            case .toggle:
                return L(item.boolValue ? "item.answer.pass" : "item.answer.fail", lang)
            case .text:
                return item.textValue ?? ""
            case .date:
                if let date = item.dateValue {
                    return date.formatted(date: .abbreviated, time: .omitted)
                }
                return ""
            default:
                return ""
            }
        case .unknown:
            return L("kind.unknown", lang)
        }
    }
}

#Preview {
    let context = PersistenceController.preview.container.viewContext
    let checklist = (try? context.fetch(Checklist.fetchRequest()))?.first as? Checklist
    return NavigationStack {
        if let checklist {
            ChecklistDetailView(checklist: checklist)
        } else {
            Text("No preview data")
        }
    }
    .environment(\.managedObjectContext, context)
    .environmentObject(LanguageManager())
}

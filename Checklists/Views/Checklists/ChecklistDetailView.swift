//
//  ChecklistDetailView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct ChecklistDetailView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager

    @ObservedObject var checklist: Checklist

    @State private var editingItem: ChecklistItem?
    @State private var previewCertificate: VendorCertificate?
    @State private var showingAddAdHoc = false

    var body: some View {
        let items = sortedItems
        let total = items.count
        let resolved = items.filter { $0.resolvedAt != nil }.count
        let allResolved = total > 0 && resolved == total

        Form {
            Section {
                if let notes = checklist.notes, !notes.isEmpty {
                    Text(notes)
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
                        Text(vendor.companyName ?? "")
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
                ForEach(items) { item in
                    Button {
                        if !checklist.isDone {
                            editingItem = item
                        }
                    } label: {
                        ItemSummaryRow(item: item)
                    }
                    .buttonStyle(.plain)
                    .disabled(checklist.isDone)
                }

                if !checklist.isDone {
                    Button {
                        showingAddAdHoc = true
                    } label: {
                        Label(L("checklists.addItem", lang), systemImage: "plus")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(checklist.title ?? "")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if checklist.isDone {
                ToolbarItem(placement: .primaryAction) {
                    Button(L("checklists.reopen", lang)) { reopen() }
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
                        HStack(spacing: 12) {
                            Image(systemName: "doc.fill")
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cert.name ?? "")
                                    .font(.body)
                                Text(ByteCountFormatter.string(
                                    fromByteCount: cert.byteSize,
                                    countStyle: .file))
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

    private var sortedItems: [ChecklistItem] {
        let set = (checklist.items as? Set<ChecklistItem>) ?? []
        return set.sorted { $0.order < $1.order }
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
                    Text(item.itemDescription ?? "")
                        .font(.body)
                    if item.isAdHoc {
                        Text(L("checklists.adHoc.badge", lang))
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.tint.opacity(0.15), in: Capsule())
                    }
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

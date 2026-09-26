//
//  OrderDetailView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct OrderDetailView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @ObservedObject var order: Order

    @State private var showingCreateChecklist = false
    @State private var createdChecklist: CreatedChecklist?
    @State private var showingDeleteConfirm = false
    @State private var showingEdit = false
    @State private var showingMarkSentConfirm = false
    @State private var showingPDFPreview = false
    @State private var showingPrintLabels = false

    var body: some View {
        Form {
            Section {
                LabeledContent(L("checklists.vendor", lang)) {
                    Text(order.vendor?.displayLabel ?? "—")
                        .foregroundStyle(.secondary)
                }
                if let orderNumber = order.orderNumber, !orderNumber.isEmpty {
                    LabeledContent(L("orders.orderNumber", lang)) {
                        Text(orderNumber).foregroundStyle(.secondary)
                    }
                }
                if let orderDate = order.orderDate {
                    LabeledContent(L("orders.orderDate", lang)) {
                        Text(orderDate.formatted(date: .abbreviated, time: .omitted))
                            .foregroundStyle(.secondary)
                    }
                }
                if let createdAt = order.createdAt {
                    LabeledContent(L("orders.createdAt", lang)) {
                        Text(createdAt.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                }
                if let fileName = order.importFileName, !fileName.isEmpty {
                    LabeledContent(L("orders.importedFile", lang)) {
                        Text(fileName)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                if order.isSent, let sentAt = order.sentAt {
                    LabeledContent(L("orders.sent", lang)) {
                        Label(
                            sentAt.formatted(date: .abbreviated, time: .shortened),
                            systemImage: "paperplane.fill")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.tint)
                    }
                }
            }

            Section(L("orders.lines", lang)) {
                let lines = sortedLines
                if lines.isEmpty {
                    Text("—").foregroundStyle(.secondary)
                } else {
                    ForEach(lines) { line in
                        OrderLineRow(line: line)
                    }
                }
            }

            let linkedChecklists = sortedChecklists
            if !linkedChecklists.isEmpty {
                Section(L("orders.linkedChecklists", lang)) {
                    ForEach(linkedChecklists) { checklist in
                        NavigationLink(value: checklist) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(checklist.title?.isEmpty == false
                                     ? (checklist.title ?? "")
                                     : (checklist.templateName ?? ""))
                                    .font(.body)
                                if let updated = checklist.updatedAt {
                                    Text(updated.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(order.vendor?.displayLabel ?? L("orders.detail.title", lang))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !order.isSent {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingEdit = true
                    } label: {
                        Label(L("orders.edit", lang),
                              systemImage: "pencil")
                    }
                    .help(L("orders.edit", lang))
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        showingMarkSentConfirm = true
                    } label: {
                        Label(L("orders.markSent", lang),
                              systemImage: "paperplane")
                    }
                    .help(L("orders.markSent", lang))
                }
                if hasRefreshableLines {
                    ToolbarItem(placement: .secondaryAction) {
                        Button {
                            refreshLineSnapshots()
                        } label: {
                            Label(L("orders.refresh", lang),
                                  systemImage: "arrow.triangle.2.circlepath")
                        }
                        .help(L("orders.refresh", lang))
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingCreateChecklist = true
                } label: {
                    Label(L("orders.createChecklist", lang),
                          systemImage: "checklist.unchecked")
                }
                .help(L("orders.createChecklist", lang))
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    showingPDFPreview = true
                } label: {
                    Label(L("orders.pdf.create", lang),
                          systemImage: "printer")
                }
                .help(L("orders.pdf.create", lang))
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    showingPrintLabels = true
                } label: {
                    Label(L("orders.labels.print", lang),
                          systemImage: "tag.fill")
                }
                .help(L("orders.labels.print", lang))
            }
            if isAdmin {
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) {
                        showingDeleteConfirm = true
                    } label: {
                        Label(L("orders.delete", lang), systemImage: "trash")
                    }
                    .help(L("orders.delete", lang))
                }
            }
        }
        .sheet(isPresented: $showingCreateChecklist) {
            CreateChecklistFromOrderSheet(order: order) { checklist in
                createdChecklist = CreatedChecklist(checklist: checklist)
            }
            .environmentObject(lang)
            .environmentObject(session)
        }
        .navigationDestination(item: $createdChecklist) { created in
            ChecklistDetailView(checklist: created.checklist)
        }
        .sheet(isPresented: $showingEdit) {
            CreateOrderSheet(mode: .edit(order: order)) { _ in }
                .environmentObject(lang)
        }
        .sheet(isPresented: $showingPDFPreview) {
            OrderPDFPreviewSheet(order: order, signer: signerName)
                .environmentObject(lang)
        }
        .sheet(isPresented: $showingPrintLabels) {
            PrintLabelsSheet(order: order)
                .environmentObject(lang)
        }
        .confirmationDialog(L("orders.markSent.confirm", lang),
                            isPresented: $showingMarkSentConfirm,
                            titleVisibility: .visible) {
            Button(L("orders.markSent", lang)) {
                markSent()
            }
            Button(L("common.cancel", lang), role: .cancel) {
                showingMarkSentConfirm = false
            }
        }
        .confirmationDialog(L("orders.delete.confirm", lang),
                            isPresented: $showingDeleteConfirm,
                            titleVisibility: .visible) {
            Button(L("orders.delete", lang), role: .destructive) {
                deleteOrder()
            }
            Button(L("common.cancel", lang), role: .cancel) {
                showingDeleteConfirm = false
            }
        }
        .navigationDestination(for: Checklist.self) { checklist in
            ChecklistDetailView(checklist: checklist)
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    private var signerName: String {
        let user = session.currentUser(in: viewContext)
        let display = user?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !display.isEmpty { return display }
        return user?.fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var hasRefreshableLines: Bool {
        guard let lines = order.lines as? Set<OrderLine> else { return false }
        return lines.contains { $0.product != nil }
    }

    /// Re-syncs each order line's snapshotted designation/articleNumber/ean
    /// from the current Product the line still points at. Lines with a nil
    /// `product` (orphans whose product was deleted) keep their existing
    /// snapshot. Order documents stay frozen by default; this is the
    /// explicit opt-in for catalog corrections.
    ///
    /// `bestBefore` and `lotCode` are intentionally NOT refreshed: those
    /// are per-batch overrides the user typically sets at label-print time,
    /// and pulling Product defaults back over them would erase that work.
    private func refreshLineSnapshots() {
        guard !order.isSent else { return }
        let lines = (order.lines as? Set<OrderLine>) ?? []
        var changed = false
        for line in lines {
            guard let product = line.product else { continue }
            let designation = product.designation ?? ""
            let articleNumber = product.articleNumber ?? ""
            let ean = product.ean ?? ""
            let plu = product.plu ?? ""
            let ingredients = product.ingredients ?? ""
            let allergens = product.allergens ?? ""
            let originCountry = product.originCountry ?? ""
            if line.productDesignation != designation
                || line.articleNumber != articleNumber
                || line.ean != ean
                || line.plu != plu
                || line.ingredients != ingredients
                || line.allergens != allergens
                || line.originCountry != originCountry {
                line.productDesignation = designation
                line.articleNumber = articleNumber
                line.ean = ean
                line.plu = plu
                line.ingredients = ingredients
                line.allergens = allergens
                line.originCountry = originCountry
                changed = true
            }
        }
        if changed {
            try? viewContext.save()
        }
    }

    private func markSent() {
        order.isSent = true
        order.sentAt = Date()
        try? viewContext.save()
    }

    private func deleteOrder() {
        viewContext.delete(order)
        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }

    private var sortedLines: [OrderLine] {
        let set = (order.lines as? Set<OrderLine>) ?? []
        return set.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var sortedChecklists: [Checklist] {
        let set = (order.checklists as? Set<Checklist>) ?? []
        return set.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }
}

/// Distinct wrapper so the "jump to the checklist we just created" push uses
/// its own `navigationDestination(item:)` and doesn't collide with the
/// value-based `navigationDestination(for: Checklist.self)` that drives the
/// linked-checklists list on this same screen.
private struct CreatedChecklist: Hashable {
    let checklist: Checklist
}

private struct OrderLineRow: View {
    @ObservedObject var line: OrderLine

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.productDesignation ?? "")
                    .font(.body)
                HStack(spacing: 8) {
                    if let nr = line.articleNumber, !nr.isEmpty {
                        Text(nr).monospacedDigit()
                    }
                    if let ean = line.ean, !ean.isEmpty {
                        Text(ean).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text(line.amount.formatted(.number.precision(.fractionLength(0...3))))
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

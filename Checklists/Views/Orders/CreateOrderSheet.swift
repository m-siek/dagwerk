//
//  CreateOrderSheet.swift
//  Checklists
//

import SwiftUI
import CoreData

/// Bimodal sheet: lists the vendor's products with a per-row toggle +
/// amount field. In `.create` mode tapping the action persists a new
/// `Order`; in `.edit` mode it diffs the existing order's lines and
/// updates them in place.
struct CreateOrderSheet: View {
    enum Mode {
        case create(vendor: Vendor)
        case edit(order: Order)
    }

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let mode: Mode
    var onCreated: (Order) -> Void

    @FetchRequest private var products: FetchedResults<Product>
    @State private var drafts: [DraftLine] = []
    @State private var search: String = ""
    @State private var didHydrate = false

    /// Convenience init for the create flow.
    init(vendor: Vendor, onCreated: @escaping (Order) -> Void) {
        self.init(mode: .create(vendor: vendor), onCreated: onCreated)
    }

    init(mode: Mode, onCreated: @escaping (Order) -> Void) {
        self.mode = mode
        self.onCreated = onCreated
        let archivedFilter = NSPredicate(format: "isArchived == NO")
        let vendorPredicate: NSPredicate
        switch mode {
        case .create(let v):
            vendorPredicate = NSPredicate(format: "vendor == %@", v)
        case .edit(let order):
            if let v = order.vendor {
                vendorPredicate = NSPredicate(format: "vendor == %@", v)
            } else {
                // Vendor was nullified — show no products. (Real-world:
                // edit shouldn't run on a vendor-less order.)
                vendorPredicate = NSPredicate(value: false)
            }
        }
        let predicate = NSCompoundPredicate(
            andPredicateWithSubpredicates: [archivedFilter, vendorPredicate])
        _products = FetchRequest(
            sortDescriptors: [
                NSSortDescriptor(keyPath: \Product.designation, ascending: true),
                NSSortDescriptor(keyPath: \Product.articleNumber, ascending: true)
            ],
            predicate: predicate
        )
    }

    private var vendor: Vendor? {
        switch mode {
        case .create(let v): return v
        case .edit(let o):   return o.vendor
        }
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(navigationTitle)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.cancel", lang)) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(confirmationTitle) { commit() }
                            .disabled(!canConfirm)
                    }
                }
        }
        .onAppear { hydrateIfNeeded() }
        .frame(minWidth: 520, minHeight: 480)
    }

    private var navigationTitle: String {
        let label = vendor?.displayLabel ?? ""
        switch mode {
        case .create:
            return String(format: L("orders.create.for", lang), label)
        case .edit:
            return String(format: L("orders.edit.title", lang), label)
        }
    }

    private var confirmationTitle: String {
        isEditing ? L("common.save", lang) : L("orders.create", lang)
    }

    @ViewBuilder
    private var content: some View {
        if products.isEmpty {
            ContentUnavailableView(L("checklists.addItem.product.empty.vendor", lang),
                                   systemImage: "shippingbox")
        } else {
            VStack(spacing: 0) {
                if !isEditing, certStatus.blocksOrder {
                    certBanner
                }
                List {
                    ForEach($drafts) { $draft in
                        if matchesSearch(draft) {
                            DraftLineRow(draft: $draft)
                        }
                    }
                }
                .searchable(text: $search,
                            prompt: Text(L("products.search", lang)))
            }
        }
    }

    private var certStatus: VendorCertificateStatus {
        guard let vendor else { return .missing }
        return VendorCertificateEvaluator.evaluate(vendor: vendor)
    }

    @ViewBuilder
    private var certBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L("orders.cert.title", lang),
                  systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.bold())
                .foregroundStyle(.red)
            Text(certReasonText)
                .font(.callout)
                .foregroundStyle(.primary)
            if case .expired(let date) = certStatus, let date {
                Text(String(format: L("orders.cert.expired.detail", lang),
                            date.formatted(date: .abbreviated, time: .omitted)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.red.opacity(0.10))
    }

    private var certReasonText: String {
        switch certStatus {
        case .ok:             return ""
        case .missing:        return L("orders.cert.missing", lang)
        case .missingExpiry:  return L("orders.cert.missingExpiry", lang)
        case .expired:        return L("orders.cert.expired", lang)
        }
    }

    private func matchesSearch(_ draft: DraftLine) -> Bool {
        // One order's lines: scanning them is free, so the minimum would only
        // cost the user a short query that works perfectly well here.
        guard let needle = TextSearch.needle(from: search, minimumLength: 1)
        else { return true }
        return TextSearch.matches(needle, anyOf: [draft.designation,
                                                  draft.articleNumber,
                                                  draft.ean])
    }

    private var canConfirm: Bool {
        if !isEditing, certStatus.blocksOrder { return false }
        return drafts.contains { $0.included && $0.amount > 0 }
    }

    private func hydrateIfNeeded() {
        guard !didHydrate else { return }
        didHydrate = true

        // Build a (productID → existing line) lookup for edit mode.
        var existingByProductID: [NSManagedObjectID: OrderLine] = [:]
        if case .edit(let order) = mode {
            for line in (order.lines as? Set<OrderLine>) ?? [] {
                if let productID = line.product?.objectID {
                    existingByProductID[productID] = line
                }
            }
        }

        drafts = products.enumerated().map { (index, product) in
            let existing = existingByProductID[product.objectID]
            return DraftLine(
                productID: product.objectID,
                designation: product.designation ?? "",
                articleNumber: product.articleNumber ?? "",
                ean: product.ean ?? "",
                sortOrder: Int16(index),
                included: existing != nil,
                amount: existing?.amount ?? 0,
                existingLineID: existing?.objectID
            )
        }
    }

    private func commit() {
        switch mode {
        case .create: createOrder()
        case .edit(let order): updateOrder(order)
        }
    }

    private func createOrder() {
        guard let vendor else { return }
        let order = Order(context: viewContext)
        order.id = UUID()
        order.createdAt = Date()
        order.notes = ""
        order.isSent = false
        order.vendor = vendor

        var added = false
        var sort: Int16 = 0
        for draft in drafts where draft.included && draft.amount > 0 {
            _ = makeLine(from: draft, sortOrder: sort, on: order)
            sort += 1
            added = true
        }
        guard added else {
            viewContext.delete(order)
            return
        }
        do {
            try viewContext.save()
            onCreated(order)
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }

    private func updateOrder(_ order: Order) {
        let existingLines = (order.lines as? Set<OrderLine>) ?? []

        // 1) For each draft that's been un-ticked, delete the corresponding
        //    existing line.
        let keptLineIDs: Set<NSManagedObjectID> = Set(
            drafts.compactMap { $0.included ? $0.existingLineID : nil }
        )
        for line in existingLines {
            // Skip orphaned lines (their product was deleted) — we leave
            // them on the order untouched.
            guard line.product != nil else { continue }
            if !keptLineIDs.contains(line.objectID) {
                viewContext.delete(line)
            }
        }

        // 2) Compute the next sort offset (after orphans + kept lines).
        var sort: Int16 = 0
        for draft in drafts where draft.included && draft.amount > 0 {
            if let id = draft.existingLineID,
               let line = try? viewContext.existingObject(with: id) as? OrderLine {
                line.amount = draft.amount
                line.productDesignation = draft.designation
                line.articleNumber = draft.articleNumber
                line.ean = draft.ean
                line.sortOrder = sort
            } else {
                _ = makeLine(from: draft, sortOrder: sort, on: order)
            }
            sort += 1
        }

        do {
            try viewContext.save()
            onCreated(order)
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }

    @discardableResult
    private func makeLine(from draft: DraftLine,
                          sortOrder: Int16,
                          on order: Order) -> OrderLine {
        let line = OrderLine(context: viewContext)
        line.id = UUID()
        line.sortOrder = sortOrder
        line.amount = draft.amount
        line.productDesignation = draft.designation
        line.articleNumber = draft.articleNumber
        line.ean = draft.ean
        if let product = try? viewContext.existingObject(with: draft.productID) as? Product {
            line.product = product
            line.plu = product.plu ?? ""
            line.ingredients = product.ingredients ?? ""
            line.allergens = product.allergens ?? ""
            line.bestBefore = product.bestBefore
            line.originCountry = product.originCountry ?? ""
            line.lotCode = product.lotCode ?? ""
        }
        line.parentOrder = order
        return line
    }
}

private struct DraftLine: Identifiable, Equatable {
    let id = UUID()
    let productID: NSManagedObjectID
    let designation: String
    let articleNumber: String
    let ean: String
    let sortOrder: Int16
    var included: Bool = false
    var amount: Double = 0
    var existingLineID: NSManagedObjectID? = nil
}

private struct DraftLineRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @Binding var draft: DraftLine

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("", isOn: $draft.included)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.designation)
                    .font(.body)
                HStack(spacing: 8) {
                    if !draft.articleNumber.isEmpty {
                        Text(draft.articleNumber)
                    }
                    if !draft.ean.isEmpty {
                        Text(draft.ean)
                            .monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            TextField(L("orders.amount", lang),
                      value: $draft.amount,
                      format: .number.precision(.fractionLength(0...3)))
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
                .disabled(!draft.included)
        }
        .padding(.vertical, 2)
    }
}

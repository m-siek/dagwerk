//
//  ImportOrderFromPDFSheet.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

/// Two-step sheet:
/// 1. Pick a PDF file from disk
/// 2. Review extracted candidate lines (auto-matched against the vendor's
///    product catalog), tweak product binding / amount / inclusion, then
///    persist as an Order.
struct ImportOrderFromPDFSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager

    let vendor: Vendor
    /// When set (by the auto-detect flow, which has already picked the file and
    /// confirmed the vendor), the sheet skips the pick phase and extracts this
    /// file on appear.
    var preloadedURL: URL? = nil
    var onCreated: (Order) -> Void

    @State private var didAutoload = false
    /// Distinguishes "couldn't read any text" from "read text but found no order
    /// lines" so the empty state can say which.
    @State private var extractionFailed = false
    /// The text the parse ran on (OCR output when rendered), shown collapsed so a
    /// mis-parse can be diagnosed without a rebuild.
    @State private var fullText = ""
    @State private var showFullText = false
    @State private var pickerPresented: Bool = false
    @State private var pickedFileName: String?
    @State private var lines: [PDFOrderExtractor.CandidateLine] = []
    @State private var orderNumber: String = ""
    @State private var orderDate: Date? = nil
    @State private var customerNumber: String = ""
    @State private var createdDate: Date = Date()
    @State private var didExtract: Bool = false
    @State private var includes: [UUID: Bool] = [:]
    @State private var pickerLineID: UUID?
    @State private var importError: String?
    @State private var isProcessing: Bool = false
    @State private var isDropTargeted: Bool = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(String(format: L("orders.import.pdf.title", lang),
                                        vendor.displayLabel))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.cancel", lang)) { dismiss() }
                    }
                    if didExtract && !lines.isEmpty {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L("orders.import.pdf.confirm", lang)) { performImport() }
                                .disabled(!canImport)
                                .help(L("orders.import.pdf.confirm", lang))
                        }
                    }
                }
                .fileImporter(isPresented: $pickerPresented,
                              allowedContentTypes: [.pdf, .rtf, .rtfd,
                                                    UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
                    handlePicked(result)
                }
                .alert(L("import.error", lang),
                       isPresented: Binding(get: { importError != nil },
                                            set: { if !$0 { importError = nil } })) {
                    Button(L("common.done", lang), role: .cancel) { importError = nil }
                } message: {
                    Text(importError ?? "")
                }
                .sheet(item: pickerLineBinding) { line in
                    NavigationStack {
                        ProductPicker(
                            vendor: vendor,
                            selection: Binding(
                                get: { liveProduct(for: line) },
                                set: { newValue in bindProduct(newValue, to: line.id) }
                            )
                        )
                        .environmentObject(lang)
                    }
                }
                .overlay {
                    if isProcessing {
                        VStack(spacing: 12) {
                            ProgressView()
                                .controlSize(.large)
                            Text(L("orders.import.pdf.processing", lang))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(24)
                        .background(.ultraThinMaterial,
                                    in: RoundedRectangle(cornerRadius: 14))
                    }
                }
        }
        .frame(minWidth: 560, minHeight: 520)
        .task {
            // Auto-detect hand-off: the file is already chosen, so extract it now.
            if let preloadedURL, !didAutoload {
                didAutoload = true
                processURL(preloadedURL)
            }
        }
    }

    // MARK: - Phase content

    @ViewBuilder
    private var content: some View {
        if !didExtract {
            pickPhase
        } else if lines.isEmpty {
            VStack(spacing: 16) {
                ContentUnavailableView {
                    Label(L(extractionFailed ? "orders.import.pdf.unreadable"
                                             : "orders.import.pdf.noLines", lang),
                          systemImage: extractionFailed ? "doc.questionmark" : "text.magnifyingglass")
                } description: {
                    // The unreadable string is already a full sentence; the
                    // no-lines title is short, so it gets an explanatory line.
                    if !extractionFailed {
                        Text(L("orders.import.pdf.noLines.detail", lang))
                    }
                } actions: {
                    Button(L("orders.import.pdf.replaceFile", lang)) {
                        didExtract = false
                        pickedFileName = nil
                        pickerPresented = true
                    }
                }
                fullTextDisclosure
                    .padding(.horizontal)
            }
        } else {
            reviewPhase
        }
    }

    @ViewBuilder
    private var pickPhase: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "doc.badge.arrow.up.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
                .scaleEffect(isDropTargeted ? 1.1 : 1)
                .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
            Text(L("orders.import", lang))
                .font(.headline)
            Text(L("orders.import.pdf.dropHint", lang))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                pickerPresented = true
            } label: {
                Label(L("orders.import.pdf.pickFile", lang),
                      systemImage: "doc.badge.plus")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .help(L("orders.import.pdf.pickFile", lang))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                    style: StrokeStyle(lineWidth: 2, dash: [8, 6])
                )
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
                )
                .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: {
                ["pdf", "rtf", "rtfd"].contains($0.pathExtension.lowercased())
            }) else { return false }
            processURL(url)
            return true
        } isTargeted: { hovering in
            isDropTargeted = hovering
        }
    }

    @ViewBuilder
    private var reviewPhase: some View {
        VStack(spacing: 0) {
            if certStatus.blocksOrder {
                certBanner
            }
            Form {
                Section {
                    if let pickedFileName {
                        LabeledContent(L("orders.import.file", lang)) {
                            Text(pickedFileName)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(String(format: L("orders.import.pdf.summary", lang),
                                matchedCount, lines.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DatePicker(L("orders.import.createdDate", lang),
                               selection: $createdDate,
                               displayedComponents: [.date])
                    Button(L("orders.import.pdf.replaceFile", lang)) {
                        didExtract = false
                        pickedFileName = nil
                        lines = []
                        includes = [:]
                        pickerPresented = true
                    }
                    .help(L("orders.import.pdf.replaceFile", lang))
                    fullTextDisclosure
                }
                Section {
                    ForEach(lines) { line in
                        ImportLineRow(
                            line: line,
                            included: bindingForIncluded(line.id),
                            amount: bindingForAmount(line.id),
                            matchedProduct: liveProduct(for: line),
                            onPickProduct: { pickerLineID = line.id },
                            onCreateProduct: { createProduct(for: line) }
                        )
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    /// Collapsed view of the recognized text the parse ran on — a diagnostic the
    /// user can expand (and copy) when a file imports wrong.
    @ViewBuilder
    private var fullTextDisclosure: some View {
        DisclosureGroup(L("scan.fullText", lang), isExpanded: $showFullText) {
            Text(fullText.isEmpty ? L("scan.noText", lang) : fullText)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Cert banner

    private var certStatus: VendorCertificateStatus {
        VendorCertificateEvaluator.evaluate(vendor: vendor)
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

    // MARK: - Bindings + helpers

    private var matchedCount: Int {
        lines.filter { $0.matchedProductID != nil }.count
    }

    private var canImport: Bool {
        guard !certStatus.blocksOrder else { return false }
        return lines.contains { line in
            let isOn = includes[line.id] ?? (line.amount > 0)
            return isOn && line.amount > 0
        }
    }

    private func bindingForIncluded(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { includes[id] ?? defaultIncluded(for: id) },
            set: { newValue in includes[id] = newValue }
        )
    }

    private func bindingForAmount(_ id: UUID) -> Binding<Double> {
        Binding(
            get: { lines.first(where: { $0.id == id })?.amount ?? 0 },
            set: { newValue in
                if let index = lines.firstIndex(where: { $0.id == id }) {
                    lines[index].amount = newValue
                }
            }
        )
    }

    private var pickerLineBinding: Binding<PDFOrderExtractor.CandidateLine?> {
        Binding(
            get: { lines.first(where: { $0.id == pickerLineID }) },
            set: { newValue in pickerLineID = newValue?.id }
        )
    }

    private func defaultIncluded(for id: UUID) -> Bool {
        // Every line with a real quantity is imported by default so the
        // order mirrors the document — matched lines link to their product,
        // unmatched ones import as a snapshot. Zero-quantity lines (e.g.
        // deposit/return rows) stay unchecked.
        guard let line = lines.first(where: { $0.id == id }) else { return false }
        return line.amount > 0
    }

    private func liveProduct(for line: PDFOrderExtractor.CandidateLine) -> Product? {
        guard let id = line.matchedProductID else { return nil }
        return try? viewContext.existingObject(with: id) as? Product
    }

    private func bindProduct(_ product: Product?, to lineID: UUID) {
        guard let index = lines.firstIndex(where: { $0.id == lineID }) else { return }
        lines[index].matchedProductID = product?.objectID
        lines[index].matchConfidence = product == nil ? .none : .designation
        // Auto-include the line when the user actively binds a product.
        if product != nil { includes[lineID] = true }
    }

    /// Creates a minimal catalog `Product` for an unmatched line and binds
    /// it, so the line can be imported. Details are editable later in the
    /// Products view.
    private func createProduct(for line: PDFOrderExtractor.CandidateLine) {
        let product = Product(context: viewContext)
        product.id = UUID()
        product.createdAt = Date()
        product.vendor = vendor
        product.articleNumber = line.articleNumber
        product.designation = line.designation
        product.measure = line.measure
        product.unit = line.unit
        product.carton = line.carton
        if line.unitPrice > 0 { product.purchasePrice = line.unitPrice }
        do {
            try viewContext.save()
            bindProduct(product, to: line.id)
        } catch {
            viewContext.rollback()
            importError = error.localizedDescription
        }
    }

    // MARK: - File handling

    private func handlePicked(_ result: Result<URL, Error>) {
        do {
            processURL(try result.get())
        } catch {
            importError = error.localizedDescription
            isProcessing = false
        }
    }

    /// Shared entry point used by both the file picker and the drag-and-drop
    /// `.dropDestination` modifier.
    private func processURL(_ url: URL) {
        pickedFileName = url.lastPathComponent
        isProcessing = true
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let extracted = await PDFOrderExtractor.extract(
                url,
                vendor: vendor,
                in: viewContext
            )
            await MainActor.run {
                self.extractionFailed = (extracted == nil)
                self.fullText = extracted?.fullText ?? ""
                self.lines = extracted?.lines ?? []
                self.orderNumber = extracted?.orderNumber ?? ""
                self.orderDate = extracted?.orderDate
                self.customerNumber = extracted?.customerNumber ?? ""
                // Default the created date to the order date from the file,
                // falling back to today when the file has none.
                self.createdDate = extracted?.orderDate ?? Date()
                self.includes = [:]
                self.didExtract = true
                self.isProcessing = false
            }
        }
    }

    // MARK: - Persist

    private func performImport() {
        let order = Order(context: viewContext)
        order.id = UUID()
        order.createdAt = createdDate
        order.notes = ""
        order.isSent = false
        order.vendor = vendor
        order.orderNumber = orderNumber
        order.orderDate = orderDate
        order.customerNumber = customerNumber
        order.importFileName = pickedFileName ?? ""

        var sort: Int16 = 0
        var added = false
        for line in lines {
            let isIncluded = includes[line.id] ?? (line.amount > 0)
            guard isIncluded, line.amount > 0 else { continue }
            let row = OrderLine(context: viewContext)
            row.id = UUID()
            row.sortOrder = sort
            row.amount = line.amount
            if !line.lotCode.isEmpty { row.lotCode = line.lotCode }
            if let productID = line.matchedProductID,
               let product = try? viewContext.existingObject(with: productID) as? Product {
                // Matched: link the product and snapshot its fields.
                row.product = product
                row.productDesignation = product.designation ?? ""
                row.articleNumber = product.articleNumber ?? ""
                row.ean = product.ean ?? ""
                row.plu = product.plu ?? ""
                row.ingredients = product.ingredients ?? ""
                row.allergens = product.allergens ?? ""
                row.originCountry = product.originCountry ?? ""
                row.bestBefore = product.bestBefore
            } else {
                // Unmatched: snapshot from the parsed line, no catalog link.
                row.productDesignation = line.designation.isEmpty ? line.rawText : line.designation
                row.articleNumber = line.articleNumber
            }
            // Per-batch origin from the document wins over the product
            // snapshot — the delivered batch is what the invoice documents.
            if !line.originCountry.isEmpty { row.originCountry = line.originCountry }
            if !line.originClassification.isEmpty {
                row.originClassification = line.originClassification
            }
            // Best-before from the document (e.g. delivery-note MHD) wins over
            // the product default.
            if let bestBefore = line.bestBefore { row.bestBefore = bestBefore }
            row.parentOrder = order
            sort += 1
            added = true
        }
        guard added else {
            viewContext.delete(order)
            importError = L("orders.import.pdf.nothingSelected", lang)
            return
        }
        do {
            try viewContext.save()
            onCreated(order)
            dismiss()
        } catch {
            viewContext.rollback()
            importError = error.localizedDescription
        }
    }
}

// MARK: - Row

private struct ImportLineRow: View {
    @EnvironmentObject private var lang: LanguageManager
    let line: PDFOrderExtractor.CandidateLine
    @Binding var included: Bool
    @Binding var amount: Double
    let matchedProduct: Product?
    var onPickProduct: () -> Void
    var onCreateProduct: () -> Void

    /// Per-line batch data parsed from the document (lot / country / origin
    /// classification), shown so the user can verify the import before commit.
    private var metaLine: String {
        var parts: [String] = []
        if !line.lotCode.isEmpty {
            parts.append("\(L("orders.labels.column.lot", lang)) \(line.lotCode)")
        }
        if !line.originCountry.isEmpty {
            parts.append("\(L("orders.labels.column.origin", lang)) \(line.originCountry)")
        }
        if !line.originClassification.isEmpty {
            parts.append(line.originClassification)
        }
        if let bestBefore = line.bestBefore {
            parts.append("\(L("orders.labels.column.mhd", lang)) \(bestBefore.formatted(date: .abbreviated, time: .omitted))")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                Toggle("", isOn: $included)
                    .labelsHidden()
                Text(line.rawText)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(2)
                Spacer()
                TextField(L("orders.amount", lang),
                          value: $amount,
                          format: .number.precision(.fractionLength(0...3)))
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    .disabled(matchedProduct == nil || !included)
            }

            if let product = matchedProduct {
                VStack(alignment: .leading, spacing: 6) {
                    Button(action: onPickProduct) {
                        HStack {
                            ProductSummaryRow(product: product)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)

                    // A match on the vendor OR manufacturer article number is
                    // trusted (both are printed on vendor documents); the
                    // manufacturer case just gets a calm note of which number
                    // matched. Only a name-only (fuzzy) match asks to confirm.
                    if line.matchConfidence == .designation {
                        Label(L("orders.import.matchedByName", lang),
                              systemImage: "questionmark.circle")
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                        if !line.designation.isEmpty {
                            Text("\(L("orders.import.orderName", lang)) \(line.designation)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Spacer()
                            Button(L("orders.import.addToCatalog", lang),
                                   action: onCreateProduct)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    } else if line.matchConfidence == .mfgArticleNumber {
                        Label(L("orders.import.matchedByMfg", lang),
                              systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 32)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if !line.designation.isEmpty {
                        Text(line.designation)
                            .font(.callout)
                            .foregroundStyle(.primary)
                    }
                    // A document number that collides with a warehouse (internal)
                    // number is a catalog data error, not a product — flag it red.
                    if line.warehouseCollision {
                        Label(L("orders.import.warehouseCollision", lang),
                              systemImage: "exclamationmark.triangle")
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                    }
                    HStack(spacing: 12) {
                        Label(L("orders.import.pdf.noMatch", lang),
                              systemImage: "questionmark.circle")
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(L("orders.import.addToCatalog", lang),
                               action: onCreateProduct)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button(action: onPickProduct) {
                            Image(systemName: "magnifyingglass")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(L("orders.import.pdf.noMatch", lang))
                    }
                }
                .padding(.leading, 32)
            }

            if !metaLine.isEmpty {
                Text(metaLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 32)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
    }
}

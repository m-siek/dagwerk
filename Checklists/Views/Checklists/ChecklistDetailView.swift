//
//  ChecklistDetailView.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

struct ChecklistDetailView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @ObservedObject var checklist: Checklist

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \AppUser.displayName, ascending: true)])
    private var users: FetchedResults<AppUser>

    @State private var editingItem: ChecklistItem?
    @State private var previewCertificate: VendorCertificate?
    @State private var showingAddAdHoc = false
    @State private var draftTitle: String = ""
    @State private var draftNotes: String = ""
    @State private var didHydrateHeader = false
    @State private var search: String = ""
    @State private var hideCompleted: Bool = false
    @State private var showingForceResolve: Bool = false
    @State private var forceResolveReason: String = ""
    @State private var commentItemID: NSManagedObjectID?
    @State private var commentDraft: String = ""
    #if os(iOS)
    @State private var showingCamera = false
    #endif
    @State private var showingImageImporter = false
    @State private var pendingScan: PendingScan?
    @State private var scanProcessing = false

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
                    if canAssignToOthers {
                        Picker("", selection: responsibleSelection) {
                            Text(L("user.unassigned", lang)).tag(AppUser?.none)
                            ForEach(users) { user in
                                Text(user.displayName ?? "").tag(AppUser?.some(user))
                            }
                        }
                        .labelsHidden()
                        .help(L("checklists.assignToUser.help", lang))
                    } else if let responsible = checklist.responsible {
                        Text(responsible.displayName ?? "")
                            .foregroundStyle(.secondary)
                    } else if canClaim {
                        HStack(spacing: 8) {
                            Text(L("user.unassigned", lang))
                                .foregroundStyle(.secondary)
                            Button(L("checklists.assignToMe", lang)) {
                                claimResponsible()
                            }
                            .buttonStyle(.borderless)
                        }
                    } else {
                        Text(L("user.unassigned", lang))
                            .foregroundStyle(.secondary)
                    }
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

            if !checklist.isDone, allResolved, canProcess {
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

            if !canProcess {
                Section {
                    Label(L("checklists.assignedReadOnly", lang),
                          systemImage: "person.crop.circle.badge.exclamationmark")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                ForEach(visibleItems) { item in
                    HStack(spacing: 8) {
                        Button {
                            // Always allow opening — the editor itself
                            // goes read-only when the checklist is done
                            // or the current user isn't the responsible.
                            // View + copy stays available after completion.
                            editingItem = item
                        } label: {
                            ItemSummaryRow(item: item)
                        }
                        .buttonStyle(.plain)

                        if item.resolvedAt == nil, !checklist.isDone, canProcess {
                            Button {
                                quickResolve(item, comment: nil)
                            } label: {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.green)
                            .help(L("checklists.item.quickResolve", lang))

                            Button {
                                commentItemID = item.objectID
                                commentDraft = item.comment ?? ""
                            } label: {
                                Image(systemName: "text.bubble")
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.blue)
                            .help(L("checklists.item.quickResolve.withComment", lang))
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !checklist.isDone, isAdmin, canProcess {
                            Button(role: .destructive) {
                                delete(item)
                            } label: {
                                Label(L("common.delete", lang),
                                      systemImage: "trash")
                            }
                        }
                    }
                }

                if !checklist.isDone, canProcess {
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
        .textSelection(.enabled)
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
            if !checklist.isDone, canProcess {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        startScan()
                    } label: {
                        Label(L("scan.button", lang), systemImage: "camera.viewfinder")
                    }
                    .help(L("scan.button", lang))
                }
            }
            if checklist.isDone {
                ToolbarItem(placement: .primaryAction) {
                    Button(L("checklists.reopen", lang)) { reopen() }
                        .help(L("checklists.reopen", lang))
                }
            }
            if canForceResolve {
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        forceResolveReason = ""
                        showingForceResolve = true
                    } label: {
                        Label(L("checklists.resolveWithoutChecks", lang),
                              systemImage: "checkmark.seal")
                    }
                    .help(L("checklists.resolveWithoutChecks", lang))
                }
            }
        }
        .sheet(isPresented: $showingForceResolve) {
            ForceResolveSheet(reason: $forceResolveReason) {
                applyForceResolve()
            }
            .environmentObject(lang)
        }
        .sheet(isPresented: Binding(
            get: { commentItemID != nil },
            set: { if !$0 { commentItemID = nil } }
        )) {
            QuickResolveCommentSheet(comment: $commentDraft) {
                if let id = commentItemID,
                   let item = try? viewContext.existingObject(with: id) as? ChecklistItem {
                    quickResolve(item, comment: commentDraft)
                }
                commentItemID = nil
            }
            .environmentObject(lang)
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
        #if os(iOS)
        .fullScreenCover(isPresented: $showingCamera) {
            PackageCameraPicker(
                onImage: { data in showingCamera = false; process(data) },
                onCancel: { showingCamera = false })
                .ignoresSafeArea()
        }
        #endif
        .fileImporter(isPresented: $showingImageImporter,
                      allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { importImage(url) }
        }
        .sheet(item: $pendingScan) { pending in
            ScanReviewSheet(checklist: checklist, scan: pending)
                .environmentObject(lang)
        }
        .overlay {
            if scanProcessing {
                ZStack {
                    Color.black.opacity(0.2).ignoresSafeArea()
                    ProgressView(L("scan.processing", lang))
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .onAppear { hydrateHeader() }
    }

    private func startScan() {
        #if os(iOS)
        showingCamera = true
        #else
        showingImageImporter = true
        #endif
    }

    private func importImage(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        process(data)
    }

    /// Runs OCR off the main thread, then parses + matches on the main context
    /// and hands a `PendingScan` to the review sheet.
    private func process(_ data: Data) {
        scanProcessing = true
        Task {
            let text = await Task.detached { () -> String in
                guard let cgImage = ImageTextRecognizer.cgImage(from: data) else { return "" }
                return await ImageTextRecognizer.recognizeText(in: cgImage)
            }.value
            let fields = LabelFieldParser.parse(text)
            let match = ChecklistScanMatcher.bestMatch(for: text, in: checklist)
            scanProcessing = false
            pendingScan = PendingScan(imageData: data,
                                      fullText: text,
                                      fields: fields,
                                      matchedItemID: match?.item.objectID)
        }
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

    /// An open checklist with no responsible can be claimed by any
    /// logged-in user (admin or not). Once claimed, the responsible-user
    /// gate (`canProcess`) flips to true for them and the quick-resolve
    /// buttons / mark-done affordances become available.
    private var canClaim: Bool {
        ChecklistResponsibility.canClaim(
            checklist, as: session.currentUser(in: viewContext))
    }

    private var canAssignToOthers: Bool {
        ChecklistResponsibility.canAssignToOthers(
            checklist, as: session.currentUser(in: viewContext))
    }

    /// Reassigning hands the processing rights to the new responsible and
    /// takes them from the old one — `canProcess` follows the assignment.
    private var responsibleSelection: Binding<AppUser?> {
        Binding(
            get: { checklist.responsible },
            set: { user in
                guard user?.objectID != checklist.responsible?.objectID else { return }
                checklist.responsible = user
                checklist.updatedAt = Date()
                try? viewContext.save()
            })
    }

    private func claimResponsible() {
        guard let me = session.currentUser(in: viewContext) else { return }
        checklist.responsible = me
        checklist.updatedAt = Date()
        try? viewContext.save()
    }

    /// When a `responsible` user is assigned, only that user can process
    /// the checklist (edit items, mark done, delete items). Admins
    /// included — admin role intentionally does not override the
    /// per-user assignment. If no responsible is set, anyone logged in
    /// can process it.
    private var canProcess: Bool {
        ChecklistResponsibility.canProcess(
            checklist, as: session.currentUser(in: viewContext))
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
        guard let needle = TextSearch.needle(from: search) else { return result }
        return result.filter { item in
            TextSearch.matches(needle, anyOf: [
                item.product?.designation,
                item.product?.articleNumber,
                item.product?.ean,
                item.product?.manufacturerArticleNumber,
                item.itemDescription,
                item.comment
            ])
        }
    }

    /// Admin override path: a repeating-task run can be marked resolved
    /// by an admin even when not every item is ticked off — useful when
    /// the day was a holiday and the work didn't happen. The required
    /// reason lands in `checklist.notes` so the override is auditable.
    /// This bypasses the responsible-user gate by design.
    private var canForceResolve: Bool {
        guard isAdmin else { return false }
        guard !checklist.isDone else { return false }
        return checklist.repeatingTaskList != nil
    }

    private func applyForceResolve() {
        let reason = forceResolveReason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else { return }
        let existing = (checklist.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = existing.isEmpty ? "" : "\n\n"
        checklist.notes = "\(existing)\(separator)\(reason)"
        markDone()
    }

    /// Quick row-action resolution. Bypasses the item editor sheet for
    /// the common "yes, done" case. For toggle items the boolValue is
    /// flipped to "pass"; for other kinds the item is marked resolved
    /// with no value set (the user can still tap the row to open the
    /// editor and fill in details). If `comment` is non-empty it lands
    /// on `item.comment`. Auto-flips the parent checklist if every item
    /// is now resolved.
    private func quickResolve(_ item: ChecklistItem, comment: String?) {
        let now = Date()
        let kind = CheckKind(raw: item.kind)
        if kind == .toggle {
            item.boolValue = true
        }
        if let trimmed = comment?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmed.isEmpty {
            item.comment = trimmed
        }
        item.resolvedAt = now
        item.checklist?.updatedAt = now
        if let cl = item.checklist,
           !cl.isDone,
           ChecklistDoneEvaluator.allResolved(cl) {
            cl.isDone = true
            cl.completedAt = now
        }
        try? viewContext.save()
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
        let now = Date()
        checklist.updatedAt = now
        // Deleting the last unresolved item leaves the checklist fully
        // resolved — flip it done so it doesn't sit in the active list
        // with nothing left to do.
        if ChecklistDoneEvaluator.allResolved(checklist) {
            checklist.isDone = true
            checklist.completedAt = now
        }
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
                    let scanCount = (item.scans as? Set<PackageScan>)?.count ?? 0
                    if scanCount > 0 {
                        Label("\(scanCount)", systemImage: "camera.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if let product = item.product {
                    productMetaLine(product)
                }
                if item.orderedAmount > 0 {
                    Text("\(L("orders.amount", lang)): \(item.orderedAmount.formatted(.number.precision(.fractionLength(0...3))))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text(answerSummary(kind: kind))
                    if let when = item.resolvedAt {
                        Text("·").foregroundStyle(.tertiary)
                        Text(when.formatted(date: .abbreviated, time: .shortened))
                            .monospacedDigit()
                    }
                }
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

// MARK: - Quick-resolve comment sheet

private struct QuickResolveCommentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @Binding var comment: String
    let onConfirm: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("checklists.item.quickResolve.commentPlaceholder", lang),
                              text: $comment,
                              axis: .vertical)
                        .lineLimit(2...6)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("checklists.item.quickResolve.withComment", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("checklists.item.quickResolve", lang)) {
                        onConfirm()
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 420, minHeight: 240)
    }
}

// MARK: - Force-resolve sheet

private struct ForceResolveSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @Binding var reason: String
    let onConfirm: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("checklists.resolveWithoutChecks.reason", lang),
                              text: $reason,
                              axis: .vertical)
                        .lineLimit(3...6)
                } footer: {
                    Text(L("checklists.resolveWithoutChecks.hint", lang))
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("checklists.resolveWithoutChecks", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel", lang)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("checklists.resolveWithoutChecks", lang)) {
                        onConfirm()
                        dismiss()
                    }
                    .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .frame(minWidth: 460, minHeight: 280)
    }
}

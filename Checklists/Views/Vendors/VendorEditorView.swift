//
//  VendorEditorView.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

struct VendorEditorView: View {
    enum Mode {
        case create
        case edit(Vendor)
    }

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    let mode: Mode
    private let vendorID: NSManagedObjectID?

    @State private var companyName: String = ""
    @State private var displayName: String = ""
    @State private var streetAddress: String = ""
    @State private var zipCode: String = ""
    @State private var city: String = ""
    @State private var externalNumber: String = ""
    @State private var bioCertificateNumber: String = ""
    @State private var bioCertificateRequired: Bool = true
    @State private var pendingCertificateDelete: DraftCertificate?
    @State private var hasVendorSince: Bool = false
    @State private var vendorSince: Date = Date()
    @State private var isActive: Bool = true
    @State private var emails: [DraftEmail] = []
    @State private var certificates: [DraftCertificate] = []

    @State private var showingFileImporter = false
    @State private var importError: String?
    @State private var previewCertificate: VendorCertificate?
    @State private var showingDeleteConfirm = false
    @State private var showingImportProductsPDF = false
    @State private var showingImportProductsCSV = false
    @State private var showingImportIngredients = false
    @State private var importProfile: String = ""
    @State private var orderImportProfile: String = ""
    @State private var ingredientImportProfile: String = ""
    @FocusState private var focusedEmailID: UUID?

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .edit(let vendor): self.vendorID = vendor.objectID
        case .create:           self.vendorID = nil
        }
    }

    var body: some View {
        Form {
            profileSection
            statusSection
            emailsSection
            certificatesSection
            if vendorID != nil {
                productsImportSection
                ingredientsImportSection
                deleteSection
            }
        }
        .formStyle(.grouped)
        .navigationTitle(navigationTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("common.cancel", lang)) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L("common.save", lang)) { save() }
                    .disabled(companyName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .fileImporter(isPresented: $showingFileImporter,
                      allowedContentTypes: [.pdf]) { result in
            handleImport(result)
        }
        .alert(L("vendors.certificate.importFailed", lang),
               isPresented: Binding(get: { importError != nil },
                                    set: { if !$0 { importError = nil } })) {
            Button(L("common.done", lang), role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
        .sheet(item: $previewCertificate) { cert in
            PDFPreviewView(certificate: cert)
                .environmentObject(lang)
        }
        .confirmationDialog(L("vendors.delete.confirm", lang),
                            isPresented: $showingDeleteConfirm,
                            titleVisibility: .visible) {
            Button(L("vendors.delete", lang), role: .destructive) {
                deleteVendor()
            }
            Button(L("common.cancel", lang), role: .cancel) {
                showingDeleteConfirm = false
            }
        }
        .onAppear(perform: hydrate)
    }

    private var profileSection: some View {
        Section {
            TextField(L("vendors.companyName", lang), text: $companyName)
                .onChange(of: companyName) { oldValue, newValue in
                    // Auto-sync displayName when it's empty or was tracking
                    // the previous companyName. Once the user edits the
                    // display name to something different, we leave it alone.
                    if displayName.isEmpty || displayName == oldValue {
                        displayName = newValue
                    }
                }
            TextField(L("vendors.displayName", lang), text: $displayName)
            TextField(L("vendors.streetAddress", lang), text: $streetAddress, axis: .vertical)
                .lineLimit(2, reservesSpace: false)
            HStack {
                TextField(L("vendors.zipCode", lang), text: $zipCode)
                    .frame(maxWidth: 120)
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    #endif
                TextField(L("vendors.city", lang), text: $city)
            }
            TextField(L("vendors.externalNumber", lang), text: $externalNumber)
                .autocorrectionDisabled(true)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            TextField(L("vendors.bioCertificateNumber", lang), text: $bioCertificateNumber)
                .autocorrectionDisabled(true)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if isAdmin {
                Toggle(L("vendors.profile.bioCertRequired", lang),
                       isOn: $bioCertificateRequired)
            }
            Picker(L("vendors.importProfile", lang), selection: $importProfile) {
                Text(L("vendors.importProfile.none", lang)).tag("")
                ForEach(availableImportProfiles, id: \.id) { profile in
                    Text(profile.displayName).tag(profile.id)
                }
            }
            Picker(L("vendors.orderImportProfile", lang), selection: $orderImportProfile) {
                Text(L("vendors.importProfile.none", lang)).tag("")
                ForEach(availableOrderImportProfiles, id: \.id) { profile in
                    Text(profile.displayName).tag(profile.id)
                }
            }
            Picker(L("vendors.ingredientImportProfile", lang), selection: $ingredientImportProfile) {
                Text(L("vendors.importProfile.none", lang)).tag("")
                ForEach(availableIngredientImportProfiles, id: \.id) { profile in
                    Text(profile.displayName).tag(profile.id)
                }
            }
            Toggle(L("vendors.vendorSince.set", lang), isOn: $hasVendorSince)
            if hasVendorSince {
                DatePicker(L("vendors.vendorSince", lang),
                           selection: $vendorSince,
                           displayedComponents: [.date])
            } else {
                LabeledContent(L("vendors.vendorSince", lang)) {
                    Text(L("vendors.vendorSince.unset", lang))
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(L("vendors.profile", lang))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("vendors.displayName.hint", lang))
                Text(L("vendors.externalNumber.hint", lang))
            }
        }
    }

    private var statusSection: some View {
        Section {
            Toggle(L("vendors.active", lang), isOn: $isActive)
        } footer: {
            Text(L("vendors.activate.hint", lang))
        }
    }

    @ViewBuilder
    private var productsImportSection: some View {
        Section {
            Button {
                showingImportProductsPDF = true
            } label: {
                Label(L("vendors.products.import.pdf", lang),
                      systemImage: "doc.badge.arrow.up.fill")
            }
            .help(L("vendors.products.import.pdf", lang))

            Button {
                showingImportProductsCSV = true
            } label: {
                Label(L("vendors.products.import.csv", lang),
                      systemImage: "tablecells.badge.ellipsis")
            }
            .disabled(VendorCSVImporterRegistry.importer(forProfile: importProfile) == nil)
            .help(L("vendors.products.import.csv", lang))
        } footer: {
            if VendorCSVImporterRegistry.importer(forProfile: importProfile) == nil {
                Text(L("vendors.products.import.csv.requiresProfile", lang))
            }
        }
        .sheet(isPresented: $showingImportProductsPDF) {
            if let id = vendorID,
               let live = try? viewContext.existingObject(with: id) as? Vendor {
                ImportProductsFromPDFSheet(vendor: live)
                    .environmentObject(lang)
            }
        }
        .sheet(isPresented: $showingImportProductsCSV) {
            if let id = vendorID,
               let live = try? viewContext.existingObject(with: id) as? Vendor {
                ImportProductsFromCSVSheet(vendor: live, profile: importProfile)
                    .environmentObject(lang)
            }
        }
    }

    private var ingredientsImportSection: some View {
        Section {
            Button {
                showingImportIngredients = true
            } label: {
                Label(L("vendors.ingredients.import", lang),
                      systemImage: "leaf.fill")
            }
            .disabled(VendorIngredientImporterRegistry.importer(forProfile: ingredientImportProfile) == nil)
            .help(L("vendors.ingredients.import", lang))
        } footer: {
            if VendorIngredientImporterRegistry.importer(forProfile: ingredientImportProfile) == nil {
                Text(L("vendors.ingredients.import.requiresProfile", lang))
            }
        }
        .sheet(isPresented: $showingImportIngredients) {
            if let id = vendorID,
               let live = try? viewContext.existingObject(with: id) as? Vendor {
                ImportIngredientsSheet(vendor: live)
                    .environmentObject(lang)
            }
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showingDeleteConfirm = true
            } label: {
                Label(L("vendors.delete", lang), systemImage: "trash")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .help(L("vendors.delete", lang))
        }
    }

    private var emailsSection: some View {
        Section(L("vendors.emails", lang)) {
            ForEach($emails) { $draft in
                EmailRow(draft: $draft, focusedID: $focusedEmailID)
            }
            .onDelete { offsets in
                emails.remove(atOffsets: offsets)
            }

            Button {
                let new = DraftEmail(value: "")
                emails.append(new)
                DispatchQueue.main.async {
                    focusedEmailID = new.id
                }
            } label: {
                Label(L("vendors.email.add", lang), systemImage: "plus")
            }
        }
    }

    private var certificatesSection: some View {
        Section(L("vendors.certificates", lang)) {
            if certificates.isEmpty {
                Text(L("vendors.certificate.empty", lang))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(certificates) { draft in
                    Button {
                        if let existing = draft.existingObject(in: viewContext) {
                            previewCertificate = existing
                        }
                    } label: {
                        certificateRow(draft)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if isAdmin {
                            Button(role: .destructive) {
                                pendingCertificateDelete = draft
                            } label: {
                                Label(L("vendors.certificate.delete", lang),
                                      systemImage: "trash")
                            }
                        }
                    }
                    .contextMenu {
                        if isAdmin {
                            Button(role: .destructive) {
                                pendingCertificateDelete = draft
                            } label: {
                                Label(L("vendors.certificate.delete", lang),
                                      systemImage: "trash")
                            }
                        }
                    }
                }
            }

            Button {
                showingFileImporter = true
            } label: {
                Label(L("vendors.certificate.add", lang), systemImage: "doc.badge.plus")
            }
        }
        .confirmationDialog(L("vendors.certificate.delete.confirm", lang),
                            isPresented: Binding(
                                get: { pendingCertificateDelete != nil },
                                set: { if !$0 { pendingCertificateDelete = nil } }),
                            titleVisibility: .visible) {
            Button(L("vendors.certificate.delete", lang), role: .destructive) {
                if let target = pendingCertificateDelete {
                    delete(certificate: target)
                }
                pendingCertificateDelete = nil
            }
            Button(L("common.cancel", lang), role: .cancel) {
                pendingCertificateDelete = nil
            }
        } message: {
            Text(L("vendors.certificate.delete.message", lang))
        }
    }

    private var isAdmin: Bool {
        session.currentUser(in: viewContext)?.isAdmin ?? false
    }

    @ViewBuilder
    private func certificateRow(_ draft: DraftCertificate) -> some View {
        if let live = draft.existingObject(in: viewContext) {
            LiveCertificateRow(cert: live)
        } else {
            HStack(spacing: 12) {
                Image(systemName: "doc.fill")
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.name)
                        .font(.body)
                    Text(ByteCountFormatter.string(fromByteCount: draft.byteSize, countStyle: .file))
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
    }

    private var navigationTitle: String {
        switch mode {
        case .create: L("vendors.new", lang)
        case .edit:   L("common.edit", lang)
        }
    }

    private struct ImportProfileOption: Hashable {
        let id: String
        let displayName: String
    }

    /// Union of CSV product importers and PDF order importers, keyed by
    /// `profileID`. CSV displayName wins on collisions; profiles ordered
    /// alphabetically by display name so the Picker is stable.
    /// Product-list import profiles (CSV + PDF product importers). Order
    /// confirmations use their own field / registry (`orderImportProfile`).
    private var availableImportProfiles: [ImportProfileOption] {
        var byID: [String: String] = [:]
        for type in VendorCSVImporterRegistry.all {
            byID[type.profileID] = type.displayName
        }
        for type in VendorPDFProductImporterRegistry.all where byID[type.profileID] == nil {
            byID[type.profileID] = type.displayName
        }
        return byID
            .map { ImportProfileOption(id: $0.key, displayName: $0.value) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Order-import profiles, labelled "Vendor - <document type>" (localized),
    /// e.g. "Kornkraft Naturkost - Bestellbestätigung".
    private var availableOrderImportProfiles: [ImportProfileOption] {
        VendorOrderImporterRegistry.all
            .map { type in
                ImportProfileOption(
                    id: type.profileID,
                    displayName: "\(type.displayName) - \(L(type.documentKind.localizationKey, lang))")
            }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Ingredient-spec import profiles (`ingredientImportProfile`), a field
    /// distinct from both the product and order import profiles.
    private var availableIngredientImportProfiles: [ImportProfileOption] {
        VendorIngredientImporterRegistry.all
            .map { ImportProfileOption(id: $0.profileID, displayName: $0.displayName) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    private func hydrate() {
        guard let id = vendorID,
              let vendor = try? viewContext.existingObject(with: id) as? Vendor else { return }
        if !companyName.isEmpty || !emails.isEmpty || !certificates.isEmpty { return }
        companyName = vendor.companyName ?? ""
        displayName = vendor.displayName ?? ""
        if displayName.isEmpty { displayName = companyName }
        streetAddress = vendor.streetAddress ?? ""
        zipCode    = vendor.zipCode ?? ""
        city       = vendor.city ?? ""
        externalNumber = vendor.externalNumber ?? ""
        bioCertificateNumber = vendor.bioCertificateNumber ?? ""
        bioCertificateRequired = vendor.bioCertificateRequired
        importProfile = vendor.importProfile ?? ""
        orderImportProfile = vendor.orderImportProfile ?? ""
        ingredientImportProfile = vendor.ingredientImportProfile ?? ""
        isActive   = vendor.isActive
        if let since = vendor.vendorSince {
            vendorSince = since
            hasVendorSince = true
        } else {
            hasVendorSince = false
        }
        emails = ((vendor.emails as? Set<VendorContactEmail>) ?? [])
            .sorted { $0.order < $1.order }
            .map { DraftEmail(source: $0) }
        certificates = ((vendor.certificates as? Set<VendorCertificate>) ?? [])
            .sorted { ($0.addedAt ?? .distantPast) > ($1.addedAt ?? .distantPast) }
            .map { DraftCertificate(source: $0) }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard !data.isEmpty else {
                importError = "Empty file"
                return
            }
            let baseName = url.deletingPathExtension().lastPathComponent
            let trimmed = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
            certificates.insert(
                DraftCertificate(name: trimmed.isEmpty ? "Certificate" : trimmed,
                                 byteSize: Int64(data.count),
                                 pdfData: data),
                at: 0
            )
        } catch {
            importError = error.localizedDescription
        }
    }

    private func delete(certificate draft: DraftCertificate) {
        if let existing = draft.existingObject(in: viewContext) {
            viewContext.delete(existing)
        }
        certificates.removeAll { $0.id == draft.id }
    }

    private func save() {
        let vendor: Vendor
        if let id = vendorID,
           let existing = try? viewContext.existingObject(with: id) as? Vendor {
            vendor = existing
        } else {
            vendor = Vendor(context: viewContext)
            vendor.id = UUID()
            vendor.createdAt = Date()
        }
        vendor.companyName = companyName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDisplay = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        vendor.displayName = trimmedDisplay.isEmpty ? nil : trimmedDisplay
        vendor.streetAddress = streetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        vendor.zipCode    = zipCode.trimmingCharacters(in: .whitespacesAndNewlines)
        vendor.city       = city.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedExternal = externalNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        vendor.externalNumber = trimmedExternal.isEmpty ? nil : trimmedExternal
        vendor.bioCertificateNumber = bioCertificateNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        vendor.bioCertificateRequired = bioCertificateRequired
        vendor.importProfile = importProfile.trimmingCharacters(in: .whitespacesAndNewlines)
        vendor.orderImportProfile = orderImportProfile.trimmingCharacters(in: .whitespacesAndNewlines)
        vendor.ingredientImportProfile = ingredientImportProfile.trimmingCharacters(in: .whitespacesAndNewlines)
        vendor.vendorSince = hasVendorSince ? vendorSince : nil
        vendor.isActive    = isActive

        syncEmails(into: vendor)
        syncCertificates(into: vendor)

        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }

    private func deleteVendor() {
        guard let id = vendorID,
              let vendor = try? viewContext.existingObject(with: id) as? Vendor else {
            dismiss()
            return
        }
        viewContext.delete(vendor)
        do {
            try viewContext.save()
            dismiss()
        } catch {
            viewContext.rollback()
        }
    }

    private func syncEmails(into vendor: Vendor) {
        let existing: [UUID: VendorContactEmail] = {
            var map: [UUID: VendorContactEmail] = [:]
            for entry in (vendor.emails as? Set<VendorContactEmail>) ?? [] {
                if let id = entry.id { map[id] = entry }
            }
            return map
        }()
        let kept = Set(emails.map { $0.id })
        for (id, entry) in existing where !kept.contains(id) {
            viewContext.delete(entry)
        }
        for (idx, draft) in emails.enumerated() {
            let trimmed = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let entry = existing[draft.id] ?? VendorContactEmail(context: viewContext)
            if entry.id == nil { entry.id = draft.id }
            entry.email = trimmed
            entry.order = Int16(idx)
            entry.vendor = vendor
        }
    }

    private func syncCertificates(into vendor: Vendor) {
        for draft in certificates {
            if let existingID = draft.existingID,
               let cert = try? viewContext.existingObject(with: existingID) as? VendorCertificate {
                cert.name = draft.name
                continue
            }
            // Newly imported draft.
            guard let data = draft.pdfData else { continue }
            let cert = VendorCertificate(context: viewContext)
            cert.id = UUID()
            cert.name = draft.name
            cert.byteSize = draft.byteSize
            cert.addedAt = Date()
            cert.pdfData = data
            cert.vendor = vendor
        }
    }
}

private struct DraftEmail: Identifiable {
    let id: UUID
    var value: String

    init(id: UUID = UUID(), value: String) {
        self.id = id
        self.value = value
    }

    init(source: VendorContactEmail) {
        self.id = source.id ?? UUID()
        self.value = source.email ?? ""
    }
}

private struct EmailRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @Binding var draft: DraftEmail
    var focusedID: FocusState<UUID?>.Binding

    var body: some View {
        let trimmed = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let isInvalid = !trimmed.isEmpty && !EmailValidator.isValid(trimmed)
        VStack(alignment: .leading, spacing: 4) {
            TextField(L("vendors.email.placeholder", lang), text: $draft.value)
                .textFieldStyle(.roundedBorder)
                .focused(focusedID, equals: draft.id)
                #if os(iOS)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled(true)
                .onTapGesture { focusedID.wrappedValue = draft.id }
            if isInvalid {
                Text(L("vendors.email.invalid", lang))
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if EmailValidator.isValid(trimmed),
                      let url = URL(string: "mailto:\(trimmed)") {
                Link(destination: url) {
                    Label(trimmed, systemImage: "envelope")
                        .font(.caption)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// Reactive row for a saved certificate. Uses `@ObservedObject` so date /
/// name edits made elsewhere (e.g. in `PDFPreviewView`) cause the row to
/// re-render automatically.
struct LiveCertificateRow: View {
    @EnvironmentObject private var lang: LanguageManager
    @ObservedObject var cert: VendorCertificate

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.fill")
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(cert.name ?? "")
                    .font(.body)
                HStack(spacing: 8) {
                    Text(ByteCountFormatter.string(
                        fromByteCount: cert.byteSize, countStyle: .file))
                    if let creation = cert.creationDate {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text("\(L("vendors.certificate.creationDate", lang)): \(creation.formatted(date: .abbreviated, time: .omitted))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let expiry = cert.expiryDate {
                    HStack(spacing: 6) {
                        Text("\(L("vendors.certificate.expiryDate", lang)): \(expiry.formatted(date: .abbreviated, time: .omitted))")
                        if expiry < Date() {
                            Text(L("vendors.certificate.expired", lang))
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.red.opacity(0.15), in: Capsule())
                                .foregroundStyle(.red)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

private struct DraftCertificate: Identifiable {
    let id: UUID
    var name: String
    var byteSize: Int64
    var pdfData: Data?
    /// Set when this draft was hydrated from an existing managed object.
    let existingID: NSManagedObjectID?

    init(name: String, byteSize: Int64, pdfData: Data) {
        self.id = UUID()
        self.name = name
        self.byteSize = byteSize
        self.pdfData = pdfData
        self.existingID = nil
    }

    init(source: VendorCertificate) {
        self.id = source.id ?? UUID()
        self.name = source.name ?? ""
        self.byteSize = source.byteSize
        self.pdfData = nil
        self.existingID = source.objectID
    }

    func existingObject(in context: NSManagedObjectContext) -> VendorCertificate? {
        guard let existingID else { return nil }
        return try? context.existingObject(with: existingID) as? VendorCertificate
    }
}

#Preview {
    NavigationStack { VendorEditorView(mode: .create) }
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(LanguageManager())
}

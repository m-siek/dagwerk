//
//  ImportOrderAutoDetectSheet.swift
//  Checklists
//

import SwiftUI
import CoreData
import PDFKit
import UniformTypeIdentifiers

/// Vendor-agnostic order import: drop any order file (no vendor chosen first),
/// the app reads its text — OCR'ing an image-only PDF when needed — detects the
/// vendor and the document kind (invoice / delivery note / order confirmation),
/// and lets the user confirm or override before handing off to the existing
/// vendor-scoped review in `ImportOrderFromPDFSheet`.
struct ImportOrderAutoDetectSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var router: AppRouter

    private enum Phase { case pick, detecting, confirm }

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \Vendor.companyName, ascending: true)],
        predicate: NSPredicate(format: "isActive == YES"),
        animation: .default)
    private var vendors: FetchedResults<Vendor>

    @State private var phase: Phase = .pick
    @State private var pickedURL: URL?
    @State private var fileName: String?
    @State private var detectedVendorID: NSManagedObjectID?
    @State private var chosenVendorID: NSManagedObjectID?
    @State private var detectedKindKey: String?
    @State private var confirmedVendor: Vendor?
    @State private var pickerPresented = false
    @State private var isDropTargeted = false

    var body: some View {
        if let confirmedVendor, let pickedURL {
            // Hand off to the existing review, pre-fed with the file + vendor.
            ImportOrderFromPDFSheet(vendor: confirmedVendor, preloadedURL: pickedURL) { _ in
                dismiss()
                router.selection = .section(.orders)
            }
            .environmentObject(lang)
            .environmentObject(router)
            .environment(\.managedObjectContext, viewContext)
        } else {
            NavigationStack {
                content
                    .navigationTitle(L("orders.import", lang))
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L("common.cancel", lang)) { dismiss() }
                        }
                        if phase == .confirm {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(L("orders.import.pdf.confirm", lang)) { confirm() }
                                    .disabled(chosenVendorID == nil)
                            }
                        }
                    }
                    .fileImporter(isPresented: $pickerPresented,
                                  allowedContentTypes: [.pdf, .rtf, .rtfd,
                                                        UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
                        if case .success(let url) = result { handleFile(url) }
                    }
            }
            .frame(minWidth: 520, minHeight: 460)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .pick:
            pickPhase
        case .detecting:
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(L("orders.import.detect.detecting", lang))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .confirm:
            confirmPhase
        }
    }

    // MARK: - Pick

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
            Text(L("orders.import.autoDetect.dropHint", lang))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                pickerPresented = true
            } label: {
                Label(L("orders.import.pdf.pickFile", lang), systemImage: "doc.badge.plus")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                    style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear))
                .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: {
                ["pdf", "rtf", "rtfd", "xlsx"].contains($0.pathExtension.lowercased())
            }) else { return false }
            handleFile(url)
            return true
        } isTargeted: { isDropTargeted = $0 }
    }

    // MARK: - Confirm

    @ViewBuilder
    private var confirmPhase: some View {
        Form {
            Section(L("orders.import.detect.detectedVendor", lang)) {
                if let detectedVendorID,
                   let vendor = try? viewContext.existingObject(with: detectedVendorID) as? Vendor {
                    if let detectedKindKey {
                        Text(String(format: L("orders.import.detect.kind", lang),
                                    vendor.displayLabel, L(detectedKindKey, lang)))
                    } else {
                        Text(vendor.displayLabel)
                    }
                } else {
                    Text(L("orders.import.detect.none", lang))
                        .foregroundStyle(.secondary)
                }
            }
            Section(L("orders.selectVendor", lang)) {
                Picker(L("orders.selectVendor", lang), selection: $chosenVendorID) {
                    Text(verbatim: "—").tag(NSManagedObjectID?.none)
                    ForEach(vendors, id: \.objectID) { vendor in
                        Text(vendor.displayLabel).tag(Optional(vendor.objectID))
                    }
                }
                #if os(macOS)
                .pickerStyle(.menu)
                #endif
            }
            if let fileName {
                Section {
                    LabeledContent(L("orders.import.file", lang)) {
                        Text(fileName).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Flow

    private func handleFile(_ url: URL) {
        pickedURL = url
        fileName = url.lastPathComponent
        phase = .detecting
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let (vendorID, kindKey) = await detect(url)
            detectedVendorID = vendorID
            chosenVendorID = vendorID
            detectedKindKey = kindKey
            phase = .confirm
        }
    }

    /// Reads the file's text (OCR'ing an image-only PDF if the vendor can't be
    /// found in the embedded text), then identifies the vendor and the document
    /// kind. Runs on the main actor — Core Data fetches stay on `viewContext`.
    private func detect(_ url: URL) async -> (NSManagedObjectID?, String?) {
        guard let (document, layer) = PDFOrderExtractor.readText(from: url) else {
            return (nil, nil)
        }
        var text = layer
        var match = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : VendorScanMatcher.bestMatch(for: text, in: viewContext)
        if match == nil, let document,
           let ocr = await PDFOCRFallback.recognize(document: document) {
            text = ocr
            match = VendorScanMatcher.bestMatch(for: text, in: viewContext)
        }
        guard let vendor = match?.vendor else { return (nil, nil) }
        let kindKey = VendorOrderImporterRegistry
            .importer(for: vendor, matching: text)?.documentKind.localizationKey
        return (vendor.objectID, kindKey)
    }

    private func confirm() {
        guard let id = chosenVendorID,
              let vendor = try? viewContext.existingObject(with: id) as? Vendor else { return }
        confirmedVendor = vendor
    }
}

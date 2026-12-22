//
//  ProductScanView.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

/// Standalone, vendor-agnostic product-label scanner. The top-level entry point
/// for scanning a shelf product whose vendor you don't know: capture a label
/// (camera or photo library on iOS/iPadOS, image import on macOS), OCR it, match
/// it against the whole catalogue, and review before filling the product's info.
struct ProductScanView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager

    #if os(iOS)
    @State private var showingCamera = false
    @State private var photoItem: PhotosPickerItem?
    #endif
    @State private var showingImporter = false
    @State private var pendingScan: PendingProductScan?
    @State private var processing = false

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 64))
                .foregroundStyle(Color.accentColor)
            Text(L("scan.product.help", lang))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            captureButtons
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .navigationTitle(L("scan.product.title", lang))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbarContent }
        #if os(iOS)
        .fullScreenCover(isPresented: $showingCamera) {
            PackageCameraPicker(
                onImage: { data in showingCamera = false; process(data) },
                onCancel: { showingCamera = false })
                .ignoresSafeArea()
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    process(data)
                }
                photoItem = nil
            }
        }
        #endif
        .fileImporter(isPresented: $showingImporter,
                      allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { importImage(url) }
        }
        .sheet(item: $pendingScan) { pending in
            ProductScanReviewSheet(scan: pending)
                .environmentObject(lang)
                .environment(\.managedObjectContext, viewContext)
        }
        .overlay {
            if processing {
                ZStack {
                    Color.black.opacity(0.2).ignoresSafeArea()
                    ProgressView(L("scan.processing", lang))
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    @ViewBuilder
    private var captureButtons: some View {
        #if os(iOS)
        VStack(spacing: 10) {
            Button { showingCamera = true } label: {
                Label(L("scan.camera", lang), systemImage: "camera")
                    .frame(maxWidth: 260)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label(L("scan.fromImage", lang), systemImage: "photo")
                    .frame(maxWidth: 260)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        }
        #else
        Button { showingImporter = true } label: {
            Label(L("scan.fromImage", lang), systemImage: "photo")
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        #endif
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .primaryAction) {
            Button { showingCamera = true } label: {
                Label(L("scan.camera", lang), systemImage: "camera")
            }
            .help(L("scan.camera", lang))
        }
        ToolbarItem(placement: .primaryAction) {
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label(L("scan.fromImage", lang), systemImage: "photo")
            }
            .help(L("scan.fromImage", lang))
        }
        #else
        ToolbarItem(placement: .primaryAction) {
            Button { showingImporter = true } label: {
                Label(L("scan.fromImage", lang), systemImage: "photo")
            }
            .help(L("scan.fromImage", lang))
        }
        #endif
    }

    private func importImage(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        process(data)
    }

    /// OCR off the main thread, then parse + match on the main context and hand a
    /// `PendingProductScan` to the review sheet.
    private func process(_ data: Data) {
        processing = true
        Task {
            let texts = await Task.detached { () -> [ImageTextRecognizer.RecognizedText] in
                guard let cgImage = ImageTextRecognizer.cgImage(from: data) else { return [] }
                return await ImageTextRecognizer.recognize(in: cgImage)
            }.value
            let lines = ImageTextRecognizer.linesInReadingOrder(texts)
            let text = lines.joined(separator: "\n")
            var fields = LabelFieldParser.parse(text, texts: texts)
            // A PLU off the shop's own label identifies the article outright.
            let match = ProductScanMatcher.bestMatch(for: text,
                                                     plu: fields.plu,
                                                     in: viewContext)
            let vendorMatch = VendorScanMatcher.bestMatch(for: text, in: viewContext)

            // Vendor-specific rules apply once we know the vendor — from the
            // matched product, otherwise from the name-detected vendor.
            let vendor = match?.product.vendor ?? vendorMatch?.vendor
            var nameGuess = LabelFieldParser.productNameGuess(lines, vendorName: vendor?.displayLabel)

            // Kornkraft's overlay sticker is boxed, so OCR returns its captions
            // and values as two separate runs; only this rule can pair them.
            if KornkraftScanRule.applies(to: vendor),
               let overlay = KornkraftScanRule.overlay(fromLines: lines) {
                if let lot = overlay.preferredLot { fields.lotCode = lot }
                if let bb = overlay.bestBefore { fields.bestBefore = bb }
            }

            if FlensburgerScanRule.applies(to: vendor) {
                if let lot = FlensburgerScanRule.lot(fromLines: lines) {
                    fields.lotCode = lot
                }
                // GS1 (15) date is authoritative, and survives OCR grouping of
                // the "MHD:" line.
                if let bb = FlensburgerScanRule.bestBefore(fromLines: lines) {
                    fields.bestBefore = bb
                }
                // Anchor on the matched product's name, else the guessed name
                // (still with its pack size, which helps locate the name line).
                if let article = FlensburgerScanRule.articleNumber(
                    fromLines: lines,
                    designation: match?.product.designation ?? nameGuess) {
                    fields.articleNumber = article
                }
                // Flensburger prints the pack size in the designation line
                // ("PUNSCH KRITZ 2,5 KG"); the quantity has its own line, so
                // keep only the product name for the designation.
                if let guess = nameGuess {
                    nameGuess = FlensburgerScanRule.strippedDesignation(guess)
                }
            }

            let suggestedName = match == nil ? nameGuess : nil

            processing = false
            pendingScan = PendingProductScan(imageData: data,
                                             fullText: text,
                                             fields: fields,
                                             matchedProductID: match?.product.objectID,
                                             matchedVendorID: (match?.product.vendor ?? vendorMatch?.vendor)?.objectID,
                                             suggestedName: suggestedName,
                                             vendorIsBrandGuess: match?.product.vendor == nil
                                                 && (vendorMatch?.brandNameOnly ?? false))
        }
    }
}

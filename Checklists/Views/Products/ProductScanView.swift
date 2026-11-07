//
//  ProductScanView.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

/// Standalone, vendor-agnostic product-label scanner. The top-level entry point
/// for scanning a shelf product whose vendor you don't know: capture a label
/// (camera on iOS/iPadOS, image import on macOS), OCR it, match it against the
/// whole catalogue, and review before filling the product's info.
struct ProductScanView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager

    #if os(iOS)
    @State private var showingCamera = false
    #endif
    @State private var showingImporter = false
    @State private var pendingScan: PendingProductScan?
    @State private var processing = false

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 64))
                .foregroundStyle(Color.accentColor)
            Text(L("scan.product.help", lang))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Button {
                startScan()
            } label: {
                Label(L("scan.product.start", lang), systemImage: "camera.viewfinder")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .navigationTitle(L("scan.product.title", lang))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { startScan() } label: {
                    Label(L("scan.product.start", lang), systemImage: "camera.viewfinder")
                }
                .help(L("scan.product.start", lang))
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

    private func startScan() {
        #if os(iOS)
        showingCamera = true
        #else
        showingImporter = true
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
            let text = await Task.detached { () -> String in
                guard let cgImage = ImageTextRecognizer.cgImage(from: data) else { return "" }
                return await ImageTextRecognizer.recognizeText(in: cgImage)
            }.value
            let fields = LabelFieldParser.parse(text)
            let match = ProductScanMatcher.bestMatch(for: text, in: viewContext)
            processing = false
            pendingScan = PendingProductScan(imageData: data,
                                             fullText: text,
                                             fields: fields,
                                             matchedProductID: match?.product.objectID)
        }
    }
}

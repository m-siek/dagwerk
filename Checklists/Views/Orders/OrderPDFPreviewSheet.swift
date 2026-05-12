//
//  OrderPDFPreviewSheet.swift
//  Checklists
//

import SwiftUI
import PDFKit
import UniformTypeIdentifiers

/// Renders the order to PDF on appear, displays it via PDFKit, and
/// offers Share/Save via the system `ShareLink`. The PDF data is
/// materialised to a temp file so iOS share sheet and macOS save panel
/// receive a sensible default filename.
struct OrderPDFPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @StateObject private var temp = PDFTempFile()

    @ObservedObject var order: Order
    let signer: String

    @State private var pdfData: Data?
    @State private var didRender = false
    @State private var showingExporter = false

    var body: some View {
        NavigationStack {
            Group {
                if let data = pdfData {
                    PDFDataPreview(data: data)
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(L("orders.pdf.preview.title", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.done", lang)) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if pdfData != nil {
                        Button {
                            showingExporter = true
                        } label: {
                            Label(L("orders.pdf.save", lang),
                                  systemImage: "square.and.arrow.down")
                        }
                        .help(L("orders.pdf.save", lang))
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let url = temp.url {
                        ShareLink(item: url) {
                            Label(L("vendors.certificate.share", lang),
                                  systemImage: "square.and.arrow.up")
                        }
                        .help(L("vendors.certificate.share", lang))
                    }
                }
            }
            .fileExporter(
                isPresented: $showingExporter,
                document: pdfData.map { PDFFileDocument(data: $0) },
                contentType: .pdf,
                defaultFilename: shareFilename
            ) { _ in }
        }
        .frame(minWidth: 640, minHeight: 720)
        .task { renderIfNeeded() }
        .onDisappear { temp.cleanup() }
    }

    private func renderIfNeeded() {
        guard !didRender else { return }
        didRender = true
        let data = OrderPDFRenderer.render(order: order,
                                           signer: signer,
                                           lang: lang)
        guard let data else { return }
        pdfData = data
        temp.prepare(name: shareFilename, data: data)
    }

    private var shareFilename: String {
        let vendor = order.vendor?.displayLabel ?? "Order"
        let date = (order.createdAt ?? Date())
            .formatted(.iso8601.year().month().day())
        return "\(vendor) – \(date)"
    }
}

// MARK: - PDF data preview

private struct PDFDataPreview: View {
    let data: Data

    var body: some View {
        #if os(iOS)
        PDFKitDataView(data: data)
            .ignoresSafeArea(edges: .bottom)
        #else
        PDFKitDataView(data: data)
        #endif
    }
}

// MARK: - File document for export

private struct PDFFileDocument: FileDocument {
    static var readableContentTypes: [UTType] = [.pdf]
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

#if os(iOS)
private struct PDFKitDataView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.dataRepresentation() != data {
            view.document = PDFDocument(data: data)
        }
    }
}
#else
private struct PDFKitDataView: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(data: data)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document?.dataRepresentation() != data {
            view.document = PDFDocument(data: data)
        }
    }
}
#endif

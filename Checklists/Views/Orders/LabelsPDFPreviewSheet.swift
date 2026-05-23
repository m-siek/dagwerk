//
//  LabelsPDFPreviewSheet.swift
//  Checklists
//

import SwiftUI
import PDFKit
import UniformTypeIdentifiers

struct LabelsPDFPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @StateObject private var temp = PDFTempFile()

    @ObservedObject var order: Order
    let pdfData: Data

    @State private var didPrepare = false
    @State private var showingExporter = false

    var body: some View {
        NavigationStack {
            LabelsPDFKitView(data: pdfData)
                .navigationTitle(L("orders.labels.title", lang))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.done", lang)) { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showingExporter = true
                        } label: {
                            Label(L("orders.pdf.save", lang),
                                  systemImage: "square.and.arrow.down")
                        }
                        .help(L("orders.pdf.save", lang))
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
                    document: PDFFileDocument(data: pdfData),
                    contentType: .pdf,
                    defaultFilename: filename
                ) { _ in }
        }
        .frame(minWidth: 640, minHeight: 720)
        .onAppear { prepareTempIfNeeded() }
        .onDisappear { temp.cleanup() }
    }

    private func prepareTempIfNeeded() {
        guard !didPrepare else { return }
        didPrepare = true
        temp.prepare(name: filename, data: pdfData)
    }

    private var filename: String {
        let vendor = order.vendor?.displayLabel ?? "Order"
        let date = (order.createdAt ?? Date())
            .formatted(.iso8601.year().month().day())
        return "Labels – \(vendor) – \(date)"
    }
}

// MARK: - PDFKit wrapper

private struct LabelsPDFKitView: View {
    let data: Data

    var body: some View {
        #if os(iOS)
        LabelsPDFRepresentable(data: data)
            .ignoresSafeArea(edges: .bottom)
        #else
        LabelsPDFRepresentable(data: data)
        #endif
    }
}

#if os(iOS)
private struct LabelsPDFRepresentable: UIViewRepresentable {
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
private struct LabelsPDFRepresentable: NSViewRepresentable {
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

//
//  LabelTestPrintSheet.swift
//  Checklists
//

import SwiftUI
import PDFKit
import UniformTypeIdentifiers

/// Previews a rendered label PDF (a single test label or a batch sheet) and
/// offers Print / Share / Save. Mirrors the order `LabelsPDFPreviewSheet`
/// pattern, plus an explicit print action.
struct LabelPDFPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @StateObject private var temp = PDFTempFile()

    let title: String
    let pdfData: Data
    let jobName: String

    @State private var didPrepare = false
    @State private var showingExporter = false

    var body: some View {
        NavigationStack {
            LabelPDFKitView(data: pdfData)
                .navigationTitle(title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.done", lang)) { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            LabelPrinter.print(data: pdfData, jobName: jobName)
                        } label: {
                            Label(L("labels.print", lang), systemImage: "printer")
                        }
                        .help(L("labels.print", lang))
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { showingExporter = true } label: {
                            Label(L("orders.pdf.save", lang), systemImage: "square.and.arrow.down")
                        }
                        .help(L("orders.pdf.save", lang))
                    }
                    ToolbarItem(placement: .primaryAction) {
                        if let url = temp.url {
                            ShareLink(item: url) {
                                Label(L("vendors.certificate.share", lang), systemImage: "square.and.arrow.up")
                            }
                            .help(L("vendors.certificate.share", lang))
                        }
                    }
                }
                .fileExporter(isPresented: $showingExporter,
                              document: LabelPDFDocument(data: pdfData),
                              contentType: .pdf,
                              defaultFilename: jobName) { _ in }
        }
        .frame(minWidth: 520, minHeight: 520)
        .onAppear {
            guard !didPrepare else { return }
            didPrepare = true
            temp.prepare(name: jobName, data: pdfData)
        }
        .onDisappear { temp.cleanup() }
    }
}

// MARK: - Cross-platform printing

@MainActor
enum LabelPrinter {
    static func print(data: Data, jobName: String) {
        #if os(iOS)
        guard UIPrintInteractionController.isPrintingAvailable else { return }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = jobName
        controller.printInfo = info
        controller.printingItem = data
        controller.present(animated: true, completionHandler: nil)
        #elseif os(macOS)
        guard let document = PDFDocument(data: data) else { return }
        let printInfo = NSPrintInfo.shared
        guard let operation = document.printOperation(for: printInfo,
                                                       scalingMode: .pageScaleNone,
                                                       autoRotate: false) else { return }
        operation.jobTitle = jobName
        operation.run()
        #endif
    }
}

// MARK: - PDFKit preview

private struct LabelPDFKitView: View {
    let data: Data
    var body: some View {
        #if os(iOS)
        LabelPDFRepresentable(data: data).ignoresSafeArea(edges: .bottom)
        #else
        LabelPDFRepresentable(data: data)
        #endif
    }
}

#if os(iOS)
private struct LabelPDFRepresentable: UIViewRepresentable {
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
private struct LabelPDFRepresentable: NSViewRepresentable {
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

private struct LabelPDFDocument: FileDocument {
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

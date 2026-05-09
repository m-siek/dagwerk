//
//  PDFPreviewView.swift
//  Checklists
//

import SwiftUI
import CoreData
import QuickLook

/// Combined certificate detail / metadata editor / preview launcher.
/// Shows the certificate's editable name + dates, and lets the user open
/// the PDF in QuickLook or share it.
struct PDFPreviewView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @StateObject private var temp = PDFTempFile()

    @ObservedObject var certificate: VendorCertificate

    @State private var name: String = ""
    @State private var hasCreationDate: Bool = false
    @State private var creationDate: Date = Date()
    @State private var hasExpiryDate: Bool = false
    @State private var expiryDate: Date = Date()
    @State private var didHydrate: Bool = false

    @State private var quickLookURL: URL?

    var body: some View {
        NavigationStack {
            Form {
                Section(L("vendors.certificate.metadata", lang)) {
                    TextField(L("templates.name", lang), text: $name)
                        .onChange(of: name) { _, newValue in applyName(newValue) }

                    Toggle(L("vendors.certificate.creationDate", lang),
                           isOn: $hasCreationDate)
                        .onChange(of: hasCreationDate) { _, newValue in
                            certificate.creationDate = newValue ? creationDate : nil
                            persist()
                        }
                    if hasCreationDate {
                        DatePicker(L("vendors.certificate.creationDate", lang),
                                   selection: $creationDate,
                                   displayedComponents: [.date])
                            .labelsHidden()
                            .onChange(of: creationDate) { _, newValue in
                                certificate.creationDate = newValue
                                persist()
                            }
                    }

                    Toggle(L("vendors.certificate.expiryDate", lang),
                           isOn: $hasExpiryDate)
                        .onChange(of: hasExpiryDate) { _, newValue in
                            certificate.expiryDate = newValue ? expiryDate : nil
                            persist()
                        }
                    if hasExpiryDate {
                        DatePicker(L("vendors.certificate.expiryDate", lang),
                                   selection: $expiryDate,
                                   displayedComponents: [.date])
                            .labelsHidden()
                            .onChange(of: expiryDate) { _, newValue in
                                certificate.expiryDate = newValue
                                persist()
                            }
                        if let expiry = certificate.expiryDate, expiry < Date() {
                            Label(L("vendors.certificate.expired", lang),
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    if certificate.byteSize > 0 {
                        LabeledContent {
                            Text(ByteCountFormatter.string(
                                fromByteCount: certificate.byteSize,
                                countStyle: .file))
                                .foregroundStyle(.secondary)
                        } label: {
                            Text("Größe / Size")
                        }
                    }
                }

                Section {
                    if let url = temp.url {
                        Button {
                            quickLookURL = url
                        } label: {
                            Label(L("vendors.certificate.preview", lang),
                                  systemImage: "eye")
                        }
                        ShareLink(item: url) {
                            Label(L("vendors.certificate.share", lang),
                                  systemImage: "square.and.arrow.up")
                        }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(certificate.name ?? "")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.done", lang)) { dismiss() }
                }
            }
        }
        .onAppear { hydrate() }
        .onDisappear { temp.cleanup() }
        .quickLookPreview($quickLookURL)
        .frame(minWidth: 480, minHeight: 480)
    }

    private func hydrate() {
        guard !didHydrate else { return }
        didHydrate = true
        name = certificate.name ?? ""
        if let creation = certificate.creationDate {
            creationDate = creation
            hasCreationDate = true
        }
        if let expiry = certificate.expiryDate {
            expiryDate = expiry
            hasExpiryDate = true
        }
        if temp.url == nil,
           let data = certificate.pdfData,
           !data.isEmpty {
            temp.prepare(name: certificate.name ?? "Certificate", data: data)
        }
    }

    private func applyName(_ newValue: String) {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if (certificate.name ?? "") == trimmed { return }
        certificate.name = trimmed
        persist()
    }

    private func persist() {
        guard viewContext.hasChanges else { return }
        try? viewContext.save()
    }
}

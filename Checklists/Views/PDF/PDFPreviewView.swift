//
//  PDFPreviewView.swift
//  Checklists
//

import SwiftUI
import QuickLook

struct PDFPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @StateObject private var temp = PDFTempFile()

    let certificate: VendorCertificate

    @State private var quickLookURL: URL?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(certificate.name ?? "")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.done", lang)) { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        if let url = temp.url {
                            ShareLink(item: url) {
                                Label(L("vendors.certificate.share", lang),
                                      systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                }
        }
        .onAppear { hydrate() }
        .onDisappear { temp.cleanup() }
        .quickLookPreview($quickLookURL)
    }

    @ViewBuilder
    private var content: some View {
        if let url = temp.url {
            VStack(spacing: 16) {
                Image(systemName: "doc.richtext.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                Text(certificate.name ?? "")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                if certificate.byteSize > 0 {
                    Text(ByteCountFormatter.string(
                        fromByteCount: certificate.byteSize,
                        countStyle: .file))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    quickLookURL = url
                } label: {
                    Label(L("vendors.certificate.preview", lang),
                          systemImage: "eye")
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func hydrate() {
        guard temp.url == nil,
              let data = certificate.pdfData,
              !data.isEmpty else { return }
        temp.prepare(name: certificate.name ?? "Certificate",
                     data: data)
    }
}

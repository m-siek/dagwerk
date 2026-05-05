//
//  PDFTempFile.swift
//  Checklists
//

import Foundation
import Combine

/// RAII helper for materializing a Core Data Binary Data PDF blob to a
/// temporary file on disk so that QuickLook (`.quickLookPreview`) and
/// `ShareLink` can read it. Caller should construct it `@StateObject`
/// in a SwiftUI view and call `prepare(...)` on `.onAppear`, `cleanup()`
/// on `.onDisappear`.
@MainActor
final class PDFTempFile: ObservableObject {
    @Published private(set) var url: URL?

    func prepare(name: String, data: Data) {
        cleanup()
        let safeName = sanitize(name)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("certificates-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("\(safeName).pdf")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            self.url = fileURL
        } catch {
            self.url = nil
        }
    }

    func cleanup() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        self.url = nil
    }

    private func sanitize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.isEmpty ? "Certificate" : trimmed
        let invalid = CharacterSet(charactersIn: "/\\:?\"<>|*")
        return cleaned.components(separatedBy: invalid).joined(separator: "_")
    }
}

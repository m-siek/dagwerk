//
//  BackupRestoreView.swift
//  Checklists
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

/// Admin maintenance: export a full backup of all data to a portable
/// `.vollgutbackup` package, or restore one (replace-all). Independent of
/// CloudKit — a safety net against accidental deletion / corruption that
/// sync would otherwise propagate everywhere.
struct BackupRestoreView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @State private var exportDocument: BackupDocument?
    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var pendingRestoreURL: URL?
    @State private var showingRestoreConfirm = false
    @State private var isWorking = false
    @State private var resultText: String?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(L("backup.explain", lang))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Button {
                        startExport()
                    } label: {
                        Label(L("backup.export", lang), systemImage: "square.and.arrow.up")
                    }
                    .disabled(isWorking)
                    .help(L("backup.export", lang))
                }
                Section {
                    Button(role: .destructive) {
                        showingImporter = true
                    } label: {
                        Label(L("backup.restore", lang), systemImage: "square.and.arrow.down")
                    }
                    .disabled(isWorking)
                    .help(L("backup.restore", lang))
                } footer: {
                    Text(L("backup.restore.warning", lang))
                        .font(.caption)
                }
                if let resultText {
                    Section {
                        Label(resultText, systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L("backup.title", lang))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.done", lang)) { dismiss() }
                }
            }
            .overlay {
                if isWorking {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(L("backup.working", lang))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .fileExporter(isPresented: $showingExporter,
                          document: exportDocument,
                          contentType: BackupService.backupUTType,
                          defaultFilename: defaultFilename) { result in
                if case .failure(let error) = result { errorText = error.localizedDescription }
            }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: [BackupService.backupUTType]) { result in
                switch result {
                case .success(let url):
                    pendingRestoreURL = url
                    showingRestoreConfirm = true
                case .failure(let error):
                    errorText = error.localizedDescription
                }
            }
            .confirmationDialog(L("backup.restore.confirm.title", lang),
                                isPresented: $showingRestoreConfirm,
                                titleVisibility: .visible) {
                Button(L("backup.restore.confirm.action", lang), role: .destructive) {
                    performRestore()
                }
                Button(L("common.cancel", lang), role: .cancel) { pendingRestoreURL = nil }
            } message: {
                Text(L("backup.restore.warning", lang))
            }
            .alert(L("import.error", lang),
                   isPresented: Binding(get: { errorText != nil },
                                        set: { if !$0 { errorText = nil } })) {
                Button(L("common.done", lang), role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
        .frame(minWidth: 460, minHeight: 420)
    }

    private var defaultFilename: String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return "vollgut-\(f.string(from: Date()))"
    }

    private func startExport() {
        do {
            let archive = try BackupService.makeArchive(in: viewContext)
            exportDocument = BackupDocument(wrapper: BackupService.fileWrapper(for: archive))
            showingExporter = true
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func performRestore() {
        guard let url = pendingRestoreURL else { return }
        pendingRestoreURL = nil

        let scoped = url.startAccessingSecurityScopedResource()
        let wrapper: FileWrapper
        do {
            wrapper = try FileWrapper(url: url, options: .immediate)
        } catch {
            if scoped { url.stopAccessingSecurityScopedResource() }
            errorText = error.localizedDescription
            return
        }
        if scoped { url.stopAccessingSecurityScopedResource() }

        isWorking = true
        resultText = nil
        let context = PersistenceController.shared.container.newBackgroundContext()
        context.perform {
            do {
                let counts = try BackupService.restore(from: wrapper, into: context)
                let total = counts.values.reduce(0, +)
                DispatchQueue.main.async {
                    isWorking = false
                    // The signed-in user's object was replaced — force re-login.
                    session.logout()
                    resultText = String(format: L("backup.result", lang), total)
                }
            } catch {
                DispatchQueue.main.async {
                    isWorking = false
                    errorText = error.localizedDescription
                }
            }
        }
    }
}

/// A backup document package (a directory `FileWrapper`: `manifest.json` +
/// `blobs/`). Used for export via `fileExporter`.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [BackupService.backupUTType] }

    var wrapper: FileWrapper

    init(wrapper: FileWrapper) { self.wrapper = wrapper }

    init(configuration: ReadConfiguration) throws { wrapper = configuration.file }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { wrapper }
}

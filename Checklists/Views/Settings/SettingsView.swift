//
//  SettingsView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct SettingsView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var syncMonitor: CloudSyncMonitor

    @State private var showingChangePassword = false
    @State private var showingDuplicates = false
    @State private var showingBackup = false
    @State private var showingReleaseNotes = false
    @State private var showingPriceImport = false

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(short) (\(build))"
    }

    private var syncStatusText: String {
        if let error = syncMonitor.lastError { return error }
        if syncMonitor.exporting { return L("settings.sync.uploading", lang) }
        if syncMonitor.importing { return L("settings.sync.downloading", lang) }
        return L("settings.sync.idle", lang)
    }

    var body: some View {
        Form {
            Section(L("settings.appearance", lang)) {
                Picker(L("settings.language", lang),
                       selection: Binding(
                            get: { lang.current },
                            set: { lang.set($0) })) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.nativeName).tag(language)
                    }
                }
                #if os(macOS)
                .pickerStyle(.menu)
                #endif
            }

            Section(L("settings.about", lang)) {
                LabeledContent(L("settings.version", lang), value: appVersion)
                LabeledContent(L("settings.cloudEnvironment", lang)) {
                    Text(CloudEnvironment.isDevelopment
                         ? L("env.development", lang)
                         : L("env.production", lang))
                        .foregroundStyle(CloudEnvironment.isDevelopment ? .orange : .secondary)
                }
                LabeledContent(L("settings.sync", lang)) {
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(spacing: 6) {
                            if syncMonitor.isBusy { ProgressView().controlSize(.small) }
                            Text(syncStatusText)
                                .foregroundStyle(syncMonitor.lastError == nil ? Color.secondary : Color.red)
                        }
                        if let last = syncMonitor.lastExport {
                            Text("\(L("settings.sync.lastUpload", lang)) \(last.formatted(date: .omitted, time: .standard))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                Button {
                    showingReleaseNotes = true
                } label: {
                    Label(L("settings.versionHistory", lang), systemImage: "sparkles")
                }
                .help(L("settings.versionHistory", lang))
            }

            if let user = session.currentUser(in: viewContext) {
                Section(L("settings.profile", lang)) {
                    LabeledContent(L("auth.signedInAs", lang)) {
                        VStack(alignment: .trailing) {
                            Text(user.displayName ?? "")
                            if user.isAdmin {
                                Text(L("users.admin", lang))
                                    .font(.caption)
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    Button(L("users.password.change", lang)) {
                        showingChangePassword = true
                    }
                    .help(L("users.password.change", lang))
                    Button(role: .destructive) {
                        session.logout()
                    } label: {
                        Label(L("auth.logout", lang),
                              systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .help(L("auth.logout", lang))
                }
                .sheet(isPresented: $showingChangePassword) {
                    ChangePasswordSheet(user: user)
                        .environmentObject(lang)
                        .environmentObject(session)
                }

                if user.isAdmin {
                    Section(L("settings.maintenance", lang)) {
                        Button {
                            showingDuplicates = true
                        } label: {
                            Label(L("maintenance.duplicates", lang),
                                  systemImage: "square.on.square.dashed")
                        }
                        .help(L("maintenance.duplicates", lang))
                        Button {
                            showingBackup = true
                        } label: {
                            Label(L("backup.title", lang),
                                  systemImage: "externaldrive.badge.timemachine")
                        }
                        .help(L("backup.title", lang))
                        Button {
                            showingPriceImport = true
                        } label: {
                            Label(L("settings.importPriceList", lang),
                                  systemImage: "eurosign.arrow.circlepath")
                        }
                        .help(L("settings.importPriceList", lang))
                    }
                }
            }
        }
        .navigationTitle(L("settings.title", lang))
        .formStyle(.grouped)
        .sheet(isPresented: $showingDuplicates) {
            DuplicateProductsView()
                .environmentObject(lang)
                .environment(\.managedObjectContext, viewContext)
        }
        .sheet(isPresented: $showingBackup) {
            BackupRestoreView()
                .environmentObject(lang)
                .environmentObject(session)
                .environment(\.managedObjectContext, viewContext)
        }
        .sheet(isPresented: $showingReleaseNotes) {
            ReleaseNotesView()
                .environmentObject(lang)
        }
        .sheet(isPresented: $showingPriceImport) {
            ImportPriceListSheet()
                .environmentObject(lang)
                .environment(\.managedObjectContext, viewContext)
        }
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .environmentObject(LanguageManager())
        .environmentObject(Session())
}
